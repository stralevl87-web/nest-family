import Foundation
import XCTest
@testable import NestCore

final class EditableRecordTests: XCTestCase {
    private let id = "00000000-0000-4000-8000-000000000001"
    private func record(_ fields: String = "") throws -> NestEditableRecord {
        let json = """
        {"id":"\(id)","type":"task","title":"Original","future":{"number":12345678901234567890,"array":[true,null,"a,b:c"]}\(fields)}
        """
        return try NestEditableRecord(id: id, revision: 3, payload: Data(json.utf8))
    }

    func testReadAndEditPreserveOpaqueValues() throws {
        let original = try record()
        let data = Data("[{\"id\":\"\(id)\",\"rev\":3,\"data\":".utf8) + original.payload + Data("}]".utf8)
        let decoded = try NestEditableRecord.decodeRead(data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded.first?.payload, original.payload)
        let request = try XCTUnwrap(decoded.first).edit(title: "Новая задача", notes: "a:b, \"note\"")
        XCTAssertEqual(request.base, 3)
        let edited = try NestEditableRecord(id: id, revision: 3, payload: request.originalPayload)
        XCTAssertEqual(edited.row.data.title, "Новая задача")
        XCTAssertEqual(edited.row.data.notes, "a:b, \"note\"")
        let raw = String(decoding: request.originalPayload, as: UTF8.self)
        XCTAssertTrue(raw.contains(#"{"number":12345678901234567890,"array":[true,null,"a,b:c"]}"#))
    }

    func testRecurringCompletionChangesOnlySelectedOccurrence() throws {
        let original = try record(#","date":"2026-12-15","repeat":"daily","completedDates":["2026-12-15"],"done":false"#)
        let request = try original.setCompleted(true, on: "2026-12-16")
        let updated = try NestEditableRecord(id: id, revision: 3, payload: request.originalPayload)
        XCTAssertTrue(updated.row.data.completed(on: "2026-12-15"))
        XCTAssertTrue(updated.row.data.completed(on: "2026-12-16"))
        XCTAssertFalse(updated.row.data.completed(on: "2026-12-17"))
        XCTAssertEqual(updated.row.data.done, false)
        let undo = try updated.setCompleted(false, on: "2026-12-16")
        let restored = try NestEditableRecord(id: id, revision: 3, payload: undo.originalPayload)
        XCTAssertEqual(restored.row.data.completedDates, ["2026-12-15"])
        XCTAssertThrowsError(try original.setCompleted(true, on: "2026-12-14"))
    }

    func testInvalidSourceAndDuplicateFieldsRejected() throws {
        XCTAssertThrowsError(try record(#","title":"duplicate"#))
        XCTAssertThrowsError(try record(#","deleted":true"#).edit(title: "Edited", notes: ""))
        XCTAssertThrowsError(try record().edit(title: "  ", notes: ""))
        let original = try record()
        let data = Data("[{\"id\":\"\(id)\",\"rev\":3,\"data\":".utf8) + original.payload + Data("}]".utf8)
        let duplicate = Data("[".utf8) + data.dropFirst().dropLast() + Data(",".utf8) + data.dropFirst().dropLast() + Data("]".utf8)
        XCTAssertThrowsError(try NestEditableRecord.decodeRead(duplicate))
    }

    func testOfflineEditSurvivesRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let scope = UUID()
        let original = try record()
        let request = try original.edit(title: "Offline", notes: "Saved locally")
        let outbox = NestOutboxFile(directory: directory, scope: scope)
        try await outbox.enqueue(request)
        let restored = try await NestOutboxFile(directory: directory, scope: scope).load()
        XCTAssertEqual(restored.pending.first?.payload, request.originalPayload)
        XCTAssertEqual(restored.pending.first?.nonce, request.nonce)
        let edited = try NestEditableRecord(id: id, revision: 3, payload: XCTUnwrap(restored.pending.first?.payload))
        XCTAssertEqual(edited.row.data.title, "Offline")
        XCTAssertEqual(edited.row.data.notes, "Saved locally")
    }
}
