import Foundation
import XCTest
@testable import NestCore

final class FamilyMonthGridTests: XCTestCase {
    private let c = NestCalendar.calendar(zone: TimeZone(identifier: "Europe/Minsk")!)

    private func row(_ n: Int, date: String, type: String = "task", owner: String = "a",
                     recurrence: String? = nil, end: String? = nil,
                     completed: [String] = [], deleted: Bool = false) throws -> NestRow {
        let id = String(format: "00000000-0000-4000-8000-%012d", n)
        var item: [String: Any] = ["id": id, "title": "Entry", "type": type, "owner": owner,
            "date": date, "completedDates": completed, "deleted": deleted]
        if let recurrence { item["repeat"] = recurrence }
        if let end { item["repeatUntil"] = end }
        return try JSONDecoder().decode(NestRow.self, from: JSONSerialization.data(withJSONObject: ["id": id, "rev": 1, "data": item]))
    }

    func testMondayFirstAndAdjacentMonths() throws {
        let date = try XCTUnwrap(NestCalendar.date("2026-12-18", calendar: c))
        let cells = NestMonthGrid.days(containing: date, rows: [], calendar: c)
        XCTAssertEqual(cells.count, 35)
        XCTAssertEqual(cells.first?.id, "2026-11-30")
        XCTAssertEqual(cells.last?.id, "2027-01-03")
        XCTAssertEqual(cells.filter(\.inMonth).count, 31)
    }

    func testOwnerIndicatorsAndCounts() throws {
        let date = try XCTUnwrap(NestCalendar.date("2026-12-18", calendar: c))
        let rows = try [
            row(1, date: "2026-12-18"),
            row(2, date: "2026-12-18", type: "event", owner: "d"),
            row(3, date: "2026-12-18", owner: "g"),
            row(4, date: "2026-12-18", owner: "g", deleted: true),
            row(5, date: "2026-12-18", type: "list")
        ]
        let cells = NestMonthGrid.days(containing: date, rows: rows, calendar: c)
        let day = try XCTUnwrap(cells.first { $0.id == "2026-12-18" })
        XCTAssertEqual(day.groups, ["a","d","g"])
        XCTAssertEqual(day.taskCount, 2)
        XCTAssertEqual(day.eventCount, 1)
        let filtered = try XCTUnwrap(NestMonthGrid.days(containing: date, rows: rows, owner: "d", calendar: c).first { $0.id == day.id })
        XCTAssertEqual(filtered.groups, ["d"])
        XCTAssertEqual(filtered.taskCount, 0)
        XCTAssertEqual(filtered.eventCount, 1)
    }

    func testRepeatsAndCompletionPerDate() throws {
        let date = try XCTUnwrap(NestCalendar.date("2026-12-18", calendar: c))
        let repeating = try row(1, date: "2026-12-17", recurrence: "daily", end: "2026-12-19", completed: ["2026-12-18"])
        let cells = NestMonthGrid.days(containing: date, rows: [repeating], calendar: c)
        XCTAssertEqual(cells.filter { $0.taskCount == 1 }.map(\.id), ["2026-12-17","2026-12-18","2026-12-19"])
        XCTAssertEqual(cells.filter { $0.completedCount == 1 }.map(\.id), ["2026-12-18"])
    }

    func testLeapFebruaryAndWeekdayRecurrence() throws {
        let date = try XCTUnwrap(NestCalendar.date("2028-02-01", calendar: c))
        let repeating = try row(1, date: "2028-02-01", recurrence: "weekdays")
        let cells = NestMonthGrid.days(containing: date, rows: [repeating], calendar: c)
        XCTAssertEqual(cells.filter(\.inMonth).count, 29)
        XCTAssertEqual(cells.first { $0.id == "2028-02-05" }?.taskCount, 0)
        XCTAssertEqual(cells.first { $0.id == "2028-02-29" }?.taskCount, 1)
    }
}
