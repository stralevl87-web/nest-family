import SwiftUI
import WidgetKit
import AppIntents
import NestCore

enum NestWidgetAudience: String, AppEnum {
    case personal, all, alexey = "a", diana = "d", common = "g"
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Чьи дела"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .personal: "Мои и общие", .all: "Вся семья", .alexey: "Алексей",
        .diana: "Диана", .common: "Общие"
    ]
}
struct NestAgendaWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Семейные дела"
    static var description = IntentDescription("Выберите, чьи дела показывать. Названия задач и событий можно скрыть.")
    @Parameter(title: "Показывать", default: .personal) var audience: NestWidgetAudience
    @Parameter(title: "Названия задач", default: false) var taskTitles: Bool
    @Parameter(title: "Названия событий", default: false) var showTitles: Bool
}

enum NestFolderAudience: String, AppEnum {
    case all, personal, alexey = "a", diana = "d", varya = "v", elya = "e", common = "g"
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Чьи папки"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .all: "Вся семья", .personal: "Мои и общие", .alexey: "Алексей",
        .diana: "Диана", .varya: "Варя", .elya: "Эля", .common: "Общие"
    ]
}
struct NestFolderWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Избранные папки"
    static var description = IntentDescription("Показывает подпапки, отмеченные звёздочкой в NEST.")
    @Parameter(title: "Папки", default: .all) var audience: NestFolderAudience
}

struct FamilyWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: NestFamilyWidgetSnapshot?
    let selection: String
    let showTitles: Bool
    var taskTitles: Bool = false
    var valid: NestFamilyWidgetSnapshot? {
        snapshot.flatMap { $0.isUsable(now: date) ? $0 : nil }
    }
}

private func cachedDays() -> [NestFamilyWidgetSnapshot] {
    guard let data = UserDefaults(suiteName: WidgetSnapshot.group)?.data(forKey: NestFamilyWidgetSnapshot.key),
          data.count <= 512_000,
          let days = try? JSONDecoder().decode([NestFamilyWidgetSnapshot].self, from: data),
          days.count <= 2 else { return [] }
    return days
}
private func readFamilyWidget() -> NestFamilyWidgetSnapshot? {
    cachedDays().first { $0.isUsable(now: Date()) }
}
private func familyTimeline(selection: String, showTitles: Bool, taskTitles: Bool = false) -> Timeline<FamilyWidgetEntry> {
    let now = Date(), days = cachedDays(), c = NestCalendar.calendar()
    var dates: Set<Date> = [now]
    for snapshot in days {
        guard let day = NestCalendar.date(snapshot.summary.day, calendar: c),
              let midnight = c.dateInterval(of: .day, for: day)?.end, midnight > now else { continue }
        let startOfDay = c.startOfDay(for: day)
        if startOfDay > now { dates.insert(startOfDay) }
        dates.insert(midnight)
        let expiry = snapshot.summary.expiry()
        if expiry > now { dates.insert(expiry) }
        for event in snapshot.events where event.day == snapshot.summary.day && !event.time.isEmpty {
            let parts = event.time.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2,
               let start = c.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day)?.addingTimeInterval(60),
               start > now { dates.insert(start) }
        }
    }
    let entries = dates.sorted().map { date in
        FamilyWidgetEntry(date: date, snapshot: days.first { $0.isUsable(now: date) },
                          selection: selection, showTitles: showTitles, taskTitles: taskTitles)
    }
    return Timeline(entries: entries, policy: .after(now.addingTimeInterval(900)))
}
struct AgendaWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FamilyWidgetEntry {
        .init(date: Date(), snapshot: nil, selection: "personal", showTitles: false)
    }
    func snapshot(for configuration: NestAgendaWidgetIntent, in context: Context) async -> FamilyWidgetEntry {
        .init(date: Date(), snapshot: readFamilyWidget(), selection: configuration.audience.rawValue, showTitles: configuration.showTitles, taskTitles: configuration.taskTitles)
    }
    func timeline(for configuration: NestAgendaWidgetIntent, in context: Context) async -> Timeline<FamilyWidgetEntry> {
        familyTimeline(selection: configuration.audience.rawValue, showTitles: configuration.showTitles, taskTitles: configuration.taskTitles)
    }
}
struct FolderWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FamilyWidgetEntry {
        .init(date: Date(), snapshot: nil, selection: "all", showTitles: true)
    }
    func snapshot(for configuration: NestFolderWidgetIntent, in context: Context) async -> FamilyWidgetEntry {
        .init(date: Date(), snapshot: readFamilyWidget(), selection: configuration.audience.rawValue, showTitles: true)
    }
    func timeline(for configuration: NestFolderWidgetIntent, in context: Context) async -> Timeline<FamilyWidgetEntry> {
        familyTimeline(selection: configuration.audience.rawValue, showTitles: true)
    }
}

struct NestWidgetStyle {
    static let green = Color(red: 0.30, green: 0.45, blue: 0.34)
    static let warm = Color(red: 0.95, green: 0.93, blue: 0.88)
    static let dark = Color(red: 0.15, green: 0.19, blue: 0.16)
    static func memberColor(_ key: String) -> Color {
        switch key {
        case "a": return Color(red: 0.32, green: 0.49, blue: 0.68)
        case "d": return Color(red: 0.66, green: 0.37, blue: 0.54)
        case "v": return Color(red: 0.42, green: 0.58, blue: 0.31)
        case "e": return Color(red: 0.69, green: 0.53, blue: 0.31)
        default: return green
        }
    }
    static func member(_ key: String) -> String {
        ["a":NestFamilySpaces.alexeyName, "d":"Диана", "v":"Варя", "e":"Эля", "g":"Общие"][key] ?? "Общие"
    }
}
private struct WidgetTitle: View {
    let title: String
    var body: some View {
        HStack(spacing: 4) {
            Text("NEST.").font(.caption.weight(.bold)).foregroundStyle(.primary)
            Spacer(minLength: 2)
            Text(title).font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
private struct WidgetNoData: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: "arrow.clockwise").font(.title2)
            Text(text).font(.subheadline.weight(.medium))
            Text("Откройте NEST").font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
private struct WidgetEventLine: View {
    let event: NestWidgetEvent
    let now: Date
    let showTitle: Bool
    var compact = false
    private var when: String {
        if event.day == NestCalendar.key(now) { return event.time.isEmpty ? (event.isTask ? "Без времени" : "Весь день") : event.time }
        let day = String(event.day.suffix(2)) + "." + String(event.day.dropFirst(5).prefix(2))
        return event.time.isEmpty ? day : day + " · " + event.time
    }
    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2).fill(NestWidgetStyle.memberColor(event.member)).frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(showTitle ? event.title : (event.isTask ? "Задача" : "Событие")).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(when + (compact ? "" : " · " + NestWidgetStyle.member(event.member)))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.privacySensitive()
    }
}
private struct WidgetUpdateLabel: View {
    let entry: FamilyWidgetEntry
    var body: some View {
        if let valid = entry.valid {
            Text("Копия · " + valid.summary.created.formatted(date: valid.summary.day == NestCalendar.key(valid.summary.created) ? .omitted : .numeric, time: .shortened))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
struct NestTodayView: View {
    let entry: FamilyWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Group {
            if let snapshot = entry.valid {
                let count = snapshot.counts(entry.selection)
                let next = snapshot.agendaItems(entry.selection, now: entry.date)
                if family == .accessoryCircular && !snapshot.summary.isCurrent(now: entry.date) {
                    Image(systemName: "arrow.clockwise").accessibilityLabel("Откройте NEST")
                } else if family == .accessoryCircular {
                    Gauge(value: Double(max(0, count.total - count.remaining)), in: 0...Double(max(1, count.total))) {
                        Text("NEST")
                    } currentValueLabel: { Text("\(count.remaining)") }.gaugeStyle(.accessoryCircular)
                } else if family == .accessoryRectangular {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NEST · Задачи").font(.headline)
                        Text(snapshot.summary.isCurrent(now: entry.date) ? "Осталось \(count.remaining)" : "Откройте NEST").font(.caption)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        WidgetTitle(title: "Сегодня")
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(count.total - count.remaining)/\(count.total)")
                                    .font(.system(size: family == .systemSmall ? 30 : 36, weight: .semibold, design: .rounded))
                                    .minimumScaleFactor(0.65).lineLimit(1)
                                Text("Дел выполнено").font(.caption2).foregroundStyle(.secondary)
                                ProgressView(value: Double(max(0, count.total - count.remaining)), total: Double(max(1, count.total)))
                                    .tint(NestWidgetStyle.green)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if family != .systemSmall {
                                Divider()
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Ближайшее").font(.caption2).foregroundStyle(.secondary)
                                    if let event = next.first { WidgetEventLine(event: event, now: entry.date, showTitle: event.isTask ? entry.taskTitles : entry.showTitles, compact: true) }
                                    else { Text("Нет ближайших дел").font(.caption) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        if family == .systemLarge {
                            Divider()
                            ForEach(Array(next.dropFirst().prefix(3))) { event in
                                WidgetEventLine(event: event, now: entry.date, showTitle: event.isTask ? entry.taskTitles : entry.showTitles)
                            }
                        } else if family == .systemSmall, let event = next.first {
                            WidgetEventLine(event: event, now: entry.date, showTitle: event.isTask ? entry.taskTitles : entry.showTitles, compact: true)
                        }
                        if family != .systemSmall, entry.selection == "all" {
                            HStack(spacing: 5) {
                                ForEach(["a","d","g"], id: \.self) { member in
                                    if let url = NestFamilyWidgetRoute.day(member).url {
                                        Link(destination: url) {
                                            Text(NestWidgetStyle.member(member) + " " + String(snapshot.counts(member).remaining))
                                                .font(.caption2.weight(.medium)).lineLimit(1)
                                        }.foregroundStyle(NestWidgetStyle.memberColor(member))
                                    }
                                    if member != "g" { Spacer(minLength: 0) }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        if family != .systemSmall { WidgetUpdateLabel(entry: entry) }
                    }
                }
            } else if family == .accessoryCircular {
                Image(systemName: "arrow.clockwise").accessibilityLabel("Откройте NEST")
            } else if family == .accessoryRectangular {
                Text("Откройте NEST").font(.headline)
            } else {
                WidgetNoData(text: "Сегодня")
            }
        }
        .widgetURL(NestFamilyWidgetRoute.day(entry.valid?.filter(entry.selection) ?? "all").url)
        .privacySensitive()
        .containerBackground(for: .widget) { scheme == .dark ? NestWidgetStyle.dark : NestWidgetStyle.warm }
    }
}
struct NestScheduleView: View {
    let entry: FamilyWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Group {
            if let snapshot = entry.valid {
                let events = snapshot.agendaItems(entry.selection, now: entry.date)
                if family == .accessoryRectangular {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NEST · Ближайшее").font(.headline)
                        if !snapshot.summary.isCurrent(now: entry.date) {
                            Text("Откройте NEST").font(.caption)
                        } else if let first = events.first {
                            Text(first.day == NestCalendar.key(entry.date) ? (first.time.isEmpty ? (first.isTask ? "Без времени" : "Весь день") : first.time) : first.day)
                                .font(.caption)
                        } else { Text("Нет событий").font(.caption) }
                    }
                } else {
                    VStack(alignment: .leading, spacing: family == .systemLarge ? 9 : 5) {
                        WidgetTitle(title: "Расписание")
                        if events.isEmpty { Text("Нет ближайших дел").font(.subheadline).foregroundStyle(.secondary) }
                        ForEach(Array(events.prefix(family == .systemLarge ? 5 : 2))) { event in
                            WidgetEventLine(event: event, now: entry.date, showTitle: event.isTask ? entry.taskTitles : entry.showTitles)
                        }
                        Spacer(minLength: 0)
                        WidgetUpdateLabel(entry: entry)
                    }
                }
            } else if family == .accessoryRectangular { Text("Откройте NEST").font(.headline) }
            else { WidgetNoData(text: "Расписание") }
        }.widgetURL(NestFamilyWidgetRoute.schedule.url)
            .privacySensitive().containerBackground(for: .widget) { scheme == .dark ? NestWidgetStyle.dark : NestWidgetStyle.warm }
    }
}
struct NestFavoriteFoldersView: View {
    let entry: FamilyWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    private var folders: [NestWidgetFolder] { entry.valid?.favoriteFolders(entry.selection) ?? [] }
    private func tile(_ folder: NestWidgetFolder) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: "folder.fill").foregroundStyle(NestWidgetStyle.memberColor(folder.location.space)).font(.title3)
            Text(folder.title).font(.caption.weight(.semibold)).lineLimit(1)
            Text(NestWidgetStyle.member(folder.location.space)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            WidgetTitle(title: "Избранное")
            if entry.valid == nil { WidgetNoData(text: "Папки") }
            else if folders.isEmpty {
                Text("Отметьте подпапку звёздочкой в NEST.").font(.caption).foregroundStyle(.secondary)
            } else if family == .systemSmall {
                if let first = folders.first { tile(first) }
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                    ForEach(Array(folders.prefix(family == .systemLarge ? 6 : 4))) { folder in
                        if let url = NestFamilyWidgetRoute.folder(folder.location, folder.id).url {
                            Link(destination: url) { tile(folder) }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            WidgetUpdateLabel(entry: entry)
        }
        .widgetURL(family == .systemSmall ? (folders.first.flatMap { NestFamilyWidgetRoute.folder($0.location, $0.id).url } ?? NestFamilyWidgetRoute.folders.url) : NestFamilyWidgetRoute.folders.url)
        .privacySensitive().containerBackground(for: .widget) { scheme == .dark ? NestWidgetStyle.dark : NestWidgetStyle.warm }
    }
}

struct NestSummaryWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "NestTodaySummary", intent: NestAgendaWidgetIntent.self, provider: AgendaWidgetProvider()) { NestTodayView(entry: $0) }
            .configurationDisplayName("NEST — сегодня")
            .description("Задачи, прогресс и ближайшие события.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}
struct NestScheduleWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "NestFamilySchedule", intent: NestAgendaWidgetIntent.self, provider: AgendaWidgetProvider()) { NestScheduleView(entry: $0) }
            .configurationDisplayName("NEST — расписание")
            .description("Задачи на сегодня и ближайшие события.")
            .supportedFamilies([.systemMedium, .systemLarge, .accessoryRectangular])
    }
}
struct NestFoldersWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "NestFavoriteFolders", intent: NestFolderWidgetIntent.self, provider: FolderWidgetProvider()) { NestFavoriteFoldersView(entry: $0) }
            .configurationDisplayName("NEST — избранное")
            .description("Быстрый доступ к отмеченным звёздочкой подпапкам.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NestQuickWidgetEntry: TimelineEntry { let date: Date }
struct NestQuickWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> NestQuickWidgetEntry { .init(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (NestQuickWidgetEntry) -> Void) { completion(.init(date: Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<NestQuickWidgetEntry>) -> Void) {
        completion(Timeline(entries: [.init(date: Date())], policy: .never))
    }
}
struct NestQuickWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    private func action(_ title: String, symbol: String, color: Color, url: URL) -> some View {
        Link(destination: url) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.title2).foregroundStyle(color)
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1)
            }.frame(maxWidth: .infinity)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WidgetTitle(title: "Добавить")
            if family == .systemSmall {
                Image(systemName: "plus.circle.fill").foregroundStyle(NestWidgetStyle.green).font(.largeTitle)
                Text("Быстрые действия").font(.subheadline.weight(.semibold)).lineLimit(2)
            } else {
                HStack {
                    action("Задача", symbol: "checkmark.circle", color: NestWidgetStyle.memberColor("a"), url: NestFamilyWidgetRoute.task.url!)
                    action("Событие", symbol: "calendar.badge.plus", color: .purple, url: NestFamilyWidgetRoute.event.url!)
                    action("Расход", symbol: "wallet.bifold", color: NestWidgetStyle.green, url: NestExpenseQuickRoute.url)
                    action("Фото", symbol: "camera", color: NestWidgetStyle.memberColor("d"), url: NestFamilyWidgetRoute.photos.url!)
                }
            }
            Spacer(minLength: 0)
        }.widgetURL(NestFamilyWidgetRoute.quick.url)
            .containerBackground(for: .widget) { scheme == .dark ? NestWidgetStyle.dark : NestWidgetStyle.warm }
    }
}
struct NestQuickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NestFamilyQuick", provider: NestQuickWidgetProvider()) { _ in NestQuickWidgetView() }
            .configurationDisplayName("NEST — быстрые действия")
            .description("Добавляйте задачи, события, расходы и вложения.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main struct NestWidgetBundle: WidgetBundle {
    var body: some Widget {
        NestSummaryWidget()
        NestScheduleWidget()
        NestQuickWidget()
        NestFoldersWidget()
        NestExpenseQuickWidget()
    }
}
