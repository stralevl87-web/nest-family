import Foundation
import XCTest
@testable import NestCore

final class FamilyContentTests: XCTestCase {
    private let location = NestSpaceLocation(space: "v", category: "school")

    private func identity(_ id: String = "00000000-0000-4000-8000-000000000011") throws -> NestAccountIdentity {
        let raw = Data(("{\"access_token\":\"test\",\"refresh_token\":\"test\",\"expires_in\":3600,\"user\":{\"id\":\"" + id + "\"}}").utf8)
        return try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: JSONDecoder().decode(NestSession.self, from: raw))
    }

    func testTypedContentNestedListsAndCalendarItemsSurviveReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = try identity()
        let workspace = NestLocalWorkspace(root: root, identity: account)
        let folder = UUID()
        let folderID = folder.uuidString.lowercased()
        _ = try await workspace.createSpaceContent(title: "Уроки", content: .init(kind: .folder), location: location, id: folder)
        let note = UUID()
        let data = NestFamilyContent(kind: .note, folderID: folderID, favorite: true, text: "Учебник в синей папке")
        _ = try await workspace.createSpaceContent(title: "Инструкция", content: data, location: location, id: note)
        _ = try await workspace.createSpaceContent(title: "Инструкция", content: data, location: location, id: note)
        let list = UUID()
        _ = try await workspace.createSpaceContent(title: "Покупки", content: .init(folderID: folderID), location: location, id: list)
        _ = try await workspace.createList(title: "Тетрадь", parent: list.uuidString.lowercased())
        let event = UUID()
        let fields = NestTaskFields(title: "Английский", owner: "g", date: "2026-12-21", time: "15:00", end: "15:45", recurrence: "weekly")
        _ = try await workspace.createTask(type: "event", fields: fields, id: event, location: location, folderID: folderID)
        _ = try await workspace.createTask(type: "event", fields: fields, id: event, location: location, folderID: folderID)
        let restored = try await NestLocalWorkspace(root: root, identity: account).restore()
        XCTAssertEqual(NestFamilyContent.items(in: location, folderID: nil, rows: restored).map(\.id), [folderID])
        let inside = NestFamilyContent.items(in: location, folderID: folderID, rows: restored)
        XCTAssertEqual(Set(inside.map(\.id)), Set([note, list, event].map { $0.uuidString.lowercased() }))
        XCTAssertEqual(inside.first?.id, note.uuidString.lowercased()) // favorite first
        let savedEvent = try XCTUnwrap(restored.first { $0.id == event.uuidString.lowercased() })
        XCTAssertEqual(try NestTaskFields(record: savedEvent.record), fields)
        XCTAssertEqual(NestLocalSearch.find(restored, query: "синей папке").first?.id, note.uuidString.lowercased())
    }

    func testInvalidParentRejectedAndOrphanRecoverable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = NestLocalWorkspace(root: root, identity: try identity())
        do {
            _ = try await workspace.createSpaceContent(title: "Вне папки", content: .init(folderID: UUID().uuidString.lowercased()), location: location, id: UUID())
            XCTFail("Nonexistent parent accepted")
        } catch {}
        let folder = UUID()
        let rows = try await workspace.createSpaceContent(title: "Подпапка", content: .init(kind: .folder), location: location, id: folder)
        let parent = try XCTUnwrap(rows.first)
        let child = UUID()
        _ = try await workspace.createSpaceContent(title: "Заметка", content: .init(kind: .note, folderID: parent.id, text: "Данные"), location: location, id: child)
        let after = try await workspace.setDeleted(of: parent, deleted: true)
        XCTAssertEqual(NestFamilyContent.items(in: location, folderID: nil, rows: after).map(\.id), [child.uuidString.lowercased()])
    }

    func testContentValidatesLinkAndPreservesKindAndParent() throws {
        XCTAssertThrowsError(try NestFamilyContent(kind: .link, url: "javascript:alert(1)").validate())
        XCTAssertNoThrow(try NestFamilyContent(kind: .link, url: "https://example.com").validate())
        let raw = try NestFamilyContent(kind: .note, text: "До").create(title: "Текст", location: location, id: UUID())
        let record = try NestEditableRecord(id: raw.id, revision: 0, payload: raw.originalPayload)
        XCTAssertThrowsError(try NestFamilyContent(kind: .files).edit(record, title: "Файл"))
        let changed = try NestFamilyContent(kind: .note, text: "После").edit(record, title: "Текст")
        XCTAssertEqual(NestFamilyContent(record: try NestEditableRecord(id: raw.id, revision: 0, payload: changed.originalPayload)).text, "После")
    }

    func testAttachmentPendingPersistsAndCannotBeOverwrittenOrCrossAccountRead() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = try identity()
        let store = NestAttachmentDraftStore(root: root, identity: account)
        let entry = UUID()
        let pending = NestPendingAttachment(filename: "test.pdf", data: Data("%PDF-1.7".utf8))
        try await store.save(pending, entry: entry)
        try await store.save(pending, entry: entry)
        let reopened = NestAttachmentDraftStore(root: root, identity: account)
        let saved = try await reopened.read(entry: entry)
        XCTAssertEqual(saved, pending)
        let stranger = NestAttachmentDraftStore(root: root, identity: try identity("00000000-0000-4000-8000-000000000012"))
        let unrelated = try await stranger.read(entry: entry)
        XCTAssertNil(unrelated)
        do {
            try await reopened.save(.init(filename: "new.pdf", data: pending.data), entry: entry)
            XCTFail("Queue overwritten")
        } catch {}
        do {
            try await reopened.clear(entry: entry, expectedID: UUID())
            XCTFail("Unexpected queue removal")
        } catch {}
        try await reopened.clear(entry: entry, expectedID: pending.id)
        let cleared = try await reopened.read(entry: entry)
        XCTAssertNil(cleared)
    }
}
