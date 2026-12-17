import Foundation

/// Prepared adapter for the inspected v1 RPCs. Deliberately internal and not
/// constructed by the app yet. Family membership is checked by Supabase on
/// every RPC, but the v1 RPCs do not expose or pin the family ID. Before live
/// durable writes, confirm a stable household binding (or use scoped RPCs).
/// The same persisted nonce and raw payload are always reused on retry.
public actor NestPreparedCloudTransport: NestWorkspaceTransport {
    private let cloud: NestCloud
    private let identity: NestAccountIdentity
    private var stored: NestStoredSession?
    private var generation = UUID()

    init(cloud: NestCloud, identity: NestAccountIdentity, stored: NestStoredSession) throws {
        guard cloud.matchesProject(identity), identity.matchesRenewal(stored.session),
              stored.expiresAt.timeIntervalSinceReferenceDate.isFinite else {
            throw NestCloudError.unauthorized
        }
        self.cloud = cloud
        self.identity = identity
        self.stored = stored
    }

    /// The app may construct only a family-pinned transport. The legacy
    /// initializer remains internal for protocol regression tests.
    public static func scoped(cloud: NestCloud, identity: NestAccountIdentity, stored: NestStoredSession) throws -> NestPreparedCloudTransport {
        guard identity.familyID != nil else { throw NestCloudError.unauthorized }
        return try NestPreparedCloudTransport(cloud: cloud, identity: identity, stored: stored)
    }

    /// Caller persists rotated credentials before installing them here.
    /// Never adopt a different user or resurrect an invalidated transport.
    public func installRenewedSession(_ next: NestStoredSession) throws {
        guard stored != nil, identity.matchesRenewal(next.session),
              next.expiresAt.timeIntervalSinceReferenceDate.isFinite else {
            throw NestCloudError.sessionRejected
        }
        stored = next
        generation = UUID()
    }

    public func invalidate() {
        stored = nil
        generation = UUID()
    }

    private func authorized() throws -> (String, UUID) {
        try Task.checkCancellation()
        guard let stored, identity.matchesRenewal(stored.session),
              !stored.needsRefresh() else { throw NestCloudError.unauthorized }
        return (stored.session.accessToken, generation)
    }

    private func verify(_ expected: UUID) throws {
        try Task.checkCancellation()
        guard stored != nil, generation == expected else { throw CancellationError() }
    }

    public func readRaw() async throws -> Data {
        let (token, stamp) = try authorized()
        let data: Data
        if let family = identity.familyID { data = try await cloud.readScoped(family: family, token: token) }
        else { data = try await cloud.readRaw(token: token) }
        try verify(stamp)
        return data
    }

    public func send(_ request: NestWriteRequest) async throws -> Data {
        let (token, stamp) = try authorized()
        let data: Data
        if let family = identity.familyID { data = try await cloud.writeScoped(request, family: family, token: token) }
        else { data = try await cloud.writeRaw(request, token: token) }
        try verify(stamp)
        return data
    }
}
