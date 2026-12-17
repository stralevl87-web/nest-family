import Foundation
import XCTest
@testable import NestCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class NestRPCStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "fixture.supabase.co",
              request.httpMethod == "POST",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-access",
              request.value(forHTTPHeaderField: "apikey") == "sb_publishable_fixture" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response: Data
        switch url.path {
        case "/rest/v1/rpc/nest_native_scope": response = Data(#""00000000-0000-4000-8000-000000000099""#.utf8)
        case "/rest/v1/rpc/nest_native_read": response = Data("[]".utf8)
        case "/rest/v1/rpc/nest_native_write": response = Data(#"{"conflict":false,"rev":1}"#.utf8)
        case "/rest/v1/rpc/nest_read": response = Data("[]".utf8)
        case "/rest/v1/rpc/nest_write": response = Data(#"{"conflict":false,"rev":1}"#.utf8)
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        guard let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class PreparedCloudTransportTests: XCTestCase {
    private func session(_ id: String = "00000000-0000-4000-8000-000000000011") throws -> NestSession {
        try JSONDecoder().decode(NestSession.self, from: Data("""
        {"access_token":"synthetic-access","refresh_token":"synthetic-refresh","expires_in":3600,"user":{"id":"\(id)"}}
        """.utf8))
    }
    private func client() throws -> NestCloud {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NestRPCStub.self]
        return try NestCloud(project: "https://fixture.supabase.co", publicKey: "sb_publishable_fixture", session: URLSession(configuration: config))
    }
    func testStubReadAndWriteThenInvalidation() async throws {
        let value = try session()
        let account = try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: value)
        let transport = try NestPreparedCloudTransport(cloud: client(), identity: account, stored: .init(session: value))
        let raw = try await transport.readRaw()
        XCTAssertEqual(raw, Data("[]".utf8))
        let operation = try NestTaskFields(title: "Fixture").create(type: "task")
        let reply = try await transport.send(operation)
        guard case .accepted(let revision) = try NestWriteResult.decode(reply, for: operation) else {
            return XCTFail("Expected acknowledgement")
        }
        XCTAssertEqual(revision, 1)
        await transport.invalidate()
        do { _ = try await transport.readRaw(); XCTFail("Invalidated transport read") } catch {}
        do { try await transport.installRenewedSession(.init(session: value)); XCTFail("Invalidated transport revived") } catch {}
    }

    func testScopedTransportAndBackupIsolation() async throws {
        let value = try session()
        let cloud = try client()
        let family = try await cloud.familyScope(token: value.accessToken)
        XCTAssertEqual(family.uuidString.lowercased(), "00000000-0000-4000-8000-000000000099")
        let account = try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: value, familyID: family)
        let otherFamily = try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: value, familyID: UUID())
        let otherUser = try NestAccountIdentity(project: "https://fixture.supabase.co",
            authenticatedSession: session("00000000-0000-4000-8000-000000000012"), familyID: family)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNotEqual(account.directory(in: root), otherFamily.directory(in: root))
        XCTAssertNotEqual(account.directory(in: root), otherUser.directory(in: root))
        let workspace = NestLocalWorkspace(root: root, identity: account)
        _ = try await workspace.createTask(type: "task", fields: .init(title: "Family A"))
        let backup = try await workspace.backup()
        let raw = try backup.encode(identity: account)
        XCTAssertThrowsError(try NestWorkspaceBackup.decode(raw, identity: otherFamily))
        XCTAssertThrowsError(try NestWorkspaceBackup.decode(raw, identity: otherUser))
        let transport = try NestPreparedCloudTransport(cloud: cloud, identity: account, stored: .init(session: value))
        let read = try await transport.readRaw()
        XCTAssertEqual(read, Data("[]".utf8))
        let op = try NestTaskFields(title: "Scoped").create(type: "task")
        let reply = try await transport.send(op)
        guard case .accepted(let rev) = try NestWriteResult.decode(reply, for: op) else { return XCTFail("No ack") }
        XCTAssertEqual(rev, 1)
    }

    func testWrongAccountAndExpiredSessionFailClosed() async throws {
        let value = try session()
        let account = try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: value)
        let other = try session("00000000-0000-4000-8000-000000000012")
        XCTAssertThrowsError(try NestPreparedCloudTransport(cloud: client(), identity: account, stored: .init(session: other)))
        let expired = try NestPreparedCloudTransport(cloud: client(), identity: account,
            stored: .init(session: value, receivedAt: Date(timeIntervalSince1970: 0)))
        do { _ = try await expired.readRaw(); XCTFail("Expired transport read") } catch {}
        do { try await expired.installRenewedSession(.init(session: other)); XCTFail("Wrong user adopted") } catch {}
    }
}
