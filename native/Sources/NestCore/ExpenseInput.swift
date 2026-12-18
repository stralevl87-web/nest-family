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


/// Search accepts both decimal separators and exact major-unit prefixes for
/// whole-number queries; decimal queries match an exact amount (125.5 = 125.50).
public enum NestExpenseSearch {
    public static func matches(_ row: NestExpense, query: String, categoryName: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        let numeric = q.replacingOccurrences(of: ",", with: ".")
        let negative = numeric.hasPrefix("-")
        let magnitude = negative ? String(numeric.dropFirst()) : numeric
        let parts = magnitude.split(separator: ".", omittingEmptySubsequences: false)
        let isNumeric = (1...2).contains(parts.count) && !parts[0].isEmpty &&
            parts.allSatisfy { $0.utf8.allSatisfy { (48...57).contains($0) } }
        if isNumeric {
            guard !negative || row.minor < 0, let whole = UInt64(parts[0]),
                  row.minor.magnitude / 100 == whole else { return false }
            if parts.count == 1 || parts[1].isEmpty { return true }
            guard parts[1].count <= 2, let fraction = UInt64(parts[1]) else { return false }
            return row.minor.magnitude % 100 == fraction * (parts[1].count == 1 ? 10 : 1)
        }
        return [row.note, categoryName, row.currency].contains { $0.localizedCaseInsensitiveContains(q) }
    }
}

/// UTF-8 CSV for spreadsheet use, not a restorable backup. Protect textual
/// cells from spreadsheet formula interpretation; keep signed amounts numeric.
public enum NestExpenseExport {
    public static func csv(_ rows: [NestExpense]) -> Data {
        func cell(_ value: String, protect: Bool = true) -> String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let risky = trimmed.first.map { "=+-@".contains($0) } ?? false
            let raw = protect && (risky || value.hasPrefix("\t") || value.hasPrefix("\r") || value.hasPrefix("\n")) ? "'" + value : value
            return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let header = ["Дата","Сумма","Валюта","Категория (ID)","Для кого (ID)","Кто оплатил (ID)","Описание","Тип","ID операции","ID исходной покупки"].map { cell($0) }.joined(separator: ";")
        let records = rows.sorted { ($0.day, $0.id.uuidString) < ($1.day, $1.id.uuidString) }.map { row in
            let kind = row.refundOf != nil ? "Возврат" : row.recurringKey != nil ? "Регулярный" : row.exceptional ? "Крупный разовый" : "Обычный"
            return [cell(row.day), cell(NestExpenseInput.decimalString(row.minor).replacingOccurrences(of: ".", with: ","), protect: false),
                    cell(row.currency), cell(row.category), cell(row.owner), cell(row.payer ?? ""),
                    cell(row.note), cell(kind), cell(row.id.uuidString), cell(row.refundOf?.uuidString ?? "")].joined(separator: ";")
        }
        return Data(("\u{FEFF}" + ([header] + records).joined(separator: "\r\n") + "\r\n").utf8)
    }
}


/// Debug quick-entry shortcut. No financial values or account identifiers
/// in the URL. Opening the route never writes an expense.
public enum NestExpenseQuickRoute {
    public static let url = URL(string: "nest-family://demo-expenses/new")!
    public static func matches(_ candidate: URL) -> Bool {
        candidate.absoluteString == url.absoluteString
    }
}
