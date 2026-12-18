import Foundation

public struct NestRow: Codable, Identifiable, Sendable {
    public let id: String
    public let rev: Int
    public let data: NestItem
    public var valid: Bool { UUID(uuidString: id) != nil && id == data.id && rev > 0 && ["task","event","list","entry"].contains(data.type) && !data.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
public struct NestItem: Codable, Sendable {
    public let id: String
    public let type: String
    public let title: String
    public let owner: String?
    public let date: String?
    public let time: String?
    public let notes: String?
    public let done: Bool?
    public let deleted: Bool?
    public let parent: String?
    public let priority: String?
    public let repeatUntil: String?
    public let completedDates: [String]?
    public let recurrence: String?
    enum CodingKeys: String, CodingKey {
        case id, type, title, owner, date, time, notes, done, deleted, parent, priority, repeatUntil, completedDates
        case recurrence = "repeat"
    }
    public var isImportant: Bool { type == "task" && priority == "high" }
    public var group: String { owner == "a" || owner == "d" ? owner! : "g" }
    public var isRecurring: Bool { ["daily","weekdays","weekly","biweekly","monthly","yearly"].contains(recurrence ?? "") && !(date ?? "").isEmpty }
    public func completed(on day: String) -> Bool { isRecurring ? (completedDates ?? []).contains(day) : done == true }
}
public struct NestOccurrence: Identifiable, Sendable {
    public var id: String { row.id + ":" + day }
    public let row: NestRow
    public let day: String
    public var completed: Bool { row.data.completed(on: day) }
}
public enum NestCalendar {
    public static func calendar(zone: TimeZone = .current) -> Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c
    }
    public static func key(_ date: Date, calendar c: Calendar = calendar()) -> String {
        let p = c.dateComponents([.year,.month,.day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }
    public static func date(_ key: String, calendar c: Calendar = calendar()) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let d = c.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)), self.key(d, calendar: c) == key else { return nil }
        return d
    }
    public static func occurs(_ item: NestItem, on day: String, calendar c: Calendar = calendar()) -> Bool {
        guard item.deleted != true, let startKey = item.date, let start = date(startKey, calendar: c), let target = date(day, calendar: c), day >= startKey else { return false }
        guard item.isRecurring else { return day == startKey }
        if let end = item.repeatUntil, !end.isEmpty, day > end { return false }
        let diff = c.dateComponents([.day], from: start, to: target).day ?? -1
        guard diff >= 0 else { return false }
        switch item.recurrence {
        case "daily": return true
        case "weekdays": return (2...6).contains(c.component(.weekday, from: target))
        case "weekly": return diff % 7 == 0
        case "biweekly": return diff % 14 == 0
        case "monthly", "yearly":
            let maxDay = c.range(of: .day, in: .month, for: target)?.count ?? 0
            return c.component(.day, from: target) == min(c.component(.day, from: start), maxDay) && (item.recurrence == "monthly" || c.component(.month, from: target) == c.component(.month, from: start))
        default: return false
        }
    }
    public static func matchesOwner(_ group: String, filter: String) -> Bool {
        switch filter {
        case "all": return true
        case "a+g": return group == "a" || group == "g"
        case "d+g": return group == "d" || group == "g"
        default: return group == filter
        }
    }
    public static func agenda(_ rows: [NestRow], day: String, owner: String = "all", calendar c: Calendar = calendar()) -> [NestOccurrence] {
        rows.filter { $0.valid && ["task","event"].contains($0.data.type) && matchesOwner($0.data.group, filter: owner) && occurs($0.data, on: day, calendar: c) }
            .map { NestOccurrence(row: $0, day: day) }
            .sorted { precedes($0.row, completed: $0.row.data.type == "task" && $0.completed, $1.row, otherCompleted: $1.row.data.type == "task" && $1.completed) }
    }

    /// Active timed items retain chronological order; active untimed important
    /// tasks precede ordinary ones. Completed tasks always follow active items.
    public static func hasTime(_ time: String?) -> Bool {
        (time ?? "").range(of: "^(?:[01][0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) != nil
    }

    public static func orderKey(time: String?, important: Bool, completed: Bool, title: String, id: String) -> (Int, String, Int, String, String) {
        let clock = time ?? ""
        let timed = hasTime(time)
        return (completed ? 1 : 0, timed ? clock : "99:99", !timed && important ? 0 : 1, title.lowercased(), id)
    }

    public static func precedes(_ lhs: NestRow, completed: Bool, _ rhs: NestRow, otherCompleted: Bool) -> Bool {
        let a = lhs.data, b = rhs.data
        return orderKey(time: a.time, important: a.isImportant, completed: completed, title: a.title, id: lhs.id)
             < orderKey(time: b.time, important: b.isImportant, completed: otherCompleted, title: b.title, id: rhs.id)

    }
}
public struct WidgetSnapshot: Codable, Sendable {
    public let created: Date
    public let day: String
    public let counts: [String: Int]
    public let totals: [String: Int]
    public static let storageKey = "nest-widget-summary-v1"
    public static let group = "group.com.stralevl87.nest"
    public static func make(rows: [NestRow], now: Date = Date(), calendar c: Calendar = NestCalendar.calendar()) -> Self {
        let day = NestCalendar.key(now, calendar: c)
        var counts: [String:Int] = [:], totals: [String:Int] = [:]
        for owner in ["all","a","d","g"] {
            let tasks = NestCalendar.agenda(rows, day: day, owner: owner, calendar: c).filter { $0.row.data.type == "task" }
            counts[owner] = tasks.filter { !$0.completed }.count
            totals[owner] = tasks.count
        }
        return Self(created: now, day: day, counts: counts, totals: totals)
    }
    public var valid: Bool {
        let owners = Set(["all","a","d","g"])
        guard Set(counts.keys) == owners, Set(totals.keys) == owners,
              NestCalendar.date(day) != nil else { return false }
        for owner in owners {
            guard let count = counts[owner], let total = totals[owner],
                  count >= 0, total >= count else { return false }
        }
        // Subtract rather than add untrusted integers to avoid overflow.
        guard let allCount = counts["all"], let aCount = counts["a"], let dCount = counts["d"], let gCount = counts["g"],
              let allTotal = totals["all"], let aTotal = totals["a"], let dTotal = totals["d"], let gTotal = totals["g"],
              aCount <= allCount, dCount <= allCount - aCount, gCount == allCount - aCount - dCount,
              aTotal <= allTotal, dTotal <= allTotal - aTotal, gTotal == allTotal - aTotal - dTotal else { return false }
        return true
    }
    public func expiry(calendar c: Calendar = NestCalendar.calendar()) -> Date {
        let midnight = c.dateInterval(of: .day, for: created)?.end ?? created
        return min(created.addingTimeInterval(1800), midnight)
    }
    public func isCurrent(now: Date = Date(), calendar c: Calendar = NestCalendar.calendar()) -> Bool {
        valid && day == NestCalendar.key(now, calendar: c) && now >= created && now < expiry(calendar: c)
    }
}
