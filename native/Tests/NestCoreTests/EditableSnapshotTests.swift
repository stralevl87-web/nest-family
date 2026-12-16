import Foundation
import XCTest
@testable import NestCore

final class EditableSnapshotTests: XCTestCase {
    private let id = "00000000-0000-4000-8000-000000000001"
    private func payload(_ title: String) -> Data {
        Data("{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"\(title)\",\"extra\":12345678901234567890}".utf8)
    }
    private func snapshot(_ scope: UUID, _ rev: Int, _ title: String, at date: Date = Date()) throws -> NestEditableSnapshot {
        try NestEditableSnapshot(scope: scope, fetchedAt: date,
            rawRead: Data("[{\"id\":\"\(id)\",\"rev\":\(rev),\"data\":".utf8) + payload(title) + Data("}]".utf8))
    }

    func testLatestDraftOverlaysCloudAndFlagsNewerRemote() throws {
        let scope = UUID()
        let first = try NestWriteRequest(id: id, base: 3, payload: payload("First"))
        let second = try NestWriteRequest(id: id, base: 3, payload: payload("Latest"))
        var queue = NestOutbox(scope: scope)
        try queue.enqueue(first)
        try queue.stageEdit(second, expectedNonce: first.nonce)
        let visible = try NestOfflineProjection.rows(scope: scope, snapshot: snapshot(scope, 3, "Cloud"), queue: queue)
        XCTAssertEqual(visible.count, 1)
        XCTAssertEqual(visible.first?.record.row.data.title, "Latest")
        XCTAssertEqual(visible.first?.localNonce, second.nonce)
        XCTAssertEqual(visible.first?.status, .pending)
        let conflict = try NestOfflineProjection.rows(scope: scope, snapshot: snapshot(scope, 4, "Remote"), queue: queue)
        XCTAssertEqual(conflict.first?.status, .reviewNeeded)
        XCTAssertEqual(conflict.first?.remote?.row.data.title, "Remote")
        XCTAssertEqual(conflict.first?.record.row.data.title, "Latest")
        let offline = try NestOfflineProjection.rows(scope: scope, snapshot: nil, queue: queue)
        XCTAssertEqual(offline.first?.record.row.data.title, "Latest")
        XCTAssertThrowsError(try NestOfflineProjection.rows(scope: UUID(), snapshot: nil, queue: queue))
    }

    func testAcknowledgedEditDoesNotDisappearBeforeConfirmedRead() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let scope = UUID()
        let cache = NestEditableSnapshotFile(directory: directory, scope: scope)
        let store = NestOutboxFile(directory: directory, scope: scope)
        let old = try snapshot(scope, 3, "Cloud")
        try await cache.save(old)
        let request = try NestWriteRequest(id: id, base: 3, payload: payload("Local"))
        try await store.enqueue(request)
        _ = try await store.acknowledge(id: id, nonce: request.nonce, response: Data(#"{"conflict":false,"rev":4}"#.utf8))
        let reopened = NestOutboxFile(directory: directory, scope: scope)
        let retained = try await reopened.load()
        let visible = try NestOfflineProjection.rows(scope: scope, snapshot: old, queue: retained)
        XCTAssertTrue(retained.pending.isEmpty)
        XCTAssertEqual(visible.first?.status, .awaitingCloudRead)
        XCTAssertEqual(visible.first?.record.row.data.title, "Local")
        try await reopened.confirmSavedRead(from: cache)
        let stillRetained = try await reopened.load()
        XCTAssertNotNil(stillRetained.acceptedAwaitingRead?[id])
        let current = try snapshot(scope, 4, "Server")
        try await cache.save(current)
        try await reopened.confirmSavedRead(from: cache)
        let confirmed = try await reopened.load()
        XCTAssertNil(confirmed.acceptedAwaitingRead?[id])
        let final = try NestOfflineProjection.rows(scope: scope, snapshot: current, queue: confirmed)
        XCTAssertEqual(final.first?.status, .cloudCopy)
        XCTAssertEqual(final.first?.record.row.data.title, "Server")
    }

    func testSnapshotRejectsRegressionAndWrongScope() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let scope = UUID()
        let cache = NestEditableSnapshotFile(directory: directory, scope: scope)
        let current = try snapshot(scope, 5, "Current")
        try await cache.save(current)
        do {
            try await cache.save(snapshot(scope, 4, "Older"))
            XCTFail("Revision rollback")
        } catch {}
        do {
            try await cache.save(snapshot(UUID(), 6, "Wrong account"))
            XCTFail("Wrong account")
        } catch {}
        let saved = try await cache.load()
        XCTAssertEqual(saved?.rawRead, current.rawRead)
        XCTAssertFalse(current.isFresh(now: current.fetchedAt.addingTimeInterval(8 * 86400)))
    }
}
