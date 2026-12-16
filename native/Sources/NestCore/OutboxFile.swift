import Foundation

/// One actor per account scope, owned by the synchronization coordinator.
/// Use private Application Support, not a purgeable cache.
/// Never dispatch a request before enqueue has returned successfully.
public actor NestOutboxFile {
    public enum StorageError: Error { case oversized }
    private let scope: UUID
    private let directory: URL
    private let limit = 8 * 1024 * 1024

    public init(directory: URL, scope: UUID) {
        self.directory = directory
        self.scope = scope
    }

    private var file: URL {
        directory.appendingPathComponent("outbox-" + scope.uuidString.lowercased() + ".json")
    }

    /// A genuinely absent file starts an empty queue. Corrupt, inaccessible
    /// or mismatched files throw; they must never be silently overwritten.
    public func load() throws -> NestOutbox {
        let data: Data
        do {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= limit else { throw StorageError.oversized }
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return NestOutbox(scope: scope)
        }
        guard data.count <= limit else { throw StorageError.oversized }
        let queue = try JSONDecoder().decode(NestOutbox.self, from: data)
        try queue.validate(scope: scope)
        return queue
    }

    private func save(_ queue: NestOutbox) throws {
        try queue.validate(scope: scope)
        let data = try JSONEncoder().encode(queue)
        guard data.count <= limit else { throw StorageError.oversized }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS) || os(watchOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: [.atomic])
        #endif
    }

    public func enqueue(_ request: NestWriteRequest) throws {
        var queue = try load()
        try queue.enqueue(request)
        try save(queue)
    }

    public func stageEdit(_ request: NestWriteRequest, expectedNonce: UUID) throws {
        var queue = try load()
        try queue.stageEdit(request, expectedNonce: expectedNonce)
        try save(queue)
    }

    @discardableResult
    public func acknowledge(id: String, nonce: UUID, response: Data) throws -> Bool {
        var queue = try load()
        guard try queue.acknowledge(id: id, nonce: nonce, response: response) else { return false }
        try save(queue)
        return true
    }

    func recordConflict(id: String, nonce: UUID, response: Data) throws {
        var queue = try load()
        try queue.recordConflict(id: id, nonce: nonce, response: response)
        try save(queue)
    }

    func resolveConflict(nonce: UUID, reviewedResponse: Data, choice: NestConflictChoice) throws {
        var queue = try load()
        try queue.resolveConflict(nonce: nonce, reviewedResponse: reviewedResponse, choice: choice)
        try save(queue)
    }

    /// Only a previously persisted snapshot can release acknowledged receipts.
    /// Keep receipts if saving or loading the cloud snapshot fails.
    public func confirmSavedRead(from snapshotFile: NestEditableSnapshotFile) async throws {
        guard let snapshot = try await snapshotFile.load() else {
            throw NestCloudError.invalidResponse
        }
        var queue = try load()
        try queue.confirmRead(snapshot)
        try save(queue)
    }
}
