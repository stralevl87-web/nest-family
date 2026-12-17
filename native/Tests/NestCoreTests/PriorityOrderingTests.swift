import XCTest
@testable import NestCore

final class PriorityOrderingTests: XCTestCase {
    private let day = "2026-12-17"
    private func row(_ n: Int, _ title: String, priority: String = "normal", time: String? = nil, done: Bool = false, type: String = "task") throws -> NestRow {
        let id = String(format: "00000000-0000-4000-8000-%012d", n)
        var data: [String: Any] = ["id": id, "type": type, "title": title, "date": day, "priority": priority, "done": done]
        if let time { data["time"] = time }
        return try JSONDecoder().decode(NestRow.self, from: JSONSerialization.data(withJSONObject: ["id": id, "rev": 1, "data": data]))
    }
    func testTimedChronologyThenImportantThenNormalThenCompleted() throws {
        let rows = try [
            row(1, "AAA", time: ""),
            row(2, "ZZZ", priority: "high"),
            row(3, "Late", priority: "high", time: "17:00"),
            row(4, "Early", time: "08:00", type: "event"),
            row(5, "Completed", priority: "high", time: "06:00", done: true),
            row(6, "Middle", time: "12:00")
        ]
        XCTAssertEqual(NestCalendar.agenda(rows, day: day).map { $0.row.data.title },
                       ["Early","Middle","Late","ZZZ","AAA","Completed"])
    }
    func testTaskTimeAndPriorityArePersistedAndEditable() throws {
        let fields = NestTaskFields(title: "Timed", date: day, time: "09:00", priority: "high")
        let request = try fields.create(type: "task")
        let record = try NestEditableRecord(id: request.id, revision: 0, payload: request.originalPayload)
        XCTAssertEqual(record.row.data.time, "09:00")
        XCTAssertTrue(record.row.data.isImportant)
        var next = try NestTaskFields(record: record)
        next.time = ""; next.priority = "normal"
        let updated = try NestEditableRecord(id: request.id, revision: 0, payload: next.edit(record).originalPayload)
        XCTAssertFalse(NestCalendar.hasTime(updated.row.data.time))
        XCTAssertFalse(updated.row.data.isImportant)
    }
    func testWatchPriorityAndCompletionOverlay() throws {
        let a = NestDemoCompanionTask(id: UUID().uuidString, title: "A", owner: "a", day: day, token: String(repeating: "a", count: 64), completed: false)
        let b = NestDemoCompanionTask(id: UUID().uuidString, title: "Z", owner: "a", day: day, token: String(repeating: "b", count: 64), completed: false, priority: "high")
        var state = NestWatchOfflineState()
        try state.accept(.init(tasks: [a,b]))
        XCTAssertEqual(state.visible(today: day).map(\.id), [b.id,a.id])
        try state.toggle(id: b.id, today: day)
        let restored = try NestWatchOfflineState.decode(state.encode())
        XCTAssertEqual(restored.visible(today: day).map(\.id), [a.id,b.id])
        XCTAssertTrue(restored.visible(today: day)[1].important)
        XCTAssertNil(restored.visible(today: day)[0].priority)
    }
}
