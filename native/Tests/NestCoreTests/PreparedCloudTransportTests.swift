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
