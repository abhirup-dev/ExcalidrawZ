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

    /// Moves `delta` positions through the open boards, wrapping at both ends.
    /// From Home or a document, +1 opens the first board and -1 the last one.
    func step(_ delta: Int, in files: FileState) {
        guard !tabs.isEmpty else { return }
        let current = active.flatMap { tabs.firstIndex(of: $0) } ?? (delta > 0 ? -1 : tabs.count)
        show(tabs[(current + delta + tabs.count) % tabs.count], in: files)
    }

    static func origin(_ url: URL) -> URL {
        url.deletingLastPathComponent().deletingLastPathComponent()
    }

    func forgetServer(_ url: URL) {
        remote.removeAll { Self.origin($0) == Self.origin(url) }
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
        c.scheme = c.scheme?.lowercased()
        c.host = c.host?.lowercased()
        if c.scheme == "agentboards-https" { c.scheme = "https" }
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
        if !workspace.tabs.isEmpty {
            Text("Open Boards")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 4)
        }
        ForEach(workspace.tabs, id: \.self) { link in
            HStack(spacing: 4) {
                Button { workspace.show(link, in: files) } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "rectangle.on.rectangle").frame(width: 24).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(link.lastPathComponent).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                            if let host = link.host, host != LiveBoards.local.host || link.port != LiveBoards.local.port {
                                Text(host).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { workspace.close(link) } label: { Image(systemName: "xmark").font(.caption).foregroundStyle(.secondary).frame(width: 18, height: 18).contentShape(Rectangle()) }
                    .buttonStyle(.borderless).accessibilityLabel("Close " + link.lastPathComponent)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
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
        .toolbar {
            if active {
                ToolbarItemGroup(placement: .primaryAction) {
                    if !comments.sections.isEmpty {
                        Menu {
                            Button("Whole board") { comments.goToSection("") }
                            Divider()
                            ForEach(comments.sections) { section in
                                Button(section.title) { comments.goToSection(section.id) }
                            }
                        } label: { Label("Table of contents", systemImage: "list.bullet") }
                        .help("Table of contents")
                    }
                    if comments.nativeToolbar {
                        Button { comments.toggle("fitBoard") } label: {
                            Label("Fit drawing", systemImage: "viewfinder")
                        }.help("Fit drawing")
                        Button { comments.toggle("toggleBoardShare") } label: {
                            Label("Share board", systemImage: "square.and.arrow.up")
                        }.help("Share board")
                    }
                    Button { comments.run("toggle") } label: {
                        Label("Comments", systemImage: comments.state?.visible == true ? "text.bubble.fill" : "text.bubble")
                    }.help("Comments").disabled(!comments.ready)
                    Menu {
                        Button("Open in Browser", systemImage: "safari") { NSWorkspace.shared.open(initial) }
                        if comments.nativeToolbar {
                            Button("Sync Details", systemImage: "arrow.triangle.2.circlepath") { comments.toggle("showBoardSync") }
                        }
                    } label: { Label("Board actions", systemImage: "ellipsis.circle") }
                    .help("Board actions")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleInspector)) { _ in
            guard active, comments.editor?.window?.isKeyWindow == true else { return }
            comments.toggle("toggleBoardLibrary")
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleShare)) { _ in
            guard active, comments.editor?.window?.isKeyWindow == true else { return }
            comments.toggle("toggleBoardShare")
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
        config.userContentController.addUserScript(WKUserScript(
            source: "window.boardNativeToolbar = true", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = false
        comments.editor = view
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        view.isHidden = !active
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.navigationDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "boardComments")
    }
}
#endif
