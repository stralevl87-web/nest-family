#if DEBUG
import SwiftUI
import UserNotifications
import NestCore

/// Explicit, isolated local notification tests. Never touches PWA push or
/// production schedules. Only this prefix is eligible for removal.
@MainActor
struct DemoReminderScreen: View {
    @State private var person = "a"
    @State private var plan: NestReminderPlan?
    @State private var pending = 0
    @State private var status = "Разрешение ещё не проверено"
    @State private var busy = false
    private let prefix = "nest-demo-local:"
    private let center = UNUserNotificationCenter.current()

    var body: some View {
        Form {
            Section("Локальные уведомления") {
                Text(status).font(.footnote)
                Button("Разрешить уведомления") { run { _ = try await center.requestAuthorization(options: [.alert,.sound,.badge]) } }
                Button("Тест через 15 секунд") { run { try await scheduleTest() } }
                Text("После запуска теста выйдите на домашний экран. Семейные push-уведомления не изменяются.").font(.caption)
                Text("Запланировано тестовых: \(pending)")
                Button("Отменить все тестовые уведомления", role: .destructive) { run { await cancelOwn() } }
            }
            Section("План напоминаний") {
                Picker("Для кого", selection: $person) {
                    Text("Алексей").tag("a")
                    Text("Диана").tag("d")
                }
                Button("Рассчитать на 7 дней") { run { try await preview() } }
                if let plan {
                    Text("Найдено: \(plan.occurrences.count) · сверх лимита: \(plan.omittedCount)").font(.footnote)
                    ForEach(plan.occurrences) { item in
                        VStack(alignment: .leading) {
                            Text(item.title)
                            Text(item.fireAt.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                        }
                    }
                }
                Text("План строится по текущим демозадачам, но пока не отправляет их уведомления автоматически.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Напоминания")
        .disabled(busy)
        .task { await updateStatus() }
        .onChange(of: person) { _, _ in plan = nil }
    }
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await work(); await updateStatus() }
            catch { status = error.localizedDescription }
        }
    }
    private func updateStatus() async {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized: status = "Уведомления разрешены"
        case .provisional, .ephemeral: status = "Разрешена ограниченная доставка"
        case .denied: status = "Уведомления запрещены в настройках iOS"
        case .notDetermined: status = "Требуется разрешение"
        @unknown default: status = "Неизвестный статус разрешения"
        }
        pending = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(prefix) }.count
    }
    private func scheduleTest() async throws {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional || settings.authorizationStatus == .ephemeral else {
            throw NSError(domain: "NEST Demo", code: 1, userInfo: [NSLocalizedDescriptionKey: "Сначала разрешите уведомления."])
        }
        let content = UNMutableNotificationContent()
        content.title = "NEST · Тест"
        content.body = "Локальное напоминание работает."
        content.sound = .default
        try await center.add(UNNotificationRequest(identifier: prefix + "test", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 15, repeats: false)))
    }
    private func cancelOwn() async {
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        let delivered = await center.deliveredNotifications().map { $0.request.identifier }.filter { $0.hasPrefix(prefix) }
        center.removeDeliveredNotifications(withIdentifiers: delivered)
    }
    private func preview() async throws {
        let rows = try await SharedDemoWorkspace.access(publish: false) { try await $0.restore() }
        let records = rows.filter { $0.status == .cloudCopy || $0.status == .pending }.map(\.record)
        plan = try NestReminderPlanner.plan(records: records, person: person, delivery: .isolatedFixture)
    }
}
#endif
