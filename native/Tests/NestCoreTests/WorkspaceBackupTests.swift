import XCTest
@testable import NestCore

final class WorkspaceBackupTests: XCTestCase {
    private func identity(project: String = "https://fixture.supabase.co") throws -> NestAccountIdentity {
        let raw = Data(#"{"access_token":"fixture","refresh_token":"fixture","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000201"}}"#.utf8)
        return try NestAccountIdentity(project: project, authenticatedSession: JSONDecoder().decode(NestSession.self, from: raw))
    }
    func testRoundTripRetainsRawQueueAndRestoresOnlyNewRoot() async throws {
        let account = try identity()
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let source = base.appendingPathComponent("source")
        let target = base.appendingPathComponent("recovery")
        let workspace = NestLocalWorkspace(root: source, identity: account)
        let created = try await workspace.createTask(type: "task", fields: NestTaskFields(title: "Original", date: "2026-12-17"))
        let edited = try await workspace.saveEdit(of: created[0], title: "Latest", notes: "Keep this")
        let backup = try await workspace.backup()
        let restored = try NestWorkspaceBackup.decode(backup.encode(identity: account), identity: account)
        XCTAssertEqual(restored.outbox.pending.count, 1)
        XCTAssertEqual(restored.outbox.stagedDrafts?.count, 1)
        let rows = try await restored.restoreCopy(identity: account, to: target)
        XCTAssertEqual(rows.first?.record.payload, edited.first?.record.payload)
        XCTAssertEqual(rows.first?.localNonce, edited.first?.localNonce)
        do {
            _ = try await restored.restoreCopy(identity: account, to: target)
            XCTFail("Existing destination must never be overwritten")
        } catch {}
        let still = try await workspace.restore()
        XCTAssertEqual(still.first?.record.payload, edited.first?.record.payload)
    }
    func testRejectForeignProjectAndMalformedFile() throws {
        let account = try identity()
        let backup = try NestWorkspaceBackup(identity: account, snapshot: nil, outbox: NestOutbox(scope: account.userID))
        let data = try backup.encode(identity: account)
        XCTAssertThrowsError(try NestWorkspaceBackup.decode(data, identity: identity(project: "https://other.supabase.co")))
        XCTAssertThrowsError(try NestWorkspaceBackup.decode(Data("invalid".utf8), identity: account))
    }
}
