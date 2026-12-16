import Foundation
import XCTest
@testable import NestCore

final class OutboxFileTests: XCTestCase {
    private func fixture() throws -> NestWriteRequest {
        let id = UUID().uuidString.lowercased()
        return try NestWriteRequest(id: id, base: 3,
            payload: Data("{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"Fixture\",\"futureField\":true}".utf8))
    }

    func testRestartAndExactAcknowledgement() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let scope = UUID()
        let first = NestOutboxFile(directory: directory, scope: scope)
        let empty = try await first.load()
        XCTAssertTrue(empty.pending.isEmpty)
        let request = try fixture()
        try await first.enqueue(request)
        let reopened = NestOutboxFile(directory: directory, scope: scope)
        let loaded = try await reopened.load()
        XCTAssertEqual(try loaded.pending.first?.request().rpcBody(), try request.rpcBody())
        let success = Data(#"{"conflict":false,"rev":4}"#.utf8)
        let wrong = try await reopened.acknowledge(id: request.id, nonce: UUID(), response: success)
        XCTAssertFalse(wrong)
        let conflict = Data(#"{"conflict":true,"rev":0,"item":null}"#.utf8)
        let conflicted = try await reopened.acknowledge(id: request.id, nonce: request.nonce, response: conflict)
        XCTAssertFalse(conflicted)
        let retained = try await reopened.load()
        XCTAssertEqual(retained.pending.count, 1)
        let accepted = try await reopened.acknowledge(id: request.id, nonce: request.nonce, response: success)
        XCTAssertTrue(accepted)
        let final = try await first.load()
        XCTAssertTrue(final.pending.isEmpty)
    }

    func testScopeIsolationAndCorruptionIsNotOverwritten() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let scope = UUID()
        let store = NestOutboxFile(directory: directory, scope: scope)
        let request = try fixture()
        try await store.enqueue(request)
        let other = NestOutboxFile(directory: directory, scope: UUID())
        let isolated = try await other.load()
        XCTAssertTrue(isolated.pending.isEmpty)
        let file = directory.appendingPathComponent("outbox-" + scope.uuidString.lowercased() + ".json")
        let corrupt = Data("broken".utf8)
        try corrupt.write(to: file)
        do {
            try await store.enqueue(fixture())
            XCTFail("Corrupt file must block enqueue")
        } catch {
            XCTAssertEqual(try Data(contentsOf: file), corrupt)
        }
    }

    func testSerializedConcurrentEnqueues() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NestOutboxFile(directory: directory, scope: UUID())
        let a = try fixture(), b = try fixture()
        async let first: Void = store.enqueue(a)
        async let second: Void = store.enqueue(b)
        _ = try await (first, second)
        let queue = try await store.load()
        XCTAssertEqual(Set(queue.pending.map(\.id)), Set([a.id, b.id]))
    }
}
