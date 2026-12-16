import Foundation

/// Deliberately independent synthetic board, never a family account.
public struct NestDemoActionBoard: Codable, Sendable {
    public static let ids = ["order", "appointment", "groceries"]
    public let day: String
    public private(set) var version: UUID
    public private(set) var completed: Set<String>

    public init(day: String) {
        self.day = day
        version = UUID()
        completed = []
    }

    public var valid: Bool {
        NestCalendar.date(day) != nil && completed.isSubset(of: Set(Self.ids))
    }

    /// Compare-and-set. A repeated or outdated widget tap cannot change newer state.
    @discardableResult
    public mutating func apply(id: String, day: String, version: UUID,
                               completed desired: Bool, today: String) throws -> Bool {
        guard valid, Self.ids.contains(id), self.day == day, day == today else {
            throw NestCloudError.invalidResponse
        }
        guard self.version == version else { return false }
        guard completed.contains(id) != desired else { return false }
        if desired { completed.insert(id) } else { completed.remove(id) }
        self.version = UUID()
        return true
    }
}
