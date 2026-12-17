import Foundation

/// Full local workspace backup. No session credentials or network transport.
/// Import is validation/preview only; this type never replaces live files.
public struct NestWorkspaceBackup: Codable, Sendable {
    public let format: Int
    public let projectHost: String
    public let scope: UUID
    public let created: Date
    public let snapshot: NestEditableSnapshot?
    public let outbox: NestOutbox
    public static let maxBytes = 48 * 1024 * 1024

    public init(identity: NestAccountIdentity, snapshot: NestEditableSnapshot?, outbox: NestOutbox,
                created: Date = Date()) throws {
        format = 1
        projectHost = identity.projectHost
        scope = identity.userID
        self.created = created
        self.snapshot = snapshot
        self.outbox = outbox
        _ = try preview(identity: identity)
    }

    public func preview(identity: NestAccountIdentity) throws -> [NestVisibleRecord] {
        guard format == 1, projectHost == identity.projectHost, scope == identity.userID,
              created.timeIntervalSinceReferenceDate.isFinite else { throw NestCloudError.invalidResponse }
        return try NestOfflineProjection.rows(scope: scope, snapshot: snapshot, queue: outbox)
    }

    public func encode(identity: NestAccountIdentity) throws -> Data {
        _ = try preview(identity: identity)
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maxBytes else { throw NestCloudError.invalidResponse }
        return data
    }

    public static func decode(_ data: Data, identity: NestAccountIdentity) throws -> Self {
        guard data.count <= maxBytes else { throw NestCloudError.invalidResponse }
        let backup = try JSONDecoder().decode(Self.self, from: data)
        _ = try backup.preview(identity: identity)
        return backup
    }
}
