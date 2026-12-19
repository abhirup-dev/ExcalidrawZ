//
//  LegacyAIChatAttachmentRecord.swift
//  ExcalidrawZ
//
//  Decode-only mirror of the record the removed AI assistant stored in
//  `AIConversationMessage.filesData`. The assistant is gone, but existing
//  attachment files on disk (and in iCloud) are still referenced by those
//  rows, so orphan cleanup and sync enumeration must keep recognising them
//  instead of deleting user data.
//

import Foundation

struct PersistedFile: Codable, Sendable, Equatable {
    enum Kind: String, Codable, Sendable {
        case remote
        case local
    }

    var kind: Kind
    var url: String?
    var fileID: String?
    var ext: String?
    var mimeType: String?
}
