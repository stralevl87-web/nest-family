#if DEBUG
import Foundation
import NestCore

/// In-process simulated server, never contacts Supabase or the internet.
/// Mirrors deployed last-nonce-per-record semantics. An intervening write
/// replaces the receipt, so a late replay becomes a revision conflict.
actor DemoSyncServer: NestWorkspaceTransport {
    private var records: [String: NestEditableRecord] = [:]
    private var receipts: [String: (nonce: UUID, body: Data, reply: Data)] = [:]
    private var loseNext = false
    private var available = true

    func setAvailable(_ value: Bool) { available = value }
    func loseNextReply() { loseNext = true }

    func readRaw() async throws -> Data {
        guard available else { throw URLError(.notConnectedToInternet) }
        let sorted = records.values.sorted { $0.row.id < $1.row.id }
        var result = Data([91])
        for (index, record) in sorted.enumerated() {
            if index > 0 { result.append(44) }
            result.append(Data("{\"id\":".utf8))
            result.append(try JSONEncoder().encode(record.row.id))
            result.append(Data(",\"rev\":\(record.baseRevision),\"data\":".utf8))
            result.append(record.payload)
            result.append(125)
        }
        result.append(93)
        return result
    }

    func send(_ request: NestWriteRequest) async throws -> Data {
        guard available else { throw URLError(.notConnectedToInternet) }
        let body = try request.rpcBody()
        if let receipt = receipts[request.id], receipt.nonce == request.nonce {
            guard receipt.body == body else { throw NestCloudError.invalidResponse }
            return receipt.reply
        }
        let current = records[request.id]
        let base = current?.baseRevision ?? 0
        if request.base != base {
            return Data("{\"conflict\":true,\"rev\":\(base),\"item\":".utf8)
                + (current?.payload ?? Data("null".utf8)) + Data([125])
        }
        let revision = base + 1
        records[request.id] = try NestEditableRecord(id: request.id, revision: revision, payload: request.originalPayload)
        let reply = Data("{\"conflict\":false,\"rev\":\(revision)}".utf8)
        receipts[request.id] = (request.nonce, body, reply)
        if loseNext {
            loseNext = false
            throw URLError(.networkConnectionLost)
        }
        return reply
    }
}
#endif
