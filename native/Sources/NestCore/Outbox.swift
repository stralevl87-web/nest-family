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

/// Account-scoped outbox model only. The caller must persist atomically before
/// dispatch and after an acknowledgement. No automatic conflict overwrite.
public struct NestOutbox: Codable, Sendable {
    public let scope: UUID
    public private(set) var pending: [NestPendingWrite] = []
    public static let maxPending = 200

    public init(scope: UUID) { self.scope = scope }

    public func validate(scope expected: UUID) throws {
        guard scope == expected, pending.count <= Self.maxPending,
              Set(pending.map(\.id)).count == pending.count,
              Set(pending.map(\.nonce)).count == pending.count
        else { throw NestCloudError.invalidResponse }
        for operation in pending { _ = try operation.request() }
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
}
