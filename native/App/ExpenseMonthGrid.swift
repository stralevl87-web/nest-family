#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

/// Compact month grid: exact booked total, separate dot for outstanding plans.
@MainActor
struct ExpenseMonthGrid: View {
    @Binding var selected: Date
    let rows: [NestExpense]
    let planned: [NestExpenseOccurrence]
    let currency: String
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = ExpenseDemoModel.timeZone; c.firstWeekday = 2
        return c
    }
    private var monthStart: Date { calendar.dateInterval(of: .month, for: selected)?.start ?? selected }
    private var days: Int { calendar.range(of: .day, in: .month, for: selected)?.count ?? 0 }
    private var leading: Int { (calendar.component(.weekday, from: monthStart) + 5) % 7 }
    private var grouped: [String:[NestExpense]] { Dictionary(grouping: rows, by: \.day) }
    private var plannedDays: Set<String> { Set(planned.map(\.day)) }
    private var monthTitle: String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "ru"); formatter.timeZone = ExpenseDemoModel.timeZone
        formatter.dateFormat = "LLLL yyyy"; return formatter.string(from: selected)
    }
    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Button { move(-1) } label: { Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Предыдущий месяц")
                Spacer(minLength: 0)
                Text(monthTitle).font(.headline)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Button { move(1) } label: { Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Следующий месяц")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 2), count: 7), spacing: 3) {
                ForEach(["Пн","Вт","Ср","Чт","Пт","Сб","Вс"], id: \.self) { Text($0).font(.caption2).foregroundStyle(.secondary) }
                ForEach(0..<(leading + days), id: \.self) { index in
                    if index < leading { Color.clear.frame(height: 48).accessibilityHidden(true) }
                    else if let date = calendar.date(byAdding: .day, value: index - leading, to: monthStart) {
                        cell(date, number: index - leading + 1)
                    }
                }
            }
            HStack {
                Circle().fill(Color.orange).frame(width: 6, height: 6)
                Text("Есть запланированные платежи").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("Сегодня") { selected = Date() }.font(.caption)
            }
            Text("Суммы в " + currency + " · фактически учтённые").font(.caption2).foregroundStyle(.secondary)
        }
    }
    private func cell(_ date: Date, number: Int) -> some View {
        let key = ExpenseDemoModel.day(date)
        let active = key == ExpenseDemoModel.day(selected)
        let entries = grouped[key] ?? []
        let total = try? entries.reduce(Int64(0)) { try NestExpenseMath.add($0, $1.minor) }
        let amount = entries.isEmpty ? "" : total.map { NestExpenseInput.decimalString($0).replacingOccurrences(of: ".", with: ",") } ?? "Ошибка"
        return Button { selected = ExpenseDemoModel.date(key) } label: {
            VStack(spacing: 2) {
                Text(String(number)).font(.subheadline.weight(active ? .bold : .regular))
                Text(amount.isEmpty ? " " : amount).font(.system(size: 9, weight: .medium)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                Circle().fill(plannedDays.contains(key) ? Color.orange : Color.clear).frame(width: 4, height: 4)
            }.frame(maxWidth: .infinity, minHeight: 48)
                .background(active ? NestTheme.inset : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(active ? NestTheme.accent : Color.primary)
        }.buttonStyle(.plain)
            .accessibilityLabel(key + (amount.isEmpty ? ", нет записей" : ", " + amount + " " + currency) + (plannedDays.contains(key) ? ", есть платежи в плане" : ""))
            .accessibilityAddTraits(active ? .isSelected : [])
    }
    private func move(_ offset: Int) {
        guard let next = calendar.date(byAdding: .month, value: offset, to: monthStart) else { return }
        selected = ExpenseDemoModel.date(ExpenseDemoModel.day(next))
    }
}
#endif
