import XCTest
@testable import NestCore

final class DemoActionBoardTests: XCTestCase {
    func testDuplicateAndStaleTapCannotOverwriteUndo() throws {
        let day = "2026-12-17"
        var board = NestDemoActionBoard(day: day)
        let initial = board.version
        XCTAssertTrue(try board.apply(id: "order", day: day, version: initial, completed: true, today: day))
        XCTAssertFalse(try board.apply(id: "order", day: day, version: initial, completed: true, today: day))
        XCTAssertTrue(try board.apply(id: "order", day: day, version: board.version, completed: false, today: day))
        XCTAssertFalse(try board.apply(id: "order", day: day, version: initial, completed: true, today: day))
        XCTAssertTrue(board.completed.isEmpty)
    }

    func testWrongDayOrTaskRejectedAndStateRoundTrips() throws {
        let day = "2026-12-17"
        var board = NestDemoActionBoard(day: day)
        XCTAssertThrowsError(try board.apply(id: "unknown", day: day, version: board.version, completed: true, today: day))
        XCTAssertThrowsError(try board.apply(id: "order", day: day, version: board.version, completed: true, today: "2026-12-18"))
        XCTAssertTrue(try board.apply(id: "groceries", day: day, version: board.version, completed: true, today: day))
        let restored = try JSONDecoder().decode(NestDemoActionBoard.self, from: JSONEncoder().encode(board))
        XCTAssertTrue(restored.valid)
        XCTAssertEqual(restored.version, board.version)
        XCTAssertEqual(restored.completed, ["groceries"])
    }
}
