import XCTest
@testable import NestCore

final class UpcomingAgendaTests: XCTestCase {
    private let c = NestCalendar.calendar(zone: TimeZone(identifier: "Europe/Minsk")!)
    private let day = "2026-12-18"

    private func row(_ n: Int, _ title: String, date: String? = nil, type: String = "task", owner: String = "g", time: String? = nil, done: Bool = false, deleted: Bool = false, recurrence: String? = nil, end: String? = nil, completed: [String] = []) throws -> NestRow {
        let id = String(format: "00000000-0000-4000-8000-%012d", n)
        var data: [String: Any] = ["id": id, "type": type, "title": title, "owner": owner, "done": done, "deleted": deleted, "completedDates": completed]
        if let date { data["date"] = date }
        if let time { data["time"] = time }
        if let recurrence { data["repeat"] = recurrence }
        if let end { data["repeatUntil"] = end }
        return try JSONDecoder().decode(NestRow.self, from: JSONSerialization.data(withJSONObject: ["id": id, "rev": 1, "data": data]))
    }

    func testOrderAndLimit() throws {
        let rows = try [
            row(1, "Tomorrow later", date: "2026-12-19", time: "18:00"),
            row(2, "Tomorrow early", date: "2026-12-19", type: "event", time: "08:00"),
            row(3, "Tomorrow no time", date: "2026-12-19"),
            row(4, "Sunday", date: "2026-12-20"),
            row(5, "Monday", date: "2026-12-21"),
            row(6, "Tuesday", date: "2026-12-22")
        ]
        XCTAssertEqual(NestCalendar.upcoming(rows, after: day, calendar: c).map { $0.row.data.title }, ["Tomorrow early", "Tomorrow later", "Tomorrow no time", "Sunday", "Monday"])
        XCTAssertEqual(NestCalendar.upcoming(rows, after: day, limit: 3, calendar: c).count, 3)
    }

    func testExcludeTodayPastUndatedDeletedCompletedAndLists() throws {
        let rows = try [
            row(1, "Today", date: day),
            row(2, "Past", date: "2026-12-17"),
            row(3, "Undated"),
            row(4, "Deleted", date: "2026-12-19", deleted: true),
            row(5, "Done", date: "2026-12-19", done: true),
            row(6, "List", date: "2026-12-19", type: "list"),
            row(7, "Future", date: "2026-12-20")
        ]
        XCTAssertEqual(NestCalendar.upcoming(rows, after: day, calendar: c).map { $0.row.data.title }, ["Future"])
    }

    func testOwnerFilter() throws {
        let rows = try [
            row(1, "A", date: "2026-12-19", owner: "a"),
            row(2, "D", date: "2026-12-19", owner: "d"),
            row(3, "G", date: "2026-12-19")
        ]
        for owner in ["a", "d", "g"] {
            XCTAssertEqual(NestCalendar.upcoming(rows, after: day, owner: owner, calendar: c).map { $0.row.data.group }, [owner])
        }
    }

    func testRecurringCompletionEndAndWeekdays() throws {
        let rows = try [
            row(1, "Daily", date: "2026-12-17", recurrence: "daily", end: "2026-12-21", completed: ["2026-12-19"]),
            row(2, "Weekday", date: day, recurrence: "weekdays", end: "2026-12-22")
        ]
        let result = NestCalendar.upcoming(rows, after: day, calendar: c)
        XCTAssertEqual(result.map(\.day), ["2026-12-20", "2026-12-21", "2026-12-21", "2026-12-22"])
        XCTAssertEqual(result.map { $0.row.data.title }, ["Daily", "Daily", "Weekday", "Weekday"])
    }

    func testMonthlyYearlyAndBiweekly() throws {
        let monthly = try row(1, "Monthly", date: "2026-01-31", recurrence: "monthly")
        let yearly = try row(2, "Yearly", date: "2024-02-29", recurrence: "yearly")
        let biweekly = try row(3, "Biweekly", date: "2026-12-04", recurrence: "biweekly")
        XCTAssertEqual(NestCalendar.upcoming([monthly], after: "2027-01-31", limit: 3, calendar: c).map(\.day), ["2027-02-28", "2027-03-31", "2027-04-30"])
        XCTAssertEqual(NestCalendar.upcoming([yearly], after: day, limit: 2, calendar: c).map(\.day), ["2027-02-28", "2028-02-29"])
        XCTAssertEqual(NestCalendar.upcoming([biweekly], after: day, limit: 2, calendar: c).map(\.day), ["2027-01-01", "2027-01-15"])
    }

    func testAutomaticExpansionWhenNoActiveItems() throws {
        let done = try row(1, "Done", date: day, done: true)
        let task = try row(2, "Task", date: day)
        let event = try row(3, "Event", date: day, type: "event")
        XCTAssertFalse(NestCalendar.hasActiveAgenda([]))
        XCTAssertFalse(NestCalendar.hasActiveAgenda(NestCalendar.agenda([done], day: day, calendar: c)))
        XCTAssertTrue(NestCalendar.hasActiveAgenda(NestCalendar.agenda([done, task], day: day, calendar: c)))
        XCTAssertTrue(NestCalendar.hasActiveAgenda(NestCalendar.agenda([event], day: day, calendar: c)))
    }
}
