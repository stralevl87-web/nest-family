import Foundation

public enum NestExpenseLedgerError: Error { case duplicate, missing, invalidState, sizeLimit, restoreConflict }

public struct NestExpenseBudget: Codable, Equatable, Sendable {
    public let month: String? // nil = default for subsequent months
    public let currency: String
    public let limit: Int64? // nil = explicitly disabled
    public let effectiveFrom: String? // default revision, applies from this month onward
    public init(month: String? = nil, currency: String, limit: Int64?, effectiveFrom: String? = nil) throws {
        guard month == nil || (month?.count == 7 && NestExpenseCalendar.date((month ?? "") + "-01") != nil),
              effectiveFrom == nil || (month == nil && effectiveFrom?.count == 7 && NestExpenseCalendar.date((effectiveFrom ?? "") + "-01") != nil),
              currency.utf8.count == 3, currency.utf8.allSatisfy({ (65...90).contains($0) }),
              limit == nil || ((limit ?? 0) > 0 && (limit ?? 0) <= 9_007_199_254_740_991)
        else { throw NestExpenseLedgerError.invalidState }
        self.month = month; self.currency = currency; self.limit = limit; self.effectiveFrom = effectiveFrom
    }
    fileprivate var key: String { (month.map { "month:" + $0 } ?? effectiveFrom.map { "default:" + $0 } ?? "*") + ":" + currency }
}

public struct NestExpenseCategory: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let archived: Bool
    public init(id: String, name: String, archived: Bool = false) throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.count <= 180, !title.isEmpty, title.count <= 60,
              !title.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { throw NestExpenseLedgerError.invalidState }
        self.id = id; self.name = title; self.archived = archived
    }
}

public struct NestExpenseLedger: Codable, Equatable, Sendable {
    public fileprivate(set) var version = 1
    public fileprivate(set) var expenses: [NestExpense] = []
    public fileprivate(set) var rules: [NestExpenseRule] = []
    public fileprivate(set) var skipped: Set<String> = []
    public fileprivate(set) var deleted: Set<UUID> = []
    public fileprivate(set) var budgets: [NestExpenseBudget] = []
    public fileprivate(set) var coverageStart: String?
    // Optional for backwards-compatible decoding of the initial demo ledger.
    public fileprivate(set) var favoriteIDs: Set<UUID>?
    // Optional: previous ledger files decode unchanged. Stable IDs never change.
    public fileprivate(set) var categoryOverrides: [NestExpenseCategory]?
    public func categoryOverride(_ id: String) -> NestExpenseCategory? {
        categoryOverrides?.first { $0.id == id }
    }
    public var favorites: [NestExpense] { active.filter { (favoriteIDs ?? []).contains($0.id) && $0.minor > 0 } }
    public init() {}
    public var active: [NestExpense] { expenses.filter { !deleted.contains($0.id) } }

    public func pending(in range: NestExpenseRange) throws -> [NestExpenseOccurrence] {
        let booked = Set(expenses.compactMap(\.recurringKey))
        var result: [NestExpenseOccurrence] = []
        for rule in rules {
            for event in try rule.occurrences(in: range) where !booked.contains(event.id) && !skipped.contains(event.id) {
                guard result.count < 50_000 else { throw NestExpenseLedgerError.sizeLimit }
                result.append(event)
            }
        }
        return result.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
    }
    public func budget(month: String, currency: String) -> Int64? {
        if let exact = budgets.first(where: { $0.month == month && $0.currency == currency }) { return exact.limit }
        let defaults = budgets.filter { $0.month == nil && $0.currency == currency }
        if let revision = defaults.filter({ ($0.effectiveFrom ?? "") <= month })
            .max(by: { ($0.effectiveFrom ?? "") < ($1.effectiveFrom ?? "") }) { return revision.limit }
        return nil
    }
    public func budgetStatus(month: String, currency: String) throws -> (remaining: Int64, free: Int64)? {
        guard let limit = budget(month: month, currency: currency) else { return nil }
        let range = try NestExpenseCalendar.range(.month, containing: month + "-01")
        let spent = try NestExpenseMath.totals(active, range: range)[currency, default: 0]
        let committed = try pending(in: range).filter { $0.rule.currency == currency }.reduce(Int64(0)) {
            try NestExpenseMath.add($0, $1.rule.minor)
        }
        return try NestExpenseMath.budget(limit: limit, spent: spent, upcoming: committed)
    }

    public func validated() throws -> Self {
        guard version == 1, expenses.count <= 100_000, rules.count <= 500,
              skipped.count <= 100_000, budgets.count <= 2_000,
              coverageStart == nil || NestExpenseCalendar.date(coverageStart ?? "") != nil
        else { throw NestExpenseLedgerError.invalidState }
        let categories = categoryOverrides ?? []
        guard categories.count <= 250, Set(categories.map(\.id)).count == categories.count else {
            throw NestExpenseLedgerError.invalidState
        }
        for item in categories {
            guard try NestExpenseCategory(id: item.id, name: item.name, archived: item.archived) == item else {
                throw NestExpenseLedgerError.invalidState
            }
        }
        var byID: [UUID:NestExpense] = [:]
        var recurring = Set<String>()
        let ruleIDs = Set(rules.map(\.id))
        guard ruleIDs.count == rules.count, Set(budgets.map(\.key)).count == budgets.count else { throw NestExpenseLedgerError.duplicate }
        for rule in rules { _ = try rule.validated() }
        for budget in budgets { _ = try NestExpenseBudget(month: budget.month, currency: budget.currency, limit: budget.limit, effectiveFrom: budget.effectiveFrom) }
        for row in expenses {
            _ = try NestExpense(id: row.id, day: row.day, minor: row.minor, currency: row.currency,
                                category: row.category, owner: row.owner, payer: row.payer, note: row.note,
                                exceptional: row.exceptional, recurringKey: row.recurringKey, refundOf: row.refundOf)
            guard byID.updateValue(row, forKey: row.id) == nil, row.note.count <= 3000,
                  row.category.count <= 180 else { throw NestExpenseLedgerError.invalidState }
            if let key = row.recurringKey {
                guard row.minor > 0, recurring.insert(key).inserted, !skipped.contains(key),
                      Self.validKey(key, ruleIDs: ruleIDs) else { throw NestExpenseLedgerError.invalidState }
            }
        }
        guard (favoriteIDs ?? []).count <= 100,
              (favoriteIDs ?? []).allSatisfy({ (byID[$0]?.minor ?? 0) > 0 }),
              deleted.isSubset(of: Set(byID.keys)), skipped.allSatisfy({ Self.validKey($0, ruleIDs: ruleIDs) })
        else { throw NestExpenseLedgerError.invalidState }
        var refunds: [UUID:Int64] = [:]
        for row in active where row.minor < 0 {
            guard let source = row.refundOf, let original = byID[source],
                  !deleted.contains(source), original.minor > 0, row.day >= original.day,
                  row.currency == original.currency, row.category == original.category,
                  row.owner == original.owner, row.exceptional == original.exceptional
            else { throw NestExpenseLedgerError.invalidState }
            refunds[source] = try NestExpenseMath.add(refunds[source, default: 0], -row.minor)
            guard refunds[source, default: 0] <= original.minor else { throw NestExpenseLedgerError.invalidState }
        }
        return self
    }
    private static func validKey(_ key: String, ruleIDs: Set<UUID>) -> Bool {
        let parts = key.split(separator: ":")
        guard parts.count == 2, let id = UUID(uuidString: String(parts[0])),
              ruleIDs.contains(id), String(parts[0]) == id.uuidString.lowercased()
        else { return false }
        return NestExpenseCalendar.date(String(parts[1])) != nil
    }
}

/// One actor per isolated workspace. Atomic file replacement; memory changes only
/// after successful durable-file write. Not a multi-process or cloud writer.
public actor NestExpenseStore {
    private let file: URL?
    private var value: NestExpenseLedger
    public init(root: URL) throws {
        let file = root.appendingPathComponent("expense-ledger-v1.json")
        self.file = file
        if FileManager.default.fileExists(atPath: file.path) {
            let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
            guard ((attrs[.size] as? NSNumber)?.int64Value ?? Int64.max) <= 32_000_000 else { throw NestExpenseLedgerError.sizeLimit }
            value = try JSONDecoder().decode(NestExpenseLedger.self, from: Data(contentsOf: file)).validated()
        } else { value = NestExpenseLedger() }
    }
    /// Scratch editor for a sync journal. No secondary durable ledger is created.
    /// The caller must commit the result to the journal before reporting success.
    public init(transient ledger: NestExpenseLedger) throws {
        file = nil; value = try ledger.validated()
    }
    public func snapshot() -> NestExpenseLedger { value }
    private func commit(_ next: NestExpenseLedger) throws {
        _ = try next.validated()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(next)
        guard bytes.count <= 32_000_000 else { throw NestExpenseLedgerError.sizeLimit }
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: file, options: .atomic)
        }
        value = next
    }
    public func add(_ row: NestExpense) throws {
        guard row.recurringKey == nil else { throw NestExpenseLedgerError.invalidState }
        var next = value; next.expenses.append(row); try commit(next)
    }
    /// Edit an ordinary operation in place. Linked refunds and recurring
    /// occurrences require their own correction workflow.
    public func edit(_ row: NestExpense) throws {
        guard let index = value.expenses.firstIndex(where: { $0.id == row.id }),
              !value.deleted.contains(row.id), value.expenses[index].recurringKey == nil,
              value.expenses[index].refundOf == nil, row.recurringKey == nil, row.refundOf == nil,
              !value.expenses.contains(where: { $0.refundOf == row.id })
        else { throw NestExpenseLedgerError.invalidState }
        var next = value; next.expenses[index] = row; try commit(next)
    }
    public func endRule(_ id: UUID, on day: String) throws {
        guard let index = value.rules.firstIndex(where: { $0.id == id }),
              day >= value.rules[index].start,
              value.rules[index].end == nil || day <= value.rules[index].end!
        else { throw NestExpenseLedgerError.invalidState }
        var next = value; next.rules[index] = try next.rules[index].ending(on: day); try commit(next)
    }
    public func setDeleted(_ id: UUID, _ deleted: Bool) throws {
        guard value.expenses.contains(where: { $0.id == id }) else { throw NestExpenseLedgerError.missing }
        var next = value
        if deleted { next.deleted.insert(id) } else { next.deleted.remove(id) }
        try commit(next)
    }
    public func setFavorite(_ id: UUID, enabled: Bool) throws {
        guard value.active.contains(where: { $0.id == id && $0.minor > 0 }) else { throw NestExpenseLedgerError.missing }
        var next = value; var ids = next.favoriteIDs ?? []
        if enabled { ids.insert(id) } else { ids.remove(id) }
        next.favoriteIDs = ids; try commit(next)
    }
    /// Repeat a saved ordinary purchase, not its recurring or refund identity.
    @discardableResult public func repeatFavorite(_ id: UUID, day: String) throws -> UUID {
        guard let item = value.favorites.first(where: { $0.id == id }) else { throw NestExpenseLedgerError.missing }
        let row = try NestExpense(day: day, minor: item.minor, currency: item.currency, category: item.category,
                                  owner: item.owner, payer: item.payer, note: item.note, exceptional: item.exceptional)
        try add(row); return row.id
    }
    public func refund(_ id: UUID, minor: Int64, day: String) throws {
        guard minor > 0, let item = value.active.first(where: { $0.id == id && $0.minor > 0 })
        else { throw NestExpenseLedgerError.invalidState }
        let row = try NestExpense(day: day, minor: -minor, currency: item.currency, category: item.category,
                                  owner: item.owner, payer: item.payer, note: item.note, exceptional: item.exceptional, refundOf: id)
        try add(row)
    }
    public func addRule(_ rule: NestExpenseRule) throws {
        var next = value; next.rules.append(rule); try commit(next)
    }
    /// End after today and start a new series without changing booked history.
    /// Callers choose the next intended scheduled date and show it to the user.
    public func replaceFutureRule(_ oldID: UUID, with replacement: NestExpenseRule, today: String) throws {
        guard NestExpenseCalendar.date(today) != nil, replacement.start > today,
              let index = value.rules.firstIndex(where: { $0.id == oldID }),
              value.rules[index].end == nil || value.rules[index].end! > today
        else { throw NestExpenseLedgerError.invalidState }
        var next = value
        if next.rules[index].start > today {
            // A rule not yet started can be replaced if it has no recorded
            // occurrence or skip identity. Never orphan referenced history.
            let prefix = oldID.uuidString.lowercased() + ":"
            guard !next.expenses.contains(where: { $0.recurringKey?.hasPrefix(prefix) == true }),
                  !next.skipped.contains(where: { $0.hasPrefix(prefix) })
            else { throw NestExpenseLedgerError.invalidState }
            next.rules.remove(at: index)
        } else {
            next.rules[index] = try next.rules[index].ending(on: today)
        }
        next.rules.append(replacement)
        try commit(next)
    }
    public func skip(_ key: String, day: String) throws {
        let range = try NestExpenseCalendar.custom(from: day, through: day)
        guard try value.pending(in: range).contains(where: { $0.id == key }) else { throw NestExpenseLedgerError.missing }
        var next = value; next.skipped.insert(key); try commit(next)
    }
    /// Pause scheduled occurrences in a bounded range, without touching history.
    @discardableResult public func pause(_ id: UUID, from: String, through: String, today: String) throws -> Int {
        guard NestExpenseCalendar.date(today) != nil, from > today,
              value.rules.contains(where: { $0.id == id }) else { throw NestExpenseLedgerError.invalidState }
        let range = try NestExpenseCalendar.custom(from: from, through: through)
        let keys = try value.pending(in: range).filter { $0.rule.id == id }.map(\.id)
        guard !keys.isEmpty else { return 0 }
        var next = value; next.skipped.formUnion(keys); try commit(next); return keys.count
    }
    public func confirm(_ key: String, scheduledDay: String, paidDay: String, minor: Int64? = nil, today: String) throws {
        guard NestExpenseCalendar.date(today) != nil, scheduledDay <= today, paidDay <= today else { throw NestExpenseLedgerError.invalidState }
        let range = try NestExpenseCalendar.custom(from: scheduledDay, through: scheduledDay)
        guard let event = try value.pending(in: range).first(where: { $0.id == key }) else { throw NestExpenseLedgerError.missing }
        var next = value
        next.expenses.append(try event.expense(minor: minor, paidDay: paidDay))
        try commit(next)
    }
    /// Call on opening / foregrounding the ledger. Catch up missed dates atomically.
    @discardableResult public func catchUp(through today: String) throws -> Int {
        guard NestExpenseCalendar.date(today) != nil else { throw NestExpenseLedgerError.invalidState }
        guard let start = value.rules.map(\.start).min(), start <= today else { return 0 }
        let range = try NestExpenseCalendar.custom(from: start, through: today)
        let due = try value.pending(in: range).filter { $0.rule.booking == .automatic }
        guard !due.isEmpty else { return 0 }
        var next = value
        next.expenses.append(contentsOf: try due.map { try $0.expense() })
        try commit(next); return due.count
    }
    public func setBudget(_ budget: NestExpenseBudget) throws {
        var next = value; next.budgets.removeAll { $0.key == budget.key }; next.budgets.append(budget); try commit(next)
    }
    public func setCategory(_ category: NestExpenseCategory) throws {
        var next = value
        var categories = next.categoryOverrides ?? []
        categories.removeAll { $0.id == category.id }
        categories.append(category)
        next.categoryOverrides = categories
        try commit(next)
    }
    public func setCoverageStart(_ day: String?) throws {
        var next = value; next.coverageStart = day; try commit(next)
    }
    /// Restore only into an empty ledger, or accept an identical retry as a no-op.
    /// Do not silently combine rules, deleted records or historical budgets from
    /// divergent copies. The actor rechecks emptiness at the instant of commit.
    public func restoreEmpty(_ data: Data) throws {
        guard data.count <= 32_000_000 else { throw NestExpenseLedgerError.sizeLimit }
        let incoming = try JSONDecoder().decode(NestExpenseLedger.self, from: data).validated()
        if incoming == value { return }
        guard value.expenses.isEmpty, value.rules.isEmpty, value.skipped.isEmpty,
              value.deleted.isEmpty, value.budgets.isEmpty, value.coverageStart == nil,
              (value.favoriteIDs ?? []).isEmpty, (value.categoryOverrides ?? []).isEmpty
        else { throw NestExpenseLedgerError.restoreConflict }
        try commit(incoming)
    }
    /// Export the complete validated ledger including skipped occurrences and trash.
    public func backup() throws -> Data { try JSONEncoder().encode(value.validated()) }
}


/// Conservative three-way merge for independently edited family ledgers.
/// Conflicts never return a partial result or silently select a winner.
public enum NestExpenseMergeError: Error, Equatable, Sendable {
    case conflictingRecord(String)
    case invalidCombination
}
public extension NestExpenseLedger {
    static func merge(base: Self, local: Self, remote: Self) throws -> Self {
        _ = try base.validated(); _ = try local.validated(); _ = try remote.validated()
        func choose<T: Equatable>(_ b: T, _ l: T, _ r: T, key: String) throws -> T {
            if l == r { return l }
            if l == b { return r }
            if r == b { return l }
            throw NestExpenseMergeError.conflictingRecord(key)
        }
        func records<T: Equatable>(_ b: [T], _ l: [T], _ r: [T],
                                   key: (T) -> String, label: String) throws -> [T] {
            let bm = Dictionary(uniqueKeysWithValues: b.map { (key($0), $0) })
            let lm = Dictionary(uniqueKeysWithValues: l.map { (key($0), $0) })
            let rm = Dictionary(uniqueKeysWithValues: r.map { (key($0), $0) })
            return try Set(bm.keys).union(lm.keys).union(rm.keys).sorted().compactMap { id in
                try choose(bm[id], lm[id], rm[id], key: label + ":" + id)
            }
        }
        func flags<T: Hashable>(_ b: Set<T>, _ l: Set<T>, _ r: Set<T>) -> Set<T> {
            // Boolean membership changes on opposite branches can only agree.
            b.subtracting(b.subtracting(l)).subtracting(b.subtracting(r))
                .union(l.subtracting(b)).union(r.subtracting(b))
        }
        // A concurrent deletion/restoration and edit of the same row needs
        // review, even though the row and its tombstone are stored separately.
        let bRows = Dictionary(uniqueKeysWithValues: base.expenses.map { ($0.id, $0) })
        let lRows = Dictionary(uniqueKeysWithValues: local.expenses.map { ($0.id, $0) })
        let rRows = Dictionary(uniqueKeysWithValues: remote.expenses.map { ($0.id, $0) })
        for id in Set(bRows.keys).union(lRows.keys).union(rRows.keys) {
            if (local.deleted.contains(id) != base.deleted.contains(id) && rRows[id] != bRows[id]) ||
               (remote.deleted.contains(id) != base.deleted.contains(id) && lRows[id] != bRows[id]) {
                throw NestExpenseMergeError.conflictingRecord("expense:" + id.uuidString)
            }
        }
        var next = Self()
        next.expenses = try records(base.expenses, local.expenses, remote.expenses, key: { $0.id.uuidString }, label: "expense")
        next.rules = try records(base.rules, local.rules, remote.rules, key: { $0.id.uuidString }, label: "rule")
        next.budgets = try records(base.budgets, local.budgets, remote.budgets, key: { $0.key }, label: "budget")
        next.categoryOverrides = try records(base.categoryOverrides ?? [], local.categoryOverrides ?? [], remote.categoryOverrides ?? [], key: { $0.id }, label: "category")
        next.deleted = flags(base.deleted, local.deleted, remote.deleted)
        next.skipped = flags(base.skipped, local.skipped, remote.skipped)
        next.favoriteIDs = flags(base.favoriteIDs ?? [], local.favoriteIDs ?? [], remote.favoriteIDs ?? [])
        next.coverageStart = try choose(base.coverageStart, local.coverageStart, remote.coverageStart, key: "coverage")
        // Two devices may auto-book the same occurrence while offline.
        // Only collapse new, identical bookings with no dependent refunds,
        // favorite flags or tombstones. Any other case requires review.
        let oldKeys = Set(base.expenses.compactMap(\.recurringKey))
        let recurring = Dictionary(grouping: next.expenses.filter { $0.recurringKey != nil }, by: { $0.recurringKey! })
        let referenced = Set(next.expenses.compactMap(\.refundOf))
            .union(next.deleted).union(next.favoriteIDs ?? [])
        var redundant = Set<UUID>()
        for (key, rows) in recurring where rows.count > 1 {
            guard !oldKeys.contains(key), rows.count == 2,
                  rows.allSatisfy({ !referenced.contains($0.id) }),
                  let first = rows.first, let second = rows.last,
                  first.day == second.day, first.minor == second.minor,
                  first.currency == second.currency, first.category == second.category,
                  first.owner == second.owner, first.payer == second.payer,
                  first.note == second.note, first.exceptional == second.exceptional,
                  first.refundOf == nil, second.refundOf == nil
            else { throw NestExpenseMergeError.conflictingRecord("occurrence:" + key) }
            redundant.insert(first.id.uuidString < second.id.uuidString ? second.id : first.id)
        }
        next.expenses.removeAll { redundant.contains($0.id) }
        // Refund caps, recurring-key uniqueness, rule references and limits
        // are checked after merging. Never publish an invalid combination.
        do { return try next.validated() }
        catch { throw NestExpenseMergeError.invalidCombination }
    }
}
