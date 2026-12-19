import SwiftUI
import WidgetKit
import AppIntents
import NestCore

enum NestWidgetCurrency: String, AppEnum {
    case byn = "BYN", usd = "USD", eur = "EUR", rub = "RUB"
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Валюта"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .byn: "BYN", .usd: "USD", .eur: "EUR", .rub: "RUB"
    ]
}
struct NestExpenseWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Расходы"
    static var description = IntentDescription("Итог текущего месяца в выбранной валюте, без конвертации.")
    @Parameter(title: "Валюта", default: .byn) var currency: NestWidgetCurrency
    @Parameter(title: "Показывать сумму", default: false) var showAmount: Bool
}
struct NestExpenseWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: NestExpenseWidgetSnapshot?
    let currency: String
    let showAmount: Bool
}
struct NestExpenseWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> NestExpenseWidgetEntry { .init(date: Date(), snapshot: nil, currency: "BYN", showAmount: false) }
    private func entry(_ configuration: NestExpenseWidgetIntent) -> NestExpenseWidgetEntry {
        let data = UserDefaults(suiteName: WidgetSnapshot.group)?.data(forKey: NestExpenseWidgetSnapshot.key)
        let value = data.flatMap { $0.count <= 64_000 ? try? JSONDecoder().decode(NestExpenseWidgetSnapshot.self, from: $0) : nil }
        return .init(date: Date(), snapshot: value, currency: configuration.currency.rawValue, showAmount: configuration.showAmount)
    }
    func snapshot(for configuration: NestExpenseWidgetIntent, in context: Context) async -> NestExpenseWidgetEntry {
        entry(configuration)
    }
    func timeline(for configuration: NestExpenseWidgetIntent, in context: Context) async -> Timeline<NestExpenseWidgetEntry> {
        let value = entry(configuration)
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Minsk") ?? .current
        var entries = [value]
        if let end = c.dateInterval(of: .month, for: value.date)?.end {
            entries.append(.init(date: end, snapshot: nil, currency: value.currency, showAmount: value.showAmount))
        }
        if let snapshot = value.snapshot {
            let expiry = snapshot.created.addingTimeInterval(86400)
            if expiry > value.date {
                entries.append(.init(date: expiry, snapshot: nil, currency: value.currency, showAmount: value.showAmount))
            }
        }
        return Timeline(entries: entries.sorted { $0.date < $1.date }, policy: .after(value.date.addingTimeInterval(1800)))
    }
}

struct NestExpenseWidgetView: View {
    let entry: NestExpenseWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    private var usable: NestExpenseWidgetSnapshot? {
        let c = NestCalendar.calendar(zone: TimeZone(identifier: "Europe/Minsk") ?? .current)
        let day = NestCalendar.key(entry.date, calendar: c)
        return entry.snapshot.flatMap { $0.isUsable(now: entry.date, day: day) ? $0 : nil }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("NEST.").font(.caption.weight(.bold)).foregroundStyle(.primary)
                Spacer()
                Text("Расходы").font(.caption2).foregroundStyle(.secondary)
            }
            if entry.showAmount, let value = usable {
                Text(NestExpenseInput.decimalString(value.totals[entry.currency] ?? 0).replacingOccurrences(of: ".", with: ","))
                    .font(.system(size: family == .systemSmall ? 23 : 34, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5).privacySensitive()
                Text(entry.currency + " · за месяц").font(.caption2).foregroundStyle(.secondary)
                if family == .systemMedium {
                    Text("Копия на " + value.created.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: "wallet.bifold").font(.title2).foregroundStyle(NestWidgetStyle.green)
                Text(entry.showAmount ? "Откройте расходы" : "Сумма скрыта").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if family == .systemMedium {
                Link(destination: NestExpenseQuickRoute.url) {
                    Label("Добавить расход", systemImage: "plus.circle.fill").font(.subheadline.weight(.semibold))
                }
            } else {
                Label("Добавить", systemImage: "plus.circle.fill").font(.caption.weight(.semibold))
            }
        }
        .widgetURL(family == .systemSmall ? NestExpenseQuickRoute.url : NestFamilyWidgetRoute.expenses.url)
        .privacySensitive()
        .containerBackground(for: .widget) { scheme == .dark ? NestWidgetStyle.dark : NestWidgetStyle.warm }
    }
}
struct NestExpenseQuickWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "NestExpenseQuickDemo", intent: NestExpenseWidgetIntent.self, provider: NestExpenseWidgetProvider()) { NestExpenseWidgetView(entry: $0) }
            .configurationDisplayName("NEST — расходы")
            .description("Текущий месяц в выбранной валюте и быстрое добавление расхода.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
