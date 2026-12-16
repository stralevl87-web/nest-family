import Foundation
import XCTest
@testable import NestCore

final class ConflictResolutionTests: XCTestCase {
    private func fixture() throws -> NestWriteRequest {
        let id = UUID().uuidString.lowercased()
        return try NestWriteRequest(id: id, base: 3,
            payload: Data("{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"Local\",\"localOnly\":true}".utf8))
    }

    private func remote(_ request: NestWriteRequest) -> Data {
        Data("{\"conflict\":true,\"rev\":5,\"item\":{\"id\":\"\(request.id)\",\"type\":\"task\",\"title\":\"Remote\",\"future\":12345678901234567890}}".utf8)
    }

    func testPersistedConflictAndReviewedReplacement() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let scope = UUID(), request = try fixture()
        let response = remote(request)
        let store = NestOutboxFile(directory: dir, scope: scope)
        try await store.enqueue(request)
        try await store.recordConflict(id: request.id, nonce: request.nonce, response: response)
        let reopened = NestOutboxFile(directory: dir, scope: scope)
        let blocked = try await reopened.load()
        XCTAssertEqual(blocked.conflict?.rawResponse, response)
        let merged = Data("{\"id\":\"\(request.id)\",\"type\":\"task\",\"title\":\"Reviewed\",\"future\":12345678901234567890,\"localOnly\":true}".utf8)
        try await reopened.resolveConflict(nonce: request.nonce, reviewedResponse: response, choice: .submitReviewedPayload(merged))
        let result = try await reopened.load()
        XCTAssertNil(result.conflict)
        XCTAssertEqual(result.pending.first?.base, 5)
        XCTAssertNotEqual(result.pending.first?.nonce, request.nonce)
        XCTAssertEqual(result.pending.first?.payload, merged)
        XCTAssertEqual(result.resolvedConflicts?.first?.operation.payload, request.originalPayload)
        XCTAssertEqual(result.resolvedConflicts?.first?.rawResponse, response)
    }

    func testStaleDecisionAndInvalidReplacementDoNotChangeQueue() throws {
        let request = try fixture(), response = remote(request)
        var queue = NestOutbox(scope: UUID())
        try queue.enqueue(request)
        try queue.recordConflict(id: request.id, nonce: request.nonce, response: response)
        XCTAssertThrowsError(try queue.resolveConflict(nonce: UUID(), reviewedResponse: response, choice: .useRemote))
        XCTAssertThrowsError(try queue.resolveConflict(nonce: request.nonce, reviewedResponse: Data(), choice: .useRemote))
        XCTAssertThrowsError(try queue.resolveConflict(nonce: request.nonce, reviewedResponse: response, choice: .submitReviewedPayload(Data("{}".utf8))))
        XCTAssertFalse(try queue.acknowledge(id: request.id, nonce: request.nonce, response: Data(#"{"conflict":false,"rev":4}"#.utf8)))
        XCTAssertEqual(queue.pending.first?.nonce, request.nonce)
        XCTAssertNotNil(queue.conflict)
        try queue.resolveConflict(nonce: request.nonce, reviewedResponse: response, choice: .useRemote)
        XCTAssertTrue(queue.pending.isEmpty)
        XCTAssertEqual(queue.resolvedConflicts?.first?.operation.payload, request.originalPayload)
    }

    func testMissingRemoteCannotBeSilentlyRecreated() throws {
        let request = try fixture()
        let response = Data(#"{"conflict":true,"rev":0,"item":null}"#.utf8)
        var queue = NestOutbox(scope: UUID())
        try queue.enqueue(request)
        try queue.recordConflict(id: request.id, nonce: request.nonce, response: response)
        XCTAssertThrowsError(try queue.resolveConflict(nonce: request.nonce, reviewedResponse: response, choice: .submitReviewedPayload(request.originalPayload)))
        XCTAssertEqual(queue.pending.count, 1)
        try queue.resolveConflict(nonce: request.nonce, reviewedResponse: response, choice: .useRemote)
        XCTAssertTrue(queue.pending.isEmpty)
        XCTAssertEqual(queue.resolvedConflicts?.first?.rawResponse, response)
    }

    func testLegacyQueueDecodesWithoutConflictFields() throws {
        let scope = UUID()
        let data = Data("{\"scope\":\"\(scope.uuidString)\",\"pending\":[]}".utf8)
        let queue = try JSONDecoder().decode(NestOutbox.self, from: data)
        try queue.validate(scope: scope)
        XCTAssertNil(queue.conflict)
        XCTAssertNil(queue.resolvedConflicts)
    }
}
