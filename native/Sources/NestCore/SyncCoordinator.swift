import Foundation

/// Transport is injected. No production endpoint or credentials are used by
/// the coordinator itself. A retry must send the unchanged request and nonce.
public protocol NestWriteTransport: Sendable {
    func send(_ request: NestWriteRequest) async throws -> Data
}

public enum NestDrainResult: Sendable {
    case drained(accepted: Int)
    case alreadyRunning
    case conflict(accepted: Int, operation: NestPendingWrite, revision: Int, rawResponse: Data)
}

/// Own exactly one coordinator and outbox actor per active login scope.
/// A failed/cancelled drain retains the current unacknowledged operation.
/// Stop at the first conflict until a user explicitly resolves it.
public actor NestSyncCoordinator {
    private let outbox: NestOutboxFile
    private let transport: any NestWriteTransport
    private var running = false

    public init(outbox: NestOutboxFile, transport: any NestWriteTransport) {
        self.outbox = outbox
        self.transport = transport
    }

    public func drain() async throws -> NestDrainResult {
        guard !running else { return .alreadyRunning }
        running = true
        defer { running = false }
        var accepted = 0
        // Drain only the initial snapshot: newly enqueued work is handled
        // by the next trigger, preventing an unbounded synchronization run.
        let initial = try await outbox.load()
        if let conflict = initial.conflict {
            return .conflict(accepted: 0, operation: conflict.operation,
                             revision: try conflict.revision, rawResponse: conflict.rawResponse)
        }
        for operation in initial.pending {
            try Task.checkCancellation()
            let request = try operation.request()
            let response = try await transport.send(request)
            try Task.checkCancellation()
            switch try NestWriteResult.decode(response, for: request) {
            case .accepted:
                guard try await outbox.acknowledge(id: operation.id,
                    nonce: operation.nonce, response: response) else {
                    throw NestCloudError.invalidResponse
                }
                accepted += 1
            case .conflict(let revision, let raw):
                try await outbox.recordConflict(id: operation.id, nonce: operation.nonce, response: raw)
                return .conflict(accepted: accepted, operation: operation,
                                 revision: revision, rawResponse: raw)
            }
        }
        return .drained(accepted: accepted)
    }

    /// No resolution is allowed while a network drain is in flight.
    public func resolveConflict(nonce: UUID, reviewedResponse: Data,
                                choice: NestConflictChoice) async throws {
        guard !running else { throw NestCloudError.invalidResponse }
        running = true
        defer { running = false }
        try await outbox.resolveConflict(nonce: nonce, reviewedResponse: reviewedResponse, choice: choice)
    }
}
