import Foundation
import XCTest
@testable import NestCore

final class FamilySpacesTests: XCTestCase {
    func testCatalogHasAllRequestedSpacesAndCategories() {
        XCTAssertEqual(NestFamilySpaces.spaces.map(\.id), ["a","d","v","e","g"])
        XCTAssertEqual(NestFamilySpaces.spaces.map { $0.categories.count }, [7,7,6,3,5])
        for space in NestFamilySpaces.spaces {
            XCTAssertEqual(Set(space.categories.map(\.id)).count, space.categories.count)
            XCTAssertTrue(space.categories.allSatisfy { NestSpaceLocation(space: space.id, category: $0.id).valid })
        }
        XCTAssertFalse(NestSpaceLocation(space: "v", category: "repair").valid)
    }

    func testLocationValidationAndLegacyList() throws {
        let location = NestSpaceLocation(space: "d", category: "health")
        let created = try NestListFields.create(title: "Врачи", location: location)
        let record = try NestEditableRecord(id: created.id, revision: 0, payload: created.originalPayload)
        XCTAssertEqual(NestFamilySpaces.location(of: record), location)
        let renamed = try NestListFields.edit(record, title: "Обследования")
        let updated = try NestEditableRecord(id: created.id, revision: 0, payload: renamed.originalPayload)
        XCTAssertEqual(NestFamilySpaces.location(of: updated), location)
        XCTAssertThrowsError(try NestListFields.create(title: "Bad", location: .init(space: "e", category: "repair")))
        XCTAssertThrowsError(try NestListFields.create(title: "Bad", parent: created.id, location: location))
        let legacy = try NestListFields.create(title: "Продукты")
        XCTAssertNil(NestFamilySpaces.location(of: try NestEditableRecord(id: legacy.id, revision: 0, payload: legacy.originalPayload)))
    }

    func testFolderListsAndEntriesSurviveOfflineReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"test","refresh_token":"test","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000011"}}"#.utf8))
        let account = try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: session)
        let workspace = NestLocalWorkspace(root: root, identity: account)
        let location = NestSpaceLocation(space: "v", category: "school")
        _ = try await workspace.createList(title: "Продукты")
        let rows = try await workspace.createList(title: "Школа", location: location)
        let list = try XCTUnwrap(rows.first { NestFamilySpaces.location(of: $0.record) == location })
        let added = try await workspace.createList(title: "Тетради", parent: list.id)
        let entry = try XCTUnwrap(added.first { $0.record.row.data.parent == list.id })
        let details = NestListDetails(notes: "В клетку", link: "https://example.com/notebooks", minutes: 15)
        _ = try await workspace.saveListDetails(of: entry, details: details)
        let reopened = NestLocalWorkspace(root: root, identity: account)
        let restored = try await reopened.restore()
        XCTAssertEqual(NestFamilySpaces.lists(in: nil, rows: restored).map { $0.record.row.data.title }, ["Продукты"])
        XCTAssertEqual(Set(NestFamilySpaces.lists(in: location, rows: restored).map(\.id)), Set([list.id, entry.id]))
        let saved = try XCTUnwrap(restored.first { $0.id == entry.id })
        XCTAssertEqual(try NestListDetails(record: saved.record), details)
        let checked = try await reopened.saveList(of: saved, done: true)
        let completed = try XCTUnwrap(checked.first { $0.id == entry.id })
        XCTAssertEqual(completed.record.row.data.done, true)
        XCTAssertEqual(try NestListDetails(record: completed.record), details)
        let deleted = try await reopened.setDeleted(of: try XCTUnwrap(checked.first { $0.id == list.id }), deleted: true)
        XCTAssertTrue(NestFamilySpaces.lists(in: location, rows: deleted).isEmpty)
        XCTAssertEqual(NestFamilySpaces.lists(in: nil, rows: deleted).count, 1)
    }

    func testLinkAndDurationValidation() throws {
        XCTAssertNoThrow(try NestListDetails(link: "https://example.com", minutes: 30).validate())
        XCTAssertNoThrow(try NestListDetails().validate())
        for invalid in ["javascript:alert(1)", "file:///tmp/test", "https://user:pass@example.com", "https://"] {
            XCTAssertThrowsError(try NestListDetails(link: invalid).validate())
        }
        XCTAssertThrowsError(try NestListDetails(minutes: 0).validate())
        XCTAssertThrowsError(try NestListDetails(minutes: 721).validate())
    }

    func testDetailsPreserveUnknownFields() throws {
        let id = "00000000-0000-4000-8000-000000000001"
        let parent = "00000000-0000-4000-8000-000000000002"
        let raw = Data(("{\"id\":\"" + id + "\",\"type\":\"entry\",\"title\":\"Gift\",\"parent\":\"" + parent + "\",\"opaque\":12345678901234567890}").utf8)
        let record = try NestEditableRecord(id: id, revision: 2, payload: raw)
        let result = try NestListDetails(notes: "Example").edit(record)
        XCTAssertTrue(String(decoding: result.originalPayload, as: UTF8.self).contains("12345678901234567890"))
        XCTAssertEqual(try NestEditableRecord(id: id, revision: 2, payload: result.originalPayload).row.data.parent, parent)
    }
}
