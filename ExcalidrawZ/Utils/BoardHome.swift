#if os(macOS)
import SwiftUI

struct BoardDirectory: Decodable, Sendable {
    struct Info: Decodable, Sendable {
        let id: String
        let elements, viewers: Int
        let openComments, rev: Int?
        let updatedAt, lastEditedAt: Double?
    }
    let boards: [Info]

    private struct Health: Decodable { let instance: String }

    static func identity(_ origin: URL) async -> String? {
        let request = URLRequest(url: origin.appending(path: "v2/health"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Health.self, from: data).instance
    }

    static func fetch(_ origin: URL) async -> BoardDirectory? {
        do {
            let endpoint = origin.appending(path: "v2/boards").appending(queryItems: [URLQueryItem(name: "include", value: "activity")])
            let request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(Self.self, from: data)
        } catch { return nil }
    }
}

struct HomeEntry: Identifiable {
    let id: URL
    let info: BoardDirectory.Info?
    let local: Bool
    let unavailable: Bool
    var name: String { id.lastPathComponent }
    var source: String { local ? "This Mac" : (id.host ?? "Remote") }
    var activity: Double { info?.lastEditedAt ?? info?.updatedAt ?? 0 }
    var date: Date { Date(timeIntervalSince1970: activity / 1000) }
}

struct BoardHome: View {
    @Environment(LiveBoards.self) private var workspace
    @Environment(FileState.self) private var files
    @State private var search = ""
    @State private var entries: [HomeEntry] = []
    @State private var scope = Scope.all
    @State private var alphabetical = false
    @State private var loading = true
    @State private var loaded = false
    @State private var localOffline = false
    @State private var refreshID = 0
    @State private var copied: URL?

    private enum Scope: String, CaseIterable {
        case all = "All", active = "Active", local = "This Mac", remote = "Remote", open = "Open", discussion = "Unresolved"
    }

    private var visible: [HomeEntry] {
        let result = entries.filter { item in
            guard search.isEmpty || item.id.absoluteString.localizedCaseInsensitiveContains(search) else { return false }
            switch scope {
            case .all: return true
            case .active: return (item.info?.viewers ?? 0) > 0
            case .local: return item.local
            case .remote: return !item.local
            case .open: return workspace.tabs.contains(item.id)
            case .discussion: return (item.info?.openComments ?? 0) > 0
            }
        }
        return result.sorted {
            if !alphabetical && $0.activity != $1.activity { return $0.activity > $1.activity }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        let rows = visible
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("All Boards").font(.title3.weight(.semibold))
                if loaded {
                    Text(rows.count == entries.count ? "\(entries.count)" : "\(rows.count) of \(entries.count)")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                sortButton
                Button { refreshID += 1 } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .labelStyle(.iconOnly).help("Refresh boards").disabled(loading)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { filters; Spacer(minLength: 0); searchBox.frame(minWidth: 260, maxWidth: 410) }
                VStack(alignment: .leading, spacing: 10) { filters; searchBox }
            }
            if localOffline { Label("Local engine unavailable", systemImage: "wifi.slash").foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty && !loading {
                        ContentUnavailableView("No matching boards", systemImage: "rectangle.on.rectangle")
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    }
                    let active = rows.filter { ($0.info?.viewers ?? 0) > 0 }
                    if scope == .all && !active.isEmpty {
                        cards("Active now", active)
                        cards("Other boards", rows.filter { ($0.info?.viewers ?? 0) == 0 })
                    } else {
                        cards("", rows)
                    }
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 14).frame(minWidth: 500, minHeight: 380)
        .task(id: refreshID) {
            repeat {
                await refresh()
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            } while !Task.isCancelled
        }
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            copied = nil
        }
    }

    private var filters: some View {
        Picker("Boards", selection: $scope) {
            ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
    }

    private var searchBox: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search boards or paste a board link", text: $search)
                    .textFieldStyle(.plain).onSubmit(join)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                }
            }.padding(.horizontal, 8).frame(height: 26)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            if LiveBoards.parse(search) != nil {
                Button("Open", action: join).buttonStyle(.borderedProminent)
            }
        }
    }

    private var sortButton: some View {
        Menu {
            Picker("Sort by", selection: $alphabetical) {
                Text("Recent activity").tag(false)
                Text("Name").tag(true)
            }
        } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }.fixedSize()
    }

    static func activityText(for date: Date, relativeTo now: Date = .now) -> String {
        now.timeIntervalSince(date) < 60
            ? "Just now"
            : date.formatted(.relative(presentation: .numeric))
    }

    @ViewBuilder
    private func cards(_ title: String, _ items: [HomeEntry]) -> some View {
        if !items.isEmpty {
            if !title.isEmpty { Text(title).font(.headline).padding(.vertical, 10) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 340), spacing: 14)], spacing: 14) {
                ForEach(items) { item in row(item) }
            }.padding(.bottom, 14)
        }
    }

    private func row(_ item: HomeEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { workspace.show(item.id, in: files) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Color.white.aspectRatio(1.6, contentMode: .fit).overlay {
                        if let info = item.info, info.elements > 0 {
                            let url = LiveBoards.origin(item.id).appending(path: "v2/boards/" + info.id + "/preview")
                                .appending(queryItems: [URLQueryItem(name: "rev", value: String(info.rev ?? 0))])
                            AsyncImage(url: url) { phase in
                                switch phase {
                                case .success(let image): image.resizable().scaledToFit()
                                case .failure: Text("Preview unavailable").foregroundStyle(.gray)
                                default: ProgressView().controlSize(.small)
                                }
                            }
                        } else {
                            Text(item.unavailable ? "Unavailable" : "Empty board").foregroundStyle(.gray)
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 7))
                    Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    HStack {
                        Text(item.source).lineLimit(1)
                        Spacer()
                        if item.activity > 0 {
                            Text(Self.activityText(for: item.date)).help(item.date.formatted())
                        }
                    }.font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.id.absoluteString)
            HStack {
                if let info = item.info {
                    Label(String(info.viewers), systemImage: "person.2")
                        .foregroundStyle(info.viewers > 0 ? Color.green : Color.secondary).help("Viewers")
                    Label(String(info.openComments ?? 0), systemImage: "bubble.left").help("Unresolved comments")
                }
                if workspace.tabs.contains(item.id) { Text("Open").foregroundStyle(Color.accentColor) }
                Spacer()
                Menu {
                    Button("Copy board URL") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.id.absoluteString, forType: .string)
                        copied = item.id
                    }
                    Button("Open in Browser") { NSWorkspace.shared.open(item.id) }
                    if !item.local {
                        Button("Forget Server " + item.source) {
                            workspace.forgetServer(item.id)
                            entries.removeAll { LiveBoards.origin($0.id) == LiveBoards.origin(item.id) }
                            refreshID += 1
                        }.disabled(workspace.tabs.contains { LiveBoards.origin($0) == LiveBoards.origin(item.id) })
                    }
                } label: {
                    Image(systemName: copied == item.id ? "checkmark.circle" : "ellipsis.circle")
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Actions for " + item.name)
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 11))
    }

    private func join() {
        if let url = LiveBoards.parse(search) { search = ""; workspace.show(url, in: files) }
    }

    private func refresh() async {
        loading = true
        await HomeEntry.load(workspace.remote) { items, offline in
            entries = items
            localOffline = offline
        }
        if !Task.isCancelled { loading = false; loaded = true }
    }
}
extension HomeEntry {
    @MainActor static func load(_ remote: [URL], update: ([HomeEntry], Bool) -> Void) async {
        let local = LiveBoards.local
        // One request per known server, including boards created by other clients.
        let groups = Dictionary(grouping: remote) { LiveBoards.origin($0) }
        await withTaskGroup(of: (URL, BoardDirectory?, String?).self) { group in
            for origin in [local] + Array(groups.keys) {
                group.addTask {
                    async let identity = BoardDirectory.identity(origin)
                    return await (origin, BoardDirectory.fetch(origin), identity)
                }
            }
            var localOffline = false
            var fresh: [HomeEntry] = []
            var results: [(URL, BoardDirectory?, String?)] = []
            for await result in group {
                results.append(result)
                if result.0 == local, let directory = result.1 {
                    update(directory.boards.map { HomeEntry(id: local.appending(path: "b/" + $0.id), info: $0, local: true, unavailable: false) }, false)
                }
            }
            // Prefer loopback when a remembered tailnet address reaches the same engine.
            var seen = Set<String>()
            for (origin, directory, identity) in results.sorted(by: { $0.0 == local && $1.0 != local }) {
                guard !Task.isCancelled else { return }
                if origin == local { localOffline = directory == nil }
                if let directory {
                    if let identity, !identity.isEmpty, !seen.insert(identity).inserted { continue }
                    for info in directory.boards {
                        let link = origin.appending(path: "b/" + info.id)
                        fresh.append(HomeEntry(id: link, info: info, local: origin == local, unavailable: false))
                    }
                } else {
                    for link in groups[origin] ?? [] {
                        fresh.append(HomeEntry(id: link, info: nil, local: false, unavailable: true))
                    }
                }

            }
            if !Task.isCancelled { update(fresh, localOffline) }
        }
    }
}
#endif
