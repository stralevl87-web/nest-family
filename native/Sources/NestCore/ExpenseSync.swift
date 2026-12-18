import Foundation

public enum NestExpenseSyncError: Error, Equatable, Sendable {
    case scopeMismatch, invalidRevision, invalidReply, concurrentEdit, pendingWrite, initialConflict
}
public struct NestExpenseCloudSnapshot: Codable, Equatable, Sendable {
    public let family: UUID
    public let revision: Int64
    public let ledger: NestExpenseLedger
    public init(family: UUID, revision: Int64, ledger: NestExpenseLedger) throws {
        guard revision >= 0, revision < 9_007_199_254_740_991,
              revision != 0 || ledger == NestExpenseLedger() else { throw NestExpenseSyncError.invalidRevision }
        self.family = family; self.revision = revision; self.ledger = try ledger.validated()
    }
    public func checked(family expected: UUID) throws -> Self {
        guard family == expected else { throw NestExpenseSyncError.scopeMismatch }
        return try .init(family: family, revision: revision, ledger: ledger)
    }
}
public struct NestExpenseCloudWrite: Codable, Equatable, Sendable {
    public let family: UUID
    public let base: Int64
    public let nonce: UUID
    public let ledger: NestExpenseLedger
    public init(family: UUID, base: Int64, nonce: UUID = UUID(), ledger: NestExpenseLedger) throws {
        guard base >= 0, base < 9_007_199_254_740_990 else { throw NestExpenseSyncError.invalidRevision }
        self.family = family; self.base = base; self.nonce = nonce; self.ledger = try ledger.validated()
    }
}
public enum NestExpenseCloudReply: Sendable {
    case accepted(Int64)
    case conflict(NestExpenseCloudSnapshot)
}
public protocol NestExpenseCloudTransport: Sendable {
    func read(family: UUID) async throws -> NestExpenseCloudSnapshot
    func write(_ request: NestExpenseCloudWrite) async throws -> NestExpenseCloudReply
}

/// Journal stores the acknowledged base, locally visible state and immutable
/// in-flight request together. No credentials or demo data are included.
public struct NestExpenseSyncJournal: Codable, Equatable, Sendable {
    public let family: UUID
    public let account: UUID
    public fileprivate(set) var base: NestExpenseCloudSnapshot?
    public fileprivate(set) var local = NestExpenseLedger()
    public fileprivate(set) var pending: NestExpenseCloudWrite?
    public fileprivate(set) var conflict: NestExpenseCloudSnapshot?
    public var dirty: Bool { local != (base?.ledger ?? NestExpenseLedger()) || pending != nil }
    public init(family: UUID, account: UUID) {
        self.family = family; self.account = account
    }
    fileprivate func validated(family: UUID, account: UUID) throws -> Self {
        guard self.family == family, self.account == account else { throw NestExpenseSyncError.scopeMismatch }
        _ = try local.validated()
        if let base { _ = try base.checked(family: family) }
        if let conflict {
            _ = try conflict.checked(family: family)
            guard pending == nil, conflict.revision > (base?.revision ?? -1) else { throw NestExpenseSyncError.invalidReply }
        }
        if let pending {
            guard pending.family == family, pending.base == base?.revision else { throw NestExpenseSyncError.invalidReply }
            _ = try NestExpenseCloudWrite(family: family, base: pending.base, nonce: pending.nonce, ledger: pending.ledger)
        }
        return self
    }
}
/// One instance per account/family directory. Every durable transition uses one
/// atomic file. Network awaits cannot overwrite concurrent local edits.
public actor NestExpenseSyncStore {
    private let file: URL
    private var state: NestExpenseSyncJournal
    private var syncing = false
    public init(root: URL, family: UUID, account: UUID) throws {
        file = root.appendingPathComponent(account.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent(family.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent("expense-sync-v1.json")
        if FileManager.default.fileExists(atPath: file.path) {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard size <= 128_000_000 else { throw NestExpenseLedgerError.sizeLimit }
            state = try JSONDecoder().decode(NestExpenseSyncJournal.self, from: Data(contentsOf: file))
                .validated(family: family, account: account)
        } else {
            state = .init(family: family, account: account)
        }
    }
    public func snapshot() -> NestExpenseSyncJournal { state }
    private func commit(_ next: NestExpenseSyncJournal) throws {
        _ = try next.validated(family: state.family, account: state.account)
        let data = try JSONEncoder().encode(next)
        guard data.count <= 128_000_000 else { throw NestExpenseLedgerError.sizeLimit }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        state = next
    }
    /// Caller supplies the reviewed local version; stale editors fail closed.
    public func replaceLocal(expected: NestExpenseLedger, with ledger: NestExpenseLedger) throws {
        guard expected == state.local else { throw NestExpenseSyncError.concurrentEdit }
        guard state.conflict == nil else { throw NestExpenseSyncError.pendingWrite }
        var next = state; next.local = try ledger.validated()
        try commit(next)
    }
    private func incorporate(_ snapshot: NestExpenseCloudSnapshot) throws {
        let remote = try snapshot.checked(family: state.family)
        let base = state.base
        guard remote.revision >= (base?.revision ?? 0) else { throw NestExpenseSyncError.invalidRevision }
        if let base, remote.revision == base.revision {
            guard base.ledger == remote.ledger else { throw NestExpenseSyncError.invalidReply }
            return
        }
        var next = state
        if base == nil && state.local != NestExpenseLedger() && remote.ledger != NestExpenseLedger() && state.local != remote.ledger {
            next.conflict = remote
        } else {
            do {
                let common = base?.ledger ?? NestExpenseLedger()
                if state.local == common { next.local = remote.ledger }
                else if remote.ledger == common { /* retain local */ }
                else if state.local == remote.ledger { /* already converged */ }
                else { next.local = try NestExpenseLedger.merge(base: common, local: state.local, remote: remote.ledger) }
                next.base = remote; next.conflict = nil
            } catch {
                next.conflict = remote // Both versions retained durably for review.
            }
        }
        try commit(next)
    }
    /// Explicit sync cycle. Retry an unknown network outcome with the exact
    /// same nonce and payload; never regenerate a request until resolved.
    public func sync(using transport: any NestExpenseCloudTransport) async throws {
        guard !syncing else { throw NestExpenseSyncError.pendingWrite }
        guard state.conflict == nil else { return }
        syncing = true; defer { syncing = false }
        if state.pending == nil {
            let remote = try await transport.read(family: state.family)
            try incorporate(remote)
            guard state.conflict == nil, let base = state.base, state.local != base.ledger else { return }
            var next = state
            next.pending = try .init(family: state.family, base: base.revision, ledger: state.local)
            try commit(next) // Persist BEFORE network.
        }
        guard let pending = state.pending else { return }
        let reply = try await transport.write(pending)
        switch reply {
        case .accepted(let revision):
            guard revision == pending.base + 1 else { throw NestExpenseSyncError.invalidReply }
            var next = state
            next.base = try .init(family: state.family, revision: revision, ledger: pending.ledger)
            next.pending = nil
            try commit(next) // Later local edits remain dirty.
        case .conflict(let snapshot):
            let remote = try snapshot.checked(family: state.family)
            guard remote.revision > pending.base else { throw NestExpenseSyncError.invalidRevision }
            // Clear pending and merge in ONE atomic transition.
            var next = state; next.pending = nil
            do {
                guard let base = state.base else { throw NestExpenseSyncError.invalidReply }
                if state.local == remote.ledger { next.local = remote.ledger }
                else { next.local = try NestExpenseLedger.merge(base: base.ledger, local: state.local, remote: remote.ledger) }
                next.base = remote
            } catch { next.conflict = remote }
            try commit(next)
        }
    }
    /// Explicit reviewed choice; caller can construct a validated manual merge.
    /// Keep both versions in the journal until the caller exports a backup.
    public func resolve(reviewed: NestExpenseCloudSnapshot, reviewedLocal: NestExpenseLedger,
                        chosen: NestExpenseLedger) throws {
        guard !syncing, state.pending == nil, state.conflict == reviewed, state.local == reviewedLocal
        else { throw NestExpenseSyncError.concurrentEdit }
        var next = state
        next.local = try chosen.validated()
        next.base = reviewed; next.conflict = nil
        // Save an immutable pre-resolution recovery copy before changing state.
        let recovery = file.deletingLastPathComponent().appendingPathComponent("expense-conflict-" + UUID().uuidString + ".json")
        try JSONEncoder().encode(state).write(to: recovery, options: .atomic)
        try commit(next)
    }
}
