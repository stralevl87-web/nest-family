#if DEBUG
import SwiftUI
import NestCore

@MainActor
struct ExpenseDemoEditor: View {
    @ObservedObject var model: ExpenseDemoModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    let existing: NestExpense?
    let onAdded: (UUID) -> Void
    @State private var amount: String
    @State private var category: String
    @State private var owner: String
    @State private var currency: String
    @State private var date: Date
    @State private var note: String
    @State private var payer: String
    @State private var exceptional: Bool
    @State private var details = false
    @State private var allCategories = false
    @State private var saving = false
    @State private var error: String?

    init(model: ExpenseDemoModel, defaultCurrency: String, defaultOwner: String,
         defaultDate: Date, existing: NestExpense? = nil, onAdded: @escaping (UUID) -> Void = { _ in }) {
        self.model = model; self.existing = existing; self.onAdded = onAdded
        _amount = State(initialValue: existing.map { NestExpenseInput.decimalString($0.minor) } ?? "")
        _category = State(initialValue: existing?.category ?? "food")
        _owner = State(initialValue: existing?.owner ?? defaultOwner)
        _currency = State(initialValue: existing?.currency ?? defaultCurrency)
        _date = State(initialValue: defaultDate)
        _note = State(initialValue: existing?.note ?? "")
        _payer = State(initialValue: existing?.payer ?? "")
        _exceptional = State(initialValue: existing?.exceptional ?? false)
    }
    private var valid: Bool { (try? NestExpenseInput.minor(amount, currency: currency)) != nil }
    private var visibleCategories: [(String,String,String)] {
        if allCategories { return ExpenseDemoCategories.items }
        var keys: [String] = []
        for key in [category] + model.ledger.active.suffix(40).reversed().map(\.category) + ExpenseDemoCategories.items.map(\.0) {
            if !keys.contains(key) && ExpenseDemoCategories.items.contains(where: { $0.0 == key }) { keys.append(key) }
            if keys.count == 6 { break }
        }
        return keys.compactMap { key in ExpenseDemoCategories.items.first { $0.0 == key } }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        TextField("0,00", text: $amount).keyboardType(.decimalPad).font(.largeTitle.bold())
                            .monospacedDigit().focused($focused).accessibilityLabel("Сумма")
                        Picker("Валюта", selection: $currency) {
                            ForEach(NestExpenseInput.currencies, id: \.self) { Text($0).tag($0) }
                        }.pickerStyle(.menu)
                    }.padding(16).background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        ForEach(visibleCategories, id: \.0) { item in
                            Button {
                                category = item.0; focused = false
                            } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: item.2).font(.title3)
                                    Text(item.1).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
                                }.frame(maxWidth: .infinity, minHeight: 52)
                                    .foregroundStyle(category == item.0 ? NestTheme.accent : Color.primary)
                                    .background(category == item.0 ? NestTheme.inset : NestTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay { if category == item.0 { RoundedRectangle(cornerRadius: 12).stroke(NestTheme.accent, lineWidth: 1.5) } }
                            }.buttonStyle(.plain).accessibilityAddTraits(category == item.0 ? .isSelected : [])
                        }
                    }
                    Button(allCategories ? "Свернуть категории" : "Все категории") { allCategories.toggle(); focused = false }
                        .font(.caption).frame(maxWidth: .infinity, alignment: .trailing)
                    Picker("Расход", selection: $owner) {
                        ForEach(["a","d","g"], id: \.self) { Text(ExpenseDemoCategories.owners[$0] ?? $0).tag($0) }
                    }.pickerStyle(.segmented)
                    DatePicker("Дата", selection: $date, in: ...Date(), displayedComponents: .date)
                    DisclosureGroup("Дополнительно", isExpanded: $details) {
                        TextField("Комментарий", text: $note)
                        Picker("Кто оплатил", selection: $payer) {
                            Text("Не указано").tag(""); Text("Алексей").tag("a"); Text("Диана").tag("d")
                        }
                        Toggle("Крупный разовый расход", isOn: $exceptional)
                    }.padding(12).background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                    if let error { Text(error).foregroundStyle(.red).font(.caption) }
                    Button { save(again: false) } label: { Text("Сохранить").frame(maxWidth: .infinity, minHeight: 36) }
                        .buttonStyle(.borderedProminent).disabled(!valid || saving || model.busy)
                    if existing == nil {
                        Button("Сохранить и добавить ещё") { save(again: true) }
                            .frame(maxWidth: .infinity).disabled(!valid || saving || model.busy)
                    }
                }.padding(16)
            }.background(NestTheme.background)
                .navigationTitle(existing == nil ? "Новый расход" : "Изменить расход").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(saving) } }
        }
        .tint(NestTheme.accent).environment(\.timeZone, ExpenseDemoModel.timeZone).environment(\.locale, Locale(identifier: "ru_RU"))
        .interactiveDismissDisabled(saving)
        .task { if existing == nil { focused = true } }
    }
    private func save(again: Bool) {
        guard !saving else { return }; saving = true
        Task {
            defer { saving = false }
            do {
                let row = try NestExpense(id: existing?.id ?? UUID(), day: ExpenseDemoModel.day(date),
                    minor: NestExpenseInput.minor(amount, currency: currency), currency: currency,
                    category: category, owner: owner, payer: payer.isEmpty ? nil : payer, note: note, exceptional: exceptional)
                let ok = await model.change { store in
                    if existing == nil { try await store.add(row) } else { try await store.edit(row) }
                }
                guard ok else { error = model.error ?? "Не удалось сохранить"; return }
                if existing == nil { onAdded(row.id) }
                if again { amount = ""; note = ""; exceptional = false; error = nil; focused = true }
                else { dismiss() }
            } catch { self.error = error.localizedDescription }
        }
    }
}

@MainActor
struct ExpenseDemoRuleEditor: View {
    @ObservedObject var model: ExpenseDemoModel
    @Environment(\.dismiss) private var dismiss
    let currency: String
    @State private var title = ""
    @State private var amount = ""
    @State private var category = "housing"
    @State private var owner = "g"
    @State private var start = Date()
    @State private var end = Date()
    @State private var hasEnd = false
    @State private var frequency = 2
    @State private var customInterval = 1
    @State private var customMonths = false
    @State private var automatic = false
    @State private var saving = false
    @State private var error: String?
    private var cadence: NestExpenseCadence {
        if frequency == 6 { return customMonths ? .months : .days }
        return frequency <= 1 ? .days : .months
    }
    private var interval: Int { frequency == 6 ? customInterval : [1,7,1,3,6,12][frequency] }
    var body: some View {
        NavigationStack {
            Form {
                Section("Платёж") {
                    TextField("Название", text: $title)
                    TextField("Сумма, " + currency, text: $amount).keyboardType(.decimalPad)
                    Picker("Категория", selection: $category) {
                        ForEach(ExpenseDemoCategories.items, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Picker("Расход", selection: $owner) {
                        ForEach(["a","d","g"], id: \.self) { Text(ExpenseDemoCategories.owners[$0] ?? $0).tag($0) }
                    }
                }
                Section("Расписание") {
                    Picker("Повтор", selection: $frequency) {
                        ForEach(Array(["Ежедневно","Еженедельно","Ежемесячно","Ежеквартально","Раз в полгода","Ежегодно","Свой интервал"].enumerated()), id: \.offset) { index, name in Text(name).tag(index) }
                    }
                    if frequency == 6 {
                        Toggle("Интервал в месяцах", isOn: $customMonths)
                        Stepper("Каждые \(customInterval)", value: $customInterval, in: 1...120)
                    }
                    DatePicker("Первый платёж", selection: $start, displayedComponents: .date)
                    Toggle("Есть дата окончания", isOn: $hasEnd)
                    if hasEnd { DatePicker("Последний день", selection: $end, in: start..., displayedComponents: .date) }
                }
                Section("Учёт") {
                    Toggle("Автоматически учитывать", isOn: $automatic)
                    Text(automatic ? "При открытии NEST начисляются все наступившие платежи, включая прошедшие даты. Это запись по расписанию, не подтверждение банком." : "Платёж остаётся в плане до подтверждения.").font(.caption)
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button("Сохранить") { save() }.disabled(saving || model.busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (try? NestExpenseInput.minor(amount, currency: currency)) == nil)
            }.scrollContentBackground(.hidden).background(NestTheme.background)
                .navigationTitle("Регулярный расход").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(saving) } }
        }.tint(NestTheme.accent).environment(\.timeZone, ExpenseDemoModel.timeZone).environment(\.locale, Locale(identifier: "ru_RU")).interactiveDismissDisabled(saving)
    }
    private func save() {
        guard !saving else { return }; saving = true
        Task {
            defer { saving = false }
            do {
                let rule = try NestExpenseRule(title: title, start: ExpenseDemoModel.day(start), end: hasEnd ? ExpenseDemoModel.day(end) : nil,
                    cadence: cadence, interval: interval, minor: NestExpenseInput.minor(amount, currency: currency),
                    currency: currency, category: category, owner: owner, booking: automatic ? .automatic : .confirmation)
                if await model.change({ try await $0.addRule(rule) }) { dismiss() }
                else { error = model.error ?? "Не удалось сохранить" }
            } catch { self.error = error.localizedDescription }
        }
    }
}

@MainActor
struct ExpenseDemoBudgetEditor: View {
    @ObservedObject var model: ExpenseDemoModel
    @Environment(\.dismiss) private var dismiss
    let currency: String
    let month: String
    @State private var enabled: Bool
    @State private var amount: String
    @State private var recurring = false
    @State private var saving = false
    @State private var error: String?
    init(model: ExpenseDemoModel, currency: String, month: String) {
        self.model = model; self.currency = currency; self.month = month
        let limit = model.ledger.budget(month: month, currency: currency)
        _enabled = State(initialValue: limit != nil)
        _amount = State(initialValue: limit.map(NestExpenseInput.decimalString) ?? "")
    }
    var body: some View {
        NavigationStack {
            Form {
                Toggle("Включить бюджет", isOn: $enabled)
                if enabled {
                    TextField("Месячный лимит, " + currency, text: $amount).keyboardType(.decimalPad)
                    if currency == "BYN" {
                        HStack { Button("3 000") { amount = "3000" }; Spacer(); Button("5 000") { amount = "5000" } }.buttonStyle(.borderless)
                    }
                }
                Toggle("Лимит по умолчанию", isOn: $recurring)
                Text(recurring ? "Меняет базовое правило. Индивидуальные месячные лимиты сохраняются; месяцы без них используют новое значение." : "Только " + month).font(.caption)
                if let error { Text(error).foregroundStyle(.red) }
                Button("Сохранить") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            let limit = enabled ? try NestExpenseInput.minor(amount, currency: currency) : nil
                            let budget = try NestExpenseBudget(month: recurring ? nil : month, currency: currency, limit: limit)
                            if await model.change({ try await $0.setBudget(budget) }) { dismiss() }
                            else { error = model.error ?? "Не удалось сохранить" }
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(saving || model.busy || (enabled && (try? NestExpenseInput.minor(amount, currency: currency)) == nil))
            }.scrollContentBackground(.hidden).background(NestTheme.background)
                .navigationTitle("Бюджет").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(saving) } }
        }.tint(NestTheme.accent).interactiveDismissDisabled(saving)
    }
}
#endif
