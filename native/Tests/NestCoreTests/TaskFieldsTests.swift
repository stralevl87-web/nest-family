import Foundation
import XCTest
@testable import NestCore

final class TaskFieldsTests: XCTestCase {
    func testCreationAndRepeatedEditsKeepBaseZeroAcrossRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"test","refresh_token":"test","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000011"}}"#.utf8))
        let account = try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: session)
        let workspace = NestLocalWorkspace(root: root, identity: account)
        var fields = NestTaskFields(title: "New", owner: "a", date: "2026-12-16", priority: "high", recurrence: "weekly")
        let created = try await workspace.createTask(type: "task", fields: fields)
        let selected = try XCTUnwrap(created.first)
        XCTAssertEqual(selected.record.baseRevision, 0)
        XCTAssertEqual(selected.status, .pending)
        XCTAssertEqual(NestCalendar.agenda([selected.record.row], day: "2026-12-16", owner: "a").count, 1)
        fields.title = "Updated"
        _ = try await workspace.saveFields(of: selected, fields: fields)
        let reopened = NestLocalWorkspace(root: root, identity: account)
        let restored = try await reopened.restore()
        XCTAssertEqual(restored.first?.id, selected.id)
        XCTAssertEqual(restored.first?.record.baseRevision, 0)
        XCTAssertEqual(restored.first?.record.row.data.title, "Updated")
        let queue = try await NestOutboxFile(directory: account.directory(in: root), scope: account.userID).load()
        XCTAssertEqual(queue.pending.first?.base, 0)
        XCTAssertEqual(queue.latestEdit(id: selected.id)?.base, 0)
    }

    func testFieldValidationAndCloudRevisionZeroRejected() throws {
        XCTAssertThrowsError(try NestTaskFields(title: "Event").create(type: "event"))
        XCTAssertThrowsError(try NestTaskFields(title: "Repeat", recurrence: "daily").create(type: "task"))
        XCTAssertThrowsError(try NestTaskFields(title: "End", date: "2026-12-16", time: "12:00", end: "11:00").create(type: "event"))
        let valid = try NestTaskFields(title: "Event", date: "2026-12-16", time: "12:00", end: "13:00").create(type: "event")
        let raw = Data("[{\"id\":\"\(valid.id)\",\"rev\":0,\"data\":".utf8) + valid.originalPayload + Data("}]".utf8)
        XCTAssertThrowsError(try NestEditableRecord.decodeRead(raw))
    }

    func testExpandedEditPreservesUnknownFieldsAndRejectsInvalidSubtasks() throws {
        let id = "00000000-0000-4000-8000-000000000001"
        let raw = Data("{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"Old\",\"date\":\"2026-12-16\",\"subtasks\":[{\"title\":\"Keep\"}],\"extra\":12345678901234567890}".utf8)
        let record = try NestEditableRecord(id: id, revision: 5, payload: raw)
        var fields = try NestTaskFields(record: record)
        fields.title = "New"
        fields.priority = "high"
        let edit = try fields.edit(record)
        XCTAssertEqual(edit.base, 5)
        let text = String(decoding: edit.originalPayload, as: UTF8.self)
        XCTAssertTrue(text.contains("12345678901234567890"))
        XCTAssertTrue(text.contains(#"[{"title":"Keep"}]"#))
        fields.recurrence = "daily"
        XCTAssertThrowsError(try fields.edit(record))
    }
}
