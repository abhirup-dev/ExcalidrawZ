//
//  LiveBoardsNavigationAndMenuTests.swift
//  ExcalidrawZTests
//

#if os(macOS)
import Foundation
import WebKit
import XCTest
@testable import ExcalidrawZ

@MainActor
final class LiveBoardsNavigationAndMenuTests: XCTestCase {
    private let boardA = URL(string: "http://127.0.0.1:3077/b/alpha")!
    private let boardB = URL(string: "http://127.0.0.1:3077/b/beta")!

    func testParseNormalizesTrailingSlashAndHostCase() {
        XCTAssertEqual(LiveBoards.parse("HTTP://127.0.0.1:3077/b/alpha/"), boardA)
        XCTAssertEqual(
            LiveBoards.parse("agentboards://Box.Tailnet.ts.net:3077/b/demo/"),
            URL(string: "http://box.tailnet.ts.net:3077/b/demo")
        )
        XCTAssertNil(LiveBoards.parse("http://127.0.0.1:3077/"))
        XCTAssertNil(LiveBoards.parse("http://127.0.0.1:3077/b/alpha?x=1"))
    }

    func testNativeHomeTabsCloseAndReopenStayInSync() {
        let workspace = LiveBoards()
        let files = FileState()

        workspace.show(boardA, in: files)
        XCTAssertEqual(workspace.tabs, [boardA])
        XCTAssertEqual(workspace.active, boardA)

        // Re-selecting the same board does not duplicate the tab.
        workspace.show(boardA, in: files)
        XCTAssertEqual(workspace.tabs, [boardA])

        // Returning to Home keeps the tab open and clears active.
        workspace.show(nil, in: files)
        XCTAssertEqual(workspace.tabs, [boardA])
        XCTAssertNil(workspace.active)

        // Stepping from Home reopens the first tab; closing and reopening restores cleanly.
        workspace.step(1, in: files)
        XCTAssertEqual(workspace.active, boardA)

        workspace.show(boardB, in: files)
        XCTAssertEqual(workspace.tabs, [boardA, boardB])
        XCTAssertEqual(workspace.active, boardB)

        workspace.close(boardB)
        XCTAssertEqual(workspace.tabs, [boardA])
        XCTAssertEqual(workspace.active, boardA)

        workspace.close(boardA)
        XCTAssertTrue(workspace.tabs.isEmpty)
        XCTAssertNil(workspace.active)

        workspace.show(boardA, in: files)
        XCTAssertEqual(workspace.tabs, [boardA])
        XCTAssertEqual(workspace.active, boardA)
    }

    func testBoardCommentsToggleCallsLibraryAndShareOnce() async throws {
        final class LoadWaiter: NSObject, WKNavigationDelegate {
            var continuation: CheckedContinuation<Void, Never>?
            func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
                continuation?.resume()
                continuation = nil
            }
        }

        let comments = BoardComments()
        let missingEditorResult = await comments.toggle("toggleBoardLibrary").value
        XCTAssertFalse(missingEditorResult)

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let waiter = LoadWaiter()
        webView.navigationDelegate = waiter
        await withCheckedContinuation { continuation in
            waiter.continuation = continuation
            webView.loadHTMLString(
                """
                <script>
                window.__calls = [];
                window.toggleBoardLibrary = () => { window.__calls.push('library'); return true; };
                window.toggleBoardShare = () => { window.__calls.push('share'); return true; };
                </script>
                """,
                baseURL: nil
            )
        }
        comments.editor = webView

        let libraryHandled = await comments.toggle("toggleBoardLibrary").value
        let shareHandled = await comments.toggle("toggleBoardShare").value
        let unknownHandled = await comments.toggle("missingBoardCommand").value

        XCTAssertTrue(libraryHandled)
        XCTAssertTrue(shareHandled)
        XCTAssertFalse(unknownHandled)

        let calls = try await webView.callAsyncJavaScript(
            "return window.__calls;",
            arguments: [:],
            in: nil,
            contentWorld: .page
        ) as? [String]
        XCTAssertEqual(calls, ["library", "share"])
    }

    func testHomeActivityTextAvoidsZeroSecondsAndFutureSkew() {
        let now = Date.now

        XCTAssertEqual(BoardHome.activityText(for: now, relativeTo: now), "Just now")
        XCTAssertEqual(BoardHome.activityText(for: now.addingTimeInterval(0.4), relativeTo: now), "Just now")
        XCTAssertEqual(BoardHome.activityText(for: now.addingTimeInterval(30), relativeTo: now), "Just now")
        XCTAssertEqual(BoardHome.activityText(for: now.addingTimeInterval(-15), relativeTo: now), "Just now")
        XCTAssertEqual(BoardHome.activityText(for: now.addingTimeInterval(-59), relativeTo: now), "Just now")

        let twoMinutesAgo = BoardHome.activityText(for: now.addingTimeInterval(-120), relativeTo: now)
        XCTAssertNotEqual(twoMinutesAgo, "Just now")
        XCTAssertFalse(twoMinutesAgo.localizedCaseInsensitiveContains("in 0"))
    }
}
#endif
