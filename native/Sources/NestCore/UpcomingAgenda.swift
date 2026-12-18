import Foundation

public extension NestCalendar {
    /// Future agenda entries, ordered by day and existing agenda ordering.
    /// One candidate stream per record avoids scanning empty days across the entire family.
    static func upcoming(_ rows: [NestRow], after day: String, owner: String = "all",
                         limit: Int = 5, calendar c: Calendar = calendar()) -> [NestOccurrence] {
        guard limit > 0, let selected = date(day, calendar: c),
              let tomorrow = c.date(byAdding: .day, value: 1, to: selected) else { return [] }
        var result: [NestOccurrence] = []
        for row in rows {
            let item = row.data
            guard row.valid, item.deleted != true, ["task", "event"].contains(item.type),
                  matchesOwner(item.group, filter: owner),
                  let startKey = item.date, let start = date(startKey, calendar: c) else { continue }
            if !item.isRecurring {
                if startKey > day, item.type == "event" || !item.completed(on: startKey) {
                    result.append(NestOccurrence(row: row, day: startKey))
                }
                continue
            }
            var cursor = max(start, tomorrow)
            let completed = Set(item.completedDates ?? [])
            var accepted = 0
            while accepted < limit {
                let candidate: Date
                switch item.recurrence {
                case "weekly", "biweekly":
                    let interval = item.recurrence == "weekly" ? 7 : 14
                    let elapsed = c.dateComponents([.day], from: start, to: cursor).day ?? 0
                    let offset = (interval - elapsed % interval) % interval
                    guard let next = c.date(byAdding: .day, value: offset, to: cursor) else { return [] }
                    candidate = next
                case "monthly", "yearly":
                    let yearly = item.recurrence == "yearly"
                    var parts = c.dateComponents([.year, .month], from: cursor)
                    if yearly { parts.month = c.component(.month, from: start) }
                    parts.day = 1; parts.hour = 12
                    guard var base = c.date(from: parts) else { return [] }
                    func clamped(_ month: Date) -> Date? {
                        guard let days = c.range(of: .day, in: .month, for: month) else { return nil }
                        return c.date(byAdding: .day, value: min(c.component(.day, from: start), days.count) - 1, to: month)
                    }
                    guard var next = clamped(base) else { return [] }
                    if next < cursor {
                        guard let later = c.date(byAdding: yearly ? .year : .month, value: 1, to: base) else { return [] }
                        base = later
                        guard let adjusted = clamped(base) else { return [] }
                        next = adjusted
                    }
                    candidate = next
                case "weekdays":
                    let weekday = c.component(.weekday, from: cursor)
                    let offset = weekday == 7 ? 2 : weekday == 1 ? 1 : 0
                    guard let next = c.date(byAdding: .day, value: offset, to: cursor) else { return [] }
                    candidate = next
                default:
                    candidate = cursor
                }
                let candidateKey = key(candidate, calendar: c)
                if let end = item.repeatUntil, !end.isEmpty, candidateKey > end { break }
                guard occurs(item, on: candidateKey, calendar: c) else { break }
                if item.type == "event" || !completed.contains(candidateKey) {
                    result.append(NestOccurrence(row: row, day: candidateKey))
                    accepted += 1
                }
                guard let next = c.date(byAdding: .day, value: 1, to: candidate), next > cursor else { break }
                cursor = next
            }
        }
        return Array(result.sorted {
            if $0.day != $1.day { return $0.day < $1.day }
            return precedes($0.row, completed: false, $1.row, otherCompleted: false)
        }.prefix(limit))
    }

    static func hasActiveAgenda(_ agenda: [NestOccurrence]) -> Bool {
        agenda.contains { $0.row.data.type == "event" || !$0.completed }
    }
}
