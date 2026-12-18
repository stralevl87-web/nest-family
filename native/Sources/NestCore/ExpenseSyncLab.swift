import Foundation

/// Offline-only synthetic service. Never uses a network, account credentials
/// or the real family database. The persisted receipts exercise restart/retry.
public actor NestExpenseSyncLab: NestExpenseCloudTransport {
    public static let family = UUID(uuidString: "00000000-0000-4000-8000-00000000e501")!
    public static let account = UUID(uuidString: "00000000-0000-4000-8000-00000000e502")!
    private struct Server: Codable {
        var revision: Int64 = 0
        var ledger = NestExpenseLedger()
        var receipts: [String: NestExpenseCloudWrite] = [:]
    }
    private let file: URL
    private var server: Server
    private var online = true
    private var loseReply = false
    public init(root: URL) throws {
        file = root.appendingPathComponent("synthetic-cloud.json")
        if FileManager.default.fileExists(atPath: file.path) {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard size <= 32_000_000 else { throw NestExpenseLedgerError.sizeLimit }
            let loaded = try JSONDecoder().decode(Server.self, from: Data(contentsOf: file))
            _ = try NestExpenseCloudSnapshot(family: Self.family, revision: loaded.revision, ledger: loaded.ledger)
            server = loaded
        } else { server = Server() }
    }
    private func commit(_ next: Server) throws {
        let data = try JSONEncoder().encode(next)
        guard data.count <= 32_000_000, next.receipts.count <= 500 else { throw NestExpenseLedgerError.sizeLimit }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        server = next
    }
    public func setOnline(_ value: Bool) { online = value }
    public func dropNextAcknowledgement() { loseReply = true }
    private func snapshot() throws -> NestExpenseCloudSnapshot {
        try .init(family: Self.family, revision: server.revision, ledger: server.ledger)
    }
    public func read(family: UUID) async throws -> NestExpenseCloudSnapshot {
        guard family == Self.family else { throw NestExpenseSyncError.scopeMismatch }
        guard online else { throw URLError(.notConnectedToInternet) }
        return try snapshot()
    }
    public func write(_ request: NestExpenseCloudWrite) async throws -> NestExpenseCloudReply {
        guard request.family == Self.family else { throw NestExpenseSyncError.scopeMismatch }
        guard online else { throw URLError(.notConnectedToInternet) }
        let key = request.nonce.uuidString
        if let prior = server.receipts[key] {
            guard prior == request else { throw NestExpenseSyncError.invalidReply }
            return .accepted(prior.base + 1)
        }
        guard request.base == server.revision else { return .conflict(try snapshot()) }
        var next = server
        next.ledger = try request.ledger.validated()
        next.revision += 1
        next.receipts[key] = request
        try commit(next)
        if loseReply { loseReply = false; throw URLError(.networkConnectionLost) }
        return .accepted(next.revision)
    }
    /// Remote peer can change the synthetic server even while this client is offline.
    public func peerAdd(day: String) async throws {
        let before = server.revision
        let editor = try NestExpenseStore(transient: server.ledger)
        try await editor.add(NestExpense(day: day, minor: 777, currency: "BYN", category: "food", note: "Тест · другое устройство"))
        let ledger = await editor.snapshot()
        guard before == server.revision else { throw NestExpenseSyncError.concurrentEdit }
        var next = server; next.ledger = ledger; next.revision += 1
        try commit(next)
    }
    public func peerEdit(id: UUID) async throws {
        let before = server.revision
        guard let row = server.ledger.active.first(where: { $0.id == id && $0.minor > 0 && $0.recurringKey == nil && $0.refundOf == nil }),
              row.minor <= 9_007_199_254_740_891 else { throw NestExpenseLedgerError.missing }
        let editor = try NestExpenseStore(transient: server.ledger)
        try await editor.edit(NestExpense(id: row.id, day: row.day, minor: row.minor + 100,
            currency: row.currency, category: row.category, owner: row.owner, payer: row.payer,
            note: row.note, exceptional: row.exceptional))
        let ledger = await editor.snapshot()
        guard before == server.revision else { throw NestExpenseSyncError.concurrentEdit }
        var next = server; next.ledger = ledger; next.revision += 1
        try commit(next)
    }
}
