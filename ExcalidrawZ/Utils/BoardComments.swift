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
    @Published var nativeToolbar = false
    struct SectionLink: Identifiable { let id, title: String }
    @Published var sections: [SectionLink] = []
    @Published var state: Discussion?
    @Published var drafts: [String: String] = [:]
    @Published var links: [String: [String]] = [:]
    @Published var failure: String?
    @Published var sending = false

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.webView === editor,
              let body = message.body as? [String: Any] else { return }
        if body["ready"] as? Bool == true {
            nativeToolbar = body["toolbar"] as? Bool == true
            ready = true
            return
        }
        if let items = body["sections"] as? [[String: String]] {
            sections = items.compactMap { item in
                guard let id = item["id"], let title = item["title"] else { return nil }
                return SectionLink(id: id, title: title)
            }
            return
        }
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

    func goToSection(_ id: String) {
        Task {
            _ = try? await editor?.callAsyncJavaScript("window.goToBoardSection(id)",
                arguments: ["id": id], in: nil, contentWorld: .page)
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
    @FocusState private var writing: Bool

    private var openCount: Int { state.threads.filter { !$0.resolved }.count }
    private var resolvedCount: Int { state.threads.count - openCount }

    var body: some View {
        let visibleThreads = state.threads.filter(matches)
        VStack(spacing: 0) {
            header
            filters
            Divider()
            notices
            if visibleThreads.isEmpty && state.composing {
                Spacer(minLength: 0)
            } else if visibleThreads.isEmpty {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(visibleThreads) { thread in
                        conversation(thread)
                            .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
                            .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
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

    // MARK: Header and filters

    private var header: some View {
        HStack(spacing: 10) {
            Text("Comments").font(.headline)
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                iconButton(state.layer ? "mappin.and.ellipse" : "mappin.slash",
                           label: state.layer ? "Hide comment pins" : "Show comment pins") { model.run("toggleLayer") }
                iconButton("square.and.pencil", label: "New comment") { model.run("newThread") }
                iconButton("xmark", label: "Close comments") { model.run("close") }
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
    }

    private var filters: some View {
        VStack(spacing: 8) {
            Picker("Filter comments", selection: $resolved) {
                Text(openCount > 0 ? "Open (\(openCount))" : "Open").tag(false)
                Text(resolvedCount > 0 ? "Resolved (\(resolvedCount))" : "Resolved").tag(true)
            }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).imageScale(.small)
                TextField("Search comments", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .accessibilityLabel("Clear search").help("Clear search")
                }
            }
            .font(.body)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(.horizontal, 12).padding(.bottom, 10)
    }

    // MARK: Notices and empty state

    @ViewBuilder private var notices: some View {
        let selecting = state.changing || state.picking
        if model.failure != nil || !state.status.isEmpty || selecting {
            VStack(alignment: .leading, spacing: 6) {
                if let problem = model.failure {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
                if !state.status.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(state.status.capitalized).foregroundStyle(.secondary)
                    }
                }
                if selecting {
                    HStack {
                        Label(state.changing ? "Click a shape to move this thread" : "Click a shape to reference it",
                              systemImage: "cursorarrow.click")
                        Spacer(minLength: 6)
                        Button("Cancel canvas selection") { model.run("cancelPick") }.controlSize(.small)
                    }
                }
            }
            .font(.body)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35))
            Divider()
        }
    }

    @ViewBuilder private var emptyState: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if resolved {
            ContentUnavailableView("No resolved comments", systemImage: "checkmark.bubble",
                                   description: Text("Resolved threads appear here."))
        } else {
            ContentUnavailableView {
                Label("No open comments", systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text("Click a shape here, or double-click it with the Hand tool when Comments is closed.")
            } actions: {
                Button("New comment") { model.run("newThread") }.controlSize(.small)
            }
        }
    }

    // MARK: Threads

    private func matches(_ thread: Discussion.Conversation) -> Bool {
        thread.resolved == resolved && (search.isEmpty ||
            thread.messages.contains { $0.text.localizedCaseInsensitiveContains(search) } ||
            thread.ids.contains { state.label($0).localizedCaseInsensitiveContains(search) })
    }

    private func conversation(_ thread: Discussion.Conversation) -> some View {
        let expanded = state.active == thread.id
        let title = thread.ids.map(state.label).joined(separator: ", ")
        let replies = thread.messages.count - 1
        let shown = expanded ? thread.messages : Array(thread.messages.prefix(1))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button {
                    if expanded { model.run("select", [NSNull()]) }
                    else { model.run("select", [thread.id]); model.run("focus", [thread.ids]) }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Image(systemName: title.isEmpty ? "rectangle.dashed" : "scope")
                            .font(.caption).foregroundStyle(.tint)
                        Text(title.isEmpty ? "Board" : title)
                            .font(.body.weight(.semibold)).lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }
                .accessibilityLabel(title.isEmpty ? "Board" : title)
                .accessibilityHint(expanded ? "Collapse thread" : "Open thread and focus its shapes")
                Button { model.run("resolve", [thread.id]) } label: {
                    Image(systemName: thread.resolved ? "arrow.uturn.backward.circle" : "checkmark.circle")
                        .foregroundStyle(thread.resolved ? Color.secondary : Color.green)
                }
                .accessibilityLabel(thread.resolved ? "Reopen" : "Resolve")
                .help(thread.resolved ? "Reopen thread" : "Resolve thread")
            }.buttonStyle(.borderless)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, message in
                    messageView(message, expanded: expanded)
                        .padding(.leading, index > 0 ? 10 : 0)
                        .overlay(alignment: .leading) {
                            if index > 0 { Capsule().fill(.quaternary).frame(width: 2) }
                        }
                }
            }.padding(.leading, 16)

            if expanded {
                Button { model.run("reattach", [thread.id]) } label: {
                    Label("Change target", systemImage: "arrow.triangle.swap")
                }
                .buttonStyle(.borderless).font(.caption).padding(.leading, 16)
            } else if replies > 0 {
                Label(replies == 1 ? "1 reply" : "\(replies) replies", systemImage: "arrowshape.turn.up.left")
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, 16)
            }
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(expanded ? AnyShapeStyle(.tint.opacity(0.08)) : AnyShapeStyle(.clear))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(expanded ? AnyShapeStyle(.tint.opacity(0.35)) : AnyShapeStyle(.separator.opacity(0.6)))
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func messageView(_ message: Discussion.Message, expanded: Bool) -> some View {
        let author = message.author?.tailscale ?? message.author?.name ?? "Reviewer"
        let date = Date(timeIntervalSince1970: message.created / 1000)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(author).font(.caption.weight(.semibold)).lineLimit(1)
                Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(date.formatted(date: .abbreviated, time: .shortened))
                Spacer(minLength: 0)
            }
            Text(message.text)
                .font(.body).textSelection(.enabled)
                .lineLimit(expanded ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            if !message.links.isEmpty {
                FlowLinks(ids: message.links, label: state.label) { model.run("focus", [[$0]]) }
            }
        }
    }

    // MARK: Composer

    private var composer: some View {
        let key = state.draftKey
        let needsTarget = state.composing && state.targets.isEmpty
        // One gate drives both the accessibility state and the dimmed paint (audit 2).
        let canSubmit = !(model.sending || !state.status.isEmpty || needsTarget ||
            (model.drafts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        return VStack(alignment: .leading, spacing: 8) {
            SwiftUI.Group {
                if state.picking {
                    Label("Click a shape to add a reference.", systemImage: "cursorarrow.click")
                } else if needsTarget {
                    if state.layer {
                        Label("Click a shape on the canvas to attach this comment.", systemImage: "cursorarrow.click")
                    } else {
                        Button("Enable shape selection") { model.run("toggleLayer") }.controlSize(.small)
                    }
                } else if state.composing {
                    Label("On " + state.targets.map(\.label).joined(separator: ", "), systemImage: "scope")
                        .lineLimit(2)
                } else {
                    Label("Replying", systemImage: "arrowshape.turn.up.left")
                }
            }.font(.caption).foregroundStyle(.secondary)
            if let refs = model.links[key], !refs.isEmpty {
                FlowLinks(ids: refs, label: state.label, removable: true) { id in
                    model.links[key]?.removeAll { $0 == id }
                }
            }
            TextField(state.composing ? "Add a comment…" : "Reply…", text: Binding(get: { model.drafts[key] ?? "" }, set: { model.drafts[key] = $0 }), axis: .vertical)
                .lineLimit(2...6).textFieldStyle(.roundedBorder).disabled(model.sending)
                .focused($writing)
                .onChange(of: key, initial: true) { _, _ in writing = !needsTarget }
                .onChange(of: needsTarget) { _, missing in if !missing { writing = true } }
            HStack(spacing: 8) {
                if !needsTarget {
                    Button { model.run("pick") } label: { Image(systemName: "link") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Add a shape reference")
                        .help("Reference another shape without changing the comment target")
                }
                if model.sending { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { model.run("select", [NSNull()]) }
                Button(state.composing ? "Comment" : "Reply") { model.send(key) }
                    .buttonStyle(.borderedProminent)
                    .help("Send (⌘↩)")
                    .disabled(!canSubmit)
                    .opacity(canSubmit ? 1 : 0.5)
            }.controlSize(.small)
        }
        .padding(12)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label).help(label)
    }
}

/// Shape references rendered as compact, wrapping chips.
private struct FlowLinks: View {
    let ids: [String]
    let label: (String) -> String
    var removable = false
    let action: (String) -> Void

    var body: some View {
        ChipLayout(spacing: 4) {
            ForEach(ids, id: \.self) { id in
                Button { action(id) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: removable ? "xmark" : "link").imageScale(.small)
                        Text(label(id)).lineLimit(1)
                    }
                    .font(.caption)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary.opacity(0.7), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(removable ? "Remove reference · " + label(id) : label(id))
                .help(removable ? "Remove reference" : "Show on canvas")
            }
        }
    }
}

private struct ChipLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, point) in arrange(width: bounds.width, subviews: subviews).points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                                  proposal: ProposedViewSize(chipSize(subviews[index], width: bounds.width)))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = chipSize(subview, width: width)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (points, maxX, y + rowHeight)
    }

    /// Long labels truncate to the available width instead of overflowing the inspector.
    private func chipSize(_ subview: LayoutSubview, width: CGFloat) -> CGSize {
        let natural = subview.sizeThatFits(.unspecified)
        guard natural.width > width, width.isFinite else { return natural }
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }
}
#endif
