#if DEBUG
import SwiftUI
import WidgetKit
import NestCore

private struct ExpenseQuickEntry: TimelineEntry { let date: Date }
private struct ExpenseQuickProvider: TimelineProvider {
    func placeholder(in context: Context) -> ExpenseQuickEntry { .init(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (ExpenseQuickEntry) -> Void) {
        completion(.init(date: Date()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ExpenseQuickEntry>) -> Void) {
        completion(Timeline(entries: [.init(date: Date())], policy: .never))
    }
}
private struct ExpenseQuickView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("NEST · Расходы").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(Color(red: 0.30, green: 0.53, blue: 0.40))
            Text("Добавить расход").font(family == .systemSmall ? .headline : .title2.bold())
                .lineLimit(2)
            if family == .systemMedium {
                Text("Открыть форму в NEST").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(NestExpenseQuickRoute.url)
        .containerBackground(for: .widget) {
            Color(red: 0.25, green: 0.41, blue: 0.34).opacity(0.13)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("NEST. Добавить расход в деморежиме")
    }
}
struct NestExpenseQuickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NestExpenseQuickDemo", provider: ExpenseQuickProvider()) { _ in
            ExpenseQuickView()
        }
        .configurationDisplayName("NEST · Добавить расход")
        .description("Открывает форму нового расхода в локальном демо. Не показывает суммы и не записывает данные автоматически.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
#endif
