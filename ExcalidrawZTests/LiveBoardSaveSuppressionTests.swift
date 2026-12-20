//
//  LiveBoardSaveSuppressionTests.swift
//  ExcalidrawZTests
//

import CoreData
import Foundation
import XCTest
@testable import ExcalidrawZ

/// A live Agent board is never saved by the app: the background and flush saves
/// for a local file must not write its document and must not record a checkpoint
/// for it. An ordinary local file must keep saving both.
///
/// The control cases record checkpoints through `PersistenceController.shared`,
/// so run these tests in a temporary profile.
#if DEBUG && os(macOS)
final class LiveBoardSaveSuppressionTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LiveBoardSaveSuppressionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    func testLiveBoardIsNotSavedAndGetsNoCheckpoint() async throws {
        let url = try makeLaunchLinkURL()

        try await FileState.persistCapturedCanvasUpdate(
            saveTarget(for: url, newCheckpoint: true, suppressCheckpoint: false),
            with: try makeExcalidrawFile()
        )

        // A save attempt on the missing document would throw before creating it,
        // so returning without an error and without a checkpoint is the proof.
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Live board document was written")
        let checkpoints = await checkpointCount(for: url)
        XCTAssertEqual(checkpoints, 0, "Live board got a user checkpoint")
    }

    func testAppStateOnlyUpdateSkipsLiveBoard() async throws {
        let url = try makeLaunchLinkURL()

        try await FileState.saveCapturedAppStateOnlyUpdate(
            saveTarget(for: url, newCheckpoint: false, suppressCheckpoint: false),
            content: try XCTUnwrap(makeExcalidrawFile().content)
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Live board document was written")
        let checkpoints = await checkpointCount(for: url)
        XCTAssertEqual(checkpoints, 0, "Live board got a user checkpoint")
    }

    func testOrdinaryFileIsSavedWithCheckpoint() async throws {
        let url = try makeOrdinaryFileURL()
        let file = try makeExcalidrawFile()

        try await FileState.persistCapturedCanvasUpdate(
            saveTarget(for: url, newCheckpoint: true, suppressCheckpoint: false),
            with: file
        )
        defer { Task { try? await removeCheckpoints(for: url) } }

        let written = try Data(contentsOf: url)
        XCTAssertNotEqual(written, Self.placeholderContent, "Ordinary file was not rewritten")
        XCTAssertEqual(try jsonObjects(written), try jsonObjects(Self.contentForSaving(file)))
        let checkpoints = await checkpointCount(for: url)
        XCTAssertEqual(checkpoints, 1, "Ordinary file should get a user checkpoint")
    }

    func testOrdinaryFileIsSavedWithoutCheckpointWhenSuppressed() async throws {
        let url = try makeOrdinaryFileURL()
        let file = try makeExcalidrawFile()

        try await FileState.persistCapturedCanvasUpdate(
            saveTarget(for: url, newCheckpoint: true, suppressCheckpoint: true),
            with: file
        )
        defer { Task { try? await removeCheckpoints(for: url) } }

        let written = try Data(contentsOf: url)
        XCTAssertNotEqual(written, Self.placeholderContent, "Ordinary file was not rewritten")
        XCTAssertEqual(try jsonObjects(written), try jsonObjects(Self.contentForSaving(file)))
        let checkpoints = await checkpointCount(for: url)
        XCTAssertEqual(checkpoints, 0, "Suppressed save should not record a checkpoint")
    }

    // MARK: - Helpers

    private static let placeholderContent = Data("{}".utf8)

    private func saveTarget(
        for url: URL,
        newCheckpoint: Bool,
        suppressCheckpoint: Bool
    ) -> FileState.CapturedCanvasSaveTarget {
        FileState.CapturedCanvasSaveTarget(
            id: url.absoluteString,
            kind: .localFile(
                url: url,
                newCheckpoint: newCheckpoint,
                suppressCheckpoint: suppressCheckpoint,
                openInPlaceAccessStore: nil
            )
        )
    }

    private func makeExcalidrawFile() throws -> ExcalidrawFile {
        let file = ExcalidrawFile()
        _ = try XCTUnwrap(file.content, "A new file has no content to save")
        return file
    }

    /// The bytes `saveCapturedLocalCanvasUpdate` produces for `file`.
    private static func contentForSaving(_ file: ExcalidrawFile) throws -> Data {
        var file = file
        try file.updateContentFilesFromFiles()
        return try XCTUnwrap(file.content)
    }

    /// A launch link path for a board that does not exist. Nothing is ever created
    /// there; the path only has to resolve under `~/.local/share/herdr-draw/links/<port>/`.
    private func makeLaunchLinkURL() throws -> URL {
        let home = try XCTUnwrap(getpwuid(getuid())?.pointee.pw_dir, "No home directory for the current user")
        let port = UInt16.random(in: 49152...65535)
        let name = "abz-4l0.3-\(UUID().uuidString.lowercased())"
        let url = URL(fileURLWithPath: String(cString: home), isDirectory: true)
            .appendingPathComponent(".local/share/herdr-draw/links/\(port)", isDirectory: true)
            .appendingPathComponent("\(name).excalidraw")
            .standardizedFileURL
            .resolvingSymlinksInPath()

        // Unrecognised, the saves below would take the ordinary-file path and write
        // under the real links directory.
        let board = try XCTUnwrap(ExcalidrawCore.agentBoard(for: url), "Launch link is not recognised as an Agent board")
        XCTAssertEqual(board.name, name)
        XCTAssertEqual(board.port, port)
        return url
    }

    private func makeOrdinaryFileURL() throws -> URL {
        let url = temporaryDirectory.appendingPathComponent("Ordinary-\(UUID().uuidString).excalidraw")
        try Self.placeholderContent.write(to: url)
        return url
    }

    private func jsonObjects(_ data: Data) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary, "Saved content is not a JSON object")
    }

    private func checkpointCount(for url: URL, file: StaticString = #filePath, line: UInt = #line) async -> Int {
        let context = PersistenceController.shared.container.newBackgroundContext()
        do {
            return try await context.perform {
                let request = LocalFileCheckpoint.fetchRequest()
                request.predicate = NSPredicate(format: "url == %@", url as NSURL)
                return try context.count(for: request)
            }
        } catch {
            XCTFail("Failed to count checkpoints for \(url.path): \(error)", file: file, line: line)
            return -1
        }
    }

    private func removeCheckpoints(for url: URL) async throws {
        let context = PersistenceController.shared.container.newBackgroundContext()
        try await context.perform {
            let request = LocalFileCheckpoint.fetchRequest()
            request.predicate = NSPredicate(format: "url == %@", url as NSURL)
            for checkpoint in try context.fetch(request) {
                context.delete(checkpoint)
            }
            try context.save()
        }
    }
}
#endif
