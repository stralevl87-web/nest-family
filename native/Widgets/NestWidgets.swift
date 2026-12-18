import SwiftUI
import WidgetKit
import NestCore

struct SummaryEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}
struct SummaryProvider: TimelineProvider {
    var storageKey = WidgetSnapshot.storageKey
    func placeholder(in context: Context) -> SummaryEntry { .init(date: Date(), snapshot: nil) }
    private func entry() -> SummaryEntry {
        let data = UserDefaults(suiteName: WidgetSnapshot.group)?.data(forKey: storageKey)
        let snapshot = data.flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
        return SummaryEntry(date: Date(), snapshot: snapshot)
    }
    func getSnapshot(in context: Context, completion: @escaping (SummaryEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SummaryEntry>) -> Void) {
        let current = entry()
        let refresh = current.date.addingTimeInterval(900)
        var entries = [current]
        if let snapshot = current.snapshot, snapshot.isCurrent(now: current.date) {
            entries.append(SummaryEntry(date: snapshot.expiry(), snapshot: nil))
        }
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }
}
struct SummaryView: View {
    let entry: SummaryEntry
    var demo = false
    private func route(_ owner: String) -> URL? {
        if demo { return URL(string: "nest-family://demo/\(owner)") }
        return NestWidgetRoute.url(owner: owner)
    }
    @Environment(\.widgetFamily) var family
    private var fresh: Bool { entry.snapshot?.isCurrent(now: entry.date) == true }
    private var remaining: Int { entry.snapshot?.counts["all"] ?? 0 }
    private var total: Int { entry.snapshot?.totals["all"] ?? 0 }
    private func ownerLine(_ name: String, key: String) -> some View {
        Link(destination: route(key)!) {
            HStack {
                Text(name).font(.caption).lineLimit(1)
                Spacer(minLength: 2)
                Text("\(entry.snapshot?.counts[key] ?? 0)").font(.subheadline.weight(.semibold)).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption2)
            }
        }.accessibilityElement(children: .combine)
            .accessibilityHint("Открыть дела в NEST")
    }
    var body: some View {
        Group {
            if family == .accessoryCircular {
                if fresh { Gauge(value: Double(total-remaining), in: 0...Double(max(1,total))) { Text("NEST") } currentValueLabel: { Text("\(remaining)") }.gaugeStyle(.accessoryCircular) }
                else { Image(systemName: "arrow.clockwise").accessibilityLabel("Откройте NEST") }
            } else if family == .accessoryRectangular {
                VStack(alignment: .leading) {
                    Text("NEST · Сегодня").font(.headline)
                    Text(fresh ? "Осталось: \(remaining)" : "Откройте NEST")
                }
            } else if family == .systemMedium && fresh {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(demo ? "NEST · Демо" : "NEST.").font(.headline)
                        Text("\(remaining)").font(.system(size: 40, weight: .semibold, design: .rounded))
                        Text("задач осталось").font(.caption)
                        ProgressView(value: Double(total-remaining), total: Double(max(1,total)))
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        ownerLine("Алексей", key: "a")
                        ownerLine("Диана", key: "d")
                        ownerLine("Общие", key: "g")
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(demo ? "NEST · Демо" : "NEST.").font(.headline)
                    Spacer(minLength: 0)
                    if fresh {
                        Text("\(remaining)").font(.system(size: 42, weight: .semibold, design: .rounded)).contentTransition(.numericText())
                        Text("задач осталось").font(.caption)
                        ProgressView(value: Double(total-remaining), total: Double(max(1,total)))
                    } else {
                        Image(systemName: "arrow.clockwise").font(.title2)
                        Text("Откройте NEST").font(.subheadline)
                        Text("Обновите данные").font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .widgetURL(route("all"))
        .privacySensitive()
        .containerBackground(for: .widget) { Color(red: 0.25, green: 0.41, blue: 0.34).opacity(0.13) }
    }
}
struct NestSummaryWidget: Widget {
    let kind = "NestTodaySummary"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SummaryProvider()) { entry in SummaryView(entry: entry) }
            .configurationDisplayName("NEST — сегодня")
            .description("Количество оставшихся семейных задач. Без названий и личных данных.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

#if DEBUG
struct NestDemoSummaryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NestDemoToday", provider: SummaryProvider(storageKey: "nest-demo-widget-summary-v1")) {
            SummaryView(entry: $0, demo: true)
        }
        .configurationDisplayName("NEST · Демо")
        .description("Только синтетические задачи, отдельно от семейного аккаунта.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
#endif

@main struct NestWidgetBundle: WidgetBundle {
    var body: some Widget {
        NestSummaryWidget()
        #if DEBUG
        NestDemoSummaryWidget()
        NestDemoTasksWidget()
        NestExpenseQuickWidget()
        #endif
    }
}
