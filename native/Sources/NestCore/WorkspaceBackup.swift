import Foundation

/// Full local workspace backup. No session credentials or network transport.
/// Import is validation/preview only; this type never replaces live files.
public struct NestWorkspaceBackup: Codable, Sendable {
    public let format: Int
    public let projectHost: String
    public let scope: UUID
    public let familyID: UUID?
    public let userID: UUID?
    public let created: Date
    public let snapshot: NestEditableSnapshot?
    public let outbox: NestOutbox
    public static let maxBytes = 48 * 1024 * 1024

    public init(identity: NestAccountIdentity, snapshot: NestEditableSnapshot?, outbox: NestOutbox,
                created: Date = Date()) throws {
        format = 1
        projectHost = identity.projectHost
        scope = identity.storageScope
        familyID = identity.familyID
        userID = identity.familyID == nil ? nil : identity.userID
        self.created = created
        self.snapshot = snapshot
        self.outbox = outbox
        _ = try preview(identity: identity)
    }

    public func preview(identity: NestAccountIdentity) throws -> [NestVisibleRecord] {
        guard format == 1, projectHost == identity.projectHost, scope == identity.storageScope,
              familyID == identity.familyID,
              userID == (identity.familyID == nil ? nil : identity.userID),
              created.timeIntervalSinceReferenceDate.isFinite else { throw NestCloudError.invalidResponse }
        return try NestOfflineProjection.rows(scope: scope, snapshot: snapshot, queue: outbox)
    }

    public func encode(identity: NestAccountIdentity) throws -> Data {
        _ = try preview(identity: identity)
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maxBytes else { throw NestCloudError.invalidResponse }
        return data
    }

    /// Restore into a NEW root only; never overwrites a live workspace.
    /// Stage and validate both files before making the copy visible.
    public func restoreCopy(identity: NestAccountIdentity, to root: URL) async throws -> [NestVisibleRecord] {
        let expected = try preview(identity: identity)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: root.path) else { throw NestCloudError.invalidResponse }
        let parent = root.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let stage = parent.appendingPathComponent(".nest-recovery-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: stage) }
        let directory = identity.directory(in: stage)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let suffix = scope.uuidString.lowercased() + ".json"
        let queue = try JSONEncoder().encode(outbox)
        guard queue.count <= 8 * 1024 * 1024 else { throw NestCloudError.invalidResponse }
        #if os(iOS) || os(watchOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtection]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        try queue.write(to: directory.appendingPathComponent("outbox-" + suffix), options: options)
        if let snapshot {
            let data = try JSONEncoder().encode(snapshot)
            guard data.count <= 28 * 1024 * 1024 else { throw NestCloudError.invalidResponse }
            try data.write(to: directory.appendingPathComponent("editable-" + suffix), options: options)
        }
        let restored = try await NestLocalWorkspace(root: stage, identity: identity).restore()
        guard expected.count == restored.count,
              zip(expected, restored).allSatisfy({ pair in
                  pair.0.id == pair.1.id && pair.0.record.payload == pair.1.record.payload &&
                  pair.0.record.baseRevision == pair.1.record.baseRevision &&
                  pair.0.localNonce == pair.1.localNonce && pair.0.status == pair.1.status
              }) else { throw NestCloudError.invalidResponse }
        try fm.moveItem(at: stage, to: root)
        return restored
    }

    public static func decode(_ data: Data, identity: NestAccountIdentity) throws -> Self {
        guard data.count <= maxBytes else { throw NestCloudError.invalidResponse }
        let backup = try JSONDecoder().decode(Self.self, from: data)
        _ = try backup.preview(identity: identity)
        return backup
    }
}
