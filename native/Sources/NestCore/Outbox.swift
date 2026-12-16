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
    /// Latest local edit at the time of conflict, if newer than the sent write.
    public let stagedDraft: NestPendingWrite?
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
    /// Never sent directly: one latest follow-up per immutable pending write.
    /// Optional to decode older persisted queues.
    public private(set) var stagedDrafts: [String: NestPendingWrite]?
    /// Accepted payloads stay visible until a validated cloud read catches up.
    /// The base field here is the acknowledged revision, not the sent base.
    public private(set) var acceptedAwaitingRead: [String: NestPendingWrite]?

    public func latestEdit(id: String) -> NestPendingWrite? {
        stagedDrafts?[id] ?? pending.first(where: { $0.id == id })
    }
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
        let receipts = acceptedAwaitingRead ?? [:]
        guard receipts.count <= Self.maxPending else { throw NestCloudError.invalidResponse }
        for (id, receipt) in receipts {
            guard id == receipt.id, receipt.base > 0 else { throw NestCloudError.invalidResponse }
            _ = try receipt.request()
        }
        let drafts = stagedDrafts ?? [:]
        var nonces = Set(pending.map(\.nonce))
        for (id, draft) in drafts {
            guard let original = pending.first(where: { $0.id == id }),
                  draft.id == id, draft.base == original.base,
                  nonces.insert(draft.nonce).inserted else { throw NestCloudError.invalidResponse }
            _ = try draft.request()
        }
        if let conflict {
            guard let first = pending.first,
                  first.id == conflict.operation.id, first.nonce == conflict.operation.nonce,
                  first.base == conflict.operation.base, first.payload == conflict.operation.payload,
                  conflict.rawResponse.count <= 48_000
            else { throw NestCloudError.invalidResponse }
            _ = try conflict.revision
            let currentDraft = drafts[first.id]
            guard currentDraft?.nonce == conflict.stagedDraft?.nonce,
                  currentDraft?.payload == conflict.stagedDraft?.payload,
                  currentDraft?.base == conflict.stagedDraft?.base,
                  currentDraft?.id == conflict.stagedDraft?.id else { throw NestCloudError.invalidResponse }
        }
        let archived = resolvedConflicts ?? []
        guard archived.count <= Self.maxResolvedConflicts else { throw NestCloudError.invalidResponse }
        for entry in archived {
            guard entry.rawResponse.count <= 48_000 else { throw NestCloudError.invalidResponse }
            _ = try entry.revision
            if let draft = entry.stagedDraft {
                guard draft.id == entry.operation.id, draft.base == entry.operation.base,
                      draft.nonce != entry.operation.nonce else { throw NestCloudError.invalidResponse }
                _ = try draft.request()
            }
        }
    }

    /// One immutable outstanding write per record. Use stageEdit for follow-ups.
    public mutating func enqueue(_ request: NestWriteRequest) throws {
        try validate(scope: scope)
        guard pending.count < Self.maxPending,
              !pending.contains(where: { $0.id == request.id || $0.nonce == request.nonce }),
              !(stagedDrafts ?? [:]).values.contains(where: { $0.nonce == request.nonce })
        else { throw NestCloudError.invalidResponse }
        pending.append(NestPendingWrite(request))
    }

    /// Compare-and-set: a stale editor must reload rather than overwrite
    /// a newer local draft or an operation promoted by acknowledgement.
    public mutating func stageEdit(_ request: NestWriteRequest, expectedNonce: UUID) throws {
        try validate(scope: scope)
        guard conflict?.operation.id != request.id,
              let latest = latestEdit(id: request.id), latest.nonce == expectedNonce,
              latest.base == request.base,
              !pending.contains(where: { $0.nonce == request.nonce }),
              !(stagedDrafts ?? [:]).values.contains(where: { $0.nonce == request.nonce })
        else { throw NestCloudError.invalidResponse }
        var drafts = stagedDrafts ?? [:]
        drafts[request.id] = NestPendingWrite(request)
        stagedDrafts = drafts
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
        case .accepted(let revision):
            var receipts = acceptedAwaitingRead ?? [:]
            guard receipts[id] != nil || receipts.count < Self.maxPending else {
                throw NestCloudError.invalidResponse
            }
            let sent = pending[index]
            let receipt = try NestWriteRequest(id: id, base: revision, nonce: nonce, payload: sent.payload)
            if let existing = receipts[id], existing.base > revision {
                throw NestCloudError.invalidResponse
            }
            if let draft = stagedDrafts?[id] {
                // The acknowledged operation cannot be modified. Promote
                // the latest unsent edit at the newly confirmed revision.
                let next = try NestWriteRequest(id: id, base: revision,
                    nonce: draft.nonce, payload: draft.payload)
                pending.remove(at: index)
                pending.append(NestPendingWrite(next))
                stagedDrafts?.removeValue(forKey: id)
            } else {
                pending.remove(at: index)
            }
            receipts[id] = NestPendingWrite(receipt)
            acceptedAwaitingRead = receipts
            return true
        case .conflict:
            return false
        }
    }

    /// Call only after the validated snapshot is durably saved. Never discard
    /// a receipt merely because its row is absent in a cloud read.
    mutating func confirmRead(_ snapshot: NestEditableSnapshot) throws {
        try validate(scope: scope)
        let records = try snapshot.records(scope: scope)
        let revisions = Dictionary(uniqueKeysWithValues: records.map { ($0.row.id, $0.row.rev) })
        acceptedAwaitingRead = (acceptedAwaitingRead ?? [:]).filter {
            (revisions[$0.key] ?? 0) < $0.value.base
        }
    }

    public mutating func recordConflict(id: String, nonce: UUID, response: Data) throws {
        try validate(scope: scope)
        guard conflict == nil, let first = pending.first, first.id == id,
              first.nonce == nonce, response.count <= 48_000 else {
            throw NestCloudError.invalidResponse
        }
        let entry = NestStoredConflict(operation: first, rawResponse: response, stagedDraft: stagedDrafts?[id])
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
            guard !pending.contains(where: { $0.nonce == request.nonce }),
                  !(stagedDrafts ?? [:]).values.contains(where: { $0.nonce == request.nonce }) else {
                throw NestCloudError.invalidResponse
            }
            replacement = NestPendingWrite(request)
        }
        var archived = resolvedConflicts ?? []
        archived.append(current)
        if let replacement { pending[0] = replacement }
        else { pending.removeFirst() }
        stagedDrafts?.removeValue(forKey: current.operation.id)
        resolvedConflicts = archived
        conflict = nil
    }
}
