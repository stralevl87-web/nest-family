import Foundation

public struct NestCalendarDay: Identifiable, Equatable, Sendable {
    public let id: String
    public let number: Int
    public let inMonth: Bool
    public let groups: [String]
    public let taskCount: Int
    public let eventCount: Int
    public let completedCount: Int
}

public enum NestMonthGrid {
    public static func days(containing date: Date, rows: [NestRow], owner: String = "all",
                            calendar c: Calendar = NestCalendar.calendar()) -> [NestCalendarDay] {
        guard let first = c.dateInterval(of: .month, for: date)?.start,
              let range = c.range(of: .day, in: .month, for: date) else { return [] }
        let offset = (c.component(.weekday, from: first) + 5) % 7
        let length = ((offset + range.count + 6) / 7) * 7
        let candidates = rows.filter { $0.valid && ["task","event"].contains($0.data.type)
            && $0.data.deleted != true && NestCalendar.matchesOwner($0.data.group, filter: owner) }
        return (0..<length).compactMap { index in
            guard let d = c.date(byAdding: .day, value: index - offset, to: first) else { return nil }
            let key = NestCalendar.key(d, calendar: c)
            let entries = candidates.filter { NestCalendar.occurs($0.data, on: key, calendar: c) }
            let tasks = entries.filter { $0.data.type == "task" }
            let events = entries.filter { $0.data.type == "event" }
            let groups = Set(entries.map { $0.data.group })
            return NestCalendarDay(id: key, number: c.component(.day, from: d),
                inMonth: index >= offset && index < offset + range.count,
                groups: ["a","d","g"].filter { groups.contains($0) },
                taskCount: tasks.count, eventCount: events.count,
                completedCount: tasks.filter { $0.data.completed(on: key) }.count)
        }
    }
}
