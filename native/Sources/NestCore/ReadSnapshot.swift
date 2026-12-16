import Foundation

/// A read-only copy, never used as a source of cloud writes.
public struct NestReadSnapshot: Codable, Sendable {
    public static let maxAge: TimeInterval = 7 * 24 * 60 * 60
    public let scope: UUID
    public let fetchedAt: Date
    public let rows: [NestRow]
    public init(scope: UUID, fetchedAt: Date, rows: [NestRow]) {
        self.scope = scope
        self.fetchedAt = fetchedAt
        self.rows = rows
    }
    public func usable(scope: UUID, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        return self.scope == scope && age >= 0 && age <= Self.maxAge &&
            rows.allSatisfy { $0.valid } && Set(rows.map(\.id)).count == rows.count
    }
}
