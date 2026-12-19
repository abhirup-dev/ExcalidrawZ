//
//  MCPFileAccessGuard.swift
//  ExcalidrawZ
//

import CoreData
import Foundation

/// Decides whether MCP clients may read or modify the active file.
///
/// Protected (locked) library files are never accessible, even while they
/// are temporarily unlocked for the user. Per-file opt-outs saved by earlier
/// app versions under `AIChat.fileAccessOverrides` are still honored.
enum MCPFileAccessGuard {
    static let accessDeniedMessage = """
    A file is currently open in ExcalidrawZ, but external file access is \
    disabled or the file is protected. MCP clients cannot access its content, \
    canvas image, selected elements, or file data.
    """

    private static let legacyOverridesKey = "AIChat.fileAccessOverrides"

    @MainActor
    static func canAccess(_ activeFile: FileState.ActiveFile?) async -> Bool {
        guard let activeFile else { return false }
        if let override = legacyOverride(for: activeFile), override == false {
            return false
        }
        guard case .file(let file) = activeFile else { return true }
        return await canAccess(fileObjectID: file.objectID)
    }

    /// Fails closed: a lookup error counts as protected.
    static func canAccess(fileObjectID: NSManagedObjectID) async -> Bool {
        let isProtected = (try? await PersistenceController.shared.fileRepository
            .isFileContentProtected(fileObjectID: fileObjectID)) ?? true
        return !isProtected
    }

    /// Keeps a saved opt-out attached to a local file after it moves.
    static func rebindLegacyLocalFileOverride(from oldURL: URL, to newURL: URL) {
        rebindLegacyOverride(
            from: ["localFile:\(oldURL.absoluteString)", "temporaryFile:\(oldURL.absoluteString)"],
            to: "localFile:\(newURL.absoluteString)"
        )
    }

    /// Keeps a saved opt-out attached to a temporary file saved into the library.
    static func rebindLegacyTemporaryFileOverride(from oldURL: URL, toLibraryFileScopeID scopeID: String) {
        rebindLegacyOverride(
            from: ["temporaryFile:\(oldURL.absoluteString)"],
            to: "libraryFile:\(scopeID)"
        )
    }

    private static func rebindLegacyOverride(from oldKeys: [String], to newKey: String) {
        let defaults = UserDefaults.standard
        guard var overrides = defaults.dictionary(forKey: legacyOverridesKey) else { return }
        var changed = false
        for oldKey in oldKeys {
            if let value = overrides.removeValue(forKey: oldKey) {
                overrides[newKey] = value
                changed = true
            }
        }
        if changed {
            defaults.set(overrides, forKey: legacyOverridesKey)
        }
    }

    @MainActor
    private static func legacyOverride(for activeFile: FileState.ActiveFile) -> Bool? {
        let overrides = UserDefaults.standard.dictionary(forKey: legacyOverridesKey) ?? [:]
        return overrides[legacyKey(for: activeFile)] as? Bool
    }

    @MainActor
    private static func legacyKey(for activeFile: FileState.ActiveFile) -> String {
        switch activeFile {
            case .file(let file):
                "libraryFile:\(file.id?.uuidString ?? file.objectID.uriRepresentation().absoluteString)"
            case .localFile(let url):
                "localFile:\(url.absoluteString)"
            case .temporaryFile(let url):
                "temporaryFile:\(url.absoluteString)"
            case .collaborationFile(let file):
                "collaborationFile:\(file.id?.uuidString ?? file.roomID ?? file.objectID.uriRepresentation().absoluteString)"
            case .cloudStorageFile(let reference):
                "cloudStorageFile:\(reference.id)"
        }
    }
}
