import Foundation

/// A pending upload must survive closing the sheet and application restart.
public struct NestPendingAttachment: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let filename: String
    public let data: Data
    public init(id: UUID = UUID(), filename: String, data: Data) {
        self.id = id; self.filename = filename; self.data = data
    }
    public func validate() throws { _ = try NestAttachment.validateFile(data, filename: filename) }
}

/// One immutable upload per record per account; no local public URLs or
/// automatic overwrite. iOS files use complete file protection.
public actor NestAttachmentDraftStore {
    private let directory: URL
    private static let limit = NestAttachment.maxBytes * 2
    public init(root: URL, identity: NestAccountIdentity) {
        directory = identity.directory(in: root).appendingPathComponent("PendingAttachmentsV1", isDirectory: true)
    }
    private func file(_ entry: UUID) -> URL {
        directory.appendingPathComponent(entry.uuidString.lowercased() + ".json")
    }
    public func read(entry: UUID) throws -> NestPendingAttachment? {
        let url = file(entry)
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.limit else { throw NestCloudError.invalidResponse }
            let data = try Data(contentsOf: url)
            guard data.count <= Self.limit else { throw NestCloudError.invalidResponse }
            let pending = try JSONDecoder().decode(NestPendingAttachment.self, from: data)
            try pending.validate()
            return pending
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }
    public func save(_ pending: NestPendingAttachment, entry: UUID) throws {
        try pending.validate()
        if let previous = try read(entry: entry) {
            guard previous == pending else { throw NestCloudError.invalidResponse }
            return
        }
        let data = try JSONEncoder().encode(pending)
        guard data.count <= Self.limit else { throw NestCloudError.invalidResponse }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: file(entry), options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file(entry), options: [.atomic])
        #endif
    }
    public func clear(entry: UUID, expectedID: UUID) throws {
        guard let previous = try read(entry: entry) else { return }
        guard previous.id == expectedID else { throw NestCloudError.invalidResponse }
        try FileManager.default.removeItem(at: file(entry))
    }
}
