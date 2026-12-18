import Foundation

/// Unsubmitted editor content is separate from the durable synchronization
/// outbox. Drafts never upload automatically and are isolated by account.
public struct NestEditorDraft: Codable, Equatable, Sendable {
    public let id: UUID
    public let type: String
    public let fields: NestTaskFields
    public let sourceID: String?
    public let sourceRevision: Int?
    public let sourceNonce: UUID?

    public init(id: UUID = UUID(), type: String, fields: NestTaskFields,
                sourceID: String? = nil, sourceRevision: Int? = nil, sourceNonce: UUID? = nil) {
        self.id = id; self.type = type; self.fields = fields
        self.sourceID = sourceID; self.sourceRevision = sourceRevision; self.sourceNonce = sourceNonce
    }

    public func matches(_ record: NestVisibleRecord?) -> Bool {
        guard let record else { return sourceID == nil }
        // Do not silently apply a saved editor draft to a different cloud revision.
        return sourceID == record.id && sourceRevision == record.record.baseRevision &&
            sourceNonce == record.localNonce && type == record.record.row.data.type
    }
}

public struct NestInputDraft: Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public init(id: UUID = UUID(), title: String) { self.id = id; self.title = title }
}

/// Small atomic files, not the cloud snapshot. The account scope is derived
/// from an already authenticated identity, never from a displayed user name.
public struct NestDraftStore: Sendable {
    private let directory: URL
    private static let maxBytes = 128 * 1024

    public init(root: URL, identity: NestAccountIdentity) {
        directory = identity.directory(in: root).appendingPathComponent("EditorDraftsV1", isDirectory: true)
    }

    private func url(_ key: String) throws -> URL {
        guard !key.isEmpty, key.utf8.count <= 180,
              key.range(of: "^[a-zA-Z0-9_-]+$", options: .regularExpression) != nil
        else { throw NestCloudError.invalidResponse }
        return directory.appendingPathComponent(key + ".json")
    }
    public func read<T: Decodable>(_ type: T.Type, key: String) throws -> T? {
        let file = try url(key)
        let data: Data
        do {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.maxBytes else { throw NestCloudError.invalidResponse }
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        guard data.count <= Self.maxBytes else { throw NestCloudError.invalidResponse }
        return try JSONDecoder().decode(type, from: data)
    }

    public func save<T: Encodable>(_ value: T, key: String) throws {
        let file = try url(key)
        let data = try JSONEncoder().encode(value)
        guard data.count <= Self.maxBytes else { throw NestCloudError.invalidResponse }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS) || os(watchOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: [.atomic])
        #endif
    }

    public func clear(key: String) throws {
        let file = try url(key)
        do { try FileManager.default.removeItem(at: file) }
        catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {}
    }
}
