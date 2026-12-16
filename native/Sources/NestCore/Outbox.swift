import Foundation

/// Immutable persisted operation. Retries must reuse the same nonce and payload,
/// including when a previous HTTP response was lost.
public struct NestPendingWrite: Codable, Sendable {
    public let id: String
    public let base: Int
    public let nonce: UUID
    public let payload: Data

    public init(_ request: NestWriteRequest) {
        id = request.id
        base = request.base
        nonce = request.nonce
        payload = request.originalPayload
    }

    public func request() throws -> NestWriteRequest {
        try NestWriteRequest(id: id, base: base, nonce: nonce, payload: payload)
    }
}

/// A conflict is durably recorded before the user can resolve it.
public struct NestStoredConflict: Codable, Sendable {
    public let operation: NestPendingWrite
    public let rawResponse: Data
    public var revision: Int {
        get throws {
            guard case .conflict(let rev, _) = try NestWriteResult.decode(rawResponse, for: operation.request())
            else { throw NestCloudError.invalidResponse }
            return rev
        }
    }
}

public enum NestConflictChoice: Sendable {
    case useRemote
    /// Complete explicitly reviewed JSON object, not a partial update.
    case submitReviewedPayload(Data)
}

/// Account-scoped outbox model only. The caller must persist atomically before
/// dispatch and after an acknowledgement. No automatic conflict overwrite.
public struct NestOutbox: Codable, Sendable {
    public let scope: UUID
    public private(set) var pending: [NestPendingWrite] = []
    public static let maxPending = 200
    public private(set) var conflict: NestStoredConflict?
    // Optional for compatibility with already persisted v1 queues.
    public private(set) var resolvedConflicts: [NestStoredConflict]?
    public static let maxResolvedConflicts = 20

    public init(scope: UUID) { self.scope = scope }

    public func validate(scope expected: UUID) throws {
        guard scope == expected, pending.count <= Self.maxPending,
              Set(pending.map(\.id)).count == pending.count,
              Set(pending.map(\.nonce)).count == pending.count
        else { throw NestCloudError.invalidResponse }
        for operation in pending { _ = try operation.request() }
        if let conflict {
            guard let first = pending.first,
                  first.id == conflict.operation.id, first.nonce == conflict.operation.nonce,
                  first.base == conflict.operation.base, first.payload == conflict.operation.payload,
                  conflict.rawResponse.count <= 48_000
            else { throw NestCloudError.invalidResponse }
            _ = try conflict.revision
        }
        let archived = resolvedConflicts ?? []
        guard archived.count <= Self.maxResolvedConflicts else { throw NestCloudError.invalidResponse }
        for entry in archived {
            guard entry.rawResponse.count <= 48_000 else { throw NestCloudError.invalidResponse }
            _ = try entry.revision
        }
    }

    /// One immutable outstanding write per record. Later edits must wait
    /// for resolution so they cannot silently change an in-flight operation.
    public mutating func enqueue(_ request: NestWriteRequest) throws {
        try validate(scope: scope)
        guard pending.count < Self.maxPending,
              !pending.contains(where: { $0.id == request.id || $0.nonce == request.nonce })
        else { throw NestCloudError.invalidResponse }
        pending.append(NestPendingWrite(request))
    }

    /// Remove only the precise acknowledged operation. Conflicts stay queued
    /// and must be resolved explicitly by a higher-level synchronization layer.
    public mutating func acknowledge(id: String, nonce: UUID, response: Data) throws -> Bool {
        try validate(scope: scope)
        guard conflict == nil else { return false }
        guard let index = pending.firstIndex(where: { $0.id == id && $0.nonce == nonce })
        else { return false }
        let result = try NestWriteResult.decode(response, for: pending[index].request())
        switch result {
        case .accepted:
            pending.remove(at: index)
            return true
        case .conflict:
            return false
        }
    }

    public mutating func recordConflict(id: String, nonce: UUID, response: Data) throws {
        try validate(scope: scope)
        guard conflict == nil, let first = pending.first, first.id == id,
              first.nonce == nonce, response.count <= 48_000 else {
            throw NestCloudError.invalidResponse
        }
        let entry = NestStoredConflict(operation: first, rawResponse: response)
        _ = try entry.revision
        conflict = entry
    }

    /// Explicit choice bound to the exact reviewed conflict. Archive both
    /// versions in the same atomic transaction, even when using the remote.
    /// A new write uses a new nonce and the reviewed remote revision.
    public mutating func resolveConflict(nonce: UUID, reviewedResponse: Data,
                                        choice: NestConflictChoice) throws {
        try validate(scope: scope)
        guard let current = conflict, current.operation.nonce == nonce,
              current.rawResponse == reviewedResponse,
              (resolvedConflicts ?? []).count < Self.maxResolvedConflicts
        else { throw NestCloudError.invalidResponse }
        let revision = try current.revision
        let replacement: NestPendingWrite?
        switch choice {
        case .useRemote:
            replacement = nil
        case .submitReviewedPayload(let payload):
            // A missing remote record must not be recreated implicitly.
            guard revision > 0 else { throw NestCloudError.invalidResponse }
            let request = try NestWriteRequest(id: current.operation.id, base: revision, payload: payload)
            guard !pending.contains(where: { $0.nonce == request.nonce }) else {
                throw NestCloudError.invalidResponse
            }
            replacement = NestPendingWrite(request)
        }
        var archived = resolvedConflicts ?? []
        archived.append(current)
        if let replacement { pending[0] = replacement }
        else { pending.removeFirst() }
        resolvedConflicts = archived
        conflict = nil
    }
}
