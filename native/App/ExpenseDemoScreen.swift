#if DEBUG
import SwiftUI
import NestCore

@MainActor
final class ExpenseDemoModel: ObservableObject {
    static let shared = ExpenseDemoModel()
    @Published private(set) var ledger = NestExpenseLedger()
    @Published private(set) var ready = false
    @Published private(set) var busy = false
    @Published var error: String?
    private var store: NestExpenseStore?
    static let timeZone = TimeZone(identifier: "Europe/Minsk") ?? .current
    static func day(_ date: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year,.month,.day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func date(_ key: String) -> Date {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return Date() }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) ?? Date()
    }
    func load() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do {
            if store == nil {
                let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                store = try NestExpenseStore(root: dir.appendingPathComponent("NestExpenseDemoV1", isDirectory: true))
            }
            guard let store else { return }
            ledger = await store.snapshot()
            _ = try await store.catchUp(through: Self.day())
            ledger = await store.snapshot()
            ready = true; error = nil
        } catch { ready = false; self.error = "Расходы недоступны: " + error.localizedDescription }
    }
    @discardableResult func change(_ operation: (NestExpenseStore) async throws -> Void) async -> Bool {
        guard ready, !busy, let store else { return false }
        busy = true; defer { busy = false }
        do {
            try await operation(store)
            ledger = await store.snapshot()
            error = nil
            // A save already committed must never be reported as failed on a
            // subsequent catch-up error (otherwise a retry could duplicate it).
            do {
                _ = try await store.catchUp(through: Self.day())
                ledger = await store.snapshot()
            } catch { self.error = "Сохранено. Автоучёт требует проверки." }
            return true
        } catch { self.error = "Не сохранено: " + error.localizedDescription; return false }
    }
}

enum ExpenseDemoCategories {
    static let items: [(String,String,String)] = [
        ("food","Продукты","basket"),("housing","Жильё и ЖКХ","house"),("transport","Транспорт","car"),
        ("children","Дети","figure.child"),("education","Образование","graduationcap"),
        ("health","Здоровье","cross.case"),("cafe","Кафе","cup.and.saucer"),
        ("clothes","Одежда","tshirt"),("home","Дом и быт","lamp.table"),
        ("leisure","Отдых","sun.max"),("subscriptions","Подписки","repeat"),
        ("travel","Путешествия","airplane"),("care","Уход","sparkles"),
        ("gifts","Подарки","gift"),("other","Прочее","ellipsis")
    ]
    static func name(_ id: String) -> String { items.first { $0.0 == id }?.1 ?? id }
    static func icon(_ id: String) -> String { items.first { $0.0 == id }?.2 ?? "ellipsis" }
    static let owners = ["a":"Алексей","d":"Диана","g":"Общие","all":"Все"]
    static func money(_ minor: Int64, _ currency: String) -> String {
        NestExpenseInput.decimalString(minor).replacingOccurrences(of: ".", with: ",") + " " + currency
    }
}

@MainActor
struct ExpenseDemoScreen: View {
    @StateObject private var model = ExpenseDemoModel.shared
    @Environment(\.scenePhase) private var phase
    @State private var page = 0
    @State private var period = 1
    @State private var currency = "BYN"
    @State private var owner = "all"
    @State private var averageMonths = 6
    @State private var ordinaryOnly = false
    @State private var selected = Date()
    @State private var from = Date()
    @State private var through = Date()
    @State private var query = ""
    @State private var showAdd = false
    @State private var showRule = false
    @State private var showBudget = false
    @State private var edit: NestExpense?
    @State private var deleting: NestExpense?
    @State private var refund: NestExpense?
    @State private var occurrence: NestExpenseOccurrence?
    @State private var pausing: NestExpenseRule?
    @State private var ending: NestExpenseRule?
    @State private var lastAdded: UUID?
    @State private var showTrash = false
    @State private var showTable = false
    @State private var showCoverage = false
    @State private var coverage = Date()
    private var today: String { ExpenseDemoModel.day() }
    private var month: String { String(today.prefix(7)) }
    private var range: NestExpenseRange? {
        if period == 4 { return try? NestExpenseCalendar.custom(from: ExpenseDemoModel.day(from), through: ExpenseDemoModel.day(through)) }
        return try? NestExpenseCalendar.range([.week,.month,.quarter,.year][period], containing: ExpenseDemoModel.day(selected))
    }
    private var filtered: [NestExpense] {
        model.ledger.active.filter {
            $0.currency == currency && (owner == "all" || owner == $0.owner) && (!ordinaryOnly || !$0.exceptional)
        }
    }
    private var periodRows: [NestExpense] {
        guard let range else { return [] }
        return filtered.filter { range.contains($0.day) }
    }
    private func sum(_ rows: [NestExpense]) -> Int64? {
        try? rows.reduce(Int64(0)) { try NestExpenseMath.add($0, $1.minor) }
    }
    private func money(_ amount: Int64) -> String { ExpenseDemoCategories.money(amount, currency) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Демо · расходы только на этом iPhone").font(.caption).foregroundStyle(.secondary)
                Picker("Раздел", selection: $page) {
                    Text("Обзор").tag(0); Text("Календарь").tag(1)
                    Text("История").tag(2); Text("Платежи").tag(3)
                }.pickerStyle(.segmented)
                if let error = model.error { Text(error).font(.footnote).foregroundStyle(.red) }
                if !model.ready {
                    Button("Загрузить") { Task { await model.load() } }.disabled(model.busy)
                } else {
                    filters
                    switch page {
                    case 0: overview
                    case 1: calendarPage
                    case 2: history
                    default: regular
                    }
                }
            }.padding(16)
        }
        .background(NestTheme.background)
        .navigationTitle("Расходы").navigationBarTitleDisplayMode(.inline)
        .tint(NestTheme.accent)
        .environment(\.timeZone, ExpenseDemoModel.timeZone)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAdd = true } label: { Image(systemName: "plus").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Новый расход").disabled(!model.ready || model.busy)
            }
        }
        .task { await model.load() }
        .onChange(of: phase) { _, next in if next == .active { Task { await model.load() } } }
        .sheet(isPresented: $showAdd) {
            ExpenseDemoEditor(model: model, defaultCurrency: currency, defaultOwner: owner == "all" ? "g" : owner,
                              defaultDate: page == 1 ? min(selected, Date()) : Date(), onAdded: { lastAdded = $0 })
        }
        .sheet(item: $edit) { item in
            ExpenseDemoEditor(model: model, defaultCurrency: item.currency, defaultOwner: item.owner,
                              defaultDate: ExpenseDemoModel.date(item.day), existing: item)
        }
        .sheet(item: $refund) { ExpenseRefundEditor(model: model, original: $0) }
        .sheet(item: $occurrence) { ExpenseOccurrenceEditor(model: model, event: $0) }
        .sheet(item: $pausing) { ExpensePauseEditor(model: model, rule: $0) }
        .confirmationDialog("Завершить регулярный расход после сегодняшнего дня?", isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }), presenting: ending) { rule in
            Button("Завершить", role: .destructive) { Task { await model.change { try await $0.endRule(rule.id, on: today) } } }
        }
        .sheet(isPresented: $showCoverage) {
            NavigationStack {
                Form {
                    DatePicker("Полный учёт ведётся с", selection: $coverage, in: ...Date(), displayedComponents: .date)
                    Text("Укажите дату, начиная с которой учтены все расходы семьи. Неполные месяцы не участвуют в среднем.").font(.caption)
                    Button("Сохранить") {
                        Task { if await model.change({ try await $0.setCoverageStart(ExpenseDemoModel.day(coverage)) }) { showCoverage = false } }
                    }.disabled(model.busy)
                    Button("Не указано", role: .destructive) {
                        Task { if await model.change({ try await $0.setCoverageStart(nil) }) { showCoverage = false } }
                    }.disabled(model.busy)
                }.scrollContentBackground(.hidden).background(NestTheme.background)
                    .navigationTitle("Начало учёта")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showCoverage = false } } }
            }.environment(\.timeZone, ExpenseDemoModel.timeZone)
        }
        .sheet(isPresented: $showRule) { ExpenseDemoRuleEditor(model: model, currency: currency) }
        .sheet(isPresented: $showBudget) { ExpenseDemoBudgetEditor(model: model, currency: currency, month: month) }
        .confirmationDialog("Переместить расход в корзину?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { row in
            Button("В корзину", role: .destructive) { Task { await model.change { try await $0.setDeleted(row.id, true) } } }
        }
    }
    private var filters: some View {
        VStack(spacing: 8) {
            Picker("Чьи расходы", selection: $owner) {
                ForEach(["all","a","d","g"], id: \.self) { key in Text(ExpenseDemoCategories.owners[key] ?? key).tag(key) }
            }.pickerStyle(.segmented)
            HStack {
                Picker("Валюта", selection: $currency) {
                    ForEach(NestExpenseInput.currencies, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
                Spacer()
                if page != 3 { Toggle("Без крупных разовых", isOn: $ordinaryOnly).font(.caption).fixedSize() }
            }
        }
    }
    private var periodPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Период", selection: $period) {
                ForEach(Array(["Нед.","Мес.","Кв.","Год","Свой"].enumerated()), id: \.offset) { index, title in Text(title).tag(index) }
            }.pickerStyle(.segmented)
            if period == 4 {
                DatePicker("С", selection: $from, displayedComponents: .date)
                DatePicker("По", selection: $through, displayedComponents: .date)
            } else {
                DatePicker("Дата периода", selection: $selected, displayedComponents: .date)
            }
            if let range { Text(range.start + " — " + range.endExclusive + " (не включая)").font(.caption).foregroundStyle(.secondary) }
            else { Text("Проверьте даты периода").font(.caption).foregroundStyle(.red) }
        }
    }
    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            periodPicker
            card {
                Text("Учтённые расходы").font(.subheadline).foregroundStyle(.secondary)
                if let total = sum(periodRows), range != nil {
                    Text(money(total)).font(.largeTitle.bold()).monospacedDigit()
                } else { Text("Недоступно") }
                Button("Добавить расход", systemImage: "plus") { showAdd = true }.buttonStyle(.borderedProminent).disabled(model.busy)
                if let id = lastAdded, model.ledger.active.contains(where: { $0.id == id }) {
                    Button("Отменить последний расход") {
                        Task { if await model.change({ try await $0.setDeleted(id, true) }) { lastAdded = nil } }
                    }.font(.caption)
                }
            }
            favoriteCard
            averageCard
            budgetCard
            card {
                Text("По категориям").font(.headline)
                let groups = Dictionary(grouping: periodRows, by: \.category)
                if groups.isEmpty { Text("Пока нет расходов").font(.caption).foregroundStyle(.secondary) }
                ForEach(groups.keys.sorted(), id: \.self) { key in
                    HStack {
                        Label(ExpenseDemoCategories.name(key), systemImage: ExpenseDemoCategories.icon(key))
                        Spacer()
                        Text(sum(groups[key] ?? []).map(money) ?? "Ошибка").monospacedDigit()
                    }.font(.subheadline)
                }
            }
        }
    }
    @ViewBuilder private var favoriteCard: some View {
        let favorites = model.ledger.favorites.filter { $0.currency == currency && (owner == "all" || $0.owner == owner) }
        if !favorites.isEmpty {
            card {
                Text("Избранное · быстро добавить").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(favorites) { row in
                            Button {
                                Task {
                                    var created: UUID?
                                    let ok = await model.change { created = try await $0.repeatFavorite(row.id, day: today) }
                                    if ok { lastAdded = created }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.note.isEmpty ? ExpenseDemoCategories.name(row.category) : row.note).font(.caption).lineLimit(1)
                                    Text(money(row.minor)).font(.subheadline.bold()).monospacedDigit()
                                }.padding(9).background(NestTheme.inset, in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).disabled(model.busy)
                        }
                    }
                }
            }
        }
    }
    private var averageCard: some View {
        card {
            HStack {
                Text("Среднее в месяц").font(.headline)
                Spacer()
                Picker("Месяцев", selection: $averageMonths) {
                    ForEach([3,6,12], id: \.self) { Text("\($0) мес.").tag($0) }
                }.pickerStyle(.menu)
            }
            if let mean = try? NestExpenseMath.monthlyAverage(model.ledger.active, count: averageMonths, today: today,
                    coverageStart: model.ledger.coverageStart, owner: owner, includeExceptional: !ordinaryOnly) {
                let amount = NSDecimalNumber(decimal: (mean[currency] ?? 0) / 100)
                Text(amount.doubleValue.formatted(.number.precision(.fractionLength(2))) + " " + currency).font(.title2.bold())
            } else {
                Text("Недостаточно подтверждённой истории полных месяцев").font(.caption).foregroundStyle(.secondary)
            }
            Text("Текущий неполный месяц исключён").font(.caption).foregroundStyle(.secondary)
            Button("Начало учёта" + (model.ledger.coverageStart.map { ": " + $0 } ?? "")) {
                coverage = model.ledger.coverageStart.map { ExpenseDemoModel.date($0) } ?? Date()
                showCoverage = true
            }.font(.caption)
        }
    }
    private var budgetCard: some View {
        card {
            HStack {
                Text("Семейный бюджет · этот месяц").font(.headline)
                Spacer()
                Button { showBudget = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Настроить бюджет")
            }
            if let limit = model.ledger.budget(month: month, currency: currency),
               let status = try? model.ledger.budgetStatus(month: month, currency: currency) {
                Text("Свободно с учётом обязательств").font(.caption).foregroundStyle(.secondary)
                Text(money(status.free)).font(.title.bold()).foregroundStyle(status.free < 0 ? Color.red : NestTheme.accent)
                Text("Остаток лимита: " + money(status.remaining) + " из " + money(limit)).font(.caption)
                Text("Бюджет учитывает всех членов семьи и крупные расходы. Не зависит от фильтров.").font(.caption).foregroundStyle(.secondary)
            } else {
                Button("Установить лимит") { showBudget = true }.font(.subheadline)
            }
        }
    }
    private var plannedForCalendar: [NestExpenseOccurrence] {
        guard let month = try? NestExpenseCalendar.range(.month, containing: ExpenseDemoModel.day(selected)),
              let events = try? model.ledger.pending(in: month) else { return [] }
        return events.filter { $0.rule.currency == currency && (owner == "all" || $0.rule.owner == owner) }
    }
    private var calendarPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                ExpenseMonthGrid(selected: $selected, rows: filtered,
                                 planned: plannedForCalendar, currency: currency)
                let key = ExpenseDemoModel.day(selected)
                Text("За день: " + (sum(filtered.filter { $0.day == key }).map(money) ?? "Ошибка")).font(.headline)
                ForEach(filtered.filter { $0.day == key }) { row in operationRow(row) }
                if let range = try? NestExpenseCalendar.custom(from: key, through: key),
                   let pending = try? model.ledger.pending(in: range) {
                    ForEach(pending.filter { $0.rule.currency == currency && (owner == "all" || $0.rule.owner == owner) }) { event in
                        Text("План: " + event.rule.title + " · " + money(event.rule.minor)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let monthRange = try? NestExpenseCalendar.range(.month, containing: ExpenseDemoModel.day(selected)) {
                card {
                    Text("Суммы по дням месяца").font(.headline)
                    let grouped = Dictionary(grouping: filtered.filter { monthRange.contains($0.day) }, by: \.day)
                    ForEach(grouped.keys.sorted(), id: \.self) { key in
                        Button { selected = ExpenseDemoModel.date(key) } label: {
                            HStack { Text(key); Spacer(); Text(sum(grouped[key] ?? []).map(money) ?? "Ошибка").monospacedDigit() }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            periodPicker
            DisclosureGroup("Таблица по категориям", isExpanded: $showTable) {
                categoryTable
            }.padding(12).background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            TextField("Поиск по названию, сумме, категории", text: $query).textFieldStyle(.roundedBorder)
            let matches = periodRows.filter {
                query.isEmpty || ($0.note + " " + ExpenseDemoCategories.name($0.category) + " " + money($0.minor)).localizedCaseInsensitiveContains(query)
            }.sorted { $0.day > $1.day }
            if matches.isEmpty { Text("Нет операций").foregroundStyle(.secondary) }
            ForEach(matches) { operationRow($0) }
            DisclosureGroup("Корзина", isExpanded: $showTrash) {
                ForEach(model.ledger.expenses.filter { model.ledger.deleted.contains($0.id) }) { row in
                    HStack {
                        Text(row.note.isEmpty ? ExpenseDemoCategories.name(row.category) : row.note)
                        Spacer()
                        Button("Вернуть") { Task { await model.change { try await $0.setDeleted(row.id, false) } } }.disabled(model.busy)
                    }.font(.subheadline)
                }
            }.padding(12).background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        }
    }
    private var categoryTable: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Последние 3 полных месяца · " + currency).font(.caption).foregroundStyle(.secondary)
            if let range = try? NestExpenseCalendar.completedMonths(3, before: today) {
                let rows = filtered.filter { range.contains($0.day) }
                let start = ExpenseDemoModel.date(range.start)
                let months = (0..<3).compactMap { offset -> String? in
                    var cal = Calendar(identifier: .gregorian); cal.timeZone = ExpenseDemoModel.timeZone
                    return cal.date(byAdding: .month, value: offset, to: start).map { String(ExpenseDemoModel.day($0).prefix(7)) }
                }
                ScrollView(.horizontal) {
                    Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("Категория").gridColumnAlignment(.leading)
                            ForEach(months, id: \.self) { Text(String($0.suffix(2))).font(.caption.bold()) }
                        }
                        Divider()
                        ForEach(Set(rows.map(\.category)).sorted(), id: \.self) { cat in
                            GridRow {
                                Text(ExpenseDemoCategories.name(cat)).gridColumnAlignment(.leading)
                                ForEach(months, id: \.self) { m in
                                    Text(sum(rows.filter { $0.category == cat && $0.day.hasPrefix(m) }).map { NestExpenseInput.decimalString($0) } ?? "Ошибка").monospacedDigit()
                                }
                            }
                        }
                        Divider()
                        GridRow {
                            Text("Итого").bold().gridColumnAlignment(.leading)
                            ForEach(months, id: \.self) { m in
                                Text(sum(rows.filter { $0.day.hasPrefix(m) }).map { NestExpenseInput.decimalString($0) } ?? "Ошибка").bold().monospacedDigit()
                            }
                        }
                    }.font(.caption)
                }
                if model.ledger.coverageStart == nil || (model.ledger.coverageStart ?? "") > range.start {
                    Text("История может быть неполной. Нули означают отсутствие записей, а не подтверждённое отсутствие расходов.").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func operationRow(_ row: NestExpense) -> some View {
        HStack(spacing: 10) {
            Image(systemName: ExpenseDemoCategories.icon(row.category)).foregroundStyle(NestTheme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.note.isEmpty ? ExpenseDemoCategories.name(row.category) : row.note).font(.subheadline.weight(.medium))
                Text(row.day + " · " + (ExpenseDemoCategories.owners[row.owner] ?? row.owner) + (row.recurringKey != nil ? " · регулярный" : "") + (row.exceptional ? " · разовый" : "") + (row.refundOf != nil ? " · возврат" : "")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(ExpenseDemoCategories.money(row.minor, row.currency)).font(.subheadline.weight(.medium)).monospacedDigit()
            Menu {
                if row.recurringKey == nil && row.refundOf == nil && !model.ledger.expenses.contains(where: { $0.refundOf == row.id }) {
                    Button("Изменить") { edit = row }
                }
                if row.minor > 0 {
                    Button((model.ledger.favoriteIDs ?? []).contains(row.id) ? "Убрать из избранного" : "В избранное") {
                        let enabled = !(model.ledger.favoriteIDs ?? []).contains(row.id)
                        Task { await model.change { try await $0.setFavorite(row.id, enabled: enabled) } }
                    }
                    Button("Возврат") { refund = row }
                }
                Button("В корзину", role: .destructive) { deleting = row }
            } label: { Image(systemName: "ellipsis").frame(minWidth: 32, minHeight: 44) }
            .disabled(model.busy)
        }.padding(10).background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
    private var regular: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Новый регулярный расход", systemImage: "plus") { showRule = true }.buttonStyle(.borderedProminent).disabled(model.busy)
            card {
                Text("Расписание").font(.headline)
                ForEach(model.ledger.rules.filter { $0.currency == currency && (owner == "all" || $0.owner == owner) }) { rule in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(rule.title).font(.subheadline.weight(.medium)); Spacer(); Text(money(rule.minor))
                            if rule.end == nil || rule.end! > today {
                                Menu {
                                    Button("Пауза") { pausing = rule }
                                    if rule.start <= today { Button("Завершить", role: .destructive) { ending = rule } }
                                } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 32, minHeight: 44) }
                                .disabled(model.busy)
                            }
                        }
                        Text("Каждые \(rule.interval) " + (rule.cadence == .days ? "дн." : "мес.") + " · " + (rule.booking == .automatic ? "Автоучёт" : "Подтверждение")).font(.caption).foregroundStyle(.secondary)
                        Text("С " + rule.start + (rule.end.map { " по " + $0 } ?? "")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let start = model.ledger.rules.map(\.start).min(),
               let monthRange = try? NestExpenseCalendar.range(.month, containing: today),
               let range = try? NestExpenseRange(start: min(start, today), endExclusive: monthRange.endExclusive),
               let events = try? model.ledger.pending(in: range) {
                card {
                    Text("Неучтённые до конца месяца").font(.headline)
                    ForEach(events.filter { $0.rule.currency == currency && (owner == "all" || $0.rule.owner == owner) }) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { Text(event.rule.title); Spacer(); Text(money(event.rule.minor)) }.font(.subheadline)
                            Text(event.day).font(.caption).foregroundStyle(.secondary)
                            HStack {
                                if event.day <= today {
                                    Button("Учесть сегодня") {
                                        Task { await model.change { try await $0.confirm(event.id, scheduledDay: event.day, paidDay: today, today: today) } }
                                    }.buttonStyle(.bordered).disabled(model.busy)
                                    Button("Другая сумма") { occurrence = event }.font(.caption).disabled(model.busy)
                                }
                                Button("Пропустить") {
                                    Task { await model.change { try await $0.skip(event.id, day: event.day) } }
                                }.font(.caption).disabled(model.busy)
                            }
                        }
                    }
                }
            }
        }
    }
    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }
}
#endif
