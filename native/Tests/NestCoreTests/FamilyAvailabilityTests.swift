import Foundation
import XCTest
@testable import NestCore

final class FamilyAvailabilityTests: XCTestCase {
    private let calendar = NestCalendar.calendar(zone: TimeZone(identifier: "Europe/Minsk")!)
    private let owner = UUID()

    func testTwoVisibilityOptionsAndMaskedTitle() {
        XCTAssertEqual(Set(NestBusyVisibility.allCases.map(\.rawValue)), Set(["full","busy"]))
        var block = NestBusyBlock(ownerID: owner, title: "Английский", firstDay: "2026-12-18", startMinute: 1035, endMinute: 1095)
        XCTAssertEqual(block.displayTitle(for: UUID()), "Английский")
        block.visibility = .busy
        XCTAssertEqual(block.displayTitle(for: owner), "Английский")
        XCTAssertEqual(block.displayTitle(for: UUID()), "Занят / занята")
        XCTAssertEqual(NestBusyBlock.timeLabel(1035), "17:15")
    }

    func testWeeklyScheduleAndExceptions() throws {
        let block = NestBusyBlock(ownerID: owner, title: "Работа", firstDay: "2026-12-18", startMinute: 540, endMinute: 780,
                                  weekdays: [1,2,3,4,5], repeatUntil: "2026-12-31", excludedDays: ["2026-12-21"])
        XCTAssertNoThrow(try block.validate(calendar: calendar))
        XCTAssertTrue(block.occurs(on: "2026-12-18", calendar: calendar))
        XCTAssertFalse(block.occurs(on: "2026-12-19", calendar: calendar))
        XCTAssertFalse(block.occurs(on: "2026-12-21", calendar: calendar))
        XCTAssertTrue(block.occurs(on: "2026-12-22", calendar: calendar))
        XCTAssertFalse(block.occurs(on: "2027-01-01", calendar: calendar))
    }

    func testOverlapAndTouchingBoundary() {
        let block = NestBusyBlock(ownerID: owner, title: "Работа", firstDay: "2026-12-18", startMinute: 540, endMinute: 780)
        let other = NestBusyBlock(ownerID: UUID(), title: "Учёба", firstDay: "2026-12-18", startMinute: 720, endMinute: 840)
        let adjacent = NestBusyBlock(ownerID: UUID(), title: "Отдых", firstDay: "2026-12-18", startMinute: 780, endMinute: 840)
        XCTAssertTrue(block.overlaps(other, on: "2026-12-18", calendar: calendar))
        XCTAssertFalse(block.overlaps(adjacent, on: "2026-12-18", calendar: calendar))
        XCTAssertFalse(block.overlaps(other, on: "2026-12-19", calendar: calendar))
    }

    func testInvalidBlocksAreRejected() {
        var block = NestBusyBlock(ownerID: owner, title: "Работа", firstDay: "2026-12-18", startMinute: 540, endMinute: 540)
        XCTAssertThrowsError(try block.validate(calendar: calendar))
        block.endMinute = 780; block.weekdays = [1,1]
        XCTAssertThrowsError(try block.validate(calendar: calendar))
        block.weekdays = []; block.repeatUntil = "2026-12-31"
        XCTAssertThrowsError(try block.validate(calendar: calendar))
        block.repeatUntil = nil; block.firstDay = "2026-02-30"
        XCTAssertThrowsError(try block.validate(calendar: calendar))
    }
}
