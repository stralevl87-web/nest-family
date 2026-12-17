import Foundation

/// Initial UI supports these two-decimal currencies explicitly, no FX.
public enum NestExpenseInput {
    public static let currencies = ["BYN", "USD", "EUR", "RUB"]
    public static func minor(_ input: String, currency: String) throws -> Int64 {
        guard currencies.contains(currency) else { throw NestExpenseError.invalidCurrency }
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        let pieces = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(pieces.count), let whole = pieces.first, !whole.isEmpty,
              whole.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = Int64(whole), number <= 90_071_992_547_409
        else { throw NestExpenseError.invalidAmount }
        let fraction = pieces.count == 2 ? String(pieces[1]) : ""
        guard fraction.count <= 2, fraction.utf8.allSatisfy({ (48...57).contains($0) }) else { throw NestExpenseError.invalidAmount }
        let sub = Int64(fraction.padding(toLength: 2, withPad: "0", startingAt: 0)) ?? 0
        let result = number * 100 + sub
        guard result > 0, result <= 9_007_199_254_740_991 else { throw NestExpenseError.invalidAmount }
        return result
    }
    public static func decimalString(_ minor: Int64) -> String {
        let magnitude = minor.magnitude
        return (minor < 0 ? "-" : "") + String(magnitude / 100) + "." + String(format: "%02d", Int(magnitude % 100))
    }
}
