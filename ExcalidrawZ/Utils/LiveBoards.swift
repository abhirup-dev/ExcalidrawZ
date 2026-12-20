#if os(macOS)
import SwiftUI
import WebKit

// Live boards use the engine's own editor and persistent WebKit storage.
// They never enter the document lifecycle or the local file database.
@MainActor
final class LiveBoards: NSObject, NSWindowDelegate {
    private static let shared = LiveBoards()
    private var windows: [NSUserInterfaceItemIdentifier: NSWindow] = [:]

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let key = window.identifier else { return }
        windows.removeValue(forKey: key)
    }

    static func show(_ link: URL? = nil) {
        let key = NSUserInterfaceItemIdentifier(link?.absoluteString ?? "live-boards")
        if let existing = shared.windows[key] {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: BoardBrowser(initial: link)))
        window.identifier = key
        window.title = link.map { $0.lastPathComponent + " — " + ($0.host ?? "") } ?? "Live Boards"
        window.contentMinSize = NSSize(width: 680, height: 440)
        window.setContentSize(NSSize(width: 1100, height: 720))
        window.center()
        // ARC owns the lifetime. AppKit must not release it a second time on close.
        window.isReleasedWhenClosed = false
        window.delegate = shared
        shared.windows[key] = window
        window.makeKeyAndOrderFront(nil)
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

private struct BoardBrowser: View {
    struct Listing: Decodable {
        struct Board: Decodable, Identifiable { let id: String }
        let boards: [Board]
    }
    let initial: URL?
    @StateObject private var comments = BoardComments()
    @State private var retry = 0
    @State private var input = ""
    @State private var boards: [Listing.Board] = []
    @State private var problem: String?
    private let local = URL(string: "http://127.0.0.1:3077")!

    var body: some View {
        if let initial {
            VStack(spacing: 0) {
                HStack {
                    Button("Live Boards") { LiveBoards.show() }
                    Text(initial.absoluteString).textSelection(.enabled).lineLimit(1)
                    Spacer()
                    if initial.host != "127.0.0.1" && initial.host != "localhost" {
                        ShareLink(item: initial)
                    }
                    Button("Open in Browser") { NSWorkspace.shared.open(initial) }
                    if comments.ready {
                        Button { comments.run("toggle") } label: {
                            Label("Comments", systemImage: "bubble.left.and.bubble.right")
                        }.keyboardShortcut("m", modifiers: [.command, .option])
                    }
                }.padding(8)
                Divider()
                if let problem {
                    Text(problem).padding()
                    Button("Retry") { self.problem = nil; retry += 1 }
                }
                HSplitView {
                    LiveEditor(url: initial, comments: comments, problem: $problem).id(retry)
                        .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                    if let state = comments.state, state.visible {
                        BoardInspector(model: comments, state: state)
                    }
                }
            }.frame(minWidth: 680, minHeight: 440)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Live Boards").font(.largeTitle.bold())
                HStack {
                    TextField("Paste a board link", text: $input).onSubmit(join)
                    Button("Open", action: join).disabled(LiveBoards.parse(input) == nil)
                }
                HStack {
                    Text("On this Mac").font(.headline)
                    Spacer()
                    Button("Refresh") { Task { await refresh() } }
                }
                if let problem { Text(problem).foregroundStyle(.secondary) }
                List(boards) { board in
                    Button(board.id) { LiveBoards.show(local.appendingPathComponent("b/" + board.id)) }
                        .buttonStyle(.link)
                }
            }.padding(24).frame(minWidth: 480, minHeight: 360).task { await refresh() }
        }
    }

    private func join() {
        if let link = LiveBoards.parse(input) { LiveBoards.show(link) }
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
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#endif
