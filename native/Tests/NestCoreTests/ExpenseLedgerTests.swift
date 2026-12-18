import XCTest
@testable import NestCore

final class ExpenseLedgerTests: XCTestCase {
    private func root() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("nest-expense-test-" + UUID().uuidString)
    }
    private func rule(start: String = "2026-01-31", cadence: NestExpenseCadence = .months,
                      interval: Int = 1, booking: NestExpenseBooking = .automatic) throws -> NestExpenseRule {
        try NestExpenseRule(title: "Test", start: start, cadence: cadence, interval: interval,
                            minor: 15000, currency: "BYN", category: "education", booking: booking)
    }
    func testMonthEndAnchoringLeapYearAndQuarter() throws {
        let range = try NestExpenseCalendar.custom(from: "2026-01-01", through: "2026-04-30")
        XCTAssertEqual(try rule().occurrences(in: range).map(\.day),
                       ["2026-01-31","2026-02-28","2026-03-31","2026-04-30"])
        XCTAssertEqual(try rule(interval: 3).occurrences(in: range).map(\.day), ["2026-01-31","2026-04-30"])
        let leap = try NestExpenseCalendar.custom(from: "2028-02-01", through: "2028-03-31")
        XCTAssertEqual(try rule().occurrences(in: leap).map(\.day), ["2028-02-29","2028-03-31"])
        let weekly = try rule(start: "2026-12-07", cadence: .days, interval: 7)
        let december = try NestExpenseCalendar.range(.month, containing: "2026-12-17")
        XCTAssertEqual(try weekly.occurrences(in: december).map(\.day), ["2026-12-07","2026-12-14","2026-12-21","2026-12-28"])
    }
    func testCatchUpReopenAndNoDoubleReservation() async throws {
        let path = root()
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try NestExpenseStore(root: path)
        let recurring = try rule(start: "2026-12-07", cadence: .days, interval: 7)
        try await store.addRule(recurring)
        try await store.setBudget(NestExpenseBudget(currency: "BYN", limit: 300000))
        let before = await store.snapshot()
        XCTAssertEqual(try before.budgetStatus(month: "2026-12", currency: "BYN")?.free, 240000)
        let first = try await store.catchUp(through: "2026-12-17")
        XCTAssertEqual(first, 2)
        let reopened = try NestExpenseStore(root: path)
        let second = try await reopened.catchUp(through: "2026-12-17")
        XCTAssertEqual(second, 0)
        let after = await reopened.snapshot()
        XCTAssertEqual(after.active.count, 2)
        XCTAssertEqual(try after.budgetStatus(month: "2026-12", currency: "BYN")?.remaining, 270000)
        XCTAssertEqual(try after.budgetStatus(month: "2026-12", currency: "BYN")?.free, 240000)
        try await reopened.setDeleted(after.active[0].id, true)
        let third = try await reopened.catchUp(through: "2026-12-17")
        XCTAssertEqual(third, 0)
        try await reopened.setDeleted(after.active[0].id, false)
        let restored = await reopened.snapshot()
        XCTAssertEqual(restored.active.count, 2)
    }
    func testConfirmationSkipAndFutureChange() async throws {
        let path = root()
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try NestExpenseStore(root: path)
        let old = try rule(start: "2026-12-07", cadence: .days, interval: 7, booking: .confirmation)
        try await store.addRule(old)
        let range = try NestExpenseCalendar.range(.month, containing: "2026-12-17")
        let events = try old.occurrences(in: range)
        let automatic = try await store.catchUp(through: "2026-12-17")
        XCTAssertEqual(automatic, 0)
        try await store.skip(events[0].id, day: events[0].day)
        try await store.confirm(events[1].id, scheduledDay: events[1].day, paidDay: "2026-12-15", minor: 12000, today: "2026-12-17")
        do {
            try await store.confirm(events[1].id, scheduledDay: events[1].day, paidDay: "2026-12-15", today: "2026-12-17")
            XCTFail("Duplicate confirmation accepted")
        } catch {}
        let replacement = try rule(start: "2026-12-21", cadence: .days, interval: 7)
        try await store.replaceFutureRule(old.id, with: replacement, today: "2026-12-17")
        let state = await store.snapshot()
        XCTAssertEqual(state.active.map(\.minor), [12000])
        XCTAssertEqual(try state.pending(in: range).map(\.day), ["2026-12-21","2026-12-28"])
    }
    func testRefundValidationAndDisabledMonthOverride() async throws {
        let path = root()
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try NestExpenseStore(root: path)
        let item = try NestExpense(day: "2026-12-01", minor: 10000, currency: "BYN", category: "food")
        try await store.add(item)
        try await store.add(NestExpense(day: "2026-12-02", minor: -4000, currency: "BYN", category: "food", refundOf: item.id))
        do {
            try await store.add(NestExpense(day: "2026-12-03", minor: -7000, currency: "BYN", category: "food", refundOf: item.id))
            XCTFail("Excess refund accepted")
        } catch {}
        do { try await store.setDeleted(item.id, true); XCTFail("Orphan refund accepted") } catch {}
        try await store.setBudget(NestExpenseBudget(currency: "BYN", limit: 500000))
        try await store.setBudget(NestExpenseBudget(month: "2026-12", currency: "BYN", limit: nil))
        let state = await store.snapshot()
        XCTAssertEqual(state.active.count, 2)
        XCTAssertNil(try state.budgetStatus(month: "2026-12", currency: "BYN"))
        XCTAssertEqual(state.budget(month: "2027-01", currency: "BYN"), 500000)
        let exported = try await store.backup()
        XCTAssertEqual(try JSONDecoder().decode(NestExpenseLedger.self, from: exported).validated(), state)
    }
    func testCorruptFileFailsClosed() throws {
        let path = root()
        defer { try? FileManager.default.removeItem(at: path) }
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        let file = path.appendingPathComponent("expense-ledger-v1.json")
        let bytes = Data("invalid json".utf8)
        try bytes.write(to: file)
        XCTAssertThrowsError(try NestExpenseStore(root: path))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testFavoriteRepeatAndRefundRemainDistinct() async throws {
        let path = root()
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try NestExpenseStore(root: path)
        let original = try NestExpense(day: "2026-12-01", minor: 700, currency: "BYN", category: "cafe")
        try await store.add(original)
        try await store.setFavorite(original.id, enabled: true)
        let newID = try await store.repeatFavorite(original.id, day: "2026-12-02")
        XCTAssertNotEqual(newID, original.id)
        try await store.refund(newID, minor: 200, day: "2026-12-03")
        let reopened = try NestExpenseStore(root: path)
        let state = await reopened.snapshot()
        XCTAssertEqual(state.favorites.map(\.id), [original.id])
        XCTAssertEqual(state.active.count, 3)
        XCTAssertEqual(state.active.first(where: { $0.refundOf == newID })?.minor, -200)
    }
    func testPauseDoesNotMoveOriginalSchedule() async throws {
        let path = root()
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try NestExpenseStore(root: path)
        let recurring = try rule(start: "2026-12-07", cadence: .days, interval: 7)
        try await store.addRule(recurring)
        let before = try await store.catchUp(through: "2026-12-17")
        XCTAssertEqual(before, 2)
        let skipped = try await store.pause(recurring.id, from: "2026-12-18", through: "2026-12-25", today: "2026-12-17")
        XCTAssertEqual(skipped, 1)
        let after = try await store.catchUp(through: "2026-12-31")
        XCTAssertEqual(after, 1)
        let state = await store.snapshot()
        XCTAssertEqual(state.active.map(\.day).sorted(), ["2026-12-07","2026-12-14","2026-12-28"])
    }

    func testCategoryRenameArchiveKeepsHistoricalIdentity() async throws {
        let path = root()
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try NestExpenseStore(root: path)
        let purchase = try NestExpense(day: "2026-12-01", minor: 1000, currency: "BYN", category: "food")
        try await store.add(purchase)
        try await store.refund(purchase.id, minor: 300, day: "2026-12-02")
        try await store.setCategory(NestExpenseCategory(id: "food", name: "  Продукты семьи  "))
        try await store.setCategory(NestExpenseCategory(id: "food", name: "Продукты семьи", archived: true))
        let reopened = try NestExpenseStore(root: path)
        let snapshot = await reopened.snapshot()
        XCTAssertEqual(snapshot.categoryOverrides?.count, 1)
        XCTAssertEqual(snapshot.categoryOverride("food")?.name, "Продукты семьи")
        XCTAssertEqual(snapshot.categoryOverride("food")?.archived, true)
        XCTAssertEqual(snapshot.active.map(\.category), ["food","food"])
        XCTAssertEqual(snapshot.active.last?.refundOf, purchase.id)
        XCTAssertThrowsError(try NestExpenseCategory(id: "food", name: "  "))
    }

    func testDefaultBudgetRevisionsDoNotChangePastMonths() async throws {
        let path = root()
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try NestExpenseStore(root: path)
        try await store.setBudget(NestExpenseBudget(currency: "BYN", limit: 300000))
        try await store.setBudget(NestExpenseBudget(currency: "BYN", limit: 500000, effectiveFrom: "2026-12"))
        try await store.setBudget(NestExpenseBudget(month: "2027-01", currency: "BYN", limit: 450000))
        try await store.setBudget(NestExpenseBudget(currency: "BYN", limit: nil, effectiveFrom: "2027-02"))
        let snapshot = await store.snapshot()
        XCTAssertEqual(snapshot.budget(month: "2026-11", currency: "BYN"), 300000)
        XCTAssertEqual(snapshot.budget(month: "2026-12", currency: "BYN"), 500000)
        XCTAssertEqual(snapshot.budget(month: "2027-01", currency: "BYN"), 450000)
        XCTAssertNil(snapshot.budget(month: "2027-02", currency: "BYN"))
        let reopened = try NestExpenseStore(root: path)
        let persisted = await reopened.snapshot()
        XCTAssertEqual(persisted, snapshot)
    }

    func testBackupRestoreEmptyIdempotentAndRejectsExistingData() async throws {
        let source = root(), target = root(), occupied = root()
        defer {
            for path in [source, target, occupied] { try? FileManager.default.removeItem(at: path) }
        }
        let original = try NestExpenseStore(root: source)
        let purchase = try NestExpense(day: "2026-12-01", minor: 1000, currency: "BYN", category: "food")
        try await original.add(purchase)
        try await original.setFavorite(purchase.id, enabled: true)
        try await original.addRule(rule())
        try await original.setCategory(NestExpenseCategory(id: "food", name: "Еда"))
        let backup = try await original.backup()
        let expected = await original.snapshot()
        let restored = try NestExpenseStore(root: target)
        try await restored.restoreEmpty(backup)
        try await restored.restoreEmpty(backup)
        let actual = await restored.snapshot()
        XCTAssertEqual(actual, expected)
        let other = try NestExpenseStore(root: occupied)
        try await other.add(NestExpense(day: "2026-12-02", minor: 200, currency: "BYN", category: "other"))
        let before = await other.snapshot()
        do {
            try await other.restoreEmpty(backup)
            XCTFail("Nonempty ledger overwritten")
        } catch NestExpenseLedgerError.restoreConflict {
            // Expected protective rejection, not a generic storage error.
        } catch { XCTFail("Unexpected restore error: \(error)") }
        do {
            try await other.restoreEmpty(Data("invalid".utf8))
            XCTFail("Invalid file accepted")
        } catch {}
        let after = await other.snapshot()
        XCTAssertEqual(before, after)
        let reopened = try NestExpenseStore(root: target)
        let persisted = await reopened.snapshot()
        XCTAssertEqual(persisted, expected)
    }

    func testFutureUnstartedRuleCanBeReplacedWithoutDuplicatePlan() async throws {
        let path = root()
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try NestExpenseStore(root: path)
        let old = try rule(start: "2026-12-21", cadence: .days, interval: 7)
        try await store.addRule(old)
        let new = try rule(start: "2026-12-22", cadence: .days, interval: 7)
        try await store.replaceFutureRule(old.id, with: new, today: "2026-12-18")
        let result = await store.snapshot()
        XCTAssertEqual(result.rules.map(\.id), [new.id])
        let range = try NestExpenseCalendar.range(.month, containing: "2026-12-18")
        XCTAssertEqual(try result.pending(in: range).map(\.day), ["2026-12-22","2026-12-29"])
        XCTAssertTrue(result.expenses.isEmpty)
    }
}
