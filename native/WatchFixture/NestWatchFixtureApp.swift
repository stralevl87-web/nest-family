import SwiftUI
import NestCore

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
        tasks.filter { owner == "all" || $0.owner == owner }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Демо · локально").font(.caption2).foregroundStyle(.secondary)
                    Text("\(visible.filter { done.contains($0.id) }.count) из \(visible.count)")
                        .font(.title2.monospacedDigit())
                    ProgressView(value: Double(visible.filter { done.contains($0.id) }.count),
                                 total: Double(max(1,visible.count)))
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
                        } label: {
                            HStack {
                                Image(systemName: done.contains(task.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(.green)
                                Text(task.title).strikethrough(done.contains(task.id))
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
            }.navigationTitle("NEST")
        }
        .onChange(of: phase) { _, value in
            if value == .active && savedDay != today { savedDone = ""; savedDay = today }
        }
    }
}
