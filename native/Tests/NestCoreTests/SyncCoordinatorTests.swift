import Foundation
import XCTest
@testable import NestCore

private actor ScriptedTransport: NestWriteTransport {
    enum Step: Sendable { case reply(Data), networkFailure }
    private var steps: [Step]
    private(set) var bodies: [Data] = []
    init(_ steps: [Step]) { self.steps = steps }
    func send(_ request: NestWriteRequest) async throws -> Data {
        bodies.append(try request.rpcBody())
        guard !steps.isEmpty else { throw URLError(.badServerResponse) }
        switch steps.removeFirst() {
        case .reply(let data): return data
        case .networkFailure: throw URLError(.networkConnectionLost)
        }
    }
}

private actor PausedTransport: NestWriteTransport {
    private var continuation: CheckedContinuation<Data, Never>?
    private var started = false
    private var observers: [CheckedContinuation<Void, Never>] = []
    func send(_ request: NestWriteRequest) async throws -> Data {
        await withCheckedContinuation { c in
            continuation = c
            started = true
            for observer in observers { observer.resume() }
            observers.removeAll()
        }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func finish(_ data: Data) {
        continuation?.resume(returning: data)
        continuation = nil
    }
}

final class SyncCoordinatorTests: XCTestCase {
    private let accepted = Data(#"{"conflict":false,"rev":4}"#.utf8)
    private let conflict = Data(#"{"conflict":true,"rev":0,"item":null}"#.utf8)
    private func fixture() throws -> NestWriteRequest {
        let id = UUID().uuidString.lowercased()
        return try NestWriteRequest(id: id, base: 3,
            payload: Data("{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"Synthetic\",\"future\":true}".utf8))
    }
    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    func testNetworkFailureRetainsExactRetryAfterRestart() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let scope = UUID()
        let outbox = NestOutboxFile(directory: dir, scope: scope)
        let request = try fixture()
        try await outbox.enqueue(request)
        let transport = ScriptedTransport([.networkFailure, .reply(accepted)])
        let first = NestSyncCoordinator(outbox: outbox, transport: transport)
        do {
            _ = try await first.drain()
            XCTFail("Expected network failure")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .networkConnectionLost)
        }
        let reopened = NestOutboxFile(directory: dir, scope: scope)
        let retained = try await reopened.load()
        XCTAssertEqual(retained.pending.count, 1)
        let retry = NestSyncCoordinator(outbox: reopened, transport: transport)
        guard case .drained(let count) = try await retry.drain() else { return XCTFail("Expected drain") }
        XCTAssertEqual(count, 1)
        let bodies = await transport.bodies
        XCTAssertEqual(bodies, [try request.rpcBody(), try request.rpcBody()])
        let final = try await reopened.load()
        XCTAssertTrue(final.pending.isEmpty)
    }

    func testConflictStopsLaterWritesAndKeepsLocalPayload() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let outbox = NestOutboxFile(directory: dir, scope: UUID())
        let a = try fixture(), b = try fixture(), c = try fixture()
        for request in [a,b,c] { try await outbox.enqueue(request) }
        let transport = ScriptedTransport([.reply(accepted), .reply(conflict), .reply(accepted)])
        let coordinator = NestSyncCoordinator(outbox: outbox, transport: transport)
        guard case .conflict(let count, let operation, let rev, let raw) = try await coordinator.drain()
        else { return XCTFail("Expected conflict") }
        XCTAssertEqual(count, 1)
        XCTAssertEqual(operation.nonce, b.nonce)
        XCTAssertEqual(rev, 0)
        XCTAssertEqual(raw, conflict)
        let remaining = try await outbox.load()
        XCTAssertEqual(remaining.pending.map(\.id), [b.id,c.id])
        let bodies = await transport.bodies
        XCTAssertEqual(bodies.count, 2)
    }

    func testMalformedReplyRetainsQueue() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let outbox = NestOutboxFile(directory: dir, scope: UUID())
        let request = try fixture()
        try await outbox.enqueue(request)
        let transport = ScriptedTransport([.reply(Data("broken".utf8))])
        let coordinator = NestSyncCoordinator(outbox: outbox, transport: transport)
        do {
            _ = try await coordinator.drain()
            XCTFail("Expected decoding error")
        } catch {}
        let remaining = try await outbox.load()
        XCTAssertEqual(remaining.pending.first?.nonce, request.nonce)
    }

    func testSingleFlightAndCancellationPreservePendingWrite() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let outbox = NestOutboxFile(directory: dir, scope: UUID())
        let request = try fixture()
        try await outbox.enqueue(request)
        let transport = PausedTransport()
        let coordinator = NestSyncCoordinator(outbox: outbox, transport: transport)
        let first = Task { try await coordinator.drain() }
        await transport.waitUntilStarted()
        let concurrent = try await coordinator.drain()
        if case .alreadyRunning = concurrent {} else { XCTFail("Expected single flight") }
        first.cancel()
        await transport.finish(accepted)
        do {
            _ = try await first.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        let remaining = try await outbox.load()
        XCTAssertEqual(remaining.pending.first?.nonce, request.nonce)
    }
}
