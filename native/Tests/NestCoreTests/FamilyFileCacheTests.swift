import Foundation
import XCTest
@testable import NestCore

final class FamilyFileCacheTests: XCTestCase {
    private func identity(_ id: UUID) throws -> NestAccountIdentity {
        let data = try JSONSerialization.data(withJSONObject: ["access_token":"test","refresh_token":"test","expires_in":3600,"user":["id":id.uuidString]] as [String:Any])
        return try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: JSONDecoder().decode(NestSession.self, from: data))
    }
    private let bytes = Data("%PDF-1.7".utf8)
    private func item(_ id: UUID = UUID(), hidden: Bool = false) -> NestAttachment {
        .init(id: id, entryID: UUID(), filename: "test.pdf", mime: .pdf, bytes: bytes.count, path: "unused", hidden: hidden)
    }
    func testBoundEvictionIsolationAndClearing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = item(), second = item()
        let cache = NestFamilyFileCache(root: root, identity: try identity(UUID()), limit: bytes.count)
        let other = NestFamilyFileCache(root: root, identity: try identity(UUID()))
        try await cache.put(bytes, file: first)
        let hit = await cache.get(first)
        let miss = await other.get(first)
        XCTAssertEqual(hit,bytes)
        XCTAssertNil(miss)
        try await cache.put(bytes, file: second)
        let old = await cache.get(first)
        let used = await cache.size()
        XCTAssertNil(old)
        XCTAssertEqual(used,bytes.count)
        try await cache.clear()
        let empty = await cache.size()
        XCTAssertEqual(empty,0)
    }
    func testHiddenOrMismatchedContentIsNotCached() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = NestFamilyFileCache(root: root, identity: try identity(UUID()))
        do { try await cache.put(bytes, file: item(hidden: true)); XCTFail("hidden") } catch {}
        do { try await cache.put(Data(repeating: 0, count: bytes.count), file: item()); XCTFail("invalid type") } catch {}
        let used = await cache.size()
        XCTAssertEqual(used,0)
    }
}
