import Foundation
import XCTest
@testable import NestCore

final class CategoryLayoutTests: XCTestCase {
    func testNewCategoryAndRenamingKeepStableIDs() throws {
        let space = try XCTUnwrap(NestFamilySpaces.spaces.first { $0.id == "d" })
        let initial = NestCategoryLayout.initial(space)
        var changed = initial
        changed.categories[0].title = "Медицина"
        let custom = NestCategoryName(id: UUID().uuidString.lowercased(), title: "Путешествия")
        changed.categories.append(custom)
        changed.categories.swapAt(0, changed.categories.count - 1)
        XCTAssertNoThrow(try changed.validate(previous: initial))
        XCTAssertEqual(NestCategoryLayout.resolved(space: space, layout: changed, rows: []).first?.id, custom.id)
        XCTAssertEqual(NestCategoryLayout.resolved(space: space, layout: changed, rows: []).last?.title, "Медицина")
        changed.categories.removeFirst()
        let previous = NestCategoryLayout(space: space.id, revision: initial.revision, categories: initial.categories + [custom])
        XCTAssertThrowsError(try changed.validate(previous: previous))
    }

    func testMissingDefaultAndDuplicateNamesRejected() throws {
        let space = try XCTUnwrap(NestFamilySpaces.spaces.first)
        var layout = NestCategoryLayout.initial(space)
        layout.categories.removeFirst()
        XCTAssertThrowsError(try layout.validate())
        layout = .initial(space)
        layout.categories[1].title = layout.categories[0].title.uppercased()
        XCTAssertThrowsError(try layout.validate())
    }

    func testMovePreservesListIDAndEntriesOffline() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"test","refresh_token":"test","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000011"}}"#.utf8))
        let identity = try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: session)
        let workspace = NestLocalWorkspace(root: root, identity: identity)
        let created = try await workspace.createList(title: "Документы")
        let list = try XCTUnwrap(created.first)
        let rows = try await workspace.createList(title: "Анализы", parent: list.id)
        let entry = try XCTUnwrap(rows.first { $0.record.row.data.type == "entry" })
        let custom = NestSpaceLocation(space: "v", category: UUID().uuidString.lowercased())
        let moved = try await workspace.moveList(list, to: custom)
        XCTAssertEqual(Set(NestFamilySpaces.lists(in: custom, rows: moved).map(\.id)), Set([list.id, entry.id]))
        XCTAssertTrue(NestFamilySpaces.lists(in: nil, rows: moved).isEmpty)
        let reopened = try await NestLocalWorkspace(root: root, identity: identity).restore()
        let current = try XCTUnwrap(reopened.first { $0.id == list.id })
        XCTAssertEqual(NestFamilySpaces.location(of: current.record), custom)
        let space = try XCTUnwrap(NestFamilySpaces.spaces.first { $0.id == "v" })
        XCTAssertTrue(NestCategoryLayout.resolved(space: space, layout: nil, rows: reopened).contains { $0.id == custom.category })
        let returned = try await workspace.moveList(current, to: nil)
        XCTAssertEqual(Set(NestFamilySpaces.lists(in: nil, rows: returned).map(\.id)), Set([list.id, entry.id]))
    }
}
