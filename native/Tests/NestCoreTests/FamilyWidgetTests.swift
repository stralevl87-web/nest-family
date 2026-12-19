import XCTest
import Foundation
@testable import NestCore

final class FamilyWidgetTests: XCTestCase {
    private let c = NestCalendar.calendar(zone: TimeZone(secondsFromGMT: 0)!)
    private var now: Date { c.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 12))! }
    private func record(_ fields: [String: Any]) throws -> NestVisibleRecord {
        var object = fields
        let id = UUID().uuidString.lowercased()
        object["id"] = id
        let raw = try JSONSerialization.data(withJSONObject: object)
        let record = try NestEditableRecord(id: id, revision: 1, payload: raw)
        return .init(record: record, status: .cloudCopy, remote: record, localNonce: nil)
    }

    func testCountsPersonalAndUpcomingRecurringFromSameRecords() throws {
        let rows = try [
            record(["type":"task","title":"Личное","owner":"a","date":"2026-12-19","done":false]),
            record(["type":"task","title":"Завершено","owner":"g","date":"2026-12-19","done":true]),
            record(["type":"task","title":"Не мое","owner":"d","date":"2026-12-19","done":false]),
            record(["type":"event","title":"Прошедшее","owner":"a","date":"2026-12-19","time":"09:00"]),
            record(["type":"event","title":"Английский","owner":"g","date":"2026-12-12","time":"15:00","repeat":"weekly",
                    "nestSpace":["space":"v","category":"school"]]),
            record(["type":"event","title":"Диана","owner":"d","date":"2026-12-19","time":"13:00"]),
            record(["type":"event","title":"Удалено","owner":"g","date":"2026-12-19","time":"12:30","deleted":true])
        ]
        let value = NestFamilyWidgetSnapshot.make(rows: rows, profile: "a", now: now, calendar: c)
        XCTAssertEqual(value.counts("personal").remaining, 1)
        XCTAssertEqual(value.counts("personal").total, 2)
        XCTAssertEqual(value.counts("all").total, 3)
        let events = value.nextEvents("personal", now: now, calendar: c)
        XCTAssertEqual(events.first?.title, "Английский")
        XCTAssertEqual(events.first?.member, "v")
        XCTAssertEqual(events.first?.day, "2026-12-19")
        XCTAssertFalse(events.contains { ["Удалено","Прошедшее","Диана"].contains($0.title) })
        let later = now.addingTimeInterval(4 * 3600)
        XCTAssertEqual(value.nextEvents("personal", now: later, calendar: c).first?.day, "2026-12-26")
        XCTAssertTrue(value.isUsable(now: now, calendar: c))
        XCTAssertFalse(value.isUsable(now: now.addingTimeInterval(86400), calendar: c))
    }

    func testOnlyStarredFoldersAndSafeRouteRoundTrip() throws {
        let location = NestSpaceLocation(space: "v", category: "school")
        let id = UUID()
        let request = try NestFamilyContent(kind: .folder, favorite: true).create(title: "Учеба", location: location, id: id)
        let row = try NestEditableRecord(id: request.id, revision: 1, payload: request.originalPayload)
        let visible = NestVisibleRecord(record: row, status: .cloudCopy, remote: row, localNonce: nil)
        let value = NestFamilyWidgetSnapshot.make(rows: [visible], profile: "a", now: now, calendar: c)
        XCTAssertEqual(value.favoriteFolders("v").count, 1)
        XCTAssertTrue(value.favoriteFolders("personal").isEmpty)
        let route = NestFamilyWidgetRoute.folder(location, id.uuidString.lowercased())
        XCTAssertEqual(NestFamilyWidgetRoute(url: try XCTUnwrap(route.url)), route)
        XCTAssertEqual(NestFamilyWidgetRoute(url: try XCTUnwrap(NestFamilyWidgetRoute.day("a+g").url)), .day("a+g"))
        XCTAssertNil(NestFamilyWidgetRoute(url: URL(string: "nest-family://widget/task?bad=1")!))
        XCTAssertNil(NestFamilyWidgetRoute(url: URL(string: "nest-family://widget/task/")!))
        XCTAssertNil(NestFamilyWidgetRoute(url: URL(string: "nest-family://widget/folder/v/school/invalid")!))
    }

    func testNoReloadForIdenticalProjectionForFifteenMinutes() {
        let old = NestFamilyWidgetSnapshot.make(rows: [], profile: "a", now: now, calendar: c)
        let same = NestFamilyWidgetSnapshot.make(rows: [], profile: "a", now: now.addingTimeInterval(10), calendar: c)
        XCTAssertFalse(same.shouldReplace(old))
        let updated = NestFamilyWidgetSnapshot.make(rows: [], profile: "d", now: now.addingTimeInterval(10), calendar: c)
        XCTAssertTrue(updated.shouldReplace(old))
        let aged = NestFamilyWidgetSnapshot.make(rows: [], profile: "a", now: now.addingTimeInterval(900), calendar: c)
        XCTAssertTrue(aged.shouldReplace(old))
    }

    func testExpenseMonthSeparateCurrenciesAndDeletedItems() async throws {
        let store = try NestExpenseStore(transient: .init())
        let a = try NestExpense(day: "2026-12-01", minor: 2000, currency: "BYN", category: "food", owner: "g")
        let b = try NestExpense(day: "2026-12-02", minor: 600, currency: "USD", category: "food", owner: "g")
        let deleted = try NestExpense(day: "2026-12-03", minor: 2000, currency: "BYN", category: "food", owner: "g")
        let previous = try NestExpense(day: "2026-11-30", minor: 500, currency: "BYN", category: "food", owner: "g")
        for item in [a,b,deleted,previous] { try await store.add(item) }
        try await store.setDeleted(deleted.id, true)
        let value = try NestExpenseWidgetSnapshot.make(ledger: await store.snapshot(), day: "2026-12-19", now: now)
        XCTAssertEqual(value.totals, ["BYN":2000,"USD":600])
        XCTAssertTrue(value.isUsable(now: now, day: "2026-12-19"))
        XCTAssertFalse(value.isUsable(now: now, day: "2027-01-01"))
    }
}
