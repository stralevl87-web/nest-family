import Foundation

public enum NestExpenseCadence: String, Codable, Sendable { case days, months }
public enum NestExpenseBooking: String, Codable, Sendable { case automatic, confirmation }

/// Dates are anchored to the original calendar day, never to the last clamped date.
public struct NestExpenseRule: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let start: String
    public let end: String?
    public let cadence: NestExpenseCadence
    public let interval: Int
    public let minor: Int64
    public let currency: String
    public let category: String
    public let owner: String
    public let payer: String?
    public let booking: NestExpenseBooking

    public init(id: UUID = UUID(), title: String, start: String, end: String? = nil,
                cadence: NestExpenseCadence, interval: Int, minor: Int64, currency: String,
                category: String, owner: String = "g", payer: String? = nil,
                booking: NestExpenseBooking = .confirmation) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 180,
              minor > 0, (1...(cadence == .days ? 366 : 120)).contains(interval),
              end == nil || (NestExpenseCalendar.date(end ?? "") != nil && (end ?? "") >= start)
        else { throw NestExpenseError.invalidPeriod }
        _ = try NestExpense(day: start, minor: minor, currency: currency, category: category, owner: owner, payer: payer)
        self.id = id; self.title = title; self.start = start; self.end = end
        self.cadence = cadence; self.interval = interval; self.minor = minor
        self.currency = currency; self.category = category; self.owner = owner
        self.payer = payer; self.booking = booking
    }

    public func validated() throws -> Self {
        try Self(id: id, title: title, start: start, end: end, cadence: cadence, interval: interval,
                 minor: minor, currency: currency, category: category, owner: owner, payer: payer, booking: booking)
    }

    public func ending(on day: String) throws -> Self {
        try Self(id: id, title: title, start: start, end: day, cadence: cadence, interval: interval,
                 minor: minor, currency: currency, category: category, owner: owner, payer: payer, booking: booking)
    }

    public func occurrences(in range: NestExpenseRange) throws -> [NestExpenseOccurrence] {
        _ = try validated()
        guard let anchor = NestExpenseCalendar.date(start),
              let lower = NestExpenseCalendar.date(max(start, range.start)),
              let upper = NestExpenseCalendar.date(range.endExclusive), lower < upper else { return [] }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let anchorParts = cal.dateComponents([.year,.month,.day], from: anchor)
        guard let anchorDay = anchorParts.day,
              let anchorMonth = cal.date(from: DateComponents(year: anchorParts.year, month: anchorParts.month, day: 1))
        else { throw NestExpenseError.invalidDate }
        let lowerMonth = cal.dateInterval(of: .month, for: lower)?.start ?? lower
        let distance = cadence == .days
            ? (cal.dateComponents([.day], from: anchor, to: lower).day ?? 0)
            : (cal.dateComponents([.month], from: anchorMonth, to: lowerMonth).month ?? 0)
        var index = max(0, distance / interval)
        var result: [NestExpenseOccurrence] = []
        while true {
            let (offset, overflow) = index.multipliedReportingOverflow(by: interval)
            guard !overflow else { throw NestExpenseError.overflow }
            let next: Date?
            switch cadence {
            case .days: next = cal.date(byAdding: .day, value: offset, to: anchor)
            case .months:
                guard let month = cal.date(byAdding: .month, value: offset, to: anchorMonth),
                      let days = cal.range(of: .day, in: .month, for: month) else { throw NestExpenseError.invalidDate }
                next = cal.date(byAdding: .day, value: min(anchorDay, days.count) - 1, to: month)
            }
            guard let date = next else { throw NestExpenseError.invalidDate }
            if date >= upper { break }
            let day = NestExpenseCalendar.key(date)
            if let end, day > end { break }
            if date >= lower {
                guard result.count < 20_000 else { throw NestExpenseError.invalidPeriod }
                result.append(NestExpenseOccurrence(rule: self, day: day))
            }
            index += 1
        }
        return result
    }
}

public struct NestExpenseOccurrence: Equatable, Identifiable, Sendable {
    public let rule: NestExpenseRule
    public let day: String
    public var id: String { rule.id.uuidString.lowercased() + ":" + day }
    /// Local operation UUID is independent; recurringKey is the canonical
    /// occurrence identity, also required as a unique key in the future cloud.
    public func expense(minor: Int64? = nil, paidDay: String? = nil) throws -> NestExpense {
        guard (minor ?? rule.minor) > 0 else { throw NestExpenseError.invalidAmount }
        return try NestExpense(day: paidDay ?? day, minor: minor ?? rule.minor, currency: rule.currency,
                               category: rule.category, owner: rule.owner, payer: rule.payer,
                               note: rule.title, recurringKey: id)
    }
}
