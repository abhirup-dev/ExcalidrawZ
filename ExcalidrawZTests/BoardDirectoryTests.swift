#if os(macOS)
import XCTest
@testable import ExcalidrawZ

final class BoardDirectoryTests: XCTestCase {
    func testDiscovery() throws {
        let mac = URL(string: "http://127.0.0.1:3077")!
        let alias = URL(string: "http://mac:3077")!
        let peer = URL(string: "https://peer:9443")!
        let directory = try JSONDecoder().decode(BoardDirectory.self, from: Data(
            #"{"boards":[{"id":"notes","elements":1,"viewers":0}]}"#.utf8))
        let local = HomeEntry.Server(origin: mac, directory: directory, identity: "mac")
        let mirror = HomeEntry.Server(origin: alias, directory: directory, identity: "mac")
        let remote = HomeEntry.Server(origin: peer, directory: directory, identity: "peer")
        let offline = HomeEntry.Server(origin: mac, directory: nil, identity: nil)
        XCTAssertEqual(HomeEntry.grouped([mirror, local], local: mac).first?.shared, false)
        for servers in [[remote, mirror, local], [local, remote, mirror]] {
            let cards = HomeEntry.grouped(servers, local: mac)
            XCTAssertEqual(cards.count, 1)
            XCTAssertEqual(cards.first?.id, mac.appending(path: "b/notes"))
            XCTAssertEqual(cards.first?.alternatives, [peer.appending(path: "b/notes")])
            XCTAssertEqual(cards.first?.matches("peer:9443"), true)
        }
        XCTAssertEqual(HomeEntry.grouped([offline, remote], local: mac).first?.id.host, "peer")
        XCTAssertTrue(HomeEntry.grouped([offline], local: mac).isEmpty)
    }
}
#endif
