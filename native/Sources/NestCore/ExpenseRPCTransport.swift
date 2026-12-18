import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum NestExpenseRPCError: Error, Equatable, Sendable {
    case invalidEndpoint, unauthorized, http(Int), invalidResponse
}

/// Explicit session injection, no persisted tokens. The caller owns auth
/// lifecycle and must invalidate this transport at logout/account change.
public actor NestExpenseRPCTransport: NestExpenseCloudTransport {
    private let endpoint: URL
    private let publicKey: String
    private let family: UUID
    private let account: UUID
    private var token: String?
    private var generation = UUID()
    public init(project: URL, publicKey: String, family: UUID, account: UUID, session: NestSession) throws {
        guard let parts = URLComponents(url: project, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host != nil,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/", !publicKey.isEmpty
        else { throw NestExpenseRPCError.invalidEndpoint }
        guard let id = session.user?.id, UUID(uuidString: id) == account, !session.accessToken.isEmpty
        else { throw NestExpenseRPCError.unauthorized }
        endpoint = project.appendingPathComponent("rest/v1/rpc", isDirectory: true)
        self.publicKey = publicKey; self.family = family; self.account = account
        token = session.accessToken
    }
    public func installRenewal(_ session: NestSession) throws {
        guard token != nil, let id = session.user?.id, UUID(uuidString: id) == account, !session.accessToken.isEmpty
        else { invalidate(); throw NestExpenseRPCError.unauthorized }
        generation = UUID(); token = session.accessToken
    }
    public func invalidate() { generation = UUID(); token = nil }
    private func rpc(_ name: String, body: Data) async throws -> Data {
        guard let token else { throw NestExpenseRPCError.unauthorized }
        let current = generation
        var request = URLRequest(url: endpoint.appendingPathComponent(name))
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue(publicKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        // Do not use persistent cookie/cache storage for financial responses.
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let client = URLSession(configuration: config, delegate: NestExpenseNoRedirect(), delegateQueue: nil)
        defer { client.finishTasksAndInvalidate() }
        let (data, response) = try await client.data(for: request)
        guard generation == current else { throw NestExpenseRPCError.unauthorized }
        guard let http = response as? HTTPURLResponse, http.url?.host == endpoint.host, http.url?.scheme == "https" else { throw NestExpenseRPCError.invalidResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw NestExpenseRPCError.unauthorized }
        guard (200..<300).contains(http.statusCode) else { throw NestExpenseRPCError.http(http.statusCode) }
        guard data.count <= 40_000_000 else { throw NestExpenseLedgerError.sizeLimit }
        return data
    }
    public func readCategoryLayouts() async throws -> [NestCategoryLayout] {
        let data = try await rpc("nest_category_layout_read_v1", body: JSONEncoder().encode(["p_family": family]))
        let values = try JSONDecoder().decode([NestCategoryLayout].self, from: data)
        guard Set(values.map(\.space)).count == values.count else { throw NestCloudError.duplicateIDs }
        for value in values { try value.validate() }
        return values
    }

    public func writeCategoryLayout(_ layout: NestCategoryLayout) async throws -> NestCategoryLayout {
        try layout.validate()
        guard layout.revision < Int.max else { throw NestCloudError.invalidResponse }
        let categories = try JSONSerialization.jsonObject(with: JSONEncoder().encode(layout.categories))
        let body = try JSONSerialization.data(withJSONObject: [
            "p_family": family.uuidString.lowercased(), "p_space": layout.space,
            "p_base": layout.revision, "p_categories": categories
        ])
        let data = try await rpc("nest_category_layout_write_v1", body: body)
        let revision = try JSONDecoder().decode(Int.self, from: data)
        guard revision == layout.revision + 1 else { throw NestCloudError.invalidResponse }
        return NestCategoryLayout(space: layout.space, revision: revision, categories: layout.categories)
    }

    public func readAvailability() async throws -> [NestAvailabilityRecord] {
        let body = try JSONEncoder().encode(["p_family": family])
        let data = try await rpc("nest_availability_read_v1", body: body)
        let records = try JSONDecoder().decode([NestAvailabilityRecord].self, from: data)
        guard Set(records.map(\.id)).count == records.count else { throw NestExpenseRPCError.invalidResponse }
        for record in records {
            guard record.revision > 0 else { throw NestExpenseRPCError.invalidResponse }
            try record.block.validate()
        }
        return records
    }

    public func writeAvailability(id: UUID, base: Int, block: NestBusyBlock?) async throws -> Int {
        guard base >= 0, base < Int.max else { throw NestExpenseRPCError.invalidResponse }
        var value: Any = NSNull()
        if let block {
            guard block.ownerID == account, block.id == id else { throw NestExpenseRPCError.unauthorized }
            try block.validate()
            value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(block))
        } else if base == 0 { throw NestExpenseRPCError.invalidResponse }
        let body = try JSONSerialization.data(withJSONObject: [
            "p_family": family.uuidString.lowercased(), "p_id": id.uuidString.lowercased(),
            "p_base": base, "p_block": value
        ])
        let data = try await rpc("nest_availability_write_v1", body: body)
        let revision = try JSONDecoder().decode(Int.self, from: data)
        guard revision == base + 1 else { throw NestExpenseRPCError.invalidResponse }
        return revision
    }

    public func read(family: UUID) async throws -> NestExpenseCloudSnapshot {
        guard family == self.family else { throw NestExpenseSyncError.scopeMismatch }
        let body = try JSONEncoder().encode(["p_family": family])
        let data = try await rpc("nest_expense_read_v1", body: body)
        return try JSONDecoder().decode(NestExpenseCloudSnapshot.self, from: data).checked(family: family)
    }
    public func write(_ request: NestExpenseCloudWrite) async throws -> NestExpenseCloudReply {
        guard request.family == family else { throw NestExpenseSyncError.scopeMismatch }
        let data = try await rpc("nest_expense_write_v1", body: request.rpcBody())
        struct Reply: Decodable {
            let conflict: Bool
            let revision: Int64?
            let snapshot: NestExpenseCloudSnapshot?
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        if reply.conflict {
            guard let snapshot = reply.snapshot, reply.revision == nil, snapshot.revision > request.base
            else { throw NestExpenseSyncError.invalidReply }
            return .conflict(try snapshot.checked(family: family))
        }
        guard let revision = reply.revision, reply.snapshot == nil, revision == request.base + 1
        else { throw NestExpenseSyncError.invalidReply }
        return .accepted(revision)
    }
}
public extension NestExpenseCloudWrite {
    /// Set encoding order is not stable across process launches. Canonicalize
    /// set arrays so nonce replay uses the same JSONB payload after restart.
    func rpcBody() throws -> Data {
        _ = try NestExpenseCloudWrite(family: family, base: base, nonce: nonce, ledger: ledger)
        let raw = try JSONEncoder().encode(ledger)
        guard var object = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
        else { throw NestExpenseRPCError.invalidResponse }
        for key in ["skipped","deleted","favoriteIDs"] {
            if let items = object[key] as? [String] { object[key] = items.sorted() }
        }
        let stable = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard stable.count <= 24_000_000 else { throw NestExpenseLedgerError.sizeLimit }
        let body: [String: Any] = ["p_family": family.uuidString.lowercased(), "p_base": base,
                                   "p_nonce": nonce.uuidString.lowercased(), "p_ledger": object]
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }
}
