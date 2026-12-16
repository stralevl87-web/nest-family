import Foundation

/// A count-only companion packet. Session is an opaque, randomly generated
/// channel identifier, not the authenticated user ID. No titles or credentials.
public struct NestCompanionPacket: Codable, Sendable {
    public let channel: UUID
    public let sequence: Int
    public let summary: WidgetSnapshot?

    public init(channel: UUID, sequence: Int, summary: WidgetSnapshot?) {
        self.channel = channel
        self.sequence = sequence
        self.summary = summary
    }

    public func encode() throws -> Data {
        guard sequence > 0, summary?.valid != false else { throw NestCloudError.invalidResponse }
        return try JSONEncoder().encode(self)
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 8192 else { throw NestCloudError.invalidResponse }
        let packet = try JSONDecoder().decode(Self.self, from: data)
        guard packet.sequence > 0, packet.summary?.valid != false else {
            throw NestCloudError.invalidResponse
        }
        return packet
    }
}

/// Receiver must bind its channel through a trusted, explicit pairing step.
/// Arbitrary incoming messages may not switch account/channel. Persist the
/// receiver state atomically before displaying it in a real companion.
public struct NestCompanionReceiver: Codable, Sendable {
    public let channel: UUID
    public private(set) var sequence: Int = 0
    public private(set) var summary: WidgetSnapshot?
    public init(channel: UUID) { self.channel = channel }

    @discardableResult
    public mutating func accept(_ data: Data, now: Date = Date()) throws -> Bool {
        let packet = try NestCompanionPacket.decode(data)
        guard packet.channel == channel, packet.sequence > sequence else { return false }
        // Advance even on a clear or expired snapshot; delayed data must not
        // restore a summary after a newer logout/clear packet.
        sequence = packet.sequence
        if let value = packet.summary, value.isCurrent(now: now) { summary = value }
        else { summary = nil }
        return true
    }

    public func current(now: Date = Date()) -> WidgetSnapshot? {
        guard let summary, summary.isCurrent(now: now) else { return nil }
        return summary
    }
}
