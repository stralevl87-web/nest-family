import SwiftUI
import WidgetKit
import NestCore

private let group = "group.com.stralevl87.nest.watchfixture"
private let key = "watch-fixture-summary-v1"

struct WatchFixtureEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct WatchFixtureProvider: TimelineProvider {
    private func entry() -> WatchFixtureEntry {
        let data = UserDefaults(suiteName: group)?.data(forKey: key)
        let snapshot = data.flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
        return .init(date: Date(), snapshot: snapshot)
    }
    func placeholder(in context: Context) -> WatchFixtureEntry { .init(date: Date(), snapshot: nil) }
    func getSnapshot(in context: Context, completion: @escaping (WatchFixtureEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchFixtureEntry>) -> Void) {
        let current = entry()
        var entries = [current]
        if let snapshot = current.snapshot, snapshot.isCurrent(now: current.date) {
            entries.append(.init(date: snapshot.expiry(), snapshot: nil))
        }
        completion(Timeline(entries: entries, policy: .after(current.date.addingTimeInterval(900))))
    }
}

struct WatchFixtureComplicationView: View {
    let entry: WatchFixtureEntry
    @Environment(\.widgetFamily) private var family
    private var snapshot: WidgetSnapshot? {
        guard let value = entry.snapshot, value.isCurrent(now: entry.date) else { return nil }
        return value
    }
    var body: some View {
        Group {
            if let snapshot {
                let remaining = snapshot.counts["all"] ?? 0
                let total = snapshot.totals["all"] ?? 0
                if family == .accessoryCircular {
                    Gauge(value: Double(total - remaining), in: 0...Double(max(1,total))) {
                        Text("NEST")
                    } currentValueLabel: { Text("\(remaining)") }
                    .gaugeStyle(.accessoryCircular)
                } else if family == .accessoryInline {
                    Label("NEST · \(remaining)", systemImage: "checklist")
                } else {
                    VStack(alignment: .leading) {
                        Text("NEST · Сегодня").font(.headline)
                        Text("Осталось \(remaining)").font(.caption)
                        ProgressView(value: Double(total - remaining), total: Double(max(1,total)))
                    }
                }
            } else {
                Label("Откройте NEST", systemImage: "arrow.clockwise")
                    .font(.caption)
            }
        }.privacySensitive()
            .containerBackground(for: .widget) { Color.clear }
    }
}

@main struct NestWatchFixtureComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NestWatchFixtureToday", provider: WatchFixtureProvider()) {
            WatchFixtureComplicationView(entry: $0)
        }
        .configurationDisplayName("NEST · Демо")
        .description("Прогресс тестовых задач без названий и личных данных.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
