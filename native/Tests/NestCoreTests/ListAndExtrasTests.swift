import Foundation
import XCTest
@testable import NestCore

final class ListAndExtrasTests: XCTestCase {
    func testOfflineListAndEntrySurviveReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"test","refresh_token":"test","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000011"}}"#.utf8))
        let account = try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: session)
        let workspace = NestLocalWorkspace(root: root, identity: account)
        let lists = try await workspace.createList(title: "Shopping")
        let list = try XCTUnwrap(lists.first)
        let rows = try await workspace.createList(title: "Milk", parent: list.id)
        let entry = try XCTUnwrap(rows.first(where: { $0.record.row.data.type == "entry" }))
        _ = try await workspace.saveList(of: entry, done: true)
        let restored = try await NestLocalWorkspace(root: root, identity: account).restore()
        XCTAssertEqual(restored.count, 2)
        let item = try XCTUnwrap(restored.first(where: { $0.id == entry.id }))
        XCTAssertEqual(item.record.row.data.parent, list.id)
        XCTAssertEqual(item.record.row.data.done, true)
        XCTAssertEqual(item.record.baseRevision, 0)
        let queue = try await NestOutboxFile(directory: account.directory(in: root), scope: account.userID).load()
        XCTAssertEqual(queue.pending.map(\.id), [list.id, entry.id])
    }

    func testExtrasPreserveOpaqueSubtaskData() throws {
        let id = "00000000-0000-4000-8000-000000000001"
        let payload = Data("{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"Test\",\"date\":\"2026-12-16\",\"subtasks\":[{\"title\":\"One\",\"done\":false,\"opaque\":12345678901234567890}]}".utf8)
        let record = try NestEditableRecord(id: id, revision: 2, payload: payload)
        var extras = try NestTaskExtras(record: record)
        extras.reminderTime = "09:30"
        extras.reminderTz = "Europe/Minsk"
        extras.subtasks[0].done = true
        let result = try extras.edit(record)
        let edited = try NestEditableRecord(id: id, revision: 2, payload: result.originalPayload)
        let saved = try NestTaskExtras(record: edited)
        XCTAssertEqual(saved, extras)
        XCTAssertTrue(String(decoding: result.originalPayload, as: UTF8.self).contains("12345678901234567890"))
        extras.reminderOffsets = [5]
        XCTAssertThrowsError(try extras.edit(record))
    }

    func testReminderAndChecklistValidation() throws {
        let request = try NestTaskFields(title: "Repeat", date: "2026-12-16", recurrence: "daily").create(type: "task")
        let record = try NestEditableRecord(id: request.id, revision: 0, payload: request.originalPayload)
        XCTAssertThrowsError(try NestTaskExtras(subtasks: [NestSubtask(title: "A")]).edit(record))
        XCTAssertThrowsError(try NestTaskExtras(reminderTime: "25:00").edit(record))
        let event = try NestTaskFields(title: "Event", date: "2026-12-16", time: "10:00").create(type: "event")
        let eventRecord = try NestEditableRecord(id: event.id, revision: 0, payload: event.originalPayload)
        XCTAssertNoThrow(try NestTaskExtras(reminderOffsets: [5,60]).edit(eventRecord))
        XCTAssertThrowsError(try NestTaskExtras(reminderOffsets: [7]).edit(eventRecord))
    }
}
