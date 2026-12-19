import Foundation

/// Construct only from a successful HTTPS auth response for this project,
/// or a previously verified session from private device storage.
/// Never derive the workspace identity from email or an unverified JWT.
public struct NestAccountIdentity: Equatable, Sendable {
    public let projectHost: String
    public let userID: UUID
    public let familyID: UUID?
    public var storageScope: UUID { familyID ?? userID }

    public init(project: String, authenticatedSession: NestSession, familyID: UUID? = nil) throws {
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
        self.familyID = familyID
    }

    public func matchesRenewal(_ session: NestSession) -> Bool {
        session.valid && session.user.flatMap { UUID(uuidString: $0.id) } == userID
    }

    /// Separate namespace for each project AND authenticated user.
    /// Root must be a private app-owned location.
    public func directory(in root: URL) -> URL {
        let account = root.appendingPathComponent("NestAccountsV1", isDirectory: true)
            .appendingPathComponent(projectHost, isDirectory: true)
            .appendingPathComponent(userID.uuidString.lowercased(), isDirectory: true)
        guard let familyID else { return account }
        return account.appendingPathComponent("families", isDirectory: true).appendingPathComponent(familyID.uuidString.lowercased(), isDirectory: true)
    }
}

/// One local workspace per active authenticated identity. The app must release
/// it on logout and discard late UI results using its session generation guard.
/// No credentials or concrete network endpoint are stored here. Sync uses an injected transport.
public actor NestLocalWorkspace {
    private let identity: NestAccountIdentity
    private let snapshots: NestEditableSnapshotFile
    private let outbox: NestOutboxFile
    private var busy = false
    private var syncing = false
    // Only used to recognize our own acknowledged write while an editor is still open.
    private var recentAcknowledged: [String: NestPendingWrite] = [:]
    private let coordinator: NestSyncCoordinator?
    private let cycleTransport: (any NestWorkspaceTransport)?

    public init(root: URL, identity: NestAccountIdentity, transport: (any NestWriteTransport)? = nil) {
        self.identity = identity
        let directory = identity.directory(in: root)
        snapshots = NestEditableSnapshotFile(directory: directory, scope: identity.storageScope)
        let queue = NestOutboxFile(directory: directory, scope: identity.storageScope)
        outbox = queue
        coordinator = transport.map { NestSyncCoordinator(outbox: queue, transport: $0) }
        cycleTransport = transport as? any NestWorkspaceTransport
    }

    /// Serialize only local storage/projection steps, never a network wait.
    private func lockLocal() async throws {
        while busy {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try Task.checkCancellation()
        busy = true
    }

    private func sameSelection(_ selected: NestVisibleRecord, _ current: NestVisibleRecord) -> Bool {
        guard selected.id == current.id, current.status != .reviewNeeded else { return false }
        if current.localNonce == selected.localNonce &&
           current.record.baseRevision == selected.record.baseRevision &&
           current.record.payload == selected.record.payload { return true }
        // A promoted local draft retains its nonce and exact payload.
        if let nonce = selected.localNonce, nonce == current.localNonce,
           current.record.payload == selected.record.payload,
           current.record.baseRevision >= selected.record.baseRevision { return true }
        // The server revision proves it is our own accepted write, not a
        // different device's edit. JSONB may reorder the returned keys.
        if let nonce = selected.localNonce, current.localNonce == nil,
           let receipt = recentAcknowledged[current.id],
           receipt.nonce == nonce, receipt.payload == selected.record.payload,
           receipt.base == current.record.baseRevision { return true }
        return false
    }

    private func visible() async throws -> [NestVisibleRecord] {
        let snapshot = try await snapshots.load()
        let queue = try await outbox.load()
        return try NestOfflineProjection.rows(scope: identity.storageScope, snapshot: snapshot, queue: queue)
    }

    public func restore() async throws -> [NestVisibleRecord] {
        try await lockLocal()
        defer { busy = false }
        return try await visible()
    }

    public func backup() async throws -> NestWorkspaceBackup {
        try await lockLocal()
        defer { busy = false }
        let snapshot = try await snapshots.load()
        let queue = try await outbox.load()
        return try NestWorkspaceBackup(identity: identity, snapshot: snapshot, outbox: queue)
    }

    /// Inject a validated read response; no live transport here.
    public func acceptRead(_ data: Data, fetchedAt: Date = Date()) async throws -> [NestVisibleRecord] {
        try await lockLocal()
        defer { busy = false }
        guard !syncing else { throw NestCloudError.invalidResponse }
        let snapshot = try NestEditableSnapshot(scope: identity.storageScope, fetchedAt: fetchedAt, rawRead: data)
        try await snapshots.save(snapshot)
        try await outbox.confirmSavedRead(from: snapshots)
        return try await visible()
    }

    /// Save only against the exact record the editor opened. Stale views,
    /// conflict rows and unconfirmed receipts require reload/review first.
    public func saveEdit(of selected: NestVisibleRecord, title: String, notes: String) async throws -> [NestVisibleRecord] {
        try await change(selected) { try $0.edit(title: title, notes: notes) }
    }

    public func createTask(type: String, fields: NestTaskFields, id: UUID = UUID(), location: NestSpaceLocation? = nil, folderID: String? = nil) async throws -> [NestVisibleRecord] {
        try await lockLocal()
        defer { busy = false }
        let existing = try await visible()
        var request = try fields.create(type: type, id: id)
        if let location {
            guard location.valid, NestFamilyContent.validParent(folderID, in: location, rows: existing) else { throw NestCloudError.invalidResponse }
            request = try NestWriteRequest(id: request.id, base: 0, payload: NestRawJSON.replacing(request.originalPayload, fields: [
                "nestSpace": try JSONEncoder().encode(location),
                "nestContent": try JSONEncoder().encode(NestFamilyContent(folderID: folderID))]))
        } else if folderID != nil { throw NestCloudError.invalidResponse }
        if let previous = existing.first(where: { $0.id == request.id }) {
            // If the app stopped after staging a new draft, never create a
            // second record when that same draft is reopened.
            var expected = fields
            expected.title = expected.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if type == "event" { expected.priority = "normal" } else { expected.end = "" }
            guard previous.record.row.data.type == type, previous.record.row.data.deleted != true,
                  try NestTaskFields(record: previous.record) == expected,
                  NestFamilySpaces.location(of: previous.record) == location,
                  NestFamilyContent(record: previous.record).folderID == folderID else { throw NestCloudError.invalidResponse }
            return existing
        }
        try await outbox.enqueue(request)
        return try await visible()
    }

    public func createList(title: String, parent: String? = nil, location: NestSpaceLocation? = nil, id: UUID = UUID()) async throws -> [NestVisibleRecord] {
        try await lockLocal()
        defer { busy = false }
        let rows = try await visible()
        if let parent {
            guard rows.contains(where: { $0.id == parent && $0.record.row.data.type == "list" &&
                $0.record.row.data.deleted != true && $0.status != .reviewNeeded &&
                NestFamilyContent(record: $0.record).kind == .checklist })
            else { throw NestCloudError.invalidResponse }
        }
        let request = try NestListFields.create(title: title, parent: parent, location: location, id: id)
        if let previous = rows.first(where: { $0.id == request.id }) {
            guard previous.record.row.data.type == (parent == nil ? "list" : "entry"),
                  previous.record.row.data.deleted != true, previous.record.row.data.parent == parent,
                  previous.record.row.data.title == title.trimmingCharacters(in: .whitespacesAndNewlines),
                  NestFamilySpaces.location(of: previous.record) == location else { throw NestCloudError.invalidResponse }
            return rows
        }
        try await outbox.enqueue(request)
        return try await visible()
    }

    public func createSpaceContent(title: String, content: NestFamilyContent, location: NestSpaceLocation, id: UUID) async throws -> [NestVisibleRecord] {
        try await lockLocal()
        defer { busy = false }
        let rows = try await visible()
        guard location.valid, NestFamilyContent.validParent(content.folderID, in: location, rows: rows)
        else { throw NestCloudError.invalidResponse }
        let request = try content.create(title: title, location: location, id: id)
        if let prior = rows.first(where: { $0.id == request.id }) {
            guard prior.record.row.data.type == "list", prior.record.row.data.deleted != true,
                  prior.record.row.data.title == title.trimmingCharacters(in: .whitespacesAndNewlines),
                  NestFamilySpaces.location(of: prior.record) == location,
                  NestFamilyContent(record: prior.record) == content else { throw NestCloudError.invalidResponse }
            return rows
        }
        try await outbox.enqueue(request)
        return try await visible()
    }

    public func saveSpaceContent(of selected: NestVisibleRecord, title: String, content: NestFamilyContent) async throws -> [NestVisibleRecord] {
        try await change(selected) { try content.edit($0, title: title) }
    }

    public func moveList(_ selected: NestVisibleRecord, to location: NestSpaceLocation?) async throws -> [NestVisibleRecord] {
        try await change(selected) { try NestFamilySpaces.move($0, to: location) }
    }

    public func scheduleEntry(_ selected: NestVisibleRecord, owner: String, day: String, time: String = "") async throws -> [NestVisibleRecord] {
        try await lockLocal()
        defer { busy = false }
        let rows = try await visible()
        guard let current = rows.first(where: { $0.id == selected.id }),
              sameSelection(selected, current),
              current.record.row.data.type == "entry", current.record.row.data.deleted != true,
              let parent = current.record.row.data.parent,
              rows.contains(where: { $0.id == parent && $0.record.row.data.type == "list" && $0.record.row.data.deleted != true })
        else { throw NestCloudError.invalidResponse }
        let request = try NestListTaskLink.create(entry: current.record, owner: owner, day: day, time: time)
        guard !rows.contains(where: { $0.id == request.id }) else { throw NestCloudError.invalidResponse }
        try await outbox.enqueue(request)
        return try await visible()
    }

    public func saveList(of selected: NestVisibleRecord, title: String? = nil, done: Bool? = nil) async throws -> [NestVisibleRecord] {
        guard let done, title == nil else {
            return try await change(selected) { try NestListFields.edit($0, title: title, done: done) }
        }
        try await lockLocal()
        defer { busy = false }
        let rows = try await visible()
        guard let current = rows.first(where: { $0.id == selected.id }),
              sameSelection(selected, current),
              current.record.row.data.type == "entry", current.record.row.data.deleted != true
        else { throw NestCloudError.invalidResponse }
        let target = NestListTaskLink.task(for: current, rows: rows) ?? current
        guard target.status != .reviewNeeded else { throw NestCloudError.invalidResponse }
        let request: NestWriteRequest
        if target.id == current.id {
            request = try NestListFields.edit(current.record, done: done)
        } else {
            guard !target.record.row.data.isRecurring,
                  let day = target.record.row.data.date else { throw NestCloudError.invalidResponse }
            request = try target.record.setCompleted(done, on: day)
        }
        if let nonce = target.localNonce { try await outbox.stageEdit(request, expectedNonce: nonce) }
        else { try await outbox.enqueue(request) }
        return try await visible()
    }

    public func saveListDetails(of selected: NestVisibleRecord, details: NestListDetails) async throws -> [NestVisibleRecord] {
        try await change(selected) { try details.edit($0) }
    }

    public func saveExtras(of selected: NestVisibleRecord, extras: NestTaskExtras) async throws -> [NestVisibleRecord] {
        try await change(selected) { try extras.edit($0) }
    }

    public func saveFields(of selected: NestVisibleRecord, fields: NestTaskFields) async throws -> [NestVisibleRecord] {
        try await change(selected) { try fields.edit($0) }
    }

    /// A deleted parent hides its entries but does not modify them. Restore
    /// the parent first; independently deleted entries remain in the trash.
    public func setDeleted(of selected: NestVisibleRecord, deleted: Bool) async throws -> [NestVisibleRecord] {
        try await change(selected) { try $0.setDeleted(deleted) }
    }

    public func saveCompletion(of selected: NestVisibleRecord, completed: Bool, day: String) async throws -> [NestVisibleRecord] {
        try await change(selected) { try $0.setCompleted(completed, on: day) }
    }

    /// Foreground review only. A companion request is not permission to
    /// complete a task from another account or against a stale snapshot.
    public func confirmCompletion(_ review: NestCompletionReview) async throws -> [NestVisibleRecord] {
        guard review.account == identity else { throw NestCloudError.invalidResponse }
        try await lockLocal()
        defer { busy = false }
        let rows = try await visible()
        guard let current = rows.first(where: { $0.id == review.recordID }),
              review.matches(account: identity, selected: current),
              review.day == NestCalendar.key(Date())
        else { throw NestCloudError.invalidResponse }
        let request = try current.record.setCompleted(review.completed, on: review.day)
        if let nonce = current.localNonce {
            try await outbox.stageEdit(request, expectedNonce: nonce)
        } else {
            try await outbox.enqueue(request)
        }
        return try await visible()
    }

    private func change(_ selected: NestVisibleRecord,
                        build: (NestEditableRecord) throws -> NestWriteRequest) async throws -> [NestVisibleRecord] {
        try await lockLocal()
        defer { busy = false }
        let rows = try await visible()
        guard let current = rows.first(where: { $0.id == selected.id }),
              sameSelection(selected, current)
        else { throw NestCloudError.invalidResponse }
        let request = try build(current.record)
        if let nonce = current.localNonce {
            try await outbox.stageEdit(request, expectedNonce: nonce)
        } else {
            try await outbox.enqueue(request)
        }
        return try await visible()
    }

    /// One bounded pass; caller must refresh from the server and schedule
    /// another pass for newly promoted drafts. No automatic retry loop.
    public func synchronize() async throws -> NestDrainResult {
        guard !busy, !syncing, let coordinator else { throw NestCloudError.invalidResponse }
        busy = true
        defer { busy = false }
        return try await coordinator.drain()
    }

    /// A bounded exchange. HTTP happens outside the local lock. Each
    /// acknowledgment and snapshot commit is serialized with local edits.
    /// A later draft can never be replaced by an older response.
    public func syncCycle() async throws -> NestWorkspaceSyncReport {
        guard !syncing, let cycleTransport else { throw NestCloudError.invalidResponse }
        syncing = true
        defer { syncing = false }
        let initial = try await initialQueue()
        var accepted = 0
        if initial.conflict == nil {
            for operation in initial.pending {
                try Task.checkCancellation()
                let request = try operation.request()
                let response = try await cycleTransport.send(request)
                try Task.checkCancellation()
                let proceed = try await applyResponse(operation, request: request, response: response)
                if !proceed { break }
                accepted += 1
            }
        }
        try Task.checkCancellation()
        let raw = try await cycleTransport.readRaw()
        try Task.checkCancellation()
        try await lockLocal()
        defer { busy = false }
        let snapshot = try NestEditableSnapshot(scope: identity.storageScope, rawRead: raw)
        try await snapshots.save(snapshot)
        try await outbox.confirmSavedRead(from: snapshots)
        let queue = try await outbox.load()
        return NestWorkspaceSyncReport(rows: try await visible(), accepted: accepted,
            remaining: queue.pending.count, conflict: queue.conflict)
    }

    private func initialQueue() async throws -> NestOutbox {
        try await lockLocal()
        defer { busy = false }
        return try await outbox.load()
    }

    private func applyResponse(_ operation: NestPendingWrite, request: NestWriteRequest, response: Data) async throws -> Bool {
        try await lockLocal()
        defer { busy = false }
        switch try NestWriteResult.decode(response, for: request) {
        case .accepted(let revision):
            guard try await outbox.acknowledge(id: operation.id, nonce: operation.nonce, response: response)
            else { throw NestCloudError.invalidResponse }
            if recentAcknowledged.count >= 256 { recentAcknowledged.removeAll(keepingCapacity: true) }
            recentAcknowledged[operation.id] = NestPendingWrite(try NestWriteRequest(
                id: operation.id, base: revision, nonce: operation.nonce, payload: operation.payload))
            return true
        case .conflict:
            try await outbox.recordConflict(id: operation.id, nonce: operation.nonce, response: response)
            return false
        }
    }

    public func currentConflict() async throws -> NestStoredConflict? {
        try await lockLocal()
        defer { busy = false }
        return try await outbox.load().conflict
    }

    public func resolveConflict(nonce: UUID, reviewedResponse: Data,
                                choice: NestConflictChoice) async throws -> [NestVisibleRecord] {
        guard !syncing, let coordinator else { throw NestCloudError.invalidResponse }
        try await lockLocal()
        defer { busy = false }
        guard !syncing, let conflict = try await outbox.load().conflict,
              conflict.operation.nonce == nonce, conflict.rawResponse == reviewedResponse
        else { throw NestCloudError.invalidResponse }
        // Before discarding a pending local overlay, require a durably saved
        // server read at least as new as the reviewed conflict. Never reveal
        // an old cached version as if it were the selected cloud version.
        if case .useRemote = choice {
            guard let snapshot = try await snapshots.load(),
                  snapshot.isFresh() else { throw NestCloudError.invalidResponse }
            let record = try snapshot.records(scope: identity.storageScope)
                .first(where: { $0.row.id == conflict.operation.id })
            let revision = try conflict.revision
            // Missing-row semantics and concurrent remote changes require a
            // separately reviewed flow; fail closed rather than resurrecting
            // an older receipt or exposing a different version.
            guard revision > 0, let record, record.row.rev == revision
            else { throw NestCloudError.invalidResponse }
            try await outbox.confirmSavedRead(from: snapshots)
        }
        try await coordinator.resolveConflict(nonce: nonce, reviewedResponse: reviewedResponse, choice: choice)
        return try await visible()
    }
}

