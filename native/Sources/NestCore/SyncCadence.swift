import Foundation

/// Foreground synchronization cadence. The UI retains a single-flight guard;
/// this policy only determines when to attempt another exchange.
public struct NestSyncCadence: Sendable {
    private var nextRead = Date.distantPast
    private var retryAfter = Date.distantPast
    private var failures = 0
    private var urgent = true
    private var wasOnline = true

    public init() {}

    public mutating func wake() {
        urgent = true
        retryAfter = .distantPast
        failures = 0
    }

    public mutating func shouldRun(now: Date, online: Bool, pending: Bool, permitted: Bool) -> Bool {
        if online && !wasOnline { wake() }
        wasOnline = online
        guard online, permitted, now >= retryAfter else { return false }
        return urgent || pending || now >= nextRead
    }

    public mutating func completed(now: Date, success: Bool) {
        urgent = false
        nextRead = now.addingTimeInterval(12)
        if success {
            failures = 0
            retryAfter = now.addingTimeInterval(1)
        } else {
            failures = min(failures + 1, 5)
            retryAfter = now.addingTimeInterval(Double(min(30, 1 << failures)))
            urgent = true
        }
    }
}
