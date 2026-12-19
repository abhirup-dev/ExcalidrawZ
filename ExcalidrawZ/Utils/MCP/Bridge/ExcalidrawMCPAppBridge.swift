//
//  ExcalidrawMCPAppBridge.swift
//  ExcalidrawZ
//
//  Created by Codex on 6/15/26.
//

import CoreData
import Foundation
import SwiftUI

@MainActor
final class ExcalidrawMCPAppBridge {
    struct ApplyResult: Sendable {
        let targetFileID: String
        let preCheckpointID: UUID?
        let postCheckpointID: UUID?
        let checkpointWarning: String?
    }

    struct MutationCheckpointResult<Result>: Sendable where Result: Sendable {
        let result: Result
        let preCheckpointID: UUID?
        let postCheckpointID: UUID?
        let checkpointWarning: String?
    }

    struct CreateFileRequest: Sendable {
        let name: String?
        let groupID: String?
        let localFolderID: String?

        init(
            name: String?,
            groupID: String?,
            localFolderID: String? = nil
        ) {
            self.name = name
            self.groupID = groupID
            self.localFolderID = localFolderID
        }

        var hasExplicitTarget: Bool {
            name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                || groupID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                || localFolderID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
    }

    private struct ApplyRequestKey: Hashable {
        let targetFileID: String
        let clientUpdateID: String
    }

    enum BridgeError: LocalizedError {
        case appContextUnavailable
        case targetGroupUnavailable
        case createdFileUnavailable
        case activeFileChangeRejected
        case canvasUnavailable
        case fileLoadTimedOut
        case unsupportedActiveFile(String)
        case currentFileAccessDenied
        case fileNotFound(String)
        case groupNotFound(String)
        case unsupportedTargetGroup(String)
        case localFolderNotFound(String)
        case localFileNotFound(String)
        case invalidCreateTarget(String)
        case invalidGeneratedFile(String)

        var errorDescription: String? {
            switch self {
                case .appContextUnavailable:
                    "ExcalidrawZ is not ready. Open the app window before using MCP drawing tools."
                case .targetGroupUnavailable:
                    "No library group is available for the MCP drawing."
                case .createdFileUnavailable:
                    "The new MCP drawing file could not be loaded from persistence."
                case .activeFileChangeRejected:
                    "ExcalidrawZ could not switch to the MCP target file."
                case .canvasUnavailable:
                    "The Excalidraw canvas is not ready. Open a drawing window before using MCP drawing tools."
                case .fileLoadTimedOut:
                    "The MCP target file did not finish loading in ExcalidrawZ."
                case .unsupportedActiveFile(let reason):
                    "The current file cannot be modified by MCP: \(reason)"
                case .currentFileAccessDenied:
                    MCPFileAccessGuard.accessDeniedMessage
                case .fileNotFound(let id):
                    "File not found: \(id)"
                case .groupNotFound(let id):
                    "Group not found: \(id)"
                case .unsupportedTargetGroup(let reason):
                    "The requested group cannot be used for MCP file creation: \(reason)"
                case .localFolderNotFound(let id):
                    "Local folder not found or not accessible: \(id)"
                case .localFileNotFound(let id):
                    "Local file not found or not accessible: \(id)"
                case .invalidCreateTarget(let message):
                    "Invalid MCP file creation target: \(message)"
                case .invalidGeneratedFile(let message):
                    "The generated Excalidraw file is invalid: \(message)"
            }
        }
    }

    static let shared = ExcalidrawMCPAppBridge()

    private weak var fileState: FileState?
    private weak var context: NSManagedObjectContext?
    private var recentApplyResults: [ApplyRequestKey: ApplyResult] = [:]
    private var recentApplyResultKeys: [ApplyRequestKey] = []
    private static let maxRecentApplyResultCount = 32

    private init() {}

    func register(
        fileState: FileState,
        context: NSManagedObjectContext
    ) {
        self.fileState = fileState
        self.context = context
    }

    @discardableResult
    func createElements(
        _ elements: [MCPJSONValue]
    ) async throws -> [MCPJSONValue] {
        guard let coordinator = fileState?.excalidrawWebCoordinator else {
            throw BridgeError.canvasUnavailable
        }
        let inputData = try MCPJSONValue.array(elements).mcpJSONData()
        let inputElements = try JSONDecoder().decode(ExcalidrawCore.JSONValue.self, from: inputData)
        let convertedElements = try await coordinator.createElements(
            inputElements,
            options: .init(regenerateIds: false)
        )
        let convertedData = try JSONEncoder().encode(convertedElements)
        let convertedValue = try MCPJSONValue.parse(from: convertedData)
        guard let convertedArray = convertedValue.arrayValue else {
            throw BridgeError.invalidGeneratedFile("Converted elements is not a JSON array.")
        }
        return convertedArray
    }

    @discardableResult
    func apply(
        _ session: ExcalidrawMCPDiagramSession,
        clientUpdateID: String? = nil,
        createFileIfNeeded: CreateFileRequest? = nil
    ) async throws -> ApplyResult {
        guard let fileState else {
            throw BridgeError.appContextUnavailable
        }

        if let createFileIfNeeded,
           fileState.currentActiveFile == nil || createFileIfNeeded.hasExplicitTarget {
            try await createTargetFileIfNeeded(createFileIfNeeded)
        }

        let targetFile = try await requireActiveFileForMCPUpdate(fileState: fileState)
        let applyRequestKey = applyRequestKey(
            targetFileID: targetFile.id,
            clientUpdateID: clientUpdateID
        )
        if let applyRequestKey,
           let cachedResult = recentApplyResults[applyRequestKey] {
            return cachedResult
        }

        let preCheckpointID = try await recordMCPCheckpoint(
            file: targetFile,
            fileState: fileState,
            source: .mcpPre,
            description: mcpCheckpointDescription(
                phase: "Before MCP update",
                clientUpdateID: clientUpdateID
            )
        )

        let sessionElementsJSON: String
        do {
            sessionElementsJSON = try elementsJSON(for: session)
        } catch {
            if let preCheckpointID {
                try? await deleteMCPCheckpoint(id: preCheckpointID, file: targetFile)
            }
            throw error
        }
        fileState.mcpCheckpointSuppressionDepth += 1
        defer {
            fileState.mcpCheckpointSuppressionDepth = max(
                0,
                fileState.mcpCheckpointSuppressionDepth - 1
            )
        }
        do {
            try await replaceCanvasElements(
                sessionElementsJSON,
                fileID: targetFile.id,
                fileState: fileState
            )
            try await applyViewportUpdate(
                session.viewportUpdate,
                fileID: targetFile.id,
                fileState: fileState
            )
        } catch {
            if let preCheckpointID {
                try? await deleteMCPCheckpoint(id: preCheckpointID, file: targetFile)
            }
            throw error
        }

        var checkpointWarning: String?
        let postCheckpointID: UUID?
        do {
            postCheckpointID = try await recordMCPCheckpoint(
                file: targetFile,
                fileState: fileState,
                source: .mcpPost,
                description: mcpCheckpointDescription(
                    phase: "MCP update",
                    clientUpdateID: clientUpdateID
                )
            )
        } catch {
            postCheckpointID = nil
            checkpointWarning = "MCP update succeeded, but post-update checkpoint failed: \(error.localizedDescription)"
        }

        let result = ApplyResult(
            targetFileID: targetFile.id,
            preCheckpointID: preCheckpointID,
            postCheckpointID: postCheckpointID,
            checkpointWarning: checkpointWarning
        )
        if let applyRequestKey {
            cacheApplyResult(result, for: applyRequestKey)
        }
        return result
    }






    private func recordMCPCheckpoint(
        file: FileState.ActiveFile,
        fileState: FileState,
        source: FileCheckpointSource,
        description: String?
    ) async throws -> UUID? {
        switch file {
            case .file(let file):
                let content = try await currentSnapshotContent(
                    file: file,
                    fileState: fileState
                )
                return try await PersistenceController.shared.fileRepository.recordCheckpoint(
                    fileObjectID: file.objectID,
                    content: content,
                    source: source,
                    description: description
                )

            case .localFile(let url):
                let content = try await currentSnapshotContent(
                    localFileURL: url,
                    fileState: fileState
                )
                return try await recordLocalMCPCheckpoint(
                    url: url,
                    content: content,
                    source: source,
                    description: description
                )

            case .cloudStorageFile(let reference):
                let content = try await currentSnapshotContent(
                    cloudStorageReference: reference,
                    fileState: fileState
                )
                return try await CloudStorageCheckpointStore.record(
                    content: content,
                    for: reference,
                    source: source,
                    description: description
                )

            case .temporaryFile, .collaborationFile:
                return nil
        }
    }

    /// Merges the live canvas scene into the stored document so checkpoints
    /// capture unsaved edits.
    private func liveSnapshotContent(
        fileState: FileState,
        baseContent: Data?
    ) async throws -> Data? {
        guard let coordinator = fileState.excalidrawWebCoordinator else {
            return baseContent
        }
        let snapshot = try await coordinator.getCurrentFileSnapshot()
        let sceneData = try snapshot.documentData()
        guard let baseContent,
              var baseObject = try JSONSerialization.jsonObject(with: baseContent) as? [String: Any],
              let sceneObject = try JSONSerialization.jsonObject(with: sceneData) as? [String: Any] else {
            return sceneData
        }
        for key in ["elements", "files", "appState"] {
            if let value = sceneObject[key] {
                baseObject[key] = value
            }
        }
        return try JSONSerialization.data(withJSONObject: baseObject)
    }

    private func currentSnapshotContent(
        file: File,
        fileState: FileState
    ) async throws -> Data {
        if let liveContent = try await liveSnapshotContent(
            fileState: fileState,
            baseContent: try await file.loadContent()
        ) {
            return liveContent
        }
        return try await file.loadContent()
    }

    private func currentSnapshotContent(
        localFileURL url: URL,
        fileState: FileState
    ) async throws -> Data {
        if let liveContent = try await liveSnapshotContent(
            fileState: fileState,
            baseContent: try await FileSyncCoordinator.shared.openFile(url)
        ) {
            return liveContent
        }
        return try await FileSyncCoordinator.shared.openFile(url)
    }

    private func currentSnapshotContent(
        cloudStorageReference reference: CloudStorageDocumentReference,
        fileState: FileState
    ) async throws -> Data {
        if let liveContent = try await liveSnapshotContent(
            fileState: fileState,
            baseContent: try await CloudStorageDocumentStore.shared.content(
                for: reference,
                checkingRemoteRevision: false
            )
        ) {
            return liveContent
        }
        if let cachedContent = try await CloudStorageDocumentStore.shared.cachedContent(
            for: reference
        ) {
            return cachedContent
        }
        return try await CloudStorageDocumentStore.shared.content(
            for: reference,
            checkingRemoteRevision: false
        )
    }

    private func recordLocalMCPCheckpoint(
        url: URL,
        content: Data,
        source: FileCheckpointSource,
        description: String?
    ) async throws -> UUID {
        let context = PersistenceController.shared.container.newBackgroundContext()
        return try await context.perform {
            let checkpoint = LocalFileCheckpoint(context: context)
            let checkpointID = UUID()
            checkpoint.id = checkpointID
            checkpoint.url = url
            checkpoint.content = content
            checkpoint.updatedAt = .now
            checkpoint.source = source.rawValue
            checkpoint.historyDescription = description
            context.insert(checkpoint)
            try context.save()
            return checkpointID
        }
    }

    private func deleteMCPCheckpoint(
        id: UUID,
        file: FileState.ActiveFile
    ) async throws {
        switch file {
            case .file(let file):
                guard let checkpointObjectID = try await fileCheckpointObjectID(
                    id: id,
                    fileObjectID: file.objectID
                ) else {
                    return
                }
                try await PersistenceController.shared.checkpointRepository.deleteCheckpoint(
                    checkpointObjectID: checkpointObjectID
                )

            case .localFile(let url):
                try await deleteLocalMCPCheckpoint(id: id, url: url)

            case .cloudStorageFile(let reference):
                try await deleteLocalMCPCheckpoint(
                    id: id,
                    url: reference.checkpointURL
                )

            case .temporaryFile, .collaborationFile:
                break
        }
    }

    private func fileCheckpointObjectID(
        id: UUID,
        fileObjectID: NSManagedObjectID
    ) async throws -> NSManagedObjectID? {
        let context = PersistenceController.shared.newTaskContext()
        return try await context.perform {
            guard let file = context.object(with: fileObjectID) as? File else {
                return nil
            }
            let request = NSFetchRequest<FileCheckpoint>(entityName: "FileCheckpoint")
            request.predicate = NSPredicate(
                format: "file == %@ AND id == %@",
                file,
                id as CVarArg
            )
            request.fetchLimit = 1
            return try context.fetch(request).first?.objectID
        }
    }

    private func deleteLocalMCPCheckpoint(
        id: UUID,
        url: URL
    ) async throws {
        let context = PersistenceController.shared.container.newBackgroundContext()
        try await context.perform {
            let request: NSFetchRequest<LocalFileCheckpoint> = LocalFileCheckpoint.fetchRequest()
            request.predicate = NSPredicate(
                format: "url == %@ AND id == %@",
                url as CVarArg,
                id as CVarArg
            )
            request.fetchLimit = 1
            if let checkpoint = try context.fetch(request).first {
                context.delete(checkpoint)
                try context.save()
            }
        }
    }

    private func mcpCheckpointDescription(
        phase: String,
        clientUpdateID: String?
    ) -> String {
        guard let clientUpdateID,
              !clientUpdateID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return phase
        }
        return "\(phase) (\(clientUpdateID))"
    }

    private func applyRequestKey(
        targetFileID: String,
        clientUpdateID: String?
    ) -> ApplyRequestKey? {
        guard let clientUpdateID else { return nil }
        let trimmedClientUpdateID = clientUpdateID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientUpdateID.isEmpty else { return nil }
        return ApplyRequestKey(
            targetFileID: targetFileID,
            clientUpdateID: trimmedClientUpdateID
        )
    }

    private func cacheApplyResult(
        _ result: ApplyResult,
        for key: ApplyRequestKey
    ) {
        recentApplyResults[key] = result
        recentApplyResultKeys.removeAll { $0 == key }
        recentApplyResultKeys.append(key)

        while recentApplyResultKeys.count > Self.maxRecentApplyResultCount {
            let removedKey = recentApplyResultKeys.removeFirst()
            recentApplyResults.removeValue(forKey: removedKey)
        }
    }

    private func createTargetFileIfNeeded(_ request: CreateFileRequest) async throws {
        let localFolderID = request.localFolderID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let groupID = request.groupID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard localFolderID.isEmpty || groupID.isEmpty else {
            throw BridgeError.invalidCreateTarget("Use either group_id or local_folder_id, not both.")
        }

        if !localFolderID.isEmpty {
            _ = try await createLocalFile(
                name: request.name,
                localFolderID: localFolderID
            )
        } else {
            _ = try await createFile(
                name: request.name,
                groupID: request.groupID
            )
        }
    }




    func createFile(
        name rawName: String?,
        groupID rawGroupID: String? = nil
    ) async throws -> MCPJSONValue {
        guard let fileState,
              let context
        else {
            throw BridgeError.appContextUnavailable
        }
        let targetGroupID = try targetGroupID(
            fileState: fileState,
            context: context,
            requestedGroupID: rawGroupID
        )
        guard let content = ExcalidrawFile().content else {
            throw BridgeError.invalidGeneratedFile("Unable to create an empty Excalidraw file.")
        }
        let name = {
            let trimmed = rawName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? String(localizable: .mcpGeneratedFileName) : trimmed
        }()
        let fileObjectID = try await PersistenceController.shared.fileRepository.createFile(
            name: name,
            content: content,
            groupObjectID: targetGroupID
        )

        guard let file = context.object(with: fileObjectID) as? File else {
            throw BridgeError.createdFileUnavailable
        }
        if let group = file.group {
            fileState.currentActiveGroup = .group(group)
        }

        let activeFile = FileState.ActiveFile.file(file)
        guard await fileState.requestActiveFileChange(activeFile) else {
            throw BridgeError.activeFileChangeRejected
        }
        return currentFileInfo(
            activeFile,
            allowsFileAccess: true,
            lockedContentAllowsRead: true,
            canReadCurrentFile: true,
            canUpdateView: true,
            activeGroup: fileState.currentActiveGroup
        )
    }

    func createLocalFile(
        name rawName: String?,
        localFolderID rawLocalFolderID: String
    ) async throws -> MCPJSONValue {
        guard let fileState,
              let context
        else {
            throw BridgeError.appContextUnavailable
        }
        let folder = try Self.localFolder(from: rawLocalFolderID, context: context)
        guard let content = ExcalidrawFile().content else {
            throw BridgeError.invalidGeneratedFile("Unable to create an empty Excalidraw file.")
        }

        let fileURL = try await folder.withSecurityScopedURL { scopedURL in
            let url = try Self.uniqueLocalExcalidrawFileURL(
                in: scopedURL,
                requestedName: rawName
            )
            try await FileCoordinator.shared.coordinatedWrite(url: url, data: content)
            return url.standardizedFileURL
        }

        fileState.currentActiveGroup = .localFolder(folder)
        let activeFile = FileState.ActiveFile.localFile(fileURL)
        guard await fileState.requestActiveFileChange(activeFile) else {
            throw BridgeError.activeFileChangeRejected
        }
        return currentFileInfo(
            activeFile,
            allowsFileAccess: true,
            lockedContentAllowsRead: true,
            canReadCurrentFile: true,
            canUpdateView: true,
            activeGroup: fileState.currentActiveGroup,
            localFolder: folder
        )
    }



    private func requireActiveFileForMCPUpdate(
        fileState: FileState
    ) async throws -> FileState.ActiveFile {
        guard let activeFile = fileState.currentActiveFile else {
            throw BridgeError.unsupportedActiveFile(
                "no file is open. Call list_files and open_file, or call create_file, before replace_view."
            )
        }
        try validateMCPWritableActiveFile(activeFile, fileState: fileState)
        try await ensureMCPCanAccessActiveFile(activeFile)
        return activeFile
    }

    private func validateMCPWritableActiveFile(
        _ activeFile: FileState.ActiveFile,
        fileState: FileState
    ) throws {
        guard !fileState.currentActiveFileIsInTrash else {
            throw BridgeError.unsupportedActiveFile("file is in Trash.")
        }

        switch activeFile {
            case .file, .localFile, .temporaryFile, .cloudStorageFile:
                return
            case .collaborationFile:
                throw BridgeError.unsupportedActiveFile("collaboration files are not supported yet.")
        }
    }

    private func targetGroupID(
        fileState: FileState,
        context: NSManagedObjectContext,
        requestedGroupID: String? = nil
    ) throws -> NSManagedObjectID {
        let trimmedGroupID = requestedGroupID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedGroupID.isEmpty {
            guard let groupID = UUID(uuidString: trimmedGroupID) else {
                throw BridgeError.groupNotFound(trimmedGroupID)
            }
            let request = NSFetchRequest<Group>(entityName: "Group")
            request.predicate = NSPredicate(format: "id == %@", groupID as CVarArg)
            request.fetchLimit = 1
            guard let group = try context.fetch(request).first else {
                throw BridgeError.groupNotFound(trimmedGroupID)
            }
            guard group.groupType != .trash else {
                throw BridgeError.unsupportedTargetGroup("Trash cannot receive new MCP files.")
            }
            return group.objectID
        }

        if case .group(let group) = fileState.currentActiveGroup,
           group.groupType != .trash {
            return group.objectID
        }

        guard let defaultGroup = try PersistenceController.shared.getDefaultGroup(context: context) else {
            throw BridgeError.targetGroupUnavailable
        }

        return defaultGroup.objectID
    }

    private nonisolated static func localFolder(
        from rawLocalFolderID: String,
        context: NSManagedObjectContext
    ) throws -> LocalFolder {
        let trimmed = rawLocalFolderID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uri = URL(string: trimmed),
              let objectID = PersistenceController.shared.container
                .persistentStoreCoordinator
                .managedObjectID(forURIRepresentation: uri),
              let folder = try context.existingObject(with: objectID) as? LocalFolder else {
            throw BridgeError.localFolderNotFound(trimmed)
        }
        return folder
    }

    private func localFolderObjectID(containing fileURL: URL) async throws -> NSManagedObjectID {
        let filePath = fileURL.standardizedFileURL.path
        let context = PersistenceController.shared.newTaskContext()
        return try await context.perform {
            let request = NSFetchRequest<LocalFolder>(entityName: "LocalFolder")
            let folders = try context.fetch(request)
            guard let match = folders.compactMap({ folder -> (path: String, objectID: NSManagedObjectID)? in
                guard let folderPath = folder.filePath else { return nil }
                let standardizedFolderPath = URL(fileURLWithPath: folderPath).standardizedFileURL.path
                guard Self.filePath(filePath, isContainedInFolderPath: standardizedFolderPath) else {
                    return nil
                }
                return (standardizedFolderPath, folder.objectID)
            })
            .max(by: { $0.path.count < $1.path.count }) else {
                throw BridgeError.localFileNotFound(fileURL.absoluteString)
            }
            return match.objectID
        }
    }

    private nonisolated static func localFileURL(from rawFileURL: String) throws -> URL {
        let trimmed = rawFileURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL?
        if let parsed = URL(string: trimmed), parsed.isFileURL {
            url = parsed
        } else if trimmed.hasPrefix("/") {
            url = URL(fileURLWithPath: trimmed)
        } else {
            url = nil
        }
        guard let url else {
            throw BridgeError.localFileNotFound(trimmed)
        }
        return url.standardizedFileURL
    }

    private nonisolated static func uniqueLocalExcalidrawFileURL(
        in folderURL: URL,
        requestedName: String?
    ) throws -> URL {
        let baseName = normalizedLocalFileBaseName(requestedName)
        var candidate = folderURL.appendingPathComponent(baseName).appendingPathExtension("excalidraw")
        var index = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folderURL
                .appendingPathComponent("\(baseName)-\(index)")
                .appendingPathExtension("excalidraw")
            index += 1
        }
        return candidate
    }

    private nonisolated static func normalizedLocalFileBaseName(_ rawName: String?) -> String {
        var name = rawName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.lowercased().hasSuffix(".excalidraw") {
            name = String(name.dropLast(".excalidraw".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let invalidCharacters = CharacterSet(charactersIn: "/:")
        name = name
            .components(separatedBy: invalidCharacters)
            .joined(separator: "-")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return name.isEmpty ? "Untitled" : name
    }

    private nonisolated static func optionalStringValue(_ value: String?) -> MCPJSONValue {
        value.map(MCPJSONValue.string) ?? .null
    }

    private nonisolated static func groupPathComponents(_ group: Group?) -> [String] {
        var current = group
        var components: [String] = []
        while let group = current {
            components.insert(group.name ?? "Untitled", at: 0)
            current = group.parent
        }
        return components
    }

    private nonisolated static func localFolderPathComponents(_ folder: LocalFolder) -> [String] {
        var current: LocalFolder? = folder
        var components: [String] = []
        while let folder = current {
            components.insert(folder.url?.lastPathComponent ?? folder.filePath ?? "Untitled", at: 0)
            current = folder.parent
        }
        return components
    }

    private nonisolated static func filePath(
        _ filePath: String,
        isContainedInFolderPath folderPath: String
    ) -> Bool {
        filePath == folderPath || filePath.hasPrefix(folderPath + "/")
    }

    private func libraryFileObjectID(
        fileID: UUID,
        includeTrash: Bool
    ) async throws -> NSManagedObjectID {
        let context = PersistenceController.shared.newTaskContext()
        return try await context.perform {
            let fetchRequest = NSFetchRequest<File>(entityName: "File")
            if includeTrash {
                fetchRequest.predicate = NSPredicate(format: "id == %@", fileID as CVarArg)
            } else {
                fetchRequest.predicate = NSPredicate(
                    format: "id == %@ AND (inTrash == NO OR inTrash == nil)",
                    fileID as CVarArg
                )
            }
            fetchRequest.fetchLimit = 1
            guard let file = try context.fetch(fetchRequest).first else {
                throw BridgeError.fileNotFound(fileID.uuidString)
            }
            return file.objectID
        }
    }

    private func elementsJSON(for session: ExcalidrawMCPDiagramSession) throws -> String {
        let elementsData = try MCPJSONValue.array(session.elements).mcpJSONData()
        guard (try JSONSerialization.jsonObject(with: elementsData)) is [Any] else {
            throw BridgeError.invalidGeneratedFile("elements is not a JSON array.")
        }
        guard let jsonString = String(data: elementsData, encoding: .utf8) else {
            throw BridgeError.invalidGeneratedFile("elements JSON is not valid UTF-8.")
        }
        return jsonString
    }

    private func replaceCanvasElements(
        _ elementsJSON: String,
        fileID: String,
        fileState: FileState
    ) async throws {
        guard let coordinator = fileState.excalidrawWebCoordinator else {
            throw BridgeError.canvasUnavailable
        }

        try await waitForLoadedFile(fileID, coordinator: coordinator)
        try await coordinator.replaceAllElements(rawElementsJSON: elementsJSON)
    }

    private func applyViewportUpdate(
        _ viewportUpdate: ExcalidrawMCPUpstreamViewportUpdate?,
        fileID: String,
        fileState: FileState
    ) async throws {
        guard let viewportUpdate else { return }
        guard let coordinator = fileState.excalidrawWebCoordinator else {
            throw BridgeError.canvasUnavailable
        }

        try await waitForLoadedFile(fileID, coordinator: coordinator)
        _ = try await coordinator.setViewportFrame(.init(
            x: viewportUpdate.x,
            y: viewportUpdate.y,
            width: viewportUpdate.width,
            height: viewportUpdate.height
        ))
    }

    private func waitForLoadedFile(
        _ fileID: String,
        coordinator: ExcalidrawCanvasView.Coordinator
    ) async throws {
        let deadline = Date().addingTimeInterval(5)
        while coordinator.documentSyncController.currentLoadedFileID != fileID {
            if Date() >= deadline {
                throw BridgeError.fileLoadTimedOut
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }



    private func ensureMCPCanAccessActiveFile(_ activeFile: FileState.ActiveFile?) async throws {
        guard let activeFile else { return }
        guard await MCPFileAccessGuard.canAccess(activeFile) else {
            throw BridgeError.currentFileAccessDenied
        }
    }







    private func appInfo() -> MCPJSONValue {
        .object([
            "name": .string("ExcalidrawZ"),
            "version": .string(Bundle.main.object(
                forInfoDictionaryKey: "CFBundleShortVersionString"
            ) as? String ?? "0")
        ])
    }

    private func currentFileInfo(
        _ activeFile: FileState.ActiveFile?,
        allowsFileAccess: Bool,
        lockedContentAllowsRead: Bool,
        canReadCurrentFile: Bool,
        canUpdateView: Bool,
        activeGroup: FileState.ActiveGroup? = nil,
        localFolder: LocalFolder? = nil
    ) -> MCPJSONValue {
        guard let activeFile else {
            return .object([
                "isOpen": .bool(false),
                "canReadContent": .bool(false),
                "canUpdateView": .bool(false),
                "message": .string("No file is currently open. Call list_files/open_file, list_local_files/open_local_file, create_file, or create_local_file before replace_view.")
            ])
        }

        var fileInfo: [String: MCPJSONValue] = [
            "isOpen": .bool(true),
            "id": .string(activeFile.id),
            "name": optionalString(activeFile.name),
            "kind": .string(activeFileKind(activeFile)),
            "fileType": .string(activeFile.fileType.identifier),
            "updatedAt": optionalString(activeFile.updatedAt.map { Self.iso8601String(from: $0) }),
            "isInTrash": .bool(activeFile.isInTrash),
            "allowsFileAccess": .bool(allowsFileAccess),
            "lockedContentAllowsRead": .bool(lockedContentAllowsRead),
            "canReadContent": .bool(canReadCurrentFile),
            "canUpdateView": .bool(canUpdateView)
        ]
        if case .file(let file) = activeFile {
            let groupPath = Self.groupPathComponents(file.group)
            fileInfo["group_id"] = optionalString(file.group?.id?.uuidString)
            fileInfo["group"] = optionalString(file.group?.name)
            fileInfo["group_path"] = .array(groupPath.map(MCPJSONValue.string))
            fileInfo["group_type"] = optionalString(file.group?.groupType.rawValue)
        }
        if case .localFile(let url) = activeFile {
            let standardizedURL = url.standardizedFileURL
            fileInfo["file_url"] = .string(standardizedURL.absoluteString)
            fileInfo["path"] = .string(standardizedURL.path)
            let folder = localFolder ?? {
                guard case .localFolder(let folder) = activeGroup else { return nil }
                return folder
            }()
            if let folder {
                fileInfo["local_folder_id"] = .string(folder.objectID.uriRepresentation().absoluteString)
                fileInfo["local_folder_path"] = Self.optionalStringValue(folder.filePath)
                fileInfo["local_folder_path_components"] = .array(
                    Self.localFolderPathComponents(folder).map(MCPJSONValue.string)
                )
            }
        }
        return .object(fileInfo)
    }

    private func currentLocalFolder(for activeFile: FileState.ActiveFile?) async -> LocalFolder? {
        guard case .localFile(let url) = activeFile else {
            return nil
        }
        let filePath = url.standardizedFileURL.path
        if case .localFolder(let folder) = fileState?.currentActiveGroup,
           let folderPath = folder.filePath,
           Self.filePath(
               filePath,
               isContainedInFolderPath: URL(fileURLWithPath: folderPath).standardizedFileURL.path
           ) {
            return folder
        }
        guard let context,
              let objectID = try? await localFolderObjectID(containing: url) else {
            return nil
        }
        return try? context.existingObject(with: objectID) as? LocalFolder
    }

    private func currentCanvasPreferencesValue(
        for coordinator: ExcalidrawCore?,
        canReadCurrentFile: Bool
    ) async -> MCPJSONValue {
        guard canReadCurrentFile,
              let coordinator,
              coordinator.isLoading != true,
              let snapshot = try? await coordinator.fetchCanvasPreferences(),
              let value = try? mcpJSONValue(from: snapshot) else {
            return .null
        }
        return value
    }

    private func safeFetchCanvasPreferences(
        from coordinator: ExcalidrawCore
    ) async -> CanvasPreferencesSnapshot? {
        do {
            return try await coordinator.fetchCanvasPreferences()
        } catch {
            return nil
        }
    }

    private func canvasPreferencesResult(
        snapshot: CanvasPreferencesSnapshot?,
        checkpointStatus: String,
        warning: String?
    ) throws -> MCPJSONValue {
        let message = checkpointStatus == "unchanged"
            ? "Canvas preferences unchanged."
            : "Canvas preferences updated."
        var object: [String: MCPJSONValue] = [
            "message": .string(message),
            "appFileHistoryCheckpointStatus": .string(checkpointStatus),
            "canvasPreferences": .null
        ]
        if let snapshot {
            object["canvasPreferences"] = try mcpJSONValue(from: snapshot)
        }
        if let warning {
            object["appCheckpointWarning"] = .string(warning)
        }
        return .object(object)
    }

    private func mcpJSONValue<T: Encodable>(from value: T) throws -> MCPJSONValue {
        try MCPJSONValue.parse(from: value.mcpJSONData())
    }

    private func activeFileKind(_ activeFile: FileState.ActiveFile) -> String {
        switch activeFile {
            case .file:
                return "libraryFile"
            case .localFile:
                return "localFile"
            case .temporaryFile:
                return "temporaryFile"
            case .collaborationFile:
                return "collaborationFile"
            case .cloudStorageFile:
                return "cloudStorageFile"
        }
    }

    private func optionalString(_ value: String?) -> MCPJSONValue {
        value.map(MCPJSONValue.string) ?? .null
    }

}

private extension ExcalidrawMCPAppBridge {
    nonisolated static func iso8601String(from date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
