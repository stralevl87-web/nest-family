import Foundation
import XCTest
@testable import NestCore

/// Simulates the expected revision/nonce contract, not the deployed database.
private actor SyntheticNestServer: NestWorkspaceTransport {
    let id: String
    private var revision: Int
    private var payload: Data
    private var receipt: (nonce: UUID, body: Data, response: Data)?
    private var loseNextReply = false
    private(set) var commits = 0
    private(set) var calls = 0

    init(id: String, revision: Int, payload: Data) {
        self.id = id
        self.revision = revision
        self.payload = payload
    }

    func loseReplyAfterCommit() { loseNextReply = true }

    func editFromAnotherDevice(_ data: Data) {
        revision += 1
        payload = data
        receipt = nil
    }

    func read() -> Data {
        Data("[{\"id\":\"\(id)\",\"rev\":\(revision),\"data\":".utf8) + payload + Data("}]".utf8)
    }

    func readRaw() async throws -> Data { read() }

    func send(_ request: NestWriteRequest) async throws -> Data {
        calls += 1
        let body = try request.rpcBody()
        guard request.id == id else { throw NestCloudError.invalidResponse }
        if let previous = receipt, previous.nonce == request.nonce {
            guard previous.body == body else { throw NestCloudError.invalidResponse }
            return previous.response
        }
        guard request.base == revision else {
            return Data("{\"conflict\":true,\"rev\":\(revision),\"item\":".utf8) + payload + Data("}".utf8)
        }
        revision += 1
        payload = request.originalPayload
        commits += 1
        let response = Data("{\"conflict\":false,\"rev\":\(revision)}".utf8)
        receipt = (request.nonce, body, response)
        if loseNextReply {
            loseNextReply = false
            throw URLError(.networkConnectionLost)
        }
        return response
    }
}

final class WorkspaceCycleTests: XCTestCase {
    private let id = "00000000-0000-4000-8000-000000000001"
    private func payload(_ title: String) -> Data {
        Data("{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"\(title)\",\"future\":12345678901234567890}".utf8)
    }
    private func identity() throws -> NestAccountIdentity {
        let session = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"synthetic","refresh_token":"synthetic","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000011"}}"#.utf8))
        return try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: session)
    }

    func testBoundedCycleAndTwoDeviceConflictReview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = try identity()
        let server = SyntheticNestServer(id: id, revision: 1, payload: payload("Initial"))
        let a = NestLocalWorkspace(root: root.appendingPathComponent("A"), identity: account, transport: server)
        let b = NestLocalWorkspace(root: root.appendingPathComponent("B"), identity: account, transport: server)
        let first = try await a.syncCycle()
        let second = try await b.syncCycle()
        _ = try await a.saveEdit(of: XCTUnwrap(first.rows.first), title: "Local", notes: "A")
        _ = try await b.saveEdit(of: XCTUnwrap(second.rows.first), title: "Remote", notes: "B")
        let remote = try await b.syncCycle()
        XCTAssertEqual(remote.accepted, 1)
        XCTAssertEqual(remote.remaining, 0)
        let rejected = try await a.syncCycle()
        let conflict = try XCTUnwrap(rejected.conflict)
        XCTAssertEqual(rejected.remaining, 1)
        XCTAssertEqual(rejected.rows.first?.record.row.data.title, "Local")
        XCTAssertEqual(rejected.rows.first?.remote?.row.data.title, "Remote")
        _ = try await a.resolveConflict(nonce: conflict.operation.nonce, reviewedResponse: conflict.rawResponse,
            choice: .submitReviewedPayload(conflict.operation.payload))
        let confirmed = try await a.syncCycle()
        XCTAssertEqual(confirmed.remaining, 0)
        XCTAssertNil(confirmed.conflict)
        XCTAssertEqual(confirmed.rows.first?.status, .cloudCopy)
        let refreshed = try await b.syncCycle()
        XCTAssertEqual(refreshed.rows.first?.record.row.data.title, "Local")
    }

    func testLostReplyThenOtherDeviceWriteBecomesConflict() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = try identity()
        let server = SyntheticNestServer(id: id, revision: 3, payload: payload("Initial"))
        let a = NestLocalWorkspace(root: root.appendingPathComponent("A"), identity: account, transport: server)
        let b = NestLocalWorkspace(root: root.appendingPathComponent("B"), identity: account, transport: server)
        let start = try await a.syncCycle()
        _ = try await a.saveEdit(of: XCTUnwrap(start.rows.first), title: "Local", notes: "Keep")
        await server.loseReplyAfterCommit()
        do { _ = try await a.syncCycle(); XCTFail("Expected lost response") } catch {}
        let remote = try await b.syncCycle()
        _ = try await b.saveEdit(of: XCTUnwrap(remote.rows.first), title: "New remote", notes: "B")
        _ = try await b.syncCycle()
        let retry = try await a.syncCycle()
        XCTAssertEqual(retry.remaining, 1)
        XCTAssertNotNil(retry.conflict)
        XCTAssertEqual(retry.rows.first?.record.row.data.title, "Local")
        XCTAssertEqual(retry.rows.first?.remote?.row.data.title, "New remote")
        let commits = await server.commits
        XCTAssertEqual(commits, 2)
    }

    func testOfflineRestartLostReplyRetryAndCloudRead() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = try identity()
        let server = SyntheticNestServer(id: id, revision: 3, payload: payload("Initial"))
        let offline = NestLocalWorkspace(root: root, identity: account)
        let initial = try await offline.acceptRead(server.read())
        let first = try await offline.saveEdit(of: XCTUnwrap(initial.first), title: "First", notes: "Offline")
        _ = try await offline.saveEdit(of: XCTUnwrap(first.first), title: "Latest", notes: "Keep")
        let restored = NestLocalWorkspace(root: root, identity: account, transport: server)
        let local = try await restored.restore()
        XCTAssertEqual(local.first?.record.row.data.title, "Latest")
        await server.loseReplyAfterCommit()
        do {
            _ = try await restored.synchronize()
            XCTFail("Expected lost response")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .networkConnectionLost)
        }
        let afterFailure = try await restored.restore()
        XCTAssertEqual(afterFailure.first?.record.row.data.title, "Latest")
        let retry = NestLocalWorkspace(root: root, identity: account, transport: server)
        guard case .drained(let firstCount) = try await retry.synchronize() else { return XCTFail("Expected retry") }
        XCTAssertEqual(firstCount, 1)
        let afterRetry = await server.commits
        XCTAssertEqual(afterRetry, 1)
        guard case .drained(let nextCount) = try await retry.synchronize() else { return XCTFail("Expected follow-up") }
        XCTAssertEqual(nextCount, 1)
        let commits = await server.commits
        let calls = await server.calls
        XCTAssertEqual(commits, 2)
        XCTAssertEqual(calls, 3)
        let awaiting = try await retry.restore()
        XCTAssertEqual(awaiting.first?.status, .awaitingCloudRead)
        XCTAssertEqual(awaiting.first?.record.row.data.title, "Latest")
        let final = try await retry.acceptRead(server.read())
        XCTAssertEqual(final.first?.status, .cloudCopy)
        XCTAssertEqual(final.first?.record.row.rev, 5)
        XCTAssertEqual(final.first?.record.row.data.title, "Latest")
        XCTAssertEqual(final.first?.record.row.data.notes, "Keep")
        XCTAssertTrue(String(decoding: try XCTUnwrap(final.first).record.payload, as: UTF8.self).contains("12345678901234567890"))
    }

    func testConflictSurvivesRestartAndRemoteChoiceRequiresRead() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = try identity()
        let server = SyntheticNestServer(id: id, revision: 3, payload: payload("Initial"))
        let first = NestLocalWorkspace(root: root, identity: account, transport: server)
        let rows = try await first.acceptRead(server.read())
        _ = try await first.saveEdit(of: XCTUnwrap(rows.first), title: "Local", notes: "Preserve")
        await server.editFromAnotherDevice(payload("Remote"))
        guard case .conflict = try await first.synchronize() else { return XCTFail("Expected conflict") }
        let reopened = NestLocalWorkspace(root: root, identity: account, transport: server)
        let stored = try await reopened.currentConflict()
        let conflict = try XCTUnwrap(stored)
        guard case .conflict = try await reopened.synchronize() else { return XCTFail("Expected persisted conflict") }
        let calls = await server.calls
        XCTAssertEqual(calls, 1)
        do {
            _ = try await reopened.resolveConflict(nonce: conflict.operation.nonce, reviewedResponse: conflict.rawResponse, choice: .useRemote)
            XCTFail("Old cloud cache must not be selected")
        } catch {}
        let refreshed = try await reopened.acceptRead(server.read())
        XCTAssertEqual(refreshed.first?.status, .reviewNeeded)
        XCTAssertEqual(refreshed.first?.record.row.data.title, "Local")
        XCTAssertEqual(refreshed.first?.remote?.row.data.title, "Remote")
        let final = try await reopened.resolveConflict(nonce: conflict.operation.nonce, reviewedResponse: conflict.rawResponse, choice: .useRemote)
        XCTAssertEqual(final.first?.status, .cloudCopy)
        XCTAssertEqual(final.first?.record.row.data.title, "Remote")
        let queue = NestOutboxFile(directory: account.directory(in: root), scope: account.userID)
        let history = try await queue.load()
        XCTAssertEqual(history.resolvedConflicts?.first?.operation.payload, conflict.operation.payload)
        XCTAssertEqual(history.resolvedConflicts?.first?.rawResponse, conflict.rawResponse)
    }
}
