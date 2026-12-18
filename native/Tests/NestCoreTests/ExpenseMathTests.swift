import XCTest
@testable import NestCore

final class ExpenseMathTests: XCTestCase {
    private func row(_ day: String, _ minor: Int64, currency: String = "BYN",
                     owner: String = "g", exceptional: Bool = false, refundOf: UUID? = nil) throws -> NestExpense {
        try NestExpense(day: day, minor: minor, currency: currency, category: "food",
                        owner: owner, exceptional: exceptional, refundOf: refundOf)
    }
    func testCivilDatesAndPeriodBoundaries() throws {
        XCTAssertNil(NestExpenseCalendar.date("2026-02-29"))
        XCTAssertNotNil(NestExpenseCalendar.date("2024-02-29"))
        let week = try NestExpenseCalendar.range(.week, containing: "2026-12-17")
        XCTAssertEqual(week.start, "2026-12-14")
        XCTAssertEqual(week.endExclusive, "2026-12-21")
        let quarter = try NestExpenseCalendar.range(.quarter, containing: "2026-12-17")
        XCTAssertEqual(quarter.start, "2026-10-01")
        XCTAssertEqual(quarter.endExclusive, "2027-01-01")
        let year = try NestExpenseCalendar.range(.year, containing: "2026-12-17")
        XCTAssertEqual(year.start, "2026-01-01")
        XCTAssertEqual(year.endExclusive, "2027-01-01")
        XCTAssertTrue(try NestExpenseCalendar.custom(from: "2026-12-17", through: "2026-12-17").contains("2026-12-17"))
        XCTAssertThrowsError(try NestExpenseCalendar.custom(from: "2026-12-18", through: "2026-12-17"))
    }
    func testExactTotalsSeparateCurrenciesAndRefund() throws {
        let purchase = try row("2026-12-01", 8640)
        let rows = [purchase, try row("2026-12-02", -240, refundOf: purchase.id),
                    try row("2026-12-03", 1000, currency: "USD"),
                    try row("2026-12-04", 500, owner: "a"),
                    try row("2026-12-05", 30000, exceptional: true),
                    try row("2027-01-01", 999)]
        let period = try NestExpenseCalendar.range(.month, containing: "2026-12-17")
        XCTAssertEqual(try NestExpenseMath.totals(rows, range: period), ["BYN":38900,"USD":1000])
        XCTAssertEqual(try NestExpenseMath.totals(rows, range: period, owner: "a"), ["BYN":500])
        XCTAssertEqual(try NestExpenseMath.totals(rows, range: period, includeExceptional: false), ["BYN":8900,"USD":1000])
        XCTAssertThrowsError(try row("2026-12-03", -10))
    }
    func testCompleteMonthAveragesAndCoverage() throws {
        let rows = [try row("2026-09-01", 300), try row("2026-11-30", 600), try row("2026-12-01", 9000)]
        XCTAssertNil(try NestExpenseMath.monthlyAverage(rows, count: 3, today: "2026-12-17", coverageStart: "2026-09-02"))
        XCTAssertEqual(try NestExpenseMath.monthlyAverage(rows, count: 3, today: "2026-12-17", coverageStart: "2026-09-01"), ["BYN":300])
        XCTAssertEqual(try NestExpenseCalendar.completedMonths(12, before: "2026-12-17").start, "2025-12-01")
    }
    func testBudgetAndCheckedArithmetic() throws {
        let b = try NestExpenseMath.budget(limit: 500000, spent: 284600, upcoming: 95000)
        XCTAssertEqual(b.remaining, 215400)
        XCTAssertEqual(b.free, 120400)
        XCTAssertEqual(try NestExpenseMath.budget(limit: 300000, spent: 350000, upcoming: 0).free, -50000)
        XCTAssertThrowsError(try NestExpenseMath.add(Int64.max, 1))
    }

    func testMoneyInputExactAndRejectsAmbiguousValues() throws {
        XCTAssertEqual(try NestExpenseInput.minor("86,40", currency: "BYN"), 8640)
        XCTAssertEqual(try NestExpenseInput.minor("0.1", currency: "USD"), 10)
        XCTAssertEqual(NestExpenseInput.decimalString(-8640), "-86.40")
        for text in ["0", "-1", "1.234", "1,2.3", "1e3", "999999999999999999999999"] {
            XCTAssertThrowsError(try NestExpenseInput.minor(text, currency: "BYN"))
        }
        XCTAssertThrowsError(try NestExpenseInput.minor("1", currency: "JPY"))
    }

    func testExpenseSearchSupportsBothDecimalSeparators() throws {
        let purchase = try NestExpense(day: "2026-12-18", minor: 12550, currency: "BYN", category: "food", note: "Молоко")
        let other = try row("2026-12-18", 112550)
        let refund = try row("2026-12-18", -1250, refundOf: purchase.id)
        for q in ["125", "125,5", "125.50", " 125,50 ", "молоко", "продукты", "BYN", ""] {
            XCTAssertTrue(NestExpenseSearch.matches(purchase, query: q, categoryName: "Продукты"), q)
        }
        for q in ["125,05", "125.51", "125.500", "-125,50", "25"] {
            XCTAssertFalse(NestExpenseSearch.matches(purchase, query: q, categoryName: "Продукты"), q)
        }
        XCTAssertFalse(NestExpenseSearch.matches(other, query: "125", categoryName: "Продукты"))
        XCTAssertTrue(NestExpenseSearch.matches(refund, query: "-12,50", categoryName: "Продукты"))
    }

    func testCSVExactSignedAmountsAndEscaping() throws {
        let purchase = try NestExpense(day: "2026-12-17", minor: 12550, currency: "BYN", category: "food", note: "=SUM(1;2)")
        let refund = try NestExpense(day: "2026-12-18", minor: -1250, currency: "BYN", category: "food", note: "Возврат \"молоко\"", refundOf: purchase.id)
        let data = NestExpenseExport.csv([refund, purchase])
        XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF])
        let csv = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(csv.contains("\"125,50\""))
        XCTAssertTrue(csv.contains("\"-12,50\""))
        XCTAssertTrue(csv.contains("\"'=SUM(1;2)\""))
        XCTAssertTrue(csv.contains("\"Возврат \"\"молоко\"\"\""))
        XCTAssertTrue(csv.contains(purchase.id.uuidString))
        XCTAssertTrue(csv.hasSuffix("\r\n"))
    }

    func testExpenseQuickRouteRejectsUntrustedParametersAndOtherModes() throws {
        XCTAssertTrue(NestExpenseQuickRoute.matches(NestExpenseQuickRoute.url))
        for raw in [
            "nest-family://demo-expenses/new?amount=50",
            "nest-family://demo-expenses/new#test",
            "nest-family://demo-expenses/delete",
            "nest-family://demo-expenses/new/",
            "nest-family://demo/all",
            "https://demo-expenses/new",
            "nest-family://user@demo-expenses/new"
        ] {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertFalse(NestExpenseQuickRoute.matches(url), raw)
        }
    }

    func testCSVEmptyHeaderAndMixedCurrencyRows() throws {
        let empty = String(decoding: NestExpenseExport.csv([]), as: UTF8.self)
        XCTAssertEqual(empty.components(separatedBy: "\r\n").count, 2)
        XCTAssertTrue(empty.contains("\"Валюта\""))
        let first = try row("2025-12-01", 1000, currency: "USD", owner: "a")
        let second = try row("2026-12-18", 2500, currency: "BYN", owner: "d")
        let all = String(decoding: NestExpenseExport.csv([second, first]), as: UTF8.self)
        XCTAssertTrue(all.contains(first.id.uuidString))
        XCTAssertTrue(all.contains(second.id.uuidString))
        XCTAssertTrue(all.contains("\"USD\""))
        XCTAssertTrue(all.contains("\"BYN\""))
        XCTAssertEqual(all.components(separatedBy: "\r\n").count, 4)
    }
}
