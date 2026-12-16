import Foundation

/// Construct only from a successful HTTPS auth response for this project,
/// or a previously verified session from private device storage.
/// Never derive the workspace identity from email or an unverified JWT.
public struct NestAccountIdentity: Equatable, Sendable {
    public let projectHost: String
    public let userID: UUID

    public init(project: String, authenticatedSession: NestSession) throws {
        guard authenticatedSession.valid,
              let id = authenticatedSession.user.flatMap({ UUID(uuidString: $0.id) }),
              let components = URLComponents(string: project),
              components.scheme == "https",
              let host = components.host,
              host.range(of: "^[a-z0-9-]+\\.supabase\\.co$", options: .regularExpression) != nil,
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/"
        else { throw NestCloudError.invalidResponse }
        projectHost = host
        userID = id
    }

    public func matchesRenewal(_ session: NestSession) -> Bool {
        session.valid && session.user.flatMap { UUID(uuidString: $0.id) } == userID
    }

    /// Separate namespace for each project AND authenticated user.
    /// Root must be a private app-owned location.
    public func directory(in root: URL) -> URL {
        root.appendingPathComponent("NestAccountsV1", isDirectory: true)
            .appendingPathComponent(projectHost, isDirectory: true)
            .appendingPathComponent(userID.uuidString.lowercased(), isDirectory: true)
    }
}

/// One local workspace per active authenticated identity. The app must release
/// it on logout and discard late UI results using its session generation guard.
/// No credentials or network requests are stored or made here.
public actor NestLocalWorkspace {
    private let identity: NestAccountIdentity
    private let snapshots: NestEditableSnapshotFile
    private let outbox: NestOutboxFile
    private var busy = false

    public init(root: URL, identity: NestAccountIdentity) {
        self.identity = identity
        let directory = identity.directory(in: root)
        snapshots = NestEditableSnapshotFile(directory: directory, scope: identity.userID)
        outbox = NestOutboxFile(directory: directory, scope: identity.userID)
    }

    private func visible() async throws -> [NestVisibleRecord] {
        let snapshot = try await snapshots.load()
        let queue = try await outbox.load()
        return try NestOfflineProjection.rows(scope: identity.userID, snapshot: snapshot, queue: queue)
    }

    public func restore() async throws -> [NestVisibleRecord] {
        guard !busy else { throw NestCloudError.invalidResponse }
        busy = true
        defer { busy = false }
        return try await visible()
    }

    /// Inject a validated read response; no live transport here.
    public func acceptRead(_ data: Data, fetchedAt: Date = Date()) async throws -> [NestVisibleRecord] {
        guard !busy else { throw NestCloudError.invalidResponse }
        busy = true
        defer { busy = false }
        let snapshot = try NestEditableSnapshot(scope: identity.userID, fetchedAt: fetchedAt, rawRead: data)
        try await snapshots.save(snapshot)
        try await outbox.confirmSavedRead(from: snapshots)
        return try await visible()
    }

    /// Save only against the exact record the editor opened. Stale views,
    /// conflict rows and unconfirmed receipts require reload/review first.
    public func saveEdit(of selected: NestVisibleRecord, title: String, notes: String) async throws -> [NestVisibleRecord] {
        guard !busy else { throw NestCloudError.invalidResponse }
        busy = true
        defer { busy = false }
        let rows = try await visible()
        guard let current = rows.first(where: { $0.id == selected.id }),
              current.status == .cloudCopy || current.status == .pending,
              current.localNonce == selected.localNonce,
              current.record.row.rev == selected.record.row.rev,
              current.record.payload == selected.record.payload
        else { throw NestCloudError.invalidResponse }
        let request = try current.record.edit(title: title, notes: notes)
        if let nonce = current.localNonce {
            try await outbox.stageEdit(request, expectedNonce: nonce)
        } else {
            try await outbox.enqueue(request)
        }
        return try await visible()
    }
}
