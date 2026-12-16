import Foundation
import XCTest
@testable import NestCore

final class LocalWorkspaceTests: XCTestCase {
    private let userA = "00000000-0000-4000-8000-000000000011"
    private let userB = "00000000-0000-4000-8000-000000000012"
    private let recordID = "00000000-0000-4000-8000-000000000001"
    private func session(_ id: String, token: String = "a") throws -> NestSession {
        try JSONDecoder().decode(NestSession.self, from: Data(
            "{\"access_token\":\"\(token)\",\"refresh_token\":\"r\",\"expires_in\":3600,\"user\":{\"id\":\"\(id)\"}}".utf8))
    }
    private func identity(_ user: String, project: String = "https://test.supabase.co") throws -> NestAccountIdentity {
        try NestAccountIdentity(project: project, authenticatedSession: session(user))
    }
    private func rawRead(_ title: String, revision: Int = 3) -> Data {
        Data("[{\"id\":\"\(recordID)\",\"rev\":\(revision),\"data\":{\"id\":\"\(recordID)\",\"type\":\"task\",\"title\":\"\(title)\",\"future\":true}}]".utf8)
    }

    func testReLoginRestoresDraftButDifferentIdentityCannotSeeIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try identity(userA)
        let first = NestLocalWorkspace(root: root, identity: a)
        let rows = try await first.acceptRead(rawRead("Cloud"))
        let selected = try XCTUnwrap(rows.first)
        let local = try await first.saveEdit(of: selected, title: "Offline", notes: "Saved")
        let newer = try await first.saveEdit(of: XCTUnwrap(local.first), title: "Latest", notes: "Saved again")
        XCTAssertEqual(newer.first?.record.row.data.title, "Latest")
        let relogin = try NestAccountIdentity(project: "https://test.supabase.co/",
            authenticatedSession: session(userA, token: "new"))
        XCTAssertEqual(a, relogin)
        let reopened = NestLocalWorkspace(root: root, identity: relogin)
        let restored = try await reopened.restore()
        XCTAssertEqual(restored.first?.record.row.data.title, "Latest")
        XCTAssertEqual(restored.first?.status, .pending)
        let other = NestLocalWorkspace(root: root, identity: try identity(userB))
        let isolated = try await other.restore()
        XCTAssertTrue(isolated.isEmpty)
        let otherProject = NestLocalWorkspace(root: root, identity: try identity(userA, project: "https://other.supabase.co"))
        let separateProject = try await otherProject.restore()
        XCTAssertTrue(separateProject.isEmpty)
    }

    func testStaleEditorAndNewerCloudDoNotOverwriteDraft() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = NestLocalWorkspace(root: root, identity: try identity(userA))
        let original = try await workspace.acceptRead(rawRead("Cloud"))
        let selected = try XCTUnwrap(original.first)
        _ = try await workspace.saveEdit(of: selected, title: "Local", notes: "")
        do {
            _ = try await workspace.saveEdit(of: selected, title: "Stale", notes: "")
            XCTFail("Stale editor accepted")
        } catch {}
        let refreshed = try await workspace.acceptRead(rawRead("Remote", revision: 4))
        XCTAssertEqual(refreshed.first?.record.row.data.title, "Local")
        XCTAssertEqual(refreshed.first?.status, .reviewNeeded)
        XCTAssertEqual(refreshed.first?.remote?.row.data.title, "Remote")
    }

    func testIdentityRequiresValidServerUserAndProject() throws {
        let a = try identity(userA)
        XCTAssertTrue(a.matchesRenewal(try session(userA, token: "rotated")))
        XCTAssertFalse(a.matchesRenewal(try session(userB)))
        XCTAssertThrowsError(try identity("../other"))
        XCTAssertThrowsError(try identity(userA, project: "https://test.supabase.co/other"))
        let legacy = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"a","refresh_token":"r","expires_in":3600}"#.utf8))
        XCTAssertThrowsError(try NestAccountIdentity(project: "https://test.supabase.co", authenticatedSession: legacy))
        XCTAssertFalse(a.matchesRenewal(legacy))
    }

    func testCompletionAndUndoPersistAsLatestDraft() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = try identity(userA)
        let workspace = NestLocalWorkspace(root: root, identity: account)
        let initial = try await workspace.acceptRead(rawRead("Task"))
        let selected = try XCTUnwrap(initial.first)
        let completed = try await workspace.saveCompletion(of: selected, completed: true, day: "2026-12-16")
        XCTAssertTrue(completed.first?.record.row.data.done == true)
        XCTAssertEqual(completed.first?.status, .pending)
        let undo = try await workspace.saveCompletion(of: XCTUnwrap(completed.first), completed: false, day: "2026-12-16")
        XCTAssertTrue(undo.first?.record.row.data.done == false)
        let restored = try await NestLocalWorkspace(root: root, identity: account).restore()
        XCTAssertEqual(restored.first?.record.row.data.done, false)
        XCTAssertEqual(restored.first?.localNonce, undo.first?.localNonce)
    }
}
