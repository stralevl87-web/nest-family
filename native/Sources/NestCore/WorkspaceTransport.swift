import Foundation

/// Read and write use the same authenticated scope. Implementations must
/// never silently switch accounts during a synchronization pass.
public protocol NestWorkspaceTransport: NestWriteTransport {
    func readRaw() async throws -> Data
}

public struct NestWorkspaceSyncReport: Sendable {
    public let rows: [NestVisibleRecord]
    public let accepted: Int
    public let remaining: Int
    public let conflict: NestStoredConflict?
}

