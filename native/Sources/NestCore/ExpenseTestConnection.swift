import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class NestExpenseNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Pinned to the existing NEST Supabase project; requires expense migration marker.
/// No tokens or passwords persisted; renew only for the same account and scope.
public actor NestExpenseTestConnection: NestExpenseCloudTransport {
    public nonisolated let family: UUID
    public nonisolated let account: UUID
    public nonisolated let projectHost: String
    private let cloud: NestCloud
    private let transport: NestExpenseRPCTransport
    private let client: URLSession
    private var session: NestStoredSession?
    private var generation = UUID()
    private var checking = false
    private init(projectHost: String, family: UUID, account: UUID, cloud: NestCloud,
                 transport: NestExpenseRPCTransport, session: NestStoredSession, client: URLSession) {
        self.projectHost = projectHost; self.family = family; self.account = account
        self.cloud = cloud; self.transport = transport; self.session = session; self.client = client
    }
    public static func checkedProject(_ project: String) throws -> URL {
        guard let c = URLComponents(string: project), c.scheme == "https", let h = c.host,
              h.range(of: "^[a-z0-9-]+\\.supabase\\.co$", options: .regularExpression) != nil,
              h == "hpwdogwajcpoirekmnep.supabase.co",
              c.user == nil, c.password == nil, c.port == nil, c.query == nil, c.fragment == nil,
              c.path.isEmpty || c.path == "/", let url = c.url
        else { throw NestCloudError.invalidConfig }
        return url
    }
    public static func connect(project: String, publicKey: String, email: String, password: String) async throws -> NestExpenseTestConnection {
        let url = try checkedProject(project)
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let client = URLSession(configuration: config, delegate: NestExpenseNoRedirect(), delegateQueue: nil)
        do {
            let cloud = try NestCloud(project: url.absoluteString, publicKey: publicKey, session: client)
            try await cloud.verifyExpenseTestProject()
            let auth = try await cloud.signIn(email: email, password: password)
            guard let id = auth.user?.id, let account = UUID(uuidString: id), let host = url.host else { throw NestCloudError.unauthorized }
            let family = try await cloud.expenseTestScope(token: auth.accessToken)
            let transport = try NestExpenseRPCTransport(project: url, publicKey: publicKey, family: family, account: account, session: auth)
            return NestExpenseTestConnection(projectHost: host, family: family, account: account,
                cloud: cloud, transport: transport, session: NestStoredSession(session: auth), client: client)
        } catch {
            client.invalidateAndCancel()
            throw error
        }
    }
    private func checkScope() async throws {
        guard !checking, let session else { throw NestCloudError.sessionRejected }
        checking = true; defer { checking = false }
        let g = generation
        var active = session
        do {
            if active.needsRefresh() {
                let next = try await cloud.refresh(refreshToken: active.session.refreshToken)
                guard generation == g, let id = next.user?.id, UUID(uuidString: id) == account
                else { throw NestCloudError.sessionRejected }
                active = NestStoredSession(session: next)
                try await transport.installRenewal(next)
                guard generation == g else { throw NestCloudError.sessionRejected }
                self.session = active
            }
            let scope = try await cloud.expenseTestScope(token: active.session.accessToken)
            guard generation == g, scope == family else { throw NestCloudError.unauthorized }
        } catch NestCloudError.sessionRejected {
            await close()
            throw NestCloudError.sessionRejected
        } catch NestCloudError.unauthorized {
            await close()
            throw NestCloudError.unauthorized
        }
    }
    public func read(family: UUID) async throws -> NestExpenseCloudSnapshot {
        guard self.family == family else { throw NestExpenseSyncError.scopeMismatch }
        try await checkScope()
        let g = generation
        let snapshot = try await transport.read(family: family)
        guard generation == g, session != nil else { throw NestCloudError.sessionRejected }
        return snapshot
    }
    public func write(_ request: NestExpenseCloudWrite) async throws -> NestExpenseCloudReply {
        guard request.family == family else { throw NestExpenseSyncError.scopeMismatch }
        try await checkScope()
        let g = generation
        let reply = try await transport.write(request)
        guard generation == g, session != nil else { throw NestCloudError.sessionRejected }
        return reply
    }
    public func close() async {
        generation = UUID(); session = nil
        client.invalidateAndCancel()
        await transport.invalidate()
    }
}
