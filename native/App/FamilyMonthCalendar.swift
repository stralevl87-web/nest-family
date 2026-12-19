import SwiftUI
import NestCore

struct FamilyMonthCalendar: View {
    @Binding var selection: Date
    let rows: [NestVisibleRecord]
    let owner: String
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
    private let calendar = NestCalendar.calendar()
    private let weekdays = ["Пн","Вт","Ср","Чт","Пт","Сб","Вс"]
    private let groups = ["a","d","g"]
    private let names = ["a":NestFamilySpaces.alexeyName,"d":"Диана","g":"Общие"]

    private func color(_ group: String) -> Color {
        switch group {
        case "a": return Color(red: 0.36, green: 0.57, blue: 0.81)
        case "d": return Color(red: 0.80, green: 0.43, blue: 0.65)
        default: return Color(red: 0.30, green: 0.65, blue: 0.46)
        }
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { moveMonth(-1) } label: {
                    Image(systemName: "chevron.left").frame(minWidth: 38, minHeight: 40)
                }.buttonStyle(.plain).accessibilityLabel("Предыдущий месяц")
                Spacer()
                Text(selection.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "ru_RU"))))
                    .font(.headline)
                Spacer()
                Button { moveMonth(1) } label: {
                    Image(systemName: "chevron.right").frame(minWidth: 38, minHeight: 40)
                }.buttonStyle(.plain).accessibilityLabel("Следующий месяц")
            }
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(weekdays, id: \.self) { name in
                    Text(name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                ForEach(NestMonthGrid.days(containing: selection, rows: rows.map { $0.record.row }, owner: owner, calendar: calendar)) { cell in
                    dayCell(cell)
                }
            }
            HStack(spacing: 14) {
                ForEach(groups.filter { NestCalendar.matchesOwner($0, filter: owner) }, id: \.self) { group in
                    HStack(spacing: 4) {
                        Circle().fill(color(group)).frame(width: 7, height: 7)
                        Text(names[group] ?? group).font(.caption)
                    }
                }
                Spacer(minLength: 0)
                Button("Сегодня") { selection = Date() }.font(.caption.weight(.medium))
            }
        }
        .padding(12)
        .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func dayCell(_ cell: NestCalendarDay) -> some View {
        let selected = cell.id == NestCalendar.key(selection, calendar: calendar)
        let today = cell.id == NestCalendar.key(Date(), calendar: calendar)
        return Button {
            if let day = NestCalendar.date(cell.id, calendar: calendar) { selection = day }
        } label: {
            VStack(spacing: 4) {
                Text(String(cell.number)).font(.subheadline.weight(selected || today ? .bold : .regular))
                    .foregroundStyle(cell.inMonth ? Color.primary : Color.secondary.opacity(0.65))
                HStack(spacing: 3) {
                    ForEach(cell.groups, id: \.self) { group in
                        Circle().fill(color(group)).frame(width: 6, height: 6)
                    }
                }.frame(height: 7)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(selected ? NestTheme.inset : Color.clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                if today { RoundedRectangle(cornerRadius: 9).strokeBorder(NestTheme.accent, lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((NestCalendar.date(cell.id, calendar: calendar)?.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "ru_RU"))) ?? cell.id) + ", задач: " + String(cell.taskCount) + ", событий: " + String(cell.eventCount))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func moveMonth(_ offset: Int) {
        if let next = calendar.date(byAdding: .month, value: offset, to: selection) { selection = next }
    }
}
