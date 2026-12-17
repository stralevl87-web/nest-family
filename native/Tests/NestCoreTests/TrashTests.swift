import XCTest
@testable import NestCore

final class TrashTests: XCTestCase {
    private func identity() throws -> NestAccountIdentity {
        let raw = Data(#"{"access_token":"fixture","refresh_token":"fixture","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000201"}}"#.utf8)
        return try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: JSONDecoder().decode(NestSession.self, from: raw))
    }

    func testSeriesTombstonePreservesOriginalFields() throws {
        let id = "00000000-0000-4000-8000-000000000401"
        let raw = Data("""
        {"id":"\(id)","type":"task","title":"Recurring","owner":"g","date":"2026-12-17","repeat":"daily","completedDates":["2026-12-17"],"extra":9007199254740993}
        """.utf8)
        let original = try NestEditableRecord(id: id, revision: 2, payload: raw)
        let deleted = try original.setDeleted(true)
        let tombstone = try NestEditableRecord(id: id, revision: 2, payload: deleted.originalPayload)
        XCTAssertEqual(tombstone.row.data.deleted, true)
        XCTAssertTrue(NestCalendar.agenda([tombstone.row], day: "2026-12-17").isEmpty)
        XCTAssertThrowsError(try tombstone.setDeleted(true))
        let restored = try NestEditableRecord(id: id, revision: 2, payload: tombstone.setDeleted(false).originalPayload)
        XCTAssertEqual(restored.row.data.deleted, false)
        XCTAssertEqual(restored.row.data.completedDates, ["2026-12-17"])
        XCTAssertTrue(String(decoding: restored.payload, as: UTF8.self).contains("9007199254740993"))
    }

    func testDeleteRestoreSurvivesRestartAndRejectsStaleEditor() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = try identity()
        let workspace = NestLocalWorkspace(root: root, identity: account)
        let created = try await workspace.createTask(type: "task", fields: .init(title: "Trash"))
        let deleted = try await workspace.setDeleted(of: created[0], deleted: true)
        XCTAssertEqual(deleted[0].record.row.data.deleted, true)
        let restarted = NestLocalWorkspace(root: root, identity: account)
        let loaded = try await restarted.restore()
        XCTAssertEqual(loaded[0].record.row.data.deleted, true)
        do { _ = try await restarted.setDeleted(of: created[0], deleted: true); XCTFail("Stale editor accepted") } catch {}
        let restored = try await restarted.setDeleted(of: loaded[0], deleted: false)
        XCTAssertEqual(restored[0].id, created[0].id)
        XCTAssertEqual(restored[0].record.row.data.deleted, false)
    }

    func testParentTrashDoesNotDeleteChildren() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = NestLocalWorkspace(root: root, identity: try identity())
        let list = try await workspace.createList(title: "Shopping")[0]
        let rows = try await workspace.createList(title: "Milk", parent: list.id)
        let child = try XCTUnwrap(rows.first { $0.record.row.data.parent == list.id })
        let removed = try await workspace.setDeleted(of: list, deleted: true)
        XCTAssertEqual(removed.first { $0.id == child.id }?.record.row.data.deleted, false)
        do { _ = try await workspace.createList(title: "Bread", parent: list.id); XCTFail("Deleted parent accepted") } catch {}
        let parent = try XCTUnwrap(removed.first { $0.id == list.id })
        let restored = try await workspace.setDeleted(of: parent, deleted: false)
        XCTAssertEqual(restored.first { $0.id == child.id }?.record.payload, child.record.payload)
    }
}
