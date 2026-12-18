import Foundation

public enum NestBusyVisibility: String, Codable, CaseIterable, Sendable {
    case full, busy
}

/// Canonical schedule value. All blocks are shared; busy-only titles are
/// redacted by the server for another account, not just hidden by the UI.
public struct NestBusyBlock: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let ownerID: UUID
    public var title: String
    public var firstDay: String
    public var startMinute: Int
    public var endMinute: Int
    public var weekdays: [Int]
    public var repeatUntil: String?
    public var excludedDays: [String]
    public var visibility: NestBusyVisibility

    public init(id: UUID = UUID(), ownerID: UUID, title: String,
                firstDay: String, startMinute: Int, endMinute: Int,
                weekdays: [Int] = [], repeatUntil: String? = nil,
                excludedDays: [String] = [], visibility: NestBusyVisibility = .full) {
        self.id = id; self.ownerID = ownerID; self.title = title
        self.firstDay = firstDay; self.startMinute = startMinute; self.endMinute = endMinute
        self.weekdays = weekdays; self.repeatUntil = repeatUntil
        self.excludedDays = excludedDays; self.visibility = visibility
    }

    public func validate(calendar c: Calendar = NestCalendar.calendar()) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.utf16.count <= 180, NestCalendar.date(firstDay, calendar: c) != nil,
              (0..<1440).contains(startMinute), (1...1440).contains(endMinute), endMinute > startMinute,
              weekdays.allSatisfy({ (1...7).contains($0) }), Set(weekdays).count == weekdays.count,
              repeatUntil.map({ !weekdays.isEmpty && $0 >= firstDay && NestCalendar.date($0, calendar: c) != nil }) ?? true,
              excludedDays.count <= 366, Set(excludedDays).count == excludedDays.count,
              excludedDays.allSatisfy({ $0 >= firstDay && NestCalendar.date($0, calendar: c) != nil }),
              !weekdays.isEmpty || excludedDays.isEmpty
        else { throw NestCloudError.invalidResponse }
    }

    public func occurs(on day: String, calendar c: Calendar = NestCalendar.calendar()) -> Bool {
        guard (try? validate(calendar: c)) != nil, day >= firstDay,
              let date = NestCalendar.date(day, calendar: c),
              !excludedDays.contains(day), repeatUntil.map({ day <= $0 }) ?? true else { return false }
        if weekdays.isEmpty { return firstDay == day }
        let weekday = (c.component(.weekday, from: date) + 5) % 7 + 1
        return weekdays.contains(weekday)
    }

    /// Half-open intervals: one block ending at 18:00 and another starting
    /// at 18:00 do not overlap.
    public func overlaps(_ other: Self, on day: String, calendar c: Calendar = NestCalendar.calendar()) -> Bool {
        occurs(on: day, calendar: c) && other.occurs(on: day, calendar: c) &&
            startMinute < other.endMinute && other.startMinute < endMinute
    }

    public func displayTitle(for viewer: UUID) -> String {
        viewer == ownerID || visibility == .full ? title : "Занят / занята"
    }

    public static func timeLabel(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

public struct NestAvailabilityRecord: Codable, Identifiable, Sendable {
    public let revision: Int
    public let block: NestBusyBlock
    public var id: UUID { block.id }
}
