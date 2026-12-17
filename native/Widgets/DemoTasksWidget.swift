#if DEBUG
import SwiftUI
import WidgetKit
import AppIntents
import NestCore

struct DemoTasksEntry: TimelineEntry {
    let date: Date
    let tasks: [DemoWidgetTask]?
}
struct DemoTasksProvider: TimelineProvider {
    func placeholder(in context: Context) -> DemoTasksEntry { .init(date: Date(), tasks: nil) }
    func getSnapshot(in context: Context, completion: @escaping (DemoTasksEntry) -> Void) {
        Task { @MainActor in completion(.init(date: Date(), tasks: try? await SharedDemoWorkspace.tasks())) }
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DemoTasksEntry>) -> Void) {
        Task { @MainActor in
            let now = Date()
            let tasks = try? await SharedDemoWorkspace.tasks()
            let midnight = NestCalendar.calendar().dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(900)
            completion(Timeline(entries: [.init(date: now, tasks: tasks),
                .init(date: midnight, tasks: nil)], policy: .after(min(midnight, now.addingTimeInterval(tasks == nil ? 60 : 900)))))
        }
    }
}

struct DemoTasksView: View {
    let entry: DemoTasksEntry
    @Environment(\.widgetFamily) private var family
    private var visible: [DemoWidgetTask] {
        let all = entry.tasks ?? []
        return Array((all.filter { !$0.completed } + all.filter { $0.completed }).prefix(family == .systemLarge ? 8 : 3))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Link("NEST · Задачи", destination: URL(string: "nest-family://demo/all")!).font(.headline)
                Spacer()
                if let tasks = entry.tasks {
                    Text("\(tasks.filter(\.completed).count)/\(tasks.count)").font(.caption.monospacedDigit())
                }
            }
            if let tasks = entry.tasks {
                if tasks.isEmpty { Text("Нет задач на сегодня").font(.subheadline) }
                ForEach(visible) { task in
                    Button(intent: DemoWorkspaceCompleteIntent(task: task)) {
                        HStack(spacing: 6) {
                            Image(systemName: task.completed ? "checkmark.circle.fill" : "circle").foregroundStyle(.green)
                            if task.important && !task.completed { Image(systemName: "flag.fill").font(.caption2).foregroundStyle(.orange).accessibilityLabel("Важно") }
                            Text(task.title).font(.subheadline.weight(task.important && !task.completed ? .semibold : .regular)).strikethrough(task.completed).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(task.owner == "a" ? "А" : task.owner == "d" ? "Д" : "О").font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel((task.completed ? "Отменить: " : "Выполнить: ") + task.title)
                }
            } else {
                Text("Откройте NEST для обновления демоданных").font(.caption)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .privacySensitive()
        .widgetURL(URL(string: "nest-family://demo/all"))
        .containerBackground(for: .widget) { Color(red: 0.25, green: 0.41, blue: 0.34).opacity(0.13) }
    }
}
struct NestDemoTasksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NestDemoTasks", provider: DemoTasksProvider()) { DemoTasksView(entry: $0) }
            .configurationDisplayName("NEST · Задачи")
            .description("Текущие задачи деморежима с выполнением и отменой.")
            .supportedFamilies([.systemMedium, .systemLarge])
    }
}
#endif
