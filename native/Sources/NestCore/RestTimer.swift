import Foundation

/// One device-local rest timer. A running timer stores an absolute deadline,
/// not a decrementing counter, so backgrounding never loses elapsed time.
public struct NestRestTimer: Codable, Equatable, Sendable {
    public let title: String
    public let durationSeconds: Int
    public private(set) var deadline: Date?
    public private(set) var pausedSeconds: Int?

    public init(title: String, minutes: Int, now: Date = Date()) throws {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf16.count <= 180, (1...720).contains(minutes),
              now.timeIntervalSinceReferenceDate.isFinite else { throw NestCloudError.invalidResponse }
        self.title = value; durationSeconds = minutes * 60
        deadline = now.addingTimeInterval(Double(durationSeconds))
        pausedSeconds = nil
    }

    public var valid: Bool {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.utf16.count <= 180, (60...43200).contains(durationSeconds) else { return false }
        if let deadline { return deadline.timeIntervalSinceReferenceDate.isFinite && pausedSeconds == nil }
        if let pausedSeconds { return (1...durationSeconds).contains(pausedSeconds) }
        return false
    }

    public func remaining(at now: Date = Date()) -> Int {
        guard valid else { return 0 }
        if let pausedSeconds { return pausedSeconds }
        guard let deadline else { return 0 }
        let seconds = deadline.timeIntervalSince(now)
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(min(Double(durationSeconds), ceil(seconds)))
    }

    public var isPaused: Bool { pausedSeconds != nil }
    public func finished(at now: Date = Date()) -> Bool { remaining(at: now) == 0 }

    public mutating func pause(at now: Date = Date()) {
        guard !isPaused, remaining(at: now) > 0 else { return }
        pausedSeconds = remaining(at: now)
        deadline = nil
    }

    public mutating func resume(at now: Date = Date()) {
        guard valid, let pausedSeconds, now.timeIntervalSinceReferenceDate.isFinite else { return }
        deadline = now.addingTimeInterval(Double(pausedSeconds))
        self.pausedSeconds = nil
    }

    public static func label(seconds: Int) -> String {
        let seconds = max(0, seconds)
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
