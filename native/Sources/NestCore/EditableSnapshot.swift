import Foundation

/// Full validated response, including fields unknown to the native projection.
/// This format is deliberately separate from the old, read-only cache.
public struct NestEditableSnapshot: Codable, Sendable {
    public let scope: UUID
    public let fetchedAt: Date
    public let rawRead: Data

    public init(scope: UUID, fetchedAt: Date = Date(), rawRead: Data) throws {
        _ = try NestEditableRecord.decodeRead(rawRead)
        self.scope = scope
        self.fetchedAt = fetchedAt
        self.rawRead = rawRead
    }

    public func records(scope expected: UUID) throws -> [NestEditableRecord] {
        guard scope == expected, fetchedAt.timeIntervalSinceReferenceDate.isFinite
        else { throw NestCloudError.invalidResponse }
        return try NestEditableRecord.decodeRead(rawRead)
    }

    public func isFresh(now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        return age >= 0 && age <= NestReadSnapshot.maxAge
    }
}

/// Durable cache, separate per scope. A malformed replacement never replaces
/// the previous validated snapshot. Callers must serialize refresh requests.
public actor NestEditableSnapshotFile {
    private let scope: UUID
    private let directory: URL
    private let limit = 28 * 1024 * 1024

    public init(directory: URL, scope: UUID) {
        self.directory = directory
        self.scope = scope
    }

    private var file: URL {
        directory.appendingPathComponent("editable-" + scope.uuidString.lowercased() + ".json")
    }

    public func load() throws -> NestEditableSnapshot? {
        let data: Data
        do {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= limit else { throw NestCloudError.invalidResponse }
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        guard data.count <= limit else { throw NestCloudError.invalidResponse }
        let snapshot = try JSONDecoder().decode(NestEditableSnapshot.self, from: data)
        _ = try snapshot.records(scope: scope)
        return snapshot
    }

    public func save(_ snapshot: NestEditableSnapshot) throws {
        let records = try snapshot.records(scope: scope)
        if let previous = try load() {
            guard snapshot.fetchedAt >= previous.fetchedAt else { throw NestCloudError.invalidResponse }
            let old = Dictionary(uniqueKeysWithValues: try previous.records(scope: scope).map { ($0.row.id, $0.row.rev) })
            guard records.allSatisfy({ $0.row.rev >= (old[$0.row.id] ?? 0) })
            else { throw NestCloudError.invalidResponse }
        }
        let data = try JSONEncoder().encode(snapshot)
        guard data.count <= limit else { throw NestCloudError.invalidResponse }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS) || os(watchOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: [.atomic])
        #endif
    }
}

public enum NestEditStatus: String, Sendable {
    case cloudCopy, pending, reviewNeeded, awaitingCloudRead
}

public struct NestVisibleRecord: Identifiable, Sendable {
    public var id: String { record.row.id }
    public let record: NestEditableRecord
    public let status: NestEditStatus
    public let remote: NestEditableRecord?
    public let localNonce: UUID?
}

/// Display projection only: never use the overlay to silently rebase a write.
public enum NestOfflineProjection {
    public static func rows(scope: UUID, snapshot: NestEditableSnapshot?,
                            queue: NestOutbox) throws -> [NestVisibleRecord] {
        try queue.validate(scope: scope)
        let records = try snapshot?.records(scope: scope) ?? []
        let remote = Dictionary(uniqueKeysWithValues: records.map { ($0.row.id, $0) })
        var visible = Dictionary(uniqueKeysWithValues: records.map { item in
            (item.row.id, NestVisibleRecord(record: item, status: .cloudCopy, remote: item, localNonce: nil))
        })
        for receipt in (queue.acceptedAwaitingRead ?? [:]).values {
            if let cloud = remote[receipt.id], cloud.row.rev >= receipt.base { continue }
            let record = try NestEditableRecord(id: receipt.id, revision: receipt.base, payload: receipt.payload)
            visible[receipt.id] = NestVisibleRecord(record: record, status: .awaitingCloudRead,
                remote: remote[receipt.id], localNonce: nil)
        }
        for operation in queue.pending {
            guard let latest = queue.latestEdit(id: operation.id) else { throw NestCloudError.invalidResponse }
            let record = try NestEditableRecord(id: latest.id, revision: latest.base, payload: latest.payload)
            let cloud = remote[latest.id]
            let review = queue.conflict?.operation.id == latest.id ||
                (cloud.map { $0.row.rev > operation.base } ?? false)
            visible[latest.id] = NestVisibleRecord(record: record,
                status: review ? .reviewNeeded : .pending, remote: cloud, localNonce: latest.nonce)
        }
        return visible.values.sorted { $0.id < $1.id }
    }
}
