import Foundation

/// Read-only, bounded widget projection; never includes notes, binary files,
/// auth credentials, raw record payloads or mutation permissions.
public struct NestWidgetEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let day: String
    public let time: String
    public let owner: String
    public let member: String
    public var isTask: Bool = false
    public var important: Bool = false
}

public struct NestWidgetFolder: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let location: NestSpaceLocation
}

public struct NestFamilyWidgetSnapshot: Codable, Sendable {
    public static let key = "nest-family-widget-v2"
    public let summary: WidgetSnapshot
    public let profile: String
    public let events: [NestWidgetEvent]
    public let tasks: [NestWidgetEvent]
    public let folders: [NestWidgetFolder]

    public static func make(rows: [NestVisibleRecord], profile: String, now: Date = Date(),
                            calendar c: Calendar = NestCalendar.calendar()) -> Self {
        let all = rows.map { $0.record.row }
        let day = NestCalendar.key(now, calendar: c)
        let byID = Dictionary(rows.map { ($0.id, $0.record) }, uniquingKeysWith: { a, _ in a })
        let eventRows = all.filter { $0.data.type == "event" && $0.data.deleted != true }
        let p = c.dateComponents([.hour,.minute], from: now)
        let clock = String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0)
        // Keep independent bounded streams so one member's busy calendar
        // cannot push the other's next event out of the projection.
        var events: [NestWidgetEvent] = []
        for owner in ["a","d","g"] {
            let today = NestCalendar.agenda(eventRows, day: day, owner: owner, calendar: c).filter {
                !NestCalendar.hasTime($0.row.data.time) || ($0.row.data.time ?? "") >= clock
            }
            let future = NestCalendar.upcoming(eventRows, after: day, owner: owner, limit: 6, calendar: c)
            for occurrence in (today + future).prefix(6) {
                let item = occurrence.row.data
                let loc = byID[item.id].flatMap { NestFamilySpaces.location(of: $0) }
                events.append(.init(id: occurrence.id, title: String(item.title.prefix(100)), day: occurrence.day,
                    time: NestCalendar.hasTime(item.time) ? (item.time ?? "") : "",
                    owner: owner, member: loc?.space ?? owner))
            }
        }
        let active = NestCalendar.agenda(all, day: day, calendar: c).filter {
            $0.row.data.type == "task" && !$0.completed
        }
        var tasks: [NestWidgetEvent] = []
        for owner in ["a", "d", "g"] {
            for occurrence in active.lazy.filter({ $0.row.data.group == owner }).prefix(6) {
                let item = occurrence.row.data
                let member = byID[item.id].flatMap { NestFamilySpaces.location(of: $0) }?.space ?? owner
                tasks.append(.init(id: occurrence.id, title: String(item.title.prefix(100)), day: day,
                    time: NestCalendar.hasTime(item.time) ? (item.time ?? "") : "",
                    owner: owner, member: member, isTask: true, important: item.isImportant))
            }
        }
        let folders = rows.filter { row in
            let item = row.record.row.data
            let metadata = NestFamilyContent(record: row.record)
            return item.type == "list" && item.deleted != true && metadata.kind == .folder &&
                metadata.favorite && NestFamilySpaces.location(of: row.record) != nil
        }.compactMap { row -> NestWidgetFolder? in
            guard let location = NestFamilySpaces.location(of: row.record) else { return nil }
            return .init(id: row.id, title: String(row.record.row.data.title.prefix(80)), location: location)
        }.sorted { ($0.location.space, $0.title, $0.id) < ($1.location.space, $1.title, $1.id) }
        // Keep up to eight per person, including both children and shared.
        let limited = ["a","d","v","e","g"].flatMap { member in folders.filter { $0.location.space == member }.prefix(8) }
        return .init(summary: .make(rows: all, now: now, calendar: c),
                     profile: ["a","d"].contains(profile) ? profile : "", events: events, tasks: tasks, folders: limited)
    }

    public static func days(rows: [NestVisibleRecord], profile: String, now: Date = Date(),
                            calendar c: Calendar = NestCalendar.calendar()) -> [Self] {
        let today = make(rows: rows, profile: profile, now: now, calendar: c)
        guard let midnight = c.dateInterval(of: .day, for: now)?.end else { return [today] }
        let next = make(rows: rows, profile: profile, now: midnight, calendar: c)
        // Keep the actual capture time even when showing tomorrow's cached agenda.
        let summary = WidgetSnapshot(created: now, day: next.summary.day,
            counts: next.summary.counts, totals: next.summary.totals)
        return [today, Self(summary: summary, profile: next.profile, events: next.events,
                            tasks: next.tasks, folders: next.folders)]
    }

    public func agendaItems(_ selection: String, now: Date,
                            calendar c: Calendar = NestCalendar.calendar()) -> [NestWidgetEvent] {
        guard isUsable(now: now, calendar: c) else { return [] }
        let visible = tasks.filter { NestCalendar.matchesOwner($0.owner, filter: filter(selection)) }
        let items = visible + nextEvents(selection, now: now, calendar: c)
        return items.sorted { left, right in
            if left.day != right.day { return left.day < right.day }
            let a = NestCalendar.orderKey(time: left.time, important: left.important, completed: false, title: left.title, id: left.id)
            let b = NestCalendar.orderKey(time: right.time, important: right.important, completed: false, title: right.title, id: right.id)
            return a < b
        }
    }

    public func shouldReplace(_ old: Self) -> Bool {
        summary.day != old.summary.day || summary.counts != old.summary.counts ||
            summary.totals != old.summary.totals || profile != old.profile ||
            tasks != old.tasks || events != old.events || folders != old.folders ||
            summary.created < old.summary.created || summary.created.timeIntervalSince(old.summary.created) >= 900
    }
    public func isUsable(now: Date, calendar c: Calendar = NestCalendar.calendar()) -> Bool {
        summary.valid && summary.created <= now && summary.day == NestCalendar.key(now, calendar: c) &&
        tasks.count <= 18 && events.count <= 18 && folders.count <= 40
    }
    public func filter(_ selection: String) -> String {
        selection == "personal" ? (profile.isEmpty ? "all" : profile + "+g") : selection
    }
    public func counts(_ selection: String) -> (remaining: Int, total: Int) {
        let owner = filter(selection)
        let keys = owner == "a+g" ? ["a","g"] : owner == "d+g" ? ["d","g"] : [owner]
        return (keys.reduce(0) { $0 + (summary.counts[$1] ?? 0) },
                keys.reduce(0) { $0 + (summary.totals[$1] ?? 0) })
    }
    public func nextEvents(_ selection: String, now: Date, calendar c: Calendar = NestCalendar.calendar()) -> [NestWidgetEvent] {
        let day = NestCalendar.key(now, calendar: c)
        let p = c.dateComponents([.hour,.minute], from: now)
        let clock = String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0)
        return events.filter {
            NestCalendar.matchesOwner($0.owner, filter: filter(selection)) &&
                ($0.day > day || ($0.day == day && ($0.time.isEmpty || $0.time >= clock)))
        }.sorted { ($0.day, $0.time.isEmpty ? "99:99" : $0.time, $0.title, $0.id) <
                    ($1.day, $1.time.isEmpty ? "99:99" : $1.time, $1.title, $1.id) }
    }
    public func favoriteFolders(_ selection: String) -> [NestWidgetFolder] {
        let owner = filter(selection)
        return folders.filter { folder in
            owner == "all" || folder.location.space == owner ||
            (owner == "a+g" && ["a","g"].contains(folder.location.space)) ||
            (owner == "d+g" && ["d","g"].contains(folder.location.space))
        }
    }
}

public struct NestExpenseWidgetSnapshot: Codable, Sendable {
    public static let key = "nest-expense-widget-v2"
    public let created: Date
    public let month: String
    public let totals: [String: Int64]
    public static func make(ledger: NestExpenseLedger, day: String, now: Date = Date()) throws -> Self {
        let range = try NestExpenseCalendar.range(.month, containing: day)
        let totals = try NestExpenseMath.totals(ledger.active, range: range)
        return .init(created: now, month: String(day.prefix(7)), totals: totals)
    }
    public func isUsable(now: Date, day: String) -> Bool {
        created <= now && month == String(day.prefix(7)) && now.timeIntervalSince(created) < 86400
    }
}

/// Navigation only. All destinations are revalidated inside an authenticated app.
public enum NestFamilyWidgetRoute: Equatable, Sendable {
    case task, event, quick, photos, expenses, schedule, folders, day(String), folder(NestSpaceLocation, String)

    public var url: URL? {
        let path: String
        switch self {
        case .task: path = "task"
        case .event: path = "event"
        case .quick: path = "quick"
        case .photos: path = "photos"
        case .expenses: path = "expenses"
        case .schedule: path = "schedule"
        case .folders: path = "folders"
        case .day(let filter):
            guard ["all","a","d","g","a+g","d+g"].contains(filter) else { return nil }
            path = "day/" + filter
        case .folder(let location, let id):
            guard location.valid, UUID(uuidString: id)?.uuidString.lowercased() == id else { return nil }
            path = "folder/" + location.space + "/" + location.category + "/" + id
        }
        return URL(string: "nest-family://widget/" + path)
    }

    public init?(url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme == "nest-family", c.host == "widget", c.user == nil, c.password == nil,
              c.port == nil, c.query == nil, c.fragment == nil else { return nil }
        let pieces = c.percentEncodedPath.split(separator: "/").map(String.init)
        switch pieces.first {
        case "task" where pieces.count == 1: self = .task
        case "event" where pieces.count == 1: self = .event
        case "quick" where pieces.count == 1: self = .quick
        case "photos" where pieces.count == 1: self = .photos
        case "expenses" where pieces.count == 1: self = .expenses
        case "schedule" where pieces.count == 1: self = .schedule
        case "folders" where pieces.count == 1: self = .folders
        default:
            if pieces.count == 2, pieces[0] == "day" { self = .day(pieces[1]) }
            else if pieces.count == 4, pieces[0] == "folder" {
                self = .folder(.init(space: pieces[1], category: pieces[2]), pieces[3])
            } else { return nil }
        }
        guard self.url?.absoluteString == url.absoluteString else { return nil }
    }
}

public struct NestFamilyWidgetRequest: Equatable, Sendable {
    public let id = UUID()
    public let route: NestFamilyWidgetRoute
    public init(route: NestFamilyWidgetRoute) { self.route = route }
}
