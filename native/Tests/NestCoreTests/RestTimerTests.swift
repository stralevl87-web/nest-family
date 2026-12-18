import Foundation
import XCTest
@testable import NestCore

final class RestTimerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testDeadlineSurvivesEncodingAndElapsedTime() throws {
        let timer = try NestRestTimer(title: "Читать книгу", minutes: 20, now: start)
        let data = try JSONEncoder().encode(timer)
        let restored = try JSONDecoder().decode(NestRestTimer.self, from: data)
        XCTAssertEqual(restored, timer)
        XCTAssertTrue(restored.valid)
        XCTAssertEqual(restored.remaining(at: start.addingTimeInterval(61)), 1139)
        XCTAssertEqual(restored.remaining(at: start.addingTimeInterval(1201)), 0)
        XCTAssertTrue(restored.finished(at: start.addingTimeInterval(1200)))
    }

    func testPauseResumeAndReopen() throws {
        var timer = try NestRestTimer(title: "Прогулка", minutes: 10, now: start)
        timer.pause(at: start.addingTimeInterval(120))
        XCTAssertTrue(timer.isPaused)
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(4000)), 480)
        timer = try JSONDecoder().decode(NestRestTimer.self, from: JSONEncoder().encode(timer))
        let resume = start.addingTimeInterval(5000)
        timer.resume(at: resume)
        XCTAssertFalse(timer.isPaused)
        XCTAssertEqual(timer.remaining(at: resume), 480)
        XCTAssertEqual(timer.remaining(at: resume.addingTimeInterval(480)), 0)
    }

    func testFinishedTimerCannotBeResumedOrPaused() throws {
        var timer = try NestRestTimer(title: "Музыка", minutes: 1, now: start)
        let end = start.addingTimeInterval(60)
        timer.pause(at: end)
        timer.resume(at: end)
        XCTAssertFalse(timer.isPaused)
        XCTAssertTrue(timer.finished(at: end))
    }

    func testRestCatalogIsCompleteAndValid() throws {
        let groups = NestRestCatalog.groups
        let activities = groups.flatMap(\.activities)
        XCTAssertEqual(groups.count, 6)
        XCTAssertEqual(activities.count, 36)
        XCTAssertEqual(Set(groups.map(\.id)).count, groups.count)
        XCTAssertEqual(Set(activities.map(\.id)).count, activities.count)
        for activity in activities {
            XCTAssertFalse(activity.icon.isEmpty)
            XCTAssertNoThrow(try NestRestTimer(title: activity.title, minutes: activity.minutes, now: start))
        }
    }

    func testValidationAndLabels() throws {
        XCTAssertThrowsError(try NestRestTimer(title: " ", minutes: 5))
        XCTAssertThrowsError(try NestRestTimer(title: "Отдых", minutes: 0))
        XCTAssertThrowsError(try NestRestTimer(title: "Отдых", minutes: 721))
        XCTAssertEqual(NestRestTimer.label(seconds: 61), "01:01")
        XCTAssertEqual(NestRestTimer.label(seconds: 3661), "1:01:01")
        XCTAssertEqual(NestRestTimer.label(seconds: -1), "00:00")
        let timer = try NestRestTimer(title: "Отдых", minutes: 1, now: start)
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(-100)), 60)
    }
}
