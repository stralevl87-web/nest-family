import XCTest
@testable import NestCore

final class DemoCompanionWireTests: XCTestCase {
    private func task(id: String = "00000000-0000-4000-8000-000000000301",
                      token: String = String(repeating: "a", count: 64),
                      day: String = "2026-12-17") -> NestDemoCompanionTask {
        .init(id: id, title: "Демо", owner: "a", day: day, token: token, completed: false)
    }
    func testReadAndActionRoundTrip() throws {
        let read = try NestDemoCompanionRequest.decode(NestDemoCompanionRequest().encode())
        XCTAssertEqual(read.action, "read")
        XCTAssertNil(read.task)
        let write = try NestDemoCompanionRequest.decode(NestDemoCompanionRequest(task: task()).encode())
        XCTAssertEqual(write.action, "complete")
        XCTAssertEqual(write.task?.token, task().token)
        XCTAssertEqual(write.task?.completed, false)
    }
    func testRejectInvalidTaskAndDuplicateOrMixedDayReply() throws {
        XCTAssertThrowsError(try NestDemoCompanionRequest(task: task(token: "bad")).encode())
        XCTAssertThrowsError(try NestDemoCompanionRequest(task: task(day: "2026-02-31")).encode())
        XCTAssertThrowsError(try NestDemoCompanionReply(tasks: [task(), task()]).encode())
        XCTAssertThrowsError(try NestDemoCompanionReply(tasks: [task(), task(id: "00000000-0000-4000-8000-000000000302", day: "2026-12-18")]).encode())
        XCTAssertThrowsError(try NestDemoCompanionRequest.decode(Data(repeating: 0, count: 4097)))
    }
    func testReplyRoundTrip() throws {
        let value = try NestDemoCompanionReply.decode(NestDemoCompanionReply(tasks: [task()]).encode())
        XCTAssertEqual(value.tasks.first?.id, task().id)
        XCTAssertNil(value.error)
        let failure = try NestDemoCompanionReply.decode(NestDemoCompanionReply(tasks: [], error: "Нет связи").encode())
        XCTAssertEqual(failure.error, "Нет связи")
    }
}
