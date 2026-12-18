import Foundation
import XCTest
@testable import NestCore

final class ListTaskLinkTests: XCTestCase {
    func testLinkIDIsStableAndDifferent() throws {
        let source = "00000000-0000-4000-8000-000000000001"
        let target = try XCTUnwrap(NestListTaskLink.taskID(for: source))
        XCTAssertEqual(target, NestListTaskLink.taskID(for: source))
        XCTAssertNotEqual(target.uuidString.lowercased(), source)
        XCTAssertNil(NestListTaskLink.taskID(for: "invalid"))
    }

    func testScheduleAndTwoWayCompletionOffline() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"test","refresh_token":"test","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000011"}}"#.utf8))
        let identity = try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: session)
        let workspace = NestLocalWorkspace(root: root, identity: identity)
        let initial = try await workspace.createList(title: "Здоровье")
        let list = try XCTUnwrap(initial.first)
        let added = try await workspace.createList(title: "Стоматолог", parent: list.id)
        let entry = try XCTUnwrap(added.first { $0.record.row.data.type == "entry" })
        let scheduled = try await workspace.scheduleEntry(entry, owner: "a", day: "2026-12-20", time: "10:00")
        let task = try XCTUnwrap(NestListTaskLink.task(for: entry, rows: scheduled))
        XCTAssertEqual(task.record.row.data.date, "2026-12-20")
        XCTAssertEqual(NestListTaskLink.source(of: task.record), entry.id)
        do {
            _ = try await workspace.scheduleEntry(entry, owner: "a", day: "2026-12-21")
            XCTFail("Duplicate linked task")
        } catch {}
        let completed = try await workspace.saveCompletion(of: task, completed: true, day: "2026-12-20")
        XCTAssertTrue(NestListTaskLink.completed(entry, rows: completed))
        let restored = try await NestLocalWorkspace(root: root, identity: identity).restore()
        let actual = try XCTUnwrap(restored.first { $0.id == entry.id })
        XCTAssertTrue(NestListTaskLink.completed(actual, rows: restored))
        let unchecked = try await workspace.saveList(of: actual, done: false)
        XCTAssertFalse(NestListTaskLink.completed(actual, rows: unchecked))
        XCTAssertEqual(NestListTaskLink.task(for: actual, rows: unchecked)?.record.row.data.done, false)
        XCTAssertEqual(unchecked.count, 3)
    }

    func testLinkedTaskCannotBecomeRepeatingOrUndated() throws {
        let list = try NestListFields.create(title: "Home")
        let entry = try NestListFields.create(title: "Repair", parent: list.id)
        let record = try NestEditableRecord(id: entry.id, revision: 0, payload: entry.originalPayload)
        let linked = try NestListTaskLink.create(entry: record, owner: "g", day: "2026-12-20")
        let task = try NestEditableRecord(id: linked.id, revision: 0, payload: linked.originalPayload)
        var fields = try NestTaskFields(record: task)
        fields.recurrence = "daily"
        XCTAssertThrowsError(try fields.edit(task))
        fields.recurrence = "none"; fields.date = ""
        XCTAssertThrowsError(try fields.edit(task))
    }

    func testPersonalAndSharedFilters() throws {
        let records = try ["a","d","g"].map { group -> NestRow in
            let request = try NestTaskFields(title: group, owner: group, date: "2026-12-20").create(type: "task")
            return try NestEditableRecord(id: request.id, revision: 0, payload: request.originalPayload).row
        }
        for (filter, expected) in [("a+g", Set(["a","g"])), ("d+g", Set(["d","g"])), ("all", Set(["a","d","g"]))] {
            XCTAssertEqual(Set(NestCalendar.agenda(records, day: "2026-12-20", owner: filter).map { $0.row.data.group }), expected)
            XCTAssertEqual(Set(NestCalendar.upcoming(records, after: "2026-12-19", owner: filter).map { $0.row.data.group }), expected)
            let date = try XCTUnwrap(NestCalendar.date("2026-12-20"))
            let cell = try XCTUnwrap(NestMonthGrid.days(containing: date, rows: records, owner: filter).first { $0.id == "2026-12-20" })
            XCTAssertEqual(Set(cell.groups), expected)
        }
    }
}
