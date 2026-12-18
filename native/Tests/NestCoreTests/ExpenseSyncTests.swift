import XCTest
@testable import NestCore

private actor ExpenseCloudFixture: NestExpenseCloudTransport {
    let family: UUID
    private var ledger = NestExpenseLedger()
    private var revision: Int64 = 0
    private var receipts: [UUID: NestExpenseCloudWrite] = [:]
    private var loseReply = false
    init(family: UUID) { self.family = family }
    func loseNextReply() { loseReply = true }
    func read(family: UUID) async throws -> NestExpenseCloudSnapshot {
        guard family == self.family else { throw NestExpenseSyncError.scopeMismatch }
        return try .init(family: family, revision: revision, ledger: ledger)
    }
    func write(_ request: NestExpenseCloudWrite) async throws -> NestExpenseCloudReply {
        guard request.family == family else { throw NestExpenseSyncError.scopeMismatch }
        if let prior = receipts[request.nonce] {
            guard prior == request else { throw NestExpenseSyncError.invalidReply }
            return .accepted(prior.base + 1)
        }
        if request.base != revision {
            return .conflict(try .init(family: family, revision: revision, ledger: ledger))
        }
        ledger = try request.ledger.validated()
        revision += 1; receipts[request.nonce] = request
        if loseReply { loseReply = false; throw URLError(.networkConnectionLost) }
        return .accepted(revision)
    }
}

final class ExpenseSyncTests: XCTestCase {
    private func root() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("nest-expense-sync-" + UUID().uuidString)
    }
    private func row(id: UUID = UUID(), minor: Int64 = 1250) throws -> NestExpense {
        try .init(id: id, day: "2026-12-18", minor: minor, currency: "BYN", category: "food")
    }
    private func ledger(_ rows: [NestExpense], root: URL) async throws -> NestExpenseLedger {
        let store = try NestExpenseStore(root: root.appendingPathComponent(UUID().uuidString))
        for row in rows { try await store.add(row) }
        return await store.snapshot()
    }
    func testIndependentOfflineAddsMergeAcrossDevices() async throws {
        let path = root(); defer { try? FileManager.default.removeItem(at: path) }
        let family = UUID(), user = UUID()
        let cloud = ExpenseCloudFixture(family: family)
        let a = try NestExpenseSyncStore(root: path.appendingPathComponent("a"), family: family, account: user)
        let b = try NestExpenseSyncStore(root: path.appendingPathComponent("b"), family: family, account: user)
        try await a.sync(using: cloud); try await b.sync(using: cloud)
        let first = try row(), second = try row(minor: 5678)
        let l = try await ledger([first], root: path), r = try await ledger([second], root: path)
        try await a.replaceLocal(expected: .init(), with: l)
        try await b.replaceLocal(expected: .init(), with: r)
        try await a.sync(using: cloud); try await b.sync(using: cloud); try await a.sync(using: cloud)
        let aa = await a.snapshot(), bb = await b.snapshot()
        XCTAssertEqual(Set(aa.local.active.map(\.id)), Set([first.id,second.id]))
        XCTAssertEqual(aa.local, bb.local)
        XCTAssertFalse(aa.dirty); XCTAssertFalse(bb.dirty)
        XCTAssertEqual(aa.base?.revision, 2)
    }
    func testLostAcknowledgementSurvivesRestartWithoutDuplicate() async throws {
        let path = root(); defer { try? FileManager.default.removeItem(at: path) }
        let family = UUID(), user = UUID(), cloud = ExpenseCloudFixture(family: family)
        let a = try NestExpenseSyncStore(root: path, family: family, account: user)
        try await a.sync(using: cloud)
        let first = try row()
        let local = try await ledger([first], root: path)
        try await a.replaceLocal(expected: .init(), with: local)
        await cloud.loseNextReply()
        do { try await a.sync(using: cloud); XCTFail("Expected lost reply") } catch {}
        let before = await a.snapshot()
        let pending = try XCTUnwrap(before.pending)
        let reopened = try NestExpenseSyncStore(root: path, family: family, account: user)
        let restored = await reopened.snapshot()
        XCTAssertEqual(restored.pending, pending)
        let nextLocal = try await ledger([first, row()], root: path)
        try await reopened.replaceLocal(expected: local, with: nextLocal)
        try await reopened.sync(using: cloud)
        let after = await reopened.snapshot()
        XCTAssertNil(after.pending); XCTAssertTrue(after.dirty)
        XCTAssertEqual(after.base?.revision, 1)
        XCTAssertEqual(after.local.active.count, 2)
        try await reopened.sync(using: cloud)
        let result = try await cloud.read(family: family)
        XCTAssertEqual(result.revision, 2); XCTAssertEqual(result.ledger.active.count, 2)
    }
    func testConflictingEditsRetainedAndReviewedResolution() async throws {
        let path = root(); defer { try? FileManager.default.removeItem(at: path) }
        let family = UUID(), user = UUID(), cloud = ExpenseCloudFixture(family: family)
        let a = try NestExpenseSyncStore(root: path.appendingPathComponent("a"), family: family, account: user)
        let b = try NestExpenseSyncStore(root: path.appendingPathComponent("b"), family: family, account: user)
        let first = try row(), base = try await ledger([first], root: path)
        try await a.replaceLocal(expected: .init(), with: base)
        try await a.sync(using: cloud); try await b.sync(using: cloud)
        let local = try await ledger([row(id: first.id, minor: 100)], root: path)
        let remote = try await ledger([row(id: first.id, minor: 200)], root: path)
        try await a.replaceLocal(expected: base, with: remote)
        try await b.replaceLocal(expected: base, with: local)
        try await a.sync(using: cloud); try await b.sync(using: cloud)
        let conflict = await b.snapshot()
        let reviewed = try XCTUnwrap(conflict.conflict)
        XCTAssertEqual(conflict.local, local); XCTAssertEqual(reviewed.ledger, remote)
        try await b.resolve(reviewed: reviewed, reviewedLocal: local, chosen: local)
        try await b.sync(using: cloud)
        let final = try await cloud.read(family: family)
        XCTAssertEqual(final.ledger, local)
        let copies = try FileManager.default.contentsOfDirectory(atPath: path.appendingPathComponent("b").appendingPathComponent(user.uuidString.lowercased()).appendingPathComponent(family.uuidString.lowercased()).path)
        XCTAssertTrue(copies.contains(where: { $0.hasPrefix("expense-conflict-") }))
    }
    func testWrongFamilyAndSeparateAccountStorage() async throws {
        let path = root(); defer { try? FileManager.default.removeItem(at: path) }
        let family = UUID(), user = UUID(), cloud = ExpenseCloudFixture(family: family)
        let a = try NestExpenseSyncStore(root: path, family: family, account: user)
        let local = try await ledger([row()], root: path)
        try await a.replaceLocal(expected: .init(), with: local)
        let other = try NestExpenseSyncStore(root: path, family: family, account: UUID())
        let empty = await other.snapshot()
        XCTAssertEqual(empty.local, NestExpenseLedger())
        let wrong = try NestExpenseSyncStore(root: path, family: UUID(), account: user)
        do { try await wrong.sync(using: cloud); XCTFail("Cross-family read") }
        catch NestExpenseSyncError.scopeMismatch {} catch { XCTFail("Unexpected error \(error)") }
    }
    func testConcurrentRecurringBookingNeverDuplicates() async throws {
        let path = root(); defer { try? FileManager.default.removeItem(at: path) }
        let a = try NestExpenseStore(root: path.appendingPathComponent("a"))
        let b = try NestExpenseStore(root: path.appendingPathComponent("b"))
        let rule = try NestExpenseRule(title: "Test", start: "2026-12-18", cadence: .months, interval: 1,
                                       minor: 1000, currency: "BYN", category: "food", booking: .automatic)
        try await a.addRule(rule); try await b.addRule(rule)
        let base = await a.snapshot()
        _ = try await a.catchUp(through: "2026-12-18")
        _ = try await b.catchUp(through: "2026-12-18")
        let l = await a.snapshot(), r = await b.snapshot()
        let merged = try NestExpenseLedger.merge(base: base, local: l, remote: r)
        XCTAssertEqual(merged.active.count, 1)
        XCTAssertEqual(try NestExpenseLedger.merge(base: base, local: r, remote: l), merged)
        // A different paid amount cannot be silently deduplicated.
        let c = try NestExpenseStore(root: path.appendingPathComponent("c"))
        try await c.addRule(rule)
        let event = try XCTUnwrap(rule.occurrences(in: NestExpenseCalendar.custom(from: "2026-12-18", through: "2026-12-18")).first)
        try await c.confirm(event.id, scheduledDay: event.day, paidDay: event.day, minor: 2000, today: event.day)
        let different = await c.snapshot()
        XCTAssertThrowsError(try NestExpenseLedger.merge(base: base, local: l, remote: different))
    }
    func testCanonicalRPCBodyAfterJournalRoundTrip() async throws {
        let path = root(); defer { try? FileManager.default.removeItem(at: path) }
        let store = try NestExpenseStore(root: path)
        let a = try row(), b = try row()
        try await store.add(a); try await store.add(b)
        try await store.setFavorite(a.id, enabled: true); try await store.setFavorite(b.id, enabled: true)
        try await store.setDeleted(a.id, true); try await store.setDeleted(b.id, true)
        let request = try NestExpenseCloudWrite(family: UUID(), base: 0, ledger: await store.snapshot())
        let decoded = try JSONDecoder().decode(NestExpenseCloudWrite.self, from: JSONEncoder().encode(request))
        XCTAssertEqual(try request.rpcBody(), try decoded.rpcBody())
    }

    func testLabPersistentServerReceiptsAndOfflinePeer() async throws {
        let path = root(); defer { try? FileManager.default.removeItem(at: path) }
        let family = NestExpenseSyncLab.family, account = NestExpenseSyncLab.account
        let serverPath = path.appendingPathComponent("server")
        let clientPath = path.appendingPathComponent("client")
        let server = try NestExpenseSyncLab(root: serverPath)
        let client = try NestExpenseSyncStore(root: clientPath, family: family, account: account)
        try await client.sync(using: server)
        await server.setOnline(false)
        let original = try row()
        let editor = try NestExpenseStore(transient: .init())
        try await editor.add(original)
        let draft = await editor.snapshot()
        try await client.replaceLocal(expected: .init(), with: draft)
        try await server.peerAdd(day: "2026-12-18")
        do { try await client.sync(using: server); XCTFail("Expected offline") } catch {}
        let offline = await client.snapshot()
        XCTAssertEqual(offline.local, draft)
        await server.setOnline(true)
        await server.dropNextAcknowledgement()
        do { try await client.sync(using: server); XCTFail("Expected lost response") } catch {}
        let pending = await client.snapshot()
        XCTAssertNotNil(pending.pending)
        let reopenedServer = try NestExpenseSyncLab(root: serverPath)
        let reopenedClient = try NestExpenseSyncStore(root: clientPath, family: family, account: account)
        try await reopenedClient.sync(using: reopenedServer)
        let recovered = await reopenedClient.snapshot()
        XCTAssertNil(recovered.pending)
        XCTAssertFalse(recovered.dirty)
        XCTAssertEqual(recovered.local.active.count, 2)
        let remote = try await reopenedServer.read(family: family)
        XCTAssertEqual(remote.revision, 2)
        XCTAssertEqual(remote.ledger, recovered.local)
    }

    func testTransientEditorDoesNotModifyOriginalOrDurableJournalUntilCommit() async throws {
        let path = root(); defer { try? FileManager.default.removeItem(at: path) }
        let family = UUID(), account = UUID()
        let client = try NestExpenseSyncStore(root: path, family: family, account: account)
        let editor = try NestExpenseStore(transient: .init())
        try await editor.add(row())
        let before = await client.snapshot()
        XCTAssertTrue(before.local.active.isEmpty)
        let draft = await editor.snapshot()
        try await client.replaceLocal(expected: before.local, with: draft)
        let reopened = try NestExpenseSyncStore(root: path, family: family, account: account)
        let after = await reopened.snapshot()
        XCTAssertEqual(after.local, draft)
        do {
            try await reopened.replaceLocal(expected: before.local, with: .init())
            XCTFail("Stale editor overwrote the journal")
        } catch NestExpenseSyncError.concurrentEdit {}
        catch { XCTFail("Unexpected error: \(error)") }
    }

    func testFirstExchangeWithoutCommonBasePreservesBothVersionsAndAllowsReviewedUnion() async throws {
        let path = root(); defer { try? FileManager.default.removeItem(at: path) }
        let family = NestExpenseSyncLab.family, account = NestExpenseSyncLab.account
        let server = try NestExpenseSyncLab(root: path.appendingPathComponent("server"))
        let client = try NestExpenseSyncStore(root: path.appendingPathComponent("client"), family: family, account: account)
        let local = try await ledger([row(minor: 10000)], root: path)
        try await client.replaceLocal(expected: .init(), with: local)
        try await server.peerAdd(day: "2026-12-18")
        try await client.sync(using: server)
        let conflict = await client.snapshot()
        XCTAssertNil(conflict.base)
        let remote = try XCTUnwrap(conflict.conflict)
        XCTAssertEqual(conflict.local.active.map(\.minor), [10000])
        XCTAssertEqual(remote.ledger.active.map(\.minor), [777])
        let merged = try NestExpenseLedger.merge(base: .init(), local: conflict.local, remote: remote.ledger)
        XCTAssertEqual(merged.active.map(\.minor).sorted(), [777,10000])
        try await client.resolve(reviewed: remote, reviewedLocal: conflict.local, chosen: merged)
        try await client.sync(using: server)
        let final = await client.snapshot()
        XCTAssertNil(final.conflict)
        XCTAssertFalse(final.dirty)
        XCTAssertEqual(final.local.active.map(\.minor).sorted(), [777,10000])
    }
}
