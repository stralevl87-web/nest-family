#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

@MainActor
struct ExpenseRefundEditor: View {
    @ObservedObject var model: ExpenseDemoModel
    let original: NestExpense
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var date = Date()
    @State private var saving = false
    @State private var error: String?
    private var available: Int64 {
        original.minor + model.ledger.active.filter { $0.refundOf == original.id }.reduce(Int64(0)) { $0 + $1.minor }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Исходная покупка") {
                    Text(original.note.isEmpty ? model.categoryName(original.category) : original.note)
                    Text("Можно вернуть: " + ExpenseDemoCategories.money(available, original.currency))
                }
                Section("Возврат") {
                    TextField("Сумма", text: $amount).nestExpenseDecimalInput()
                    Button("Весь остаток") { amount = NestExpenseInput.decimalString(available) }.disabled(available <= 0)
                    DatePicker("Дата", selection: $date, displayedComponents: .date)
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button("Учесть возврат") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            let minor = try NestExpenseInput.minor(amount, currency: original.currency)
                            let day = ExpenseDemoModel.day(date)
                            guard minor <= available, day >= original.day, day <= ExpenseDemoModel.day() else {
                                error = "Проверьте сумму и дату возврата"; return
                            }
                            if await model.change({ try await $0.refund(original.id, minor: minor, day: day) }) { dismiss() }
                            else { error = model.error }
                        } catch { self.error = "Проверьте сумму" }
                    }
                }.disabled(saving || model.busy || available <= 0 || (try? NestExpenseInput.minor(amount, currency: original.currency)) == nil)
            }.scrollContentBackground(.hidden).background(NestTheme.background)
                .navigationTitle("Возврат").nestExpenseInlineTitle()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(saving) } }
        }.tint(NestTheme.accent).environment(\.timeZone, ExpenseDemoModel.timeZone).environment(\.locale, Locale(identifier: "ru_RU")).nestExpenseDismissGuard(saving).nestExpenseSheetSize()
    }
}

@MainActor
struct ExpenseOccurrenceEditor: View {
    @ObservedObject var model: ExpenseDemoModel
    let event: NestExpenseOccurrence
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var date = Date()
    @State private var saving = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Text(event.rule.title)
                Text("По плану: " + event.day).foregroundStyle(.secondary)
                TextField("Сумма, " + event.rule.currency, text: $amount).nestExpenseDecimalInput()
                DatePicker("Оплачено", selection: $date, in: ...Date(), displayedComponents: .date)
                Text("Изменение касается только этого платежа. Остальные сохраняют исходную сумму.").font(.caption)
                if let error { Text(error).foregroundStyle(.red) }
                Button("Подтвердить") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            let minor = try NestExpenseInput.minor(amount, currency: event.rule.currency)
                            let paid = ExpenseDemoModel.day(date)
                            if await model.change({ try await $0.confirm(event.id, scheduledDay: event.day, paidDay: paid, minor: minor, today: ExpenseDemoModel.day()) }) { dismiss() }
                            else { error = model.error }
                        } catch { self.error = "Проверьте сумму" }
                    }
                }.disabled(saving || model.busy || (try? NestExpenseInput.minor(amount, currency: event.rule.currency)) == nil)
            }.scrollContentBackground(.hidden).background(NestTheme.background)
                .navigationTitle("Подтверждение платежа").nestExpenseInlineTitle()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(saving) } }
        }.tint(NestTheme.accent).environment(\.timeZone, ExpenseDemoModel.timeZone).environment(\.locale, Locale(identifier: "ru_RU")).nestExpenseDismissGuard(saving).nestExpenseSheetSize()
            .onAppear { if amount.isEmpty { amount = NestExpenseInput.decimalString(event.rule.minor) } }
    }
}

@MainActor
struct ExpensePauseEditor: View {
    @ObservedObject var model: ExpenseDemoModel
    let rule: NestExpenseRule
    @Environment(\.dismiss) private var dismiss
    @State private var from = Date().addingTimeInterval(86400)
    @State private var through = Date().addingTimeInterval(7 * 86400)
    @State private var saving = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Text(rule.title)
                DatePicker("С", selection: $from, displayedComponents: .date)
                DatePicker("По включительно", selection: $through, displayedComponents: .date)
                Text("Будущие платежи в выбранные даты будут пропущены. После паузы действует прежнее расписание. Прошлые расходы не меняются.").font(.caption)
                if let error { Text(error).foregroundStyle(.red) }
                Button("Приостановить") {
                    saving = true
                    Task {
                        defer { saving = false }
                        if await model.change({ _ = try await $0.pause(rule.id, from: ExpenseDemoModel.day(from), through: ExpenseDemoModel.day(through), today: ExpenseDemoModel.day()) }) { dismiss() }
                        else { error = model.error }
                    }
                }.disabled(saving || model.busy || ExpenseDemoModel.day(from) <= ExpenseDemoModel.day() || ExpenseDemoModel.day(through) < ExpenseDemoModel.day(from))
            }.scrollContentBackground(.hidden).background(NestTheme.background)
                .navigationTitle("Пауза платежей").nestExpenseInlineTitle()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(saving) } }
        }.tint(NestTheme.accent).environment(\.timeZone, ExpenseDemoModel.timeZone).environment(\.locale, Locale(identifier: "ru_RU")).nestExpenseDismissGuard(saving).nestExpenseSheetSize()
    }
}
#endif
