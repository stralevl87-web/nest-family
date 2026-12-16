#if DEBUG
import SwiftUI
import WidgetKit
import AppIntents
import NestCore

struct DemoActionEntry: TimelineEntry {
    let date: Date
    let board: NestDemoActionBoard?
}
struct DemoActionProvider: TimelineProvider {
    private func current() -> DemoActionEntry {
        .init(date: Date(), board: try? DemoActionStore.access())
    }
    func placeholder(in context: Context) -> DemoActionEntry { .init(date: Date(), board: nil) }
    func getSnapshot(in context: Context, completion: @escaping (DemoActionEntry) -> Void) { completion(current()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DemoActionEntry>) -> Void) {
        let entry = current()
        let next = min(entry.date.addingTimeInterval(900), NestCalendar.calendar().dateInterval(of: .day, for: entry.date)?.end ?? entry.date.addingTimeInterval(900))
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}
struct DemoActionView: View {
    let entry: DemoActionEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("NEST · Тест").font(.headline)
                Spacer()
                if let board = entry.board { Text("\(board.completed.count)/3").font(.caption.monospacedDigit()) }
            }
            if let board = entry.board {
                ForEach(NestDemoActionBoard.ids, id: \.self) { id in
                    Button(intent: DemoCompleteIntent(id: id, board: board)) {
                        HStack(spacing: 8) {
                            Image(systemName: board.completed.contains(id) ? "checkmark.circle.fill" : "circle").foregroundStyle(.green)
                            Text(DemoActionStore.titles[id] ?? id).font(.subheadline)
                                .strikethrough(board.completed.contains(id)).lineLimit(1)
                            Spacer(minLength: 0)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                    .accessibilityLabel((board.completed.contains(id) ? "Отменить: " : "Выполнить: ") + (DemoActionStore.titles[id] ?? id))
                }
            } else {
                Text("Откройте тест виджета в настройках NEST").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color(red: 0.25, green: 0.41, blue: 0.34).opacity(0.13) }
    }
}
struct NestDemoActionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DemoActionStore.kind, provider: DemoActionProvider()) { DemoActionView(entry: $0) }
            .configurationDisplayName("NEST · Интерактивный тест")
            .description("Три отдельные тестовые задачи. Выполнение без открытия приложения.")
            .supportedFamilies([.systemMedium])
    }
}
#endif
