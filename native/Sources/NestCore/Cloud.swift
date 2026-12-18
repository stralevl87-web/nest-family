import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum NestCloudError: LocalizedError {
    case invalidConfig, unauthorized, sessionRejected, invalidResponse, http(Int), duplicateIDs
    public var errorDescription: String? {
        switch self {
        case .invalidConfig: return "Неверный адрес проекта или публичный ключ."
        case .unauthorized: return "Сервер не подтвердил доступ. Повторите попытку или войдите снова."
        case .sessionRejected: return "Сеанс завершён. Войдите снова."
        case .invalidResponse: return "Некорректный ответ сервера."
        case .http(let code): return "Ошибка сервера (HTTP \(code))."
        case .duplicateIDs: return "Повторяющиеся ID в ответе сервера."
        }
    }
}
public struct NestSession: Codable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresIn: Int
    public struct User: Codable, Sendable { public let id: String }
    // Optional for older stored sessions. Never guess an identity from email
    // or from an unverified token when selecting a writable workspace.
    public let user: User?
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in", user
    }
    public var valid: Bool {
        !accessToken.isEmpty && !refreshToken.isEmpty && expiresIn > 0 && expiresIn <= 604800
    }
}
public struct NestStoredSession: Codable, Sendable {
    public let session: NestSession
    public let expiresAt: Date
    // Optional for compatibility with the preceding Keychain format.
    public let cacheScope: UUID?
    // Only recorded after the server confirms the family for this account.
    // Optional fields preserve compatibility with existing Keychain sessions.
    public let verifiedFamilyID: UUID?
    public let familyVerifiedAt: Date?

    public init(session: NestSession, receivedAt: Date = Date(), cacheScope: UUID = UUID()) {
        self.session = session
        self.cacheScope = cacheScope
        self.expiresAt = receivedAt.addingTimeInterval(Double(session.expiresIn))
        verifiedFamilyID = nil; familyVerifiedAt = nil
    }

    private init(session: NestSession, expiresAt: Date, cacheScope: UUID?,
                 verifiedFamilyID: UUID?, familyVerifiedAt: Date?) {
        self.session = session; self.expiresAt = expiresAt; self.cacheScope = cacheScope
        self.verifiedFamilyID = verifiedFamilyID; self.familyVerifiedAt = familyVerifiedAt
    }

    public func markingVerifiedFamily(_ id: UUID, now: Date = Date()) -> Self {
        Self(session: session, expiresAt: expiresAt, cacheScope: cacheScope,
             verifiedFamilyID: id, familyVerifiedAt: now)
    }

    public func renewed(with next: NestSession, now: Date = Date()) throws -> Self {
        guard next.valid, let old = session.user.flatMap({ UUID(uuidString: $0.id) }),
              next.user.flatMap({ UUID(uuidString: $0.id) }) == old
        else { throw NestCloudError.sessionRejected }
        return Self(session: next, expiresAt: now.addingTimeInterval(Double(next.expiresIn)),
                    cacheScope: cacheScope, verifiedFamilyID: verifiedFamilyID, familyVerifiedAt: familyVerifiedAt)
    }

    /// Local-only access for a bounded period after a verified online login.
    /// All network requests still require a fresh server membership check.
    public func offlineFamily(now: Date = Date()) -> UUID? {
        guard session.valid, session.user.flatMap({ UUID(uuidString: $0.id) }) != nil,
              let familyVerifiedAt, let verifiedFamilyID else { return nil }
        let age = now.timeIntervalSince(familyVerifiedAt)
        return age.isFinite && age >= 0 && age <= 7 * 24 * 3600 ? verifiedFamilyID : nil
    }

    public func needsRefresh(now: Date = Date()) -> Bool {
        expiresAt.timeIntervalSince(now) <= 60
    }
}
public struct NestCloud: Sendable {
    private let root: URL
    private let key: String
    private let session: URLSession
    public init(project: String, publicKey: String, session: URLSession = .shared) throws {
        guard let c = URLComponents(string: project), c.scheme == "https", let h = c.host, h.range(of: "^[a-z0-9-]+\\.supabase\\.co$", options: .regularExpression) != nil, c.user == nil, c.password == nil, c.port == nil, c.query == nil, c.fragment == nil, c.path.isEmpty || c.path == "/", let url = c.url, publicKey.hasPrefix("sb_publishable_") else { throw NestCloudError.invalidConfig }
        root = url; key = publicKey; self.session = session
    }
    static func isRejectedRefresh(status: Int, data: Data) -> Bool {
        guard (400...499).contains(status), status != 429,
              let json = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            // Supabase may also return a numeric "code", so inspect only the
            // specific machine-readable error field in mixed JSON below.
            guard (400...499).contains(status), status != 429,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return false }
            return rejectedRefreshCodes.contains(object["error_code"] as? String ?? object["code"] as? String ?? "")
        }
        return rejectedRefreshCodes.contains(json["error_code"] ?? json["code"] ?? "")
    }
    private static let rejectedRefreshCodes: Set<String> = [
        "refresh_token_not_found", "refresh_token_already_used",
        "session_not_found", "session_expired", "user_not_found", "user_banned"
    ]
    private func request(path: String, body: [String:String], token: String? = nil) async throws -> Data {
        try await request(path: path, rawBody: JSONEncoder().encode(body), token: token)
    }

    private func request(path: String, rawBody: Data, token: String? = nil) async throws -> Data {
        guard let url = URL(string: path, relativeTo: root)?.absoluteURL else { throw NestCloudError.invalidConfig }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.httpMethod = "POST"; r.setValue(key, forHTTPHeaderField: "apikey"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        r.httpBody = rawBody
        let (data, response) = try await session.data(for: r)
        guard let http = response as? HTTPURLResponse, http.url?.scheme == root.scheme, http.url?.host == root.host else { throw NestCloudError.invalidResponse }
        if path == "/auth/v1/token?grant_type=refresh_token", Self.isRejectedRefresh(status: http.statusCode, data: data) { throw NestCloudError.sessionRejected }
        if http.statusCode == 401 || http.statusCode == 403 { throw NestCloudError.unauthorized }
        guard (200...299).contains(http.statusCode) else { throw NestCloudError.http(http.statusCode) }
        return data
    }
    public func signIn(email: String, password: String) async throws -> NestSession {
        let s = try JSONDecoder().decode(NestSession.self, from: await request(path: "/auth/v1/token?grant_type=password", body: ["email":email,"password":password]))
        guard s.valid else { throw NestCloudError.invalidResponse }
        return s
    }
    public func refresh(refreshToken: String) async throws -> NestSession {
        guard !refreshToken.isEmpty else { throw NestCloudError.unauthorized }
        let s = try JSONDecoder().decode(NestSession.self, from: await request(path: "/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": refreshToken]))
        guard s.valid else { throw NestCloudError.invalidResponse }
        return s
    }
    /// Validated full read for future editable workspace. No write endpoint.
    public func readRaw(token: String) async throws -> Data {
        guard !token.isEmpty else { throw NestCloudError.unauthorized }
        let data = try await request(path: "/rest/v1/rpc/nest_read", body: [:], token: token)
        _ = try NestEditableRecord.decodeRead(data)
        return data
    }

    /// Internal adapter for the inspected deployed RPC contract. Not invoked
    /// by the production app until the account/household integration is reviewed.
    func writeRaw(_ operation: NestWriteRequest, token: String) async throws -> Data {
        guard !token.isEmpty, operation.id == operation.id.lowercased(),
              Int64(operation.base) < 9_007_199_254_740_991 else { throw NestCloudError.invalidResponse }
        let record = try NestEditableRecord(id: operation.id, revision: operation.base, payload: operation.originalPayload)
        guard record.row.data.title.trimmingCharacters(in: .whitespacesAndNewlines).count <= 180 else {
            throw NestCloudError.invalidResponse
        }
        let data = try await request(path: "/rest/v1/rpc/nest_write", rawBody: operation.rpcBody(), token: token)
        _ = try NestWriteResult.decode(data, for: operation)
        return data
    }

    /// Obtain scope using the authenticated server, never an ID supplied by UI.
    public func familyScope(token: String) async throws -> UUID {
        guard !token.isEmpty else { throw NestCloudError.unauthorized }
        let raw = try await request(path: "/rest/v1/rpc/nest_native_scope", body: [:], token: token)
        return try JSONDecoder().decode(UUID.self, from: raw)
    }

    /// The isolated test backend advertises its marker before any password is sent.
    public func verifyExpenseTestProject() async throws {
        let raw = try await request(path: "/rest/v1/rpc/nest_expense_test_marker_v1", body: [:])
        guard try JSONDecoder().decode(String.self, from: raw) == "nest-expense-existing-v1"
        else { throw NestCloudError.invalidConfig }
    }
    public func expenseTestScope(token: String) async throws -> UUID {
        guard !token.isEmpty else { throw NestCloudError.unauthorized }
        let raw = try await request(path: "/rest/v1/rpc/nest_expense_test_scope_v1", body: [:], token: token)
        return try JSONDecoder().decode(UUID.self, from: raw)
    }

    public func readScoped(family: UUID, token: String) async throws -> Data {
        guard !token.isEmpty else { throw NestCloudError.unauthorized }
        let raw = try await request(path: "/rest/v1/rpc/nest_native_read",
            body: ["p_family": family.uuidString.lowercased()], token: token)
        _ = try NestEditableRecord.decodeRead(raw)
        return raw
    }

    // Not exposed to app code until the live write gate is deliberately enabled.
    func writeScoped(_ operation: NestWriteRequest, family: UUID, token: String) async throws -> Data {
        guard !token.isEmpty, operation.id == operation.id.lowercased(),
              Int64(operation.base) < 9_007_199_254_740_991 else { throw NestCloudError.invalidResponse }
        let record = try NestEditableRecord(id: operation.id, revision: operation.base, payload: operation.originalPayload)
        guard record.row.data.title.trimmingCharacters(in: .whitespacesAndNewlines).count <= 180 else {
            throw NestCloudError.invalidResponse
        }
        var body = try operation.rpcBody()
        guard body.last == 125 else { throw NestCloudError.invalidResponse }
        body.removeLast()
        body.append(Data(",\"p_family\":".utf8))
        body.append(try JSONEncoder().encode(family.uuidString.lowercased()))
        body.append(125)
        let raw = try await request(path: "/rest/v1/rpc/nest_native_write", rawBody: body, token: token)
        _ = try NestWriteResult.decode(raw, for: operation)
        return raw
    }

    func matchesProject(_ identity: NestAccountIdentity) -> Bool { root.host == identity.projectHost }

    public func read(token: String) async throws -> [NestRow] {
        let rows = try JSONDecoder().decode([NestRow].self, from: await request(path: "/rest/v1/rpc/nest_read", body: [:], token: token))
        guard rows.allSatisfy({ $0.valid }) else { throw NestCloudError.invalidResponse }
        guard Set(rows.map(\.id)).count == rows.count else { throw NestCloudError.duplicateIDs }
        return rows
    }
}
