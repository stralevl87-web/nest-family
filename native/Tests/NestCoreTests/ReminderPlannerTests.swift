import Foundation
import XCTest
@testable import NestCore

final class ReminderPlannerTests: XCTestCase {
    private let zone = TimeZone(identifier: "Europe/Minsk")!
    private func date(_ key: String, hour: Int) throws -> Date {
        let c = NestCalendar.calendar(zone: zone)
        return try XCTUnwrap(c.date(bySettingHour: hour, minute: 0, second: 0,
            of: XCTUnwrap(NestCalendar.date(key, calendar: c))))
    }
    private func record(_ suffix: Int, fields: String) throws -> NestEditableRecord {
        let id = String(format: "00000000-0000-4000-8000-%012d", suffix)
        let raw = Data("{\"id\":\"\(id)\",\"title\":\"Fixture\",\"reminderTz\":\"Europe/Minsk\",\(fields)}".utf8)
        return try NestEditableRecord(id: id, revision: 1, payload: raw)
    }

    func testWebPushAndUnverifiedDeliveryNeverScheduleLocalDuplicates() throws {
        let task = try record(1, fields: #""type":"task","owner":"g","date":"2026-12-16","reminderTime":"10:00""#)
        let now = try date("2026-12-16", hour: 8)
        for delivery in [NestReminderDelivery.existingWebPush, .unavailable] {
            XCTAssertTrue(try NestReminderPlanner.plan(records: [task], person: "a", delivery: delivery, now: now).occurrences.isEmpty)
        }
        let local = try NestReminderPlanner.plan(records: [task], person: "a", delivery: .isolatedFixture, now: now)
        XCTAssertEqual(local.occurrences.count, 1)
        XCTAssertEqual(local.occurrences.first?.fireAt, try date("2026-12-16", hour: 10))
    }

    func testUnconfirmedNewTaskOnlyInIsolatedFixture() throws {
        let original = try record(99, fields: #""type":"task","owner":"g","date":"2026-12-16","reminderTime":"10:00""#)
        let local = try NestEditableRecord(id: original.row.id, revision: 0, payload: original.payload)
        let now = try date("2026-12-16", hour: 8)
        XCTAssertEqual(try NestReminderPlanner.plan(records: [local], person: "a", delivery: .isolatedFixture, now: now).occurrences.count, 1)
        XCTAssertTrue(try NestReminderPlanner.plan(records: [local], person: "a", delivery: .nativeOnlyConfirmed, now: now).occurrences.isEmpty)
    }

    func testOwnerRecurrenceCompletionAndEventDayBefore() throws {
        let recurring = try record(1, fields: #""type":"task","owner":"a","date":"2026-12-16","repeat":"daily","repeatUntil":"2026-12-18","completedDates":["2026-12-16"],"reminderTime":"10:00""#)
        let other = try record(2, fields: #""type":"task","owner":"d","date":"2026-12-16","reminderTime":"09:00""#)
        let event = try record(3, fields: #""type":"event","owner":"g","date":"2026-12-17","time":"10:00","reminderOffsets":[0,1440]"#)
        let deleted = try record(4, fields: #""type":"task","owner":"g","date":"2026-12-16","deleted":true,"reminderTime":"11:00""#)
        let plan = try NestReminderPlanner.plan(records: [recurring,other,event,deleted], person: "a", delivery: .isolatedFixture, now: date("2026-12-16", hour: 8))
        XCTAssertEqual(plan.occurrences.count, 4)
        XCTAssertEqual(plan.occurrences.filter { $0.recordID == recurring.row.id }.map(\.day), ["2026-12-17","2026-12-18"])
        XCTAssertEqual(plan.occurrences.first?.recordID, event.row.id)
        XCTAssertEqual(plan.occurrences.first?.fireAt, try date("2026-12-16", hour: 10))
        XCTAssertFalse(plan.occurrences.contains { $0.recordID == other.row.id || $0.recordID == deleted.row.id })
    }

    func testReconciliationIsIdempotentAndLeavesOtherRequestsAlone() throws {
        let task = try record(1, fields: #""type":"task","owner":"g","date":"2026-12-16","reminderTime":"10:00""#)
        let now = try date("2026-12-16", hour: 8)
        let desired = try NestReminderPlanner.plan(records: [task], person: "a", delivery: .isolatedFixture, now: now)
        let first = try NestReminderDelta.make(existing: [], desired: desired)
        XCTAssertEqual(first.upsert.count, 1)
        let unchanged = try NestReminderDelta.make(existing: desired.occurrences, desired: desired)
        XCTAssertTrue(unchanged.upsert.isEmpty)
        XCTAssertTrue(unchanged.remove.isEmpty)
        let unrelated = NestReminderOccurrence(id: "other-app-request", recordID: task.row.id, day: "2026-12-16", fireAt: now, title: "Other")
        let disabled = try NestReminderPlanner.plan(records: [task], person: "a", delivery: .existingWebPush, now: now)
        let delta = try NestReminderDelta.make(existing: desired.occurrences + [unrelated], desired: disabled)
        XCTAssertEqual(delta.remove, desired.occurrences.map(\.id))
        XCTAssertTrue(delta.upsert.isEmpty)
    }

    func testScheduleIsBoundedAndEarliestFirst() throws {
        let records = try (1...60).map { try record($0, fields: #""type":"task","owner":"g","date":"2026-12-16","reminderTime":"10:00""#) }
        let plan = try NestReminderPlanner.plan(records: records, person: "d", delivery: .isolatedFixture, now: date("2026-12-16", hour: 8))
        XCTAssertEqual(plan.occurrences.count, 48)
        XCTAssertEqual(plan.omittedCount, 12)
        XCTAssertEqual(Set(plan.occurrences.map(\.id)).count, 48)
    }
}
