#if os(macOS)
import SwiftUI

private struct Directory: Decodable, Sendable {
    struct Info: Decodable, Sendable {
        let id: String
        let elements, viewers: Int
        let openComments, rev: Int?
        let updatedAt, lastEditedAt: Double?
    }
    let boards: [Info]

    static func fetch(_ origin: URL) async -> Directory? {
        do {
            let endpoint = origin.appending(path: "v2/boards").appending(queryItems: [URLQueryItem(name: "include", value: "activity")])
            let request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(Self.self, from: data)
        } catch { return nil }
    }
}

private struct HomeEntry: Identifiable {
    let id: URL
    let info: Directory.Info?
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
        case all = "All", local = "This Mac", remote = "Remote", open = "Open", discussion = "Unresolved"
    }

    private var visible: [HomeEntry] {
        let result = entries.filter { item in
            guard search.isEmpty || item.id.absoluteString.localizedCaseInsensitiveContains(search) else { return false }
            switch scope {
            case .all: return true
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
                Text("Boards").font(.title3.weight(.semibold))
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
                    ForEach(rows) { item in
                        row(item)
                        Divider()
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

    private func activity(_ info: Directory.Info, compact: Bool) -> some View {
        HStack(spacing: 10) {
            Text(info.elements == 1 ? "1 element" : "\(info.elements) elements")
            Text(info.viewers == 1 ? "1 viewer" : "\(info.viewers) viewers")
            if let count = info.openComments {
                Text("\(count) unresolved").foregroundStyle(count > 0 ? Color.accentColor : Color.secondary)
            }
            if !compact, let rev = info.rev { Text("Rev \(rev)") }
        }
    }

    static func activityText(for date: Date, relativeTo now: Date = .now) -> String {
        now.timeIntervalSince(date) < 60
            ? "Just now"
            : date.formatted(.relative(presentation: .numeric))
    }

    private func row(_ item: HomeEntry) -> some View {
        HStack(spacing: 12) {
            Button { workspace.show(item.id, in: files) } label: {
                HStack(spacing: 12) {
                    Image(systemName: item.local ? "rectangle.on.rectangle" : "network")
                        .foregroundStyle(.secondary).frame(width: 20).accessibilityLabel(item.source)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(item.name).font(.headline).lineLimit(2)
                            if workspace.tabs.contains(item.id) {
                                Text("Open").font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                            }
                        }
                        if !item.local {
                            Text(item.source).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if let info = item.info {
                            ViewThatFits(in: .horizontal) {
                                activity(info, compact: false).fixedSize()
                                activity(info, compact: true)
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 4) {
                        if item.activity > 0 {
                            Text(Self.activityText(for: item.date)).font(.callout.weight(.medium))
                                .help(item.date.formatted(date: .complete, time: .standard))
                            Text(item.info?.lastEditedAt != nil ? "Last edited" : (item.info?.rev == 0 ? "Created" : "Updated"))
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(item.unavailable ? "Unavailable" : item.source).foregroundStyle(.secondary)
                        }
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.id.absoluteString)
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
        }.padding(.vertical, 9)
    }

    private func join() {
        if let url = LiveBoards.parse(search) { search = ""; workspace.show(url, in: files) }
    }

    private func refresh() async {
        loading = true
        let local = LiveBoards.local
        // One request per known server, including boards created by other clients.
        let groups = Dictionary(grouping: workspace.remote) { LiveBoards.origin($0) }
        await withTaskGroup(of: (URL, Directory?).self) { group in
            for origin in [local] + Array(groups.keys) {
                group.addTask { (origin, await Directory.fetch(origin)) }
            }
            var fresh: [HomeEntry] = []
            for await (origin, directory) in group {
                guard !Task.isCancelled else { return }
                if origin == local { localOffline = directory == nil }
                if let directory {
                    for info in directory.boards {
                        let link = origin.appending(path: "b/" + info.id)
                        fresh.append(HomeEntry(id: link, info: info, local: origin == local, unavailable: false))
                    }
                } else {
                    for link in groups[origin] ?? [] {
                        fresh.append(HomeEntry(id: link, info: nil, local: false, unavailable: true))
                    }
                }
                if !loaded && origin == local { entries = fresh }
            }
            if !Task.isCancelled { entries = fresh }
        }
        if !Task.isCancelled { loading = false; loaded = true }
    }
}
#endif
