#if os(macOS)
import SwiftUI
import WebKit

// Read-only presentation state from the editor. The editor owns all mutations.
struct Discussion: Decodable {
    struct Target: Decodable, Identifiable { let id, label: String }
    struct Author: Decodable { let name, tailscale: String? }
    struct Message: Decodable, Identifiable {
        let id, text: String
        let author: Author?
        let created: Double
        let links: [String]
    }
    struct Conversation: Decodable, Identifiable {
        let id: String
        let ids: [String]
        let messages: [Message]
        let resolved: Bool
    }
    let threads: [Conversation]
    let targets: [Target]
    let labels: [String: String]
    let active: String?
    let visible, composing, layer, changing, picking: Bool
    let status: String
    var draftKey: String { active ?? "new" }
    func label(_ id: String) -> String { labels[id] ?? id }
}

@MainActor
final class BoardComments: NSObject, ObservableObject, WKScriptMessageHandler {
    weak var editor: WKWebView?
    @Published var ready = false
    @Published var state: Discussion?
    @Published var drafts: [String: String] = [:]
    @Published var links: [String: [String]] = [:]
    @Published var failure: String?
    @Published var sending = false

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.webView === editor,
              let body = message.body as? [String: Any] else { return }
        if body["ready"] as? Bool == true { ready = true; return }
        if let link = body["link"] as? String, let key = state?.draftKey {
            if !(links[key] ?? []).contains(link) { links[key, default: []].append(link) }
            return
        }
        do {
            state = try JSONDecoder().decode(Discussion.self, from: JSONSerialization.data(withJSONObject: body))
            failure = nil
        } catch { failure = "Could not read this discussion." }
    }

    func run(_ action: String, _ args: [Any] = []) {
        Task {
            do {
                _ = try await editor?.callAsyncJavaScript(
                    "if (action === 'toggle') window.toggleBoardPanel(); else window.boardPanel[action](...args)",
                    arguments: ["action": action, "args": args], in: nil, contentWorld: .page)
            } catch { failure = "Could not update comments." }
        }
    }

    @discardableResult
    func toggle(_ command: String) -> Task<Bool, Never> {
        Task {
            let handled = try? await editor?.callAsyncJavaScript(
                "return typeof window[command] === 'function' && Boolean(window[command]())",
                arguments: ["command": command], in: nil, contentWorld: .page)
            return handled as? Bool == true
        }
    }

    func send(_ key: String) {
        guard let editor, !sending, let text = drafts[key], !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        sending = true
        Task {
            defer { sending = false }
            let accepted = try? await editor.callAsyncJavaScript("return window.boardPanel.submit(text, links)",
                arguments: ["text": text, "links": links[key] ?? []], in: nil, contentWorld: .page)
            if accepted as? Bool == true {
                drafts[key] = nil
                links[key] = nil
            } else { failure = "Comment not sent. Your draft is still here." }
        }
    }
}

struct BoardInspector: View {
    @ObservedObject var model: BoardComments
    let state: Discussion
    @State private var search = ""
    @State private var resolved = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Comments").font(.headline)
                Spacer()
                Button { model.run("toggleLayer") } label: {
                    Image(systemName: state.layer ? "eye" : "eye.slash")
                }.help("Toggle comment pins")
                Button { model.run("newThread") } label: { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("New comment").help("New comment")
                Button { model.run("close") } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Close comments")
            }.buttonStyle(.borderless).padding()
            Picker("Filter comments", selection: $resolved) {
                Text("Open").tag(false)
                Text("Resolved").tag(true)
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal)
            TextField("Search comments", text: $search).textFieldStyle(.roundedBorder).padding()
            Divider()
            let visibleThreads = state.threads.filter(matches)
            List {
                if visibleThreads.isEmpty {
                    Text(search.isEmpty ? (resolved ? "No resolved comments" : "No open comments") : "No matching comments")
                        .foregroundStyle(.secondary)
                }
                ForEach(visibleThreads) { thread in
                    conversation(thread)
                }
            }.listStyle(.sidebar)
            if let problem = model.failure { Text(problem).foregroundStyle(.red).padding(8) }
            if !state.status.isEmpty { Text(state.status.capitalized).foregroundStyle(.secondary) }
            if state.changing || state.picking {
                Button("Cancel canvas selection") { model.run("cancelPick") }.padding()
            }
            if state.composing || visibleThreads.contains(where: { $0.id == state.active }) {
                Divider()
                composer
            }
        }.frame(minWidth: 280, idealWidth: 330, maxWidth: 460)
            .background(.regularMaterial)
            .onChange(of: state.composing) { _, composing in
                if composing { resolved = false; search = "" }
            }
            .onChange(of: state.active) { _, id in
                if let thread = state.threads.first(where: { $0.id == id }) {
                    resolved = thread.resolved
                    search = ""
                }
            }
    }

    private func matches(_ thread: Discussion.Conversation) -> Bool {
        thread.resolved == resolved && (search.isEmpty ||
            thread.messages.contains { $0.text.localizedCaseInsensitiveContains(search) } ||
            thread.ids.contains { state.label($0).localizedCaseInsensitiveContains(search) })
    }

    private func conversation(_ thread: Discussion.Conversation) -> some View {
        let expanded = state.active == thread.id
        let title = thread.ids.map(state.label).joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    if expanded { model.run("select", [NSNull()]) }
                    else { model.run("select", [thread.id]); model.run("focus", [thread.ids]) }
                } label: {
                    Label(title.isEmpty ? "Board" : title, systemImage: expanded ? "chevron.down" : "chevron.right")
                        .font(.headline).lineLimit(2)
                }
                Spacer()
                Button { model.run("resolve", [thread.id]) } label: {
                    Image(systemName: thread.resolved ? "arrow.uturn.backward" : "checkmark.circle")
                }.accessibilityLabel(thread.resolved ? "Reopen" : "Resolve")
            }.buttonStyle(.borderless)
            ForEach(expanded ? thread.messages : Array(thread.messages.prefix(1))) { message in
                HStack {
                    Text(message.author?.tailscale ?? message.author?.name ?? "Reviewer").lineLimit(1)
                    Spacer()
                    Text(Date(timeIntervalSince1970: message.created / 1000), style: .relative)
                }.font(.caption).foregroundStyle(.secondary)
                Text(message.text).textSelection(.enabled).lineLimit(expanded ? nil : 3)
                ForEach(message.links, id: \.self) { id in
                    Button(state.label(id)) { model.run("focus", [[id]]) }.buttonStyle(.link)
                }
            }
            if expanded {
                Button("Change target") { model.run("reattach", [thread.id]) }.buttonStyle(.link)
            } else if thread.messages.count > 1 {
                Text(thread.messages.count == 2 ? "1 reply" : "\(thread.messages.count - 1) replies").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
        }.padding(.vertical, 6).accessibilityElement(children: .contain)
    }

    private var composer: some View {
        let key = state.draftKey
        let needsTarget = state.composing && state.targets.isEmpty
        // One gate drives both the accessibility state and the dimmed paint (audit 2).
        let canSubmit = !(model.sending || !state.status.isEmpty || needsTarget ||
            (model.drafts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        return VStack(alignment: .leading, spacing: 8) {
            if state.picking {
                Text("Click a shape to add a reference.").font(.callout)
            } else if needsTarget {
                if state.layer {
                    Text("Click a shape on the canvas to attach this comment.").font(.callout)
                } else {
                    Button("Enable shape selection") { model.run("toggleLayer") }
                }
            } else if state.composing {
                Text("Comment on " + state.targets.map(\.label).joined(separator: ", "))
                    .font(.callout).lineLimit(2)
            }
            ForEach(model.links[key] ?? [], id: \.self) { id in
                Button("Remove reference · " + state.label(id)) { model.links[key]?.removeAll { $0 == id } }
            }
            TextField(state.composing ? "Add a comment…" : "Reply…", text: Binding(get: { model.drafts[key] ?? "" }, set: { model.drafts[key] = $0 }), axis: .vertical)
                .lineLimit(2...6).textFieldStyle(.roundedBorder).disabled(model.sending)
            HStack {
                if !needsTarget {
                    Button { model.run("pick") } label: { Image(systemName: "link") }
                        .accessibilityLabel("Add a shape reference")
                        .help("Reference another shape without changing the comment target")
                }
                Spacer()
                Button("Cancel") { model.run("select", [NSNull()]) }
                Button(state.composing ? "Comment" : "Reply") { model.send(key) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSubmit)
                    .opacity(canSubmit ? 1 : 0.5)
            }
        }.padding()
    }
}
#endif
