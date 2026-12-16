import XCTest
@testable import NestCore
final class NestCoreTests: XCTestCase {
    private let c = NestCalendar.calendar(zone: TimeZone(identifier: "Europe/Minsk")!)
    private func row(_ extra: String) throws -> NestRow {
        let id = "00000000-0000-4000-8000-000000000001"
        let json = "{\"id\":\"\(id)\",\"rev\":1,\"data\":{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"Test\",\(extra)}}"
        return try JSONDecoder().decode(NestRow.self, from: Data(json.utf8))
    }
    func testMonthEnd() throws {
        let r = try row("\"date\":\"2024-01-31\",\"repeat\":\"monthly\"")
        XCTAssertTrue(NestCalendar.occurs(r.data, on: "2024-02-29", calendar: c))
        XCTAssertFalse(NestCalendar.occurs(r.data, on: "2024-03-30", calendar: c))
    }
    func testYearEndAndCompletion() throws {
        let r = try row("\"date\":\"2024-02-29\",\"repeat\":\"yearly\",\"completedDates\":[\"2025-02-28\"]")
        XCTAssertTrue(NestCalendar.occurs(r.data, on: "2025-02-28", calendar: c))
        XCTAssertTrue(r.data.completed(on: "2025-02-28"))
        XCTAssertFalse(r.data.completed(on: "2026-02-28"))
    }
    func testDeletedAndOwner() throws {
        let r = try row("\"date\":\"2026-12-16\",\"owner\":\"a\"")
        XCTAssertEqual(NestCalendar.agenda([r], day: "2026-12-16", owner: "d", calendar: c).count, 0)
        XCTAssertEqual(NestCalendar.agenda([r], day: "2026-12-16", owner: "a", calendar: c).count, 1)
        let deleted = try row("\"date\":\"2026-12-16\",\"deleted\":true")
        XCTAssertFalse(NestCalendar.occurs(deleted.data, on: "2026-12-16", calendar: c))
    }
    func testSnapshotPrivacyAndFreshness() throws {
        let r = try row("\"date\":\"2026-12-16\",\"owner\":\"g\"")
        let now = NestCalendar.date("2026-12-16", calendar: c)!
        let s = WidgetSnapshot.make(rows: [r], now: now, calendar: c)
        XCTAssertEqual(s.counts["all"], 1)
        XCTAssertEqual(s.counts["g"], 1)
        XCTAssertTrue(s.isCurrent(now: now, calendar: c))
        XCTAssertFalse(s.isCurrent(now: now.addingTimeInterval(1800), calendar: c))
        let text = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        XCTAssertFalse(text.contains("Test")); XCTAssertFalse(text.contains(r.id))
    }
    func testInvalidDateAndConfiguration() throws {
        XCTAssertNil(NestCalendar.date("2026-02-30", calendar: c))
        XCTAssertThrowsError(try NestCloud(project: "https://example.com", publicKey: "sb_publishable_test"))
        XCTAssertThrowsError(try NestCloud(project: "https://abc.supabase.co", publicKey: "service_role"))
    }
}
