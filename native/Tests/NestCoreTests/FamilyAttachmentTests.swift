import Foundation
import XCTest
@testable import NestCore

final class FamilyAttachmentTests: XCTestCase {
    func testSupportedFileSignatures() throws {
        XCTAssertEqual(try NestAttachment.validateFile(Data("%PDF-1.7".utf8), filename: "Анализ.pdf"), .pdf)
        XCTAssertEqual(try NestAttachment.validateFile(Data([0xff,0xd8,0xff,0xe0]), filename: "Фото.jpg"), .jpeg)
        XCTAssertEqual(try NestAttachment.validateFile(Data([0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a]), filename: "Снимок.png"), .png)
        XCTAssertThrowsError(try NestAttachment.validateFile(Data("not a PDF".utf8), filename: "Fake.pdf"))
        XCTAssertThrowsError(try NestAttachment.validateFile(Data(), filename: "Empty.pdf"))
    }

    func testFileSizeAndNameGuards() throws {
        let pdf = Data("%PDF-1.7".utf8)
        for name in ["", " ", "../test.pdf", "dir\\test.pdf", "test\n.pdf", String(repeating: "a", count: 181)] {
            XCTAssertThrowsError(try NestAttachment.validateFile(pdf, filename: name))
        }
        var large = pdf
        large.append(Data(repeating: 0, count: NestAttachment.maxBytes))
        XCTAssertThrowsError(try NestAttachment.validateFile(large, filename: "Large.pdf"))
    }

    func testPathsAreScopedAndNeverContainNames() throws {
        let family = UUID(), entry = UUID(), id = UUID()
        let path = NestAttachment.objectPath(family: family, entry: entry, id: id, kind: .pdf)
        XCTAssertEqual(path, family.uuidString.lowercased() + "/" + entry.uuidString.lowercased() + "/" + id.uuidString.lowercased() + ".pdf")
        let data = try JSONSerialization.data(withJSONObject: [
            "id": id.uuidString, "entryID": entry.uuidString, "filename": "Анализ.pdf",
            "mime": "application/pdf", "bytes": 100, "path": path, "hidden": false
        ])
        let attachment = try JSONDecoder().decode(NestAttachment.self, from: data)
        XCTAssertNoThrow(try attachment.validate(family: family, entry: entry))
        XCTAssertThrowsError(try attachment.validate(family: UUID(), entry: entry))
        XCTAssertThrowsError(try attachment.validate(family: family, entry: UUID()))
    }
}
