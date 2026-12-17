#if DEBUG
import SwiftUI
import WidgetKit
import WatchConnectivity
import NestCore

/// Read-only diagnostics of the actual installed app, not an assumption based
/// on the project file. No identifiers, family records or credentials shown.
@MainActor
struct DeviceAcceptanceScreen: View {
    @ObservedObject private var companion = DemoPhoneCompanion.shared
    @State private var groupAvailable = false
    @State private var demoAvailable = false
    @State private var widgetEmbedded = false
    @State private var widgetStatus = "Не проверено"
    @State private var taskStatus = "Не проверено"
    @State private var refreshing = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Form {
            Section("Как добавить виджет") {
                Text("1. Выйдите на домашний экран iPhone.")
                Text("2. Удерживайте свободное место → Изменить → Добавить виджет.")
                Text("3. Найдите NEST и выберите «NEST · Задачи» (средний или большой).")
                Text("4. Добавьте виджет и отметьте тестовую задачу прямо на экране.")
                Text("iOS управляет добавлением виджетов. NEST не может установить их вместо вас.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Фактическое состояние") {
                check("Расширение NestWidgets в приложении", widgetEmbedded)
                check("Общий контейнер App Group доступен", groupAvailable)
                check("Демо-хранилище включено", demoAvailable)
                LabeledContent("Демозадачи", value: taskStatus)
                LabeledContent("Установленные виджеты", value: widgetStatus)
                Text("Наличие расширения и доступ к App Group не гарантируют появление виджета в каталоге. Проверяйте также его действие на домашнем экране.").font(.caption)
                Button("Перепроверить") { Task { await refresh() } }.disabled(refreshing)
                Button("Обновить виджеты") {
                    WidgetCenter.shared.reloadTimelines(ofKind: "NestDemoTasks")
                    WidgetCenter.shared.reloadTimelines(ofKind: "NestDemoToday")
                }
            }
            Section("Apple Watch") {
                Text(companion.diagnostic).font(.footnote)
                Text(companion.requestStatus).font(.footnote)
                Button("Проверить связь с часами") { companion.activate() }
                Text("Если часы не установлены, проверьте приложение Watch на iPhone и сборку NESTLinked в Xcode.").font(.caption)
            }
        }
        .navigationTitle("Виджеты и устройства")
        .task { await refresh() }
        .onChange(of: phase) { _, next in if next == .active { Task { await refresh() } } }
    }
    private func check(_ title: String, _ ok: Bool) -> some View {
        Label(title, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
            .foregroundStyle(ok ? Color.green : Color.orange)
    }
    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let fm = FileManager.default
        groupAvailable = fm.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.group) != nil
        demoAvailable = UserDefaults(suiteName: WidgetSnapshot.group)?.bool(forKey: SharedDemoWorkspace.enabledKey) == true
        if let plugins = Bundle.main.builtInPlugInsURL,
           let entries = try? fm.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil) {
            widgetEmbedded = entries.contains {
                $0.pathExtension == "appex" && Bundle(url: $0)?.bundleIdentifier == "com.stralevl87.nest.widgets"
            }
        } else { widgetEmbedded = false }
        do { taskStatus = String(try await SharedDemoWorkspace.tasks().count) + " на сегодня" }
        catch { taskStatus = "Недоступны: " + error.localizedDescription }
        WidgetCenter.shared.getCurrentConfigurations { result in
            Task { @MainActor in
                switch result {
                case .success(let widgets):
                    let count = widgets.filter { ["NestDemoTasks","NestDemoToday"].contains($0.kind) }.count
                    widgetStatus = "\(widgets.count) всего · \(count) демо"
                case .failure(let error):
                    widgetStatus = "Не удалось проверить: " + error.localizedDescription
                }
            }
        }
        companion.activate()
    }
}
#endif
