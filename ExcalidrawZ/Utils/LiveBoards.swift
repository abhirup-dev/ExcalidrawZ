#if os(macOS)
import SwiftUI
import WebKit

// Live boards use the engine's own editor and persistent WebKit storage.
// They never enter the document lifecycle or the local file database.
@MainActor
@Observable
final class LiveBoards {
    static let enabled = Bundle.main.bundleIdentifier == "dev.abhirup.agentboards"
    static let homeRequest = Notification.Name("LiveBoardsHome")
    static let local = URL(string: "http://127.0.0.1:3077")!
    private static let remembered = "LiveBoardLinks"
    private(set) var remote: [URL] = (UserDefaults.standard.stringArray(forKey: LiveBoards.remembered) ?? [])
        .compactMap { LiveBoards.parse($0) }
    private(set) var tabs: [URL] = []
    var active: URL?

    func show(_ url: URL?, in files: FileState) {
        files.setActiveFile(nil)
        files.setActiveGroupIfNeeded(nil)
        if let url, !tabs.contains(url) {
            tabs.append(url)
            if (url.host != Self.local.host || url.port != Self.local.port), !remote.contains(url) {
                remote.insert(url, at: 0)
                saveLinks()
            }
        }
        active = url
    }

    func forget(_ url: URL) {
        remote.removeAll { $0 == url }
        saveLinks()
    }

    private func saveLinks() {
        UserDefaults.standard.set(remote.map(\.absoluteString), forKey: Self.remembered)
    }

    func close(_ url: URL) {
        guard let index = tabs.firstIndex(of: url) else { return }
        tabs.remove(at: index)
        if active == url { active = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)] }
    }

    static func parse(_ raw: String) -> URL? {
        guard var c = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.host?.isEmpty == false, c.user == nil, c.password == nil,
              c.query == nil, c.fragment == nil,
              c.path.range(of: #"^/b/[A-Za-z0-9][A-Za-z0-9._-]{0,63}/?$"#, options: .regularExpression) != nil
        else { return nil }
        if c.scheme == "agentboards" { c.scheme = "http" }
        guard c.scheme == "http" || c.scheme == "https" else { return nil }
        if c.path.hasSuffix("/") { c.path.removeLast() }
        return c.url
    }
}

struct BoardTabs: View {
    @Environment(LiveBoards.self) private var workspace
    @Environment(FileState.self) private var files
    var body: some View {
        ForEach(workspace.tabs, id: \.self) { link in
            HStack(spacing: 4) {
                Button { workspace.show(link, in: files) } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "rectangle.on.rectangle").frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(link.lastPathComponent).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                            Text(link.host ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { workspace.close(link) } label: { Image(systemName: "xmark").font(.caption) }
                    .buttonStyle(.borderless).accessibilityLabel("Close " + link.lastPathComponent)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(workspace.active == link ? Color.accentColor.opacity(0.22) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .help(link.absoluteString)
        }
    }
}

struct BoardWorkspace<Documents: View>: View {
    @Environment(LiveBoards.self) private var workspace
    @Environment(FileState.self) private var files
    @ViewBuilder let documents: () -> Documents
    var body: some View {
        let browsing = files.currentActiveFile == nil && files.currentActiveGroup == nil
        ZStack {
            if !browsing {
                documents()
            } else if workspace.active == nil {
                BoardHome()
            }
            ForEach(workspace.tabs, id: \.self) { link in
                let selected = browsing && workspace.active == link
                BoardPage(initial: link, active: selected)
                    .opacity(selected ? 1 : 0)
                    .allowsHitTesting(selected)
                    .accessibilityHidden(!selected)
            }
        }
        .onChange(of: browsing) { _, home in if !home { workspace.active = nil } }
    }
}

private struct BoardPage: View {
    let initial: URL
    let active: Bool
    @StateObject private var comments = BoardComments()
    @State private var retry = 0
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(initial.lastPathComponent).font(.headline).textSelection(.enabled).lineLimit(2)
                Spacer()
                if initial.host != "127.0.0.1" && initial.host != "localhost" {
                    ShareLink(item: initial)
                }
                Button("Open in Browser") { NSWorkspace.shared.open(initial) }
                if comments.ready {
                    Button { comments.run("toggle") } label: {
                        Label("Comments", systemImage: "bubble.left.and.bubble.right")
                    }
                }
            }.padding(8)
            Divider()
            if let problem {
                Text(problem).padding()
                Button("Retry") { self.problem = nil; retry += 1 }
            }
            HSplitView {
                LiveEditor(url: initial, active: active, comments: comments, problem: $problem).id(retry)
                    .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                if let state = comments.state, state.visible {
                    BoardInspector(model: comments, state: state)
                }
            }
        }.frame(minWidth: 680, minHeight: 440)
    }
}

private struct BoardHome: View {
    @Environment(LiveBoards.self) private var workspace
    @Environment(FileState.self) private var files
    struct Listing: Decodable {
        struct Board: Decodable, Identifiable { let id: String }
        let boards: [Board]
    }
    @State private var input = ""
    @State private var boards: [Listing.Board] = []
    @State private var problem: String?
    private let local = LiveBoards.local

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Home").font(.largeTitle.bold())
            HStack {
                TextField("Paste a board link", text: $input).onSubmit(join)
                Button("Open", action: join).disabled(LiveBoards.parse(input) == nil)
            }
            HStack {
                Text("All boards").font(.headline)
                Spacer()
                Button("Refresh") { Task { await refresh() } }
            }
            if let problem { Text(problem).foregroundStyle(.secondary) }
            List {
                ForEach(workspace.remote, id: \.self) { link in
                    boardRow(link, source: link.host ?? "")
                        .contextMenu {
                            Button("Remove from Home") { workspace.forget(link) }
                                .disabled(workspace.tabs.contains(link))
                        }
                }
                ForEach(boards) { board in
                    boardRow(local.appendingPathComponent("b/" + board.id), source: "This Mac")
                }
            }
        }.padding(24).frame(minWidth: 480, minHeight: 360).task { await refresh() }
    }

    private func boardRow(_ link: URL, source: String) -> some View {
        Button { workspace.show(link, in: files) } label: {
            HStack {
                Image(systemName: "rectangle.on.rectangle").foregroundStyle(.secondary)
                Text(link.lastPathComponent).lineLimit(nil)
                Spacer()
                Text(source).font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func join() {
        if let link = LiveBoards.parse(input) { workspace.show(link, in: files) }
    }

    private func refresh() async {
        do {
            let (data, _) = try await URLSession.shared.data(from: local.appendingPathComponent("v2/boards"))
            boards = try JSONDecoder().decode(Listing.self, from: data).boards
            problem = boards.isEmpty ? "No local boards yet." : nil
        } catch {
            boards = []
            problem = "Could not load local boards. You can still open a remote link."
        }
    }
}

private struct LiveEditor: NSViewRepresentable {
    let url: URL
    let active: Bool
    let comments: BoardComments
    @Binding var problem: String?
    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var problem: String?
        init(_ problem: Binding<String?>) { _problem = problem }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            problem = error.localizedDescription
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            problem = error.localizedDescription
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($problem) }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(comments, name: "boardComments")
        let view = WKWebView(frame: .zero, configuration: config)
        comments.editor = view
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        view.isHidden = !active
    }
}
#endif
