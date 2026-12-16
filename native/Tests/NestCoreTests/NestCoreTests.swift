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

    func testWeekdaysAndRepeatEnd() throws {
        let r = try row("\"date\":\"2026-12-18\",\"repeat\":\"weekdays\",\"repeatUntil\":\"2026-12-21\"")
        XCTAssertTrue(NestCalendar.occurs(r.data, on: "2026-12-18", calendar: c))
        XCTAssertFalse(NestCalendar.occurs(r.data, on: "2026-12-19", calendar: c))
        XCTAssertTrue(NestCalendar.occurs(r.data, on: "2026-12-21", calendar: c))
        XCTAssertFalse(NestCalendar.occurs(r.data, on: "2026-12-22", calendar: c))
    }
    func testBiweeklyAndBeforeStart() throws {
        let r = try row("\"date\":\"2026-12-16\",\"repeat\":\"biweekly\"")
        XCTAssertFalse(NestCalendar.occurs(r.data, on: "2026-12-02", calendar: c))
        XCTAssertFalse(NestCalendar.occurs(r.data, on: "2026-12-23", calendar: c))
        XCTAssertTrue(NestCalendar.occurs(r.data, on: "2026-12-30", calendar: c))
    }
    func testWidgetExpiresAtMidnight() throws {
        let noon = try XCTUnwrap(NestCalendar.date("2026-12-16", calendar: c))
        let late = try XCTUnwrap(c.date(bySettingHour: 23, minute: 55, second: 0, of: noon))
        let s = WidgetSnapshot.make(rows: [], now: late, calendar: c)
        XCTAssertTrue(s.valid)
        XCTAssertTrue(s.isCurrent(now: late, calendar: c))
        XCTAssertEqual(s.expiry(calendar: c), late.addingTimeInterval(300))
        XCTAssertFalse(s.isCurrent(now: late.addingTimeInterval(300), calendar: c))
        XCTAssertFalse(s.isCurrent(now: late.addingTimeInterval(-1), calendar: c))
    }
    func testInvalidWidgetCounts() throws {
        let now = try XCTUnwrap(NestCalendar.date("2026-12-16", calendar: c))
        let s = WidgetSnapshot(created: now, day: "2026-12-16", counts: ["all": 1, "a": 2, "d": 0, "g": 0], totals: ["all": 1, "a": 2, "d": 0, "g": 0])
        XCTAssertFalse(s.valid)
        XCTAssertFalse(s.isCurrent(now: now, calendar: c))
        let negative = WidgetSnapshot(created: now, day: "2026-12-16", counts: ["all": -1, "a": -1, "d": 0, "g": 0], totals: ["all": 0, "a": 0, "d": 0, "g": 0])
        XCTAssertFalse(negative.valid)
        let huge = WidgetSnapshot(created: now, day: "2026-12-16", counts: ["all": Int.max, "a": Int.max, "d": 1, "g": 0], totals: ["all": Int.max, "a": Int.max, "d": 1, "g": 0])
        XCTAssertFalse(huge.valid)
    }
    func testWidgetOwnerCountsAndCompleted() throws {
        let a = try row("\"date\":\"2026-12-16\",\"owner\":\"a\",\"done\":true")
        let d = try row("\"date\":\"2026-12-16\",\"owner\":\"d\"")
        let g = try row("\"date\":\"2026-12-16\",\"owner\":\"legacy\"")
        let now = try XCTUnwrap(NestCalendar.date("2026-12-16", calendar: c))
        let s = WidgetSnapshot.make(rows: [a,d,g], now: now, calendar: c)
        XCTAssertTrue(s.valid)
        XCTAssertEqual(s.counts, ["all":2,"a":0,"d":1,"g":1])
        XCTAssertEqual(s.totals, ["all":3,"a":1,"d":1,"g":1])
    }

    func testSessionRefreshThresholdAndRoundTrip() throws {
        let data = Data(#"{"access_token":"access","refresh_token":"refresh","expires_in":3600}"#.utf8)
        let session = try JSONDecoder().decode(NestSession.self, from: data)
        XCTAssertTrue(session.valid)
        let now = Date(timeIntervalSince1970: 1000)
        let stored = NestStoredSession(session: session, receivedAt: now)
        XCTAssertFalse(stored.needsRefresh(now: now.addingTimeInterval(3539)))
        XCTAssertTrue(stored.needsRefresh(now: now.addingTimeInterval(3540)))
        let restored = try JSONDecoder().decode(NestStoredSession.self, from: JSONEncoder().encode(stored))
        XCTAssertEqual(restored.session.refreshToken, "refresh")
        XCTAssertEqual(restored.expiresAt, stored.expiresAt)
    }
    func testRejectInvalidSession() throws {
        for json in [
            #"{"access_token":"","refresh_token":"r","expires_in":3600}"#,
            #"{"access_token":"a","refresh_token":"","expires_in":3600}"#,
            #"{"access_token":"a","refresh_token":"r","expires_in":0}"#,
            #"{"access_token":"a","refresh_token":"r","expires_in":9999999}"#
        ] {
            XCTAssertFalse(try JSONDecoder().decode(NestSession.self, from: Data(json.utf8)).valid)
        }
        XCTAssertThrowsError(try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"a","expires_in":3600}"#.utf8)))
    }

    func testRefreshRejectionIsExplicit() {
        let rejected = Data(#"{"code":400,"error_code":"refresh_token_not_found","msg":"invalid"}"#.utf8)
        XCTAssertTrue(NestCloud.isRejectedRefresh(status: 400, data: rejected))
        XCTAssertTrue(NestCloud.isRejectedRefresh(status: 401, data: Data(#"{"error_code":"session_expired"}"#.utf8)))
        XCTAssertFalse(NestCloud.isRejectedRefresh(status: 429, data: rejected))
        XCTAssertFalse(NestCloud.isRejectedRefresh(status: 503, data: rejected))
        XCTAssertFalse(NestCloud.isRejectedRefresh(status: 401, data: Data(#"{"message":"temporary"}"#.utf8)))
        XCTAssertFalse(NestCloud.isRejectedRefresh(status: 400, data: Data("not JSON".utf8)))
    }

    func testReadSnapshotScopeAgeAndRoundTrip() throws {
        let scope = UUID()
        let now = Date(timeIntervalSince1970: 2000000)
        let r = try row("\"date\":\"2026-12-16\"")
        let s = NestReadSnapshot(scope: scope, fetchedAt: now, rows: [r])
        let decoded = try JSONDecoder().decode(NestReadSnapshot.self, from: JSONEncoder().encode(s))
        XCTAssertTrue(decoded.usable(scope: scope, now: now))
        XCTAssertFalse(decoded.usable(scope: UUID(), now: now))
        XCTAssertFalse(decoded.usable(scope: scope, now: now.addingTimeInterval(-1)))
        XCTAssertTrue(decoded.usable(scope: scope, now: now.addingTimeInterval(NestReadSnapshot.maxAge)))
        XCTAssertFalse(decoded.usable(scope: scope, now: now.addingTimeInterval(NestReadSnapshot.maxAge + 1)))
    }
    func testReadSnapshotDuplicatesAndEmpty() throws {
        let scope = UUID()
        let now = Date()
        let r = try row("\"date\":\"2026-12-16\"")
        XCTAssertFalse(NestReadSnapshot(scope: scope, fetchedAt: now, rows: [r,r]).usable(scope: scope, now: now))
        XCTAssertTrue(NestReadSnapshot(scope: scope, fetchedAt: now, rows: []).usable(scope: scope, now: now))
    }
    func testSessionScopeSurvivesRotationAndOldFormat() throws {
        let session = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"a","refresh_token":"r","expires_in":3600}"#.utf8))
        let first = NestStoredSession(session: session)
        let rotated = NestStoredSession(session: session, cacheScope: try XCTUnwrap(first.cacheScope))
        XCTAssertEqual(first.cacheScope, rotated.cacheScope)
        XCTAssertNotEqual(first.cacheScope, NestStoredSession(session: session).cacheScope)
        let old = Data(#"{"session":{"access_token":"a","refresh_token":"r","expires_in":3600},"expiresAt":1234}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(NestStoredSession.self, from: old).cacheScope)
    }
}
