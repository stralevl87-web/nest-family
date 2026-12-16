import Foundation
import XCTest
@testable import NestCore

final class CompanionPacketTests: XCTestCase {
    func testReorderedAndForeignPacketsCannotRestoreAfterClear() throws {
        let channel = UUID()
        let now = Date()
        let snapshot = WidgetSnapshot.make(rows: [], now: now)
        let first = try NestCompanionPacket(channel: channel, sequence: 1, summary: snapshot).encode()
        let clear = try NestCompanionPacket(channel: channel, sequence: 2, summary: nil).encode()
        var receiver = NestCompanionReceiver(channel: channel)
        XCTAssertTrue(try receiver.accept(first, now: now))
        XCTAssertNotNil(receiver.current(now: now))
        XCTAssertTrue(try receiver.accept(clear, now: now))
        XCTAssertNil(receiver.current(now: now))
        let persisted = try JSONEncoder().encode(receiver)
        receiver = try JSONDecoder().decode(NestCompanionReceiver.self, from: persisted)
        XCTAssertFalse(try receiver.accept(first, now: now))
        let foreign = try NestCompanionPacket(channel: UUID(), sequence: 100, summary: snapshot).encode()
        XCTAssertFalse(try receiver.accept(foreign, now: now))
        XCTAssertNil(receiver.current(now: now))
        XCTAssertEqual(receiver.sequence, 2)
    }

    func testExpiredAndMalformedPackets() throws {
        let channel = UUID(), now = Date()
        let old = WidgetSnapshot.make(rows: [], now: now.addingTimeInterval(-3600))
        var receiver = NestCompanionReceiver(channel: channel)
        XCTAssertTrue(try receiver.accept(NestCompanionPacket(channel: channel, sequence: 1, summary: old).encode(), now: now))
        XCTAssertNil(receiver.current(now: now))
        XCTAssertThrowsError(try receiver.accept(Data(repeating: 0, count: 8193), now: now))
        XCTAssertThrowsError(try NestCompanionPacket(channel: channel, sequence: 0, summary: nil).encode())
        XCTAssertEqual(receiver.sequence, 1)
    }
}
