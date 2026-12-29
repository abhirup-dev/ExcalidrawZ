#if os(macOS)
import Foundation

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
    var alternatives: [URL] = []
    var locations: [URL] { [id] + alternatives }
    var shared: Bool { !alternatives.isEmpty }
    func matches(_ query: String) -> Bool {
        query.isEmpty || locations.contains { $0.absoluteString.localizedCaseInsensitiveContains(query) }
    }
    var name: String { id.lastPathComponent }
    var source: String { local ? "This Mac" : (id.host ?? "Remote") }
    var activity: Double { info?.lastEditedAt ?? info?.updatedAt ?? 0 }
    var date: Date { Date(timeIntervalSince1970: activity / 1000) }
}


extension HomeEntry {
    struct Server: Sendable {
        let origin: URL
        let directory: BoardDirectory?
        let identity: String?
    }

    // A name groups copies for discovery only. Each URL still owns its own edits.
    static func grouped(_ servers: [Server], local: URL) -> [HomeEntry] {
        let ordered = servers.sorted {
            if ($0.origin == local) != ($1.origin == local) { return $0.origin == local }
            return $0.origin.absoluteString < $1.origin.absoluteString
        }
        var seen = Set<String>()
        var entries = [String: HomeEntry]()
        for server in ordered {
            guard let directory = server.directory else { continue }
            if let key = server.identity, !key.isEmpty, !seen.insert(key).inserted { continue }
            for board in directory.boards {
                let link = server.origin.appending(path: "b/" + board.id)
                if entries[board.id] == nil {
                    entries[board.id] = HomeEntry(id: link, info: board, local: server.origin == local)
                } else if entries[board.id]?.id != link {
                    entries[board.id]?.alternatives.append(link)
                }
            }
        }
        return entries.values.sorted { $0.name < $1.name }
    }

    @MainActor static func load(_ remote: [URL], update: ([HomeEntry], [URL]) -> Void) async {
        let local = LiveBoards.local
        let origins = Set(remote.map { LiveBoards.origin($0) }).union([local])
        await withTaskGroup(of: Server.self) { group in
            for origin in origins {
                group.addTask {
                    async let identity = BoardDirectory.identity(origin)
                    return await Server(origin: origin, directory: BoardDirectory.fetch(origin), identity: identity)
                }
            }
            var results: [Server] = []
            for await server in group {
                guard !Task.isCancelled else { return }
                results.append(server)
                if server.origin == local && results.count < origins.count && server.directory != nil {
                    update(grouped([server], local: local), [])
                }
            }
            if !Task.isCancelled {
                update(grouped(results, local: local), results.filter { $0.directory == nil }.map { $0.origin })
            }
        }
    }
}
#endif
