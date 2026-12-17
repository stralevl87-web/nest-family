import Foundation

/// Independent expense ledger primitives. Money is stored in integer minor units,
/// never Double. Dates are civil dates in the family's chosen accounting calendar.
public enum NestExpenseError: Error { case invalidAmount, invalidCurrency, invalidDate, invalidPeriod, overflow, mixedCurrency }

public struct NestExpense: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let day: String
    public let minor: Int64
    public let currency: String
    public let category: String
    public let owner: String
    public let payer: String?
    public let note: String
    public let exceptional: Bool
    public let recurringKey: String?
    public let refundOf: UUID?

    public init(id: UUID = UUID(), day: String, minor: Int64, currency: String, category: String,
                owner: String = "g", payer: String? = nil, note: String = "", exceptional: Bool = false,
                recurringKey: String? = nil, refundOf: UUID? = nil) throws {
        guard NestExpenseCalendar.date(day) != nil else { throw NestExpenseError.invalidDate }
        guard currency.utf8.count == 3, currency.utf8.allSatisfy({ (65...90).contains($0) }) else { throw NestExpenseError.invalidCurrency }
        guard minor != 0, minor.magnitude <= 9_007_199_254_740_991,
              (minor < 0) == (refundOf != nil) else { throw NestExpenseError.invalidAmount }
        guard ["a","d","g"].contains(owner), payer == nil || ["a","d"].contains(payer ?? ""),
              !category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw NestExpenseError.invalidPeriod }
        self.id = id; self.day = day; self.minor = minor; self.currency = currency
        self.category = category; self.owner = owner; self.payer = payer; self.note = note
        self.exceptional = exceptional; self.recurringKey = recurringKey; self.refundOf = refundOf
    }
}

public struct NestExpenseRange: Equatable, Sendable {
    public let start: String
    public let endExclusive: String
    public init(start: String, endExclusive: String) throws {
        guard NestExpenseCalendar.date(start) != nil, NestExpenseCalendar.date(endExclusive) != nil,
              start < endExclusive else { throw NestExpenseError.invalidPeriod }
        self.start = start; self.endExclusive = endExclusive
    }
    public func contains(_ day: String) -> Bool { start <= day && day < endExclusive }
}

public enum NestExpensePeriod: Sendable { case week, month, quarter, year }

public enum NestExpenseCalendar {
    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        c.firstWeekday = 2; c.minimumDaysInFirstWeek = 4
        return c
    }
    public static func key(_ date: Date) -> String {
        let p = calendar.dateComponents([.year,.month,.day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }
    public static func date(_ key: String) -> Date? {
        let bytes = Array(key.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45,
              bytes.enumerated().allSatisfy({ $0.offset == 4 || $0.offset == 7 || (48...57).contains($0.element) }) else { return nil }
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...9999).contains(p[0]),
              let date = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])),
              self.key(date) == key else { return nil }
        return date
    }
    public static func range(_ period: NestExpensePeriod, containing day: String) throws -> NestExpenseRange {
        guard let d = date(day) else { throw NestExpenseError.invalidDate }
        let c = calendar
        var start: Date?
        var end: Date?
        switch period {
        case .week:
            start = c.dateInterval(of: .weekOfYear, for: d)?.start
            end = start.flatMap { c.date(byAdding: .day, value: 7, to: $0) }
        case .month:
            start = c.dateInterval(of: .month, for: d)?.start
            end = start.flatMap { c.date(byAdding: .month, value: 1, to: $0) }
        case .quarter:
            let p = c.dateComponents([.year,.month], from: d)
            start = c.date(from: DateComponents(year: p.year, month: ((p.month ?? 1)-1)/3*3+1, day: 1))
            end = start.flatMap { c.date(byAdding: .month, value: 3, to: $0) }
        case .year:
            start = c.dateInterval(of: .year, for: d)?.start
            end = start.flatMap { c.date(byAdding: .year, value: 1, to: $0) }
        }
        guard let s = start, let e = end else { throw NestExpenseError.invalidPeriod }
        return try NestExpenseRange(start: key(s), endExclusive: key(e))
    }
    public static func custom(from first: String, through last: String) throws -> NestExpenseRange {
        guard let d = date(last), let end = calendar.date(byAdding: .day, value: 1, to: d) else { throw NestExpenseError.invalidDate }
        return try NestExpenseRange(start: first, endExclusive: key(end))
    }
    /// Completed months only; caller supplies verified coverage start, not the first transaction date.
    public static func completedMonths(_ count: Int, before day: String) throws -> NestExpenseRange {
        guard [3,6,12].contains(count), let d = date(day),
              let end = calendar.dateInterval(of: .month, for: d)?.start,
              let start = calendar.date(byAdding: .month, value: -count, to: end) else { throw NestExpenseError.invalidPeriod }
        return try NestExpenseRange(start: key(start), endExclusive: key(end))
    }
}

public enum NestExpenseMath {
    public static func add(_ a: Int64, _ b: Int64) throws -> Int64 {
        let (result, overflow) = a.addingReportingOverflow(b)
        guard !overflow else { throw NestExpenseError.overflow }; return result
    }
    /// Currency remains separate; no silent FX or merging of unlike currencies.
    public static func totals(_ rows: [NestExpense], range: NestExpenseRange, owner: String = "all",
                              includeExceptional: Bool = true) throws -> [String:Int64] {
        var result: [String:Int64] = [:]
        for row in rows where range.contains(row.day) && (owner == "all" || row.owner == owner) && (includeExceptional || !row.exceptional) {
            result[row.currency] = try add(result[row.currency, default: 0], row.minor)
        }
        return result
    }
    /// Exact Decimal mean in minor units; round only for display.
    public static func monthlyAverage(_ rows: [NestExpense], count: Int, today: String, coverageStart: String?,
                                      owner: String = "all", includeExceptional: Bool = true) throws -> [String:Decimal]? {
        let range = try NestExpenseCalendar.completedMonths(count, before: today)
        guard let coverageStart, NestExpenseCalendar.date(coverageStart) != nil, coverageStart <= range.start else { return nil }
        return try totals(rows, range: range, owner: owner, includeExceptional: includeExceptional)
            .mapValues { Decimal($0) / Decimal(count) }
    }
    public static func budget(limit: Int64, spent: Int64, upcoming: Int64) throws -> (remaining: Int64, free: Int64) {
        guard limit > 0, upcoming >= 0, spent != Int64.min else { throw NestExpenseError.invalidAmount }
        let remaining = try add(limit, -spent)
        return (remaining, try add(remaining, -upcoming))
    }
}
