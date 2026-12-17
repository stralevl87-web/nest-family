import XCTest
@testable import NestCore

final class WatchOfflineStateTests: XCTestCase {
    let day = "2026-12-17"
    func task(completed: Bool = false, token: String = String(repeating: "a", count: 64), id: String = "00000000-0000-4000-8000-000000000301") -> NestDemoCompanionTask {
        .init(id: id, title: "Демо", owner: "a", day: day, token: token, completed: completed)
    }
    func testOfflineToggleUndoAndPersistence() throws {
        var state = NestWatchOfflineState()
        try state.accept(.init(tasks: [task()]))
        try state.toggle(id: task().id, today: day)
        XCTAssertTrue(state.visible(today: day)[0].completed)
        XCTAssertEqual(state.pending.count, 1)
        let copy = try NestWatchOfflineState.decode(state.encode())
        XCTAssertTrue(copy.visible(today: day)[0].completed)
        XCTAssertEqual(copy.nextRequest(today: day)?.task?.completed, false)
        try state.toggle(id: task().id, today: day)
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertFalse(state.visible(today: day)[0].completed)
    }
    func testLostReplyMustReconcileBeforeUndo() throws {
        var state = NestWatchOfflineState()
        try state.accept(.init(tasks: [task()]))
        try state.toggle(id: task().id, today: day)
        try state.markAttempted(id: task().id)
        XCTAssertThrowsError(try state.toggle(id: task().id, today: day))
        XCTAssertNotNil(state.nextRequest(today: day))
        try state.accept(.init(tasks: [task(completed: true, token: String(repeating: "b", count: 64))]))
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertTrue(state.visible(today: day)[0].completed)
    }
    func testChangedOrMissingRecordDoesNotSilentlyRebase() throws {
        var state = NestWatchOfflineState()
        try state.accept(.init(tasks: [task()]))
        try state.toggle(id: task().id, today: day)
        try state.accept(.init(tasks: [task(token: String(repeating: "b", count: 64))]))
        XCTAssertEqual(state.conflicts(today: day).count, 1)
        XCTAssertNil(state.nextRequest(today: day))
        XCTAssertFalse(state.visible(today: day)[0].completed)
        try state.accept(.init(tasks: []))
        XCTAssertEqual(state.pending.count, 1)
        try state.discardConflict(id: task().id, today: day)
        XCTAssertTrue(state.pending.isEmpty)
    }
    func testFailedReadAndDayRolloverPreservePending() throws {
        var state = NestWatchOfflineState()
        try state.accept(.init(tasks: [task()]))
        try state.toggle(id: task().id, today: day)
        XCTAssertThrowsError(try state.accept(.init(tasks: [], error: "offline")))
        XCTAssertEqual(state.pending.count, 1)
        XCTAssertTrue(state.visible(today: "2026-12-18").isEmpty)
        XCTAssertNil(state.nextRequest(today: "2026-12-18"))
        XCTAssertEqual(state.conflicts(today: "2026-12-18").count, 1)
        XCTAssertThrowsError(try NestWatchOfflineState.decode(Data(repeating: 0, count: 256001)))
    }
}
