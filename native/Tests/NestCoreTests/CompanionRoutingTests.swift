import Foundation
import XCTest
@testable import NestCore

final class CompanionRoutingTests: XCTestCase {
    func testWidgetRouteAllowsOnlyNavigation() throws {
        for owner in ["all","a","d","g"] {
            XCTAssertEqual(NestWidgetRoute.owner(from: try XCTUnwrap(NestWidgetRoute.url(owner: owner))), owner)
        }
        XCTAssertNil(NestWidgetRoute.url(owner: "unknown"))
        for value in ["nest-family://complete/a","nest-family://today/a?write=true",
                      "nest-family://today/a#token","https://today/a","nest-family://today/%61",
                      "nest-family://user@today/a","nest-family://today/a/extra"] {
            XCTAssertNil(NestWidgetRoute.owner(from: try XCTUnwrap(URL(string: value))))
        }
    }

    private func identity(_ id: String) throws -> NestAccountIdentity {
        let session = try JSONDecoder().decode(NestSession.self, from: Data(
            "{\"access_token\":\"test\",\"refresh_token\":\"test\",\"expires_in\":3600,\"user\":{\"id\":\"\(id)\"}}".utf8))
        return try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: session)
    }

    func testReviewRejectsOtherAccountAndStalePayload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try identity("00000000-0000-4000-8000-000000000011")
        let b = try identity("00000000-0000-4000-8000-000000000012")
        let workspace = NestLocalWorkspace(root: root, identity: a)
        let day = NestCalendar.key(Date())
        let rows = try await workspace.createTask(type: "task", fields: NestTaskFields(title: "Task", date: day))
        let initial = try XCTUnwrap(rows.first)
        let review = try NestCompletionReview(account: a, selected: initial, day: day, completed: true)
        XCTAssertFalse(review.matches(account: b, selected: initial))
        let completed = try await workspace.confirmCompletion(review)
        XCTAssertEqual(completed.first?.record.row.data.done, true)
        do {
            _ = try await workspace.confirmCompletion(review)
            XCTFail("Stale review was accepted")
        } catch {}
        let current = try await workspace.restore()
        XCTAssertEqual(current.first?.record.row.data.done, true)
    }
}
