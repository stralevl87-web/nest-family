#if DEBUG
import SwiftUI
import NestCore
import WidgetKit

/// One entry point for all acceptance scenarios; no Xcode argument changes
/// are needed to switch modes. Release builds never show this screen.
@MainActor
struct NativeTestHub: View {
    enum Mode { case menu, demo, preview, family }
    @State private var mode: Mode
    @State private var quickExpenseRequest: UUID?

    init(initial: Mode = .menu) { _mode = State(initialValue: initial) }

    var body: some View {
        Group {
            switch mode {
            case .menu:
                NavigationStack {
                    List {
                        Section("Проверка NEST") {
                            Button { switchMode(.demo) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Label("Полное демо", systemImage: "checklist")
                                    Text("Задачи, списки, приоритеты, корзина, виджеты, часы, напоминания и тест синхронизации.").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Button { switchMode(.preview) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Label("Семейные данные · чтение", systemImage: "lock.shield")
                                    Text("Проверка настоящего аккаунта без изменений.").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Button { switchMode(.family) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Label("Семейная бета · редактирование", systemImage: "arrow.triangle.2.circlepath")
                                    Text("Локальная очередь и явная отправка в Supabase. Требуются установленные серверные функции.").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Section { Text("Демо не использует семейные данные. Нативная бета пока не заменяет действующее приложение.").font(.footnote) }
                    }.navigationTitle("NEST")
                }
            case .demo:
                ModernDashboardFixture(exit: { switchMode(.menu) }, quickExpenseRequest: $quickExpenseRequest)
            case .preview:
                ScopedFamilyPreview()
                    .safeAreaInset(edge: .top) {
                        HStack { Button("К тестам") { switchMode(.menu) }; Spacer() }
                            .padding(.horizontal,16).padding(.vertical,6).background(.bar)
                    }
            case .family:
                FamilyBetaGate(exit: { switchMode(.menu) })
            }
        }
        .task { if mode != .demo { clearDemoPublication() } }
        .onOpenURL { url in
            guard NestExpenseQuickRoute.matches(url), mode == .demo || mode == .menu else { return }
            quickExpenseRequest = UUID()
            switchMode(.demo)
        }
    }

    private func switchMode(_ next: Mode) {
        if next != .demo { quickExpenseRequest = nil; clearDemoPublication() }
        mode = next
    }
    private func clearDemoPublication() {
        let defaults = UserDefaults(suiteName: WidgetSnapshot.group)
        defaults?.removeObject(forKey: "nest-demo-workspace-enabled-v1")
        defaults?.removeObject(forKey: "nest-demo-widget-summary-v1")
        WidgetCenter.shared.reloadTimelines(ofKind: "NestDemoTasks")
        WidgetCenter.shared.reloadTimelines(ofKind: "NestDemoToday")
    }
}
#endif
