import Foundation
import XCTest
@testable import NestCore

final class StagedEditTests: XCTestCase {
    private let id = "00000000-0000-4000-8000-000000000001"
    private func request(_ title: String) throws -> NestWriteRequest {
        try NestWriteRequest(id: id, base: 3,
            payload: Data("{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"\(title)\"}".utf8))
    }

    func testRepeatedEditsAndPromotionSurviveRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let scope = UUID()
        let store = NestOutboxFile(directory: directory, scope: scope)
        let first = try request("First"), second = try request("Second"), third = try request("Third")
        try await store.enqueue(first)
        try await store.stageEdit(second, expectedNonce: first.nonce)
        try await store.stageEdit(third, expectedNonce: second.nonce)
        let reopened = NestOutboxFile(directory: directory, scope: scope)
        let saved = try await reopened.load()
        XCTAssertEqual(try saved.pending.first?.request().rpcBody(), try first.rpcBody())
        XCTAssertEqual(saved.latestEdit(id: id)?.payload, third.originalPayload)
        let accepted = try await reopened.acknowledge(id: id, nonce: first.nonce,
            response: Data(#"{"conflict":false,"rev":4}"#.utf8))
        XCTAssertTrue(accepted)
        let promoted = try await reopened.load()
        XCTAssertEqual(promoted.pending.first?.nonce, third.nonce)
        XCTAssertEqual(promoted.pending.first?.base, 4)
        XCTAssertEqual(promoted.pending.first?.payload, third.originalPayload)
        XCTAssertTrue(promoted.stagedDrafts?.isEmpty == true)
    }

    func testStaleEditorCannotReplaceNewerDraft() throws {
        let first = try request("First"), second = try request("Second")
        var queue = NestOutbox(scope: UUID())
        try queue.enqueue(first)
        try queue.stageEdit(second, expectedNonce: first.nonce)
        XCTAssertThrowsError(try queue.stageEdit(request("Stale"), expectedNonce: first.nonce))
        XCTAssertEqual(queue.latestEdit(id: id)?.nonce, second.nonce)
        XCTAssertFalse(try queue.acknowledge(id: id, nonce: second.nonce,
            response: Data(#"{"conflict":false,"rev":4}"#.utf8)))
        XCTAssertEqual(queue.pending.first?.nonce, first.nonce)
    }

    func testConflictFreezesAndArchivesLatestDraft() throws {
        let first = try request("First"), second = try request("Second")
        var queue = NestOutbox(scope: UUID())
        try queue.enqueue(first)
        try queue.stageEdit(second, expectedNonce: first.nonce)
        let remote = Data("{\"conflict\":true,\"rev\":5,\"item\":{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"Remote\"}}".utf8)
        try queue.recordConflict(id: id, nonce: first.nonce, response: remote)
        XCTAssertEqual(queue.conflict?.stagedDraft?.payload, second.originalPayload)
        XCTAssertThrowsError(try queue.stageEdit(request("Third"), expectedNonce: second.nonce))
        let restored = try JSONDecoder().decode(NestOutbox.self, from: JSONEncoder().encode(queue))
        try restored.validate(scope: queue.scope)
        try queue.resolveConflict(nonce: first.nonce, reviewedResponse: remote, choice: .useRemote)
        XCTAssertTrue(queue.pending.isEmpty)
        XCTAssertNil(queue.latestEdit(id: id))
        XCTAssertEqual(queue.resolvedConflicts?.first?.stagedDraft?.payload, second.originalPayload)
    }
}
