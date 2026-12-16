import Foundation

/// Widget links carry a filter only, never a task ID, credential, or write.
public enum NestWidgetRoute {
    public static func url(owner: String) -> URL? {
        guard ["all","a","d","g"].contains(owner) else { return nil }
        return URL(string: "nest-family://today/" + owner)
    }
    public static func owner(from url: URL) -> String? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme == "nest-family", c.host == "today", c.user == nil,
              c.password == nil, c.port == nil, c.query == nil, c.fragment == nil,
              ["/all","/a","/d","/g"].contains(c.percentEncodedPath) else { return nil }
        return String(c.percentEncodedPath.dropFirst())
    }
}

/// Deliberately separate from the public widget cache. Use only in an
/// authenticated foreground review, not as permission to write from a widget.
public struct NestCompletionReview: Sendable {
    public let account: NestAccountIdentity
    public let recordID: String
    public let day: String
    public let expectedRevision: Int
    public let expectedNonce: UUID?
    public let expectedPayload: Data
    public let completed: Bool

    public init(account: NestAccountIdentity, selected: NestVisibleRecord, day: String,
                completed: Bool) throws {
        guard selected.record.row.data.type == "task", selected.record.row.data.deleted != true,
              selected.status == .cloudCopy || selected.status == .pending,
              NestCalendar.date(day) != nil else { throw NestCloudError.invalidResponse }
        self.account = account
        recordID = selected.id
        self.day = day
        expectedRevision = selected.record.baseRevision
        expectedNonce = selected.localNonce
        expectedPayload = selected.record.payload
        self.completed = completed
    }

    public func matches(account: NestAccountIdentity, selected: NestVisibleRecord) -> Bool {
        self.account == account && selected.id == recordID &&
            (selected.status == .cloudCopy || selected.status == .pending) &&
            selected.record.baseRevision == expectedRevision && selected.localNonce == expectedNonce &&
            selected.record.payload == expectedPayload
    }
}
