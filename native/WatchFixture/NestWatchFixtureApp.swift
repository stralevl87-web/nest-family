import SwiftUI
import NestCore
import WidgetKit

/// Standalone watchOS prototype. Synthetic titles only; no phone pairing,
/// credentials, real notifications, or family cloud writes.
@main struct NestWatchFixtureApp: App {
    var body: some Scene { WindowGroup { WatchToday() } }
}

private struct WatchToday: View {
    @AppStorage("nest.watch.fixture.day") private var savedDay = ""
    @AppStorage("nest.watch.fixture.done") private var savedDone = ""
    @State private var owner = "all"
    @Environment(\.scenePhase) private var phase
    private let tasks: [(id: String, title: String, owner: String)] = [
        ("1","Забрать заказ","a"), ("2","Записаться на приём","d"),
        ("3","Купить продукты","g")
    ]
    private var today: String { NestCalendar.key(Date()) }
    private var done: Set<String> {
        savedDay == today ? Set(savedDone.split(separator: ",").map(String.init)) : []
    }
    private var visible: [(id: String, title: String, owner: String)] {
        tasks.filter { owner == "all" || $0.owner == owner }.sorted {
            NestCalendar.orderKey(time: nil, important: $0.id == "2", completed: done.contains($0.id), title: $0.title, id: $0.id) <
            NestCalendar.orderKey(time: nil, important: $1.id == "2", completed: done.contains($1.id), title: $1.title, id: $1.id)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Сегодня").font(.caption.weight(.semibold))
                            Spacer(minLength: 4)
                            Text("\(visible.filter { done.contains($0.id) }.count)/\(visible.count)")
                                .font(.headline.monospacedDigit())
                        }
                        ProgressView(value: Double(visible.filter { done.contains($0.id) }.count),
                                     total: Double(max(1, visible.count)))
                            .tint(.green)
                    }
                    .accessibilityElement(children: .combine)
                    Picker("Для кого", selection: $owner) {
                        Text("Все").tag("all")
                        Text("Алексей").tag("a")
                        Text("Диана").tag("d")
                        Text("Общие").tag("g")
                    }
                }
                Section("Задачи") {
                    ForEach(visible, id: \.id) { task in
                        Button {
                            var next = done
                            if next.contains(task.id) { next.remove(task.id) } else { next.insert(task.id) }
                            // Persist the current day before enabling a new day's toggles.
                            if savedDay != today { savedDone = ""; savedDay = today }
                            savedDone = next.sorted().joined(separator: ",")
                            publishSummary()
                        } label: {
                            HStack {
                                Image(systemName: done.contains(task.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(.green)
                                if task.id == "2" && !done.contains(task.id) { Image(systemName: "flag.fill").foregroundStyle(.orange).accessibilityLabel("Важно") }
                                Text(task.title).font(.subheadline.weight(.medium))
                                    .strikethrough(done.contains(task.id))
                                    .lineLimit(2)
                            }
                        }.accessibilityLabel(task.title)
                            .accessibilityValue(done.contains(task.id) ? "Выполнено" : "Не выполнено")
                    }
                }
                Section("События") {
                    if owner == "all" || owner == "g" {
                        Label("15:00 · Прогулка", systemImage: "calendar")
                    } else { Text("Нет событий").foregroundStyle(.secondary) }
                }
                Section {
                    Text("Демо · только локальные данные").font(.caption2).foregroundStyle(.secondary)
                }
            }.navigationTitle("NEST")
        }
        .onChange(of: phase) { _, value in
            if value == .active {
                if savedDay != today { savedDone = ""; savedDay = today }
                publishSummary()
            }
        }
        .task { publishSummary() }
    }

    private func publishSummary() {
        // Only synthetic records. Use the existing count-only snapshot format.
        let now = Date()
        let day = NestCalendar.key(now)
        let objects: [[String: Any]] = tasks.enumerated().map { index, task in
            let id = String(format: "00000000-0000-4000-8000-%012d", index + 701)
            return ["id": id, "rev": 1, "data": ["id": id, "type": "task",
                "title": task.title, "owner": task.owner, "date": day,
                "done": done.contains(task.id), "priority": task.id == "2" ? "high" : "normal"]]
        }
        guard let raw = try? JSONSerialization.data(withJSONObject: objects),
              let rows = try? JSONDecoder().decode([NestRow].self, from: raw),
              let data = try? JSONEncoder().encode(WidgetSnapshot.make(rows: rows, now: now)),
              let defaults = UserDefaults(suiteName: "group.com.stralevl87.nest.watchfixture")
        else { return }
        defaults.set(data, forKey: "watch-fixture-summary-v1")
        WidgetCenter.shared.reloadTimelines(ofKind: "NestWatchFixtureToday")
    }
}
