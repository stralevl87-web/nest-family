import Foundation
import XCTest
@testable import NestCore

private actor DelayedWorkspaceServer: NestWorkspaceTransport {
    private var records: [String: (revision: Int, payload: Data)] = [:]
    private var paused = false
    private var waiting = false
    private var gate: CheckedContinuation<Void, Never>?
    private var observers: [CheckedContinuation<Void, Never>] = []

    func delayNextSend() { paused = true }
    func waitForSend() async {
        if waiting { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func release() { gate?.resume(); gate = nil }
    func send(_ request: NestWriteRequest) async throws -> Data {
        if paused {
            paused = false
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                gate = continuation
                waiting = true
                let current = observers
                observers.removeAll()
                for observer in current { observer.resume() }
            }
            waiting = false
        }
        let previous = records[request.id]
        guard (previous?.revision ?? 0) == request.base else {
            throw NestCloudError.invalidResponse
        }
        let revision = request.base + 1
        records[request.id] = (revision, request.originalPayload)
        return Data("{\"conflict\":false,\"rev\":\(revision)}".utf8)
    }
    func readRaw() async throws -> Data {
        let rows = records.keys.sorted().compactMap { id -> Data? in
            guard let row = records[id] else { return nil }
            return Data("{\"id\":\"\(id)\",\"rev\":\(row.revision),\"data\":".utf8) + row.payload + Data("}".utf8)
        }
        var result = Data("[".utf8)
        for (index, row) in rows.enumerated() {
            if index > 0 { result.append(44) }
            result.append(row)
        }
        result.append(93)
        return result
    }
}

final class NonblockingSyncTests: XCTestCase {
    private func account(_ user: String = "00000000-0000-4000-8000-000000000011") throws -> NestAccountIdentity {
        let session = try JSONDecoder().decode(NestSession.self, from: Data(
            "{\"access_token\":\"synthetic\",\"refresh_token\":\"synthetic\",\"expires_in\":3600,\"user\":{\"id\":\"\(user)\"}}".utf8))
        return try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: session)
    }

    func testEditAndCreateDuringInFlightSend() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try account()
        let server = DelayedWorkspaceServer()
        let workspace = NestLocalWorkspace(root: root, identity: identity, transport: server)
        let original = try await workspace.createTask(type: "task", fields: .init(title: "First", owner: "a"))
        let selected = try XCTUnwrap(original.first)
        await server.delayNextSend()
        let cycle = Task { try await workspace.syncCycle() }
        await server.waitForSend()
        do {
            let edited = try await workspace.saveEdit(of: selected, title: "Latest", notes: "Preserved")
            XCTAssertEqual(edited.first?.record.row.data.title, "Latest")
            let added = try await workspace.createList(title: "Other list")
            XCTAssertEqual(added.count, 2)
            let local = try await workspace.restore()
            XCTAssertEqual(local.first(where: { $0.id == selected.id })?.record.row.data.title, "Latest")
        } catch {
            await server.release()
            _ = try? await cycle.value
            throw error
        }
        await server.release()
        let firstPass = try await cycle.value
        XCTAssertEqual(firstPass.accepted, 1)
        XCTAssertEqual(firstPass.remaining, 2)
        XCTAssertEqual(firstPass.rows.first(where: { $0.id == selected.id })?.record.row.data.title, "Latest")
        let secondPass = try await workspace.syncCycle()
        XCTAssertEqual(secondPass.accepted, 2)
        XCTAssertEqual(secondPass.remaining, 0)
        XCTAssertEqual(secondPass.rows.first(where: { $0.id == selected.id })?.record.row.data.title, "Latest")
    }

    func testEditorOpenedBeforeOwnAcknowledgmentRemainsUsable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = DelayedWorkspaceServer()
        let workspace = NestLocalWorkspace(root: root, identity: try account(), transport: server)
        let initial = try await workspace.createTask(type: "task", fields: .init(title: "First", owner: "a"))
        let selected = try XCTUnwrap(initial.first)
        _ = try await workspace.syncCycle()
        let edited = try await workspace.saveEdit(of: selected, title: "After acknowledgment", notes: "")
        XCTAssertEqual(edited.first?.record.row.data.title, "After acknowledgment")
        let confirmed = try await workspace.syncCycle()
        XCTAssertEqual(confirmed.remaining, 0)
        XCTAssertEqual(confirmed.rows.first?.record.row.data.title, "After acknowledgment")
    }

    func testDraftsSurviveRestartAndAccountIsolation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try account()
        let store = NestDraftStore(root: root, identity: identity)
        let draft = NestEditorDraft(type: "event", fields: .init(title: "Unfinished", date: "2026-12-20"))
        try store.save(draft, key: "new-task-event")
        let reopened = NestDraftStore(root: root, identity: identity)
        XCTAssertEqual(try reopened.read(NestEditorDraft.self, key: "new-task-event"), draft)
        let other = NestDraftStore(root: root, identity: try account("00000000-0000-4000-8000-000000000012"))
        XCTAssertNil(try other.read(NestEditorDraft.self, key: "new-task-event"))
        try reopened.clear(key: "new-task-event")
        XCTAssertNil(try reopened.read(NestEditorDraft.self, key: "new-task-event"))
        XCTAssertThrowsError(try store.save(draft, key: "../unsafe"))
    }

    func testDraftCreateRetriesDoNotDuplicateRecords() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try account()
        let workspace = NestLocalWorkspace(root: root, identity: identity)
        let taskID = UUID(), listID = UUID()
        let fields = NestTaskFields(title: "Task ", owner: "a")
        _ = try await workspace.createTask(type: "task", fields: fields, id: taskID)
        _ = try await workspace.createList(title: "List", id: listID)
        let reopened = NestLocalWorkspace(root: root, identity: identity)
        _ = try await reopened.createTask(type: "task", fields: fields, id: taskID)
        let rows = try await reopened.createList(title: "List", id: listID)
        XCTAssertEqual(rows.count, 2)
        do {
            _ = try await reopened.createTask(type: "task", fields: .init(title: "Other"), id: taskID)
            XCTFail("Different draft reused an existing ID")
        } catch {}
    }

    func testOfflineFamilyProofExpiresAndRenewalPreservesScope() throws {
        let session = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"a","refresh_token":"r","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000011"}}"#.utf8))
        let other = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"b","refresh_token":"r","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000012"}}"#.utf8))
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let family = UUID()
        let legacy = NestStoredSession(session: session, receivedAt: date)
        XCTAssertNil(legacy.offlineFamily(now: date))
        let verified = legacy.markingVerifiedFamily(family, now: date)
        XCTAssertEqual(verified.offlineFamily(now: date.addingTimeInterval(86400)), family)
        XCTAssertNil(verified.offlineFamily(now: date.addingTimeInterval(8 * 86400)))
        XCTAssertNil(verified.offlineFamily(now: date.addingTimeInterval(-1)))
        let renewed = try verified.renewed(with: session, now: date.addingTimeInterval(3600))
        XCTAssertEqual(renewed.verifiedFamilyID, family)
        XCTAssertEqual(renewed.familyVerifiedAt, date)
        XCTAssertThrowsError(try verified.renewed(with: other))
        let restored = try JSONDecoder().decode(NestStoredSession.self, from: JSONEncoder().encode(verified))
        XCTAssertEqual(restored.offlineFamily(now: date), family)
    }

    func testCadenceRetryAndReconnect() {
        var cadence = NestSyncCadence()
        let start = Date(timeIntervalSince1970: 100)
        XCTAssertTrue(cadence.shouldRun(now: start, online: true, pending: false, permitted: true))
        cadence.completed(now: start, success: true)
        XCTAssertFalse(cadence.shouldRun(now: start.addingTimeInterval(0.5), online: true, pending: true, permitted: true))
        XCTAssertTrue(cadence.shouldRun(now: start.addingTimeInterval(1), online: true, pending: true, permitted: true))
        cadence.completed(now: start.addingTimeInterval(1), success: false)
        XCTAssertFalse(cadence.shouldRun(now: start.addingTimeInterval(2), online: true, pending: true, permitted: true))
        XCTAssertFalse(cadence.shouldRun(now: start.addingTimeInterval(2), online: false, pending: true, permitted: true))
        XCTAssertTrue(cadence.shouldRun(now: start.addingTimeInterval(2), online: true, pending: true, permitted: true))
        XCTAssertFalse(cadence.shouldRun(now: start.addingTimeInterval(2), online: true, pending: true, permitted: false))
    }
}
