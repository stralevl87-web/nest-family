import Foundation
import XCTest
@testable import NestCore

final class WriteContractTests: XCTestCase {
    private let id = "00000000-0000-4000-8000-000000000001"
    private let nonce = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!

    private func request(base: Int = 4) throws -> NestWriteRequest {
        let json = """
        {"id":"\(id)","type":"task","title":"Test","webOnly":{"nested":[true,null,12345678901234567890]},"repeat":"weekly"}
        """
        return try NestWriteRequest(id: id, base: base, nonce: nonce, payload: Data(json.utf8))
    }

    func testEnvelopePreservesOpaquePayloadAndNonce() throws {
        let r = try request()
        let body = try r.rpcBody()
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains(String(decoding: r.originalPayload, as: UTF8.self)))
        XCTAssertTrue(text.contains("12345678901234567890"))
        XCTAssertEqual(body, try r.rpcBody())
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(envelope["p_id"] as? String, id)
        XCTAssertEqual(envelope["p_base"] as? Int, 4)
        XCTAssertEqual(envelope["p_nonce"] as? String, nonce.uuidString.lowercased())
    }

    func testRejectInvalidPayload() throws {
        let r = try request()
        XCTAssertThrowsError(try NestWriteRequest(id: id, base: -1, payload: r.originalPayload))
        XCTAssertThrowsError(try NestWriteRequest(id: UUID().uuidString, base: 4, payload: r.originalPayload))
        XCTAssertThrowsError(try NestWriteRequest(id: id, base: 4, payload: Data("[]".utf8)))
        XCTAssertThrowsError(try NestWriteRequest(id: id, base: 4, payload: Data(repeating: 32, count: 23001)))
    }

    func testAcceptAndConflictKeepOriginalResponse() throws {
        let r = try request()
        let success = Data(#"{"conflict":false,"rev":5}"#.utf8)
        guard case .accepted(let rev) = try NestWriteResult.decode(success, for: r)
        else { return XCTFail("Expected acknowledgement") }
        XCTAssertEqual(rev, 5)
        let conflict = Data("""
        {"conflict":true,"rev":6,"item":{"id":"\(id)","type":"task","title":"Remote","webOnly":{"a":7}}}
        """.utf8)
        guard case .conflict(let remoteRev, let raw) = try NestWriteResult.decode(conflict, for: r)
        else { return XCTFail("Expected conflict") }
        XCTAssertEqual(remoteRev, 6)
        XCTAssertEqual(raw, conflict)
    }

    func testRejectMalformedOrStaleReply() throws {
        let r = try request()
        for json in [
            #"{"conflict":false,"rev":4}"#,
            #"{"conflict":false,"rev":6}"#,
            #"{"conflict":false,"rev":-1}"#,
            #"{"conflict":true,"rev":4}"#,
            #"{"conflict":true,"rev":6,"item":null}"#,
            #"{"conflict":"false","rev":5}"#
        ] {
            XCTAssertThrowsError(try NestWriteResult.decode(Data(json.utf8), for: r))
        }
    }

    func testOutboxRoundTripAndIsolation() throws {
        let scope = UUID()
        var outbox = NestOutbox(scope: scope)
        let r = try request()
        try outbox.enqueue(r)
        XCTAssertThrowsError(try outbox.enqueue(r))
        let restored = try JSONDecoder().decode(NestOutbox.self, from: JSONEncoder().encode(outbox))
        try restored.validate(scope: scope)
        XCTAssertThrowsError(try restored.validate(scope: UUID()))
        XCTAssertEqual(try restored.pending.first?.request().rpcBody(), try r.rpcBody())
    }

    func testOutboxDoesNotDropOnConflictOrWrongNonce() throws {
        var outbox = NestOutbox(scope: UUID())
        try outbox.enqueue(request())
        let success = Data(#"{"conflict":false,"rev":5}"#.utf8)
        XCTAssertFalse(try outbox.acknowledge(id: id, nonce: UUID(), response: success))
        XCTAssertThrowsError(try outbox.acknowledge(id: id, nonce: nonce, response: Data("bad".utf8)))
        let missing = Data(#"{"conflict":true,"rev":0,"item":null}"#.utf8)
        XCTAssertFalse(try outbox.acknowledge(id: id, nonce: nonce, response: missing))
        XCTAssertEqual(outbox.pending.count, 1)
        XCTAssertTrue(try outbox.acknowledge(id: id, nonce: nonce, response: success))
        XCTAssertTrue(outbox.pending.isEmpty)
    }
}
