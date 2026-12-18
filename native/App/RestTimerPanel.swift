#if DEBUG || NEST_FAMILY
import SwiftUI
import UserNotifications
import NestCore

/// Local to an authenticated account on this device. No cloud writes, no
/// sharing of running timers, no change to checklist completion.
@MainActor
final class RestTimerController: ObservableObject {
    @Published private(set) var timer: NestRestTimer?
    @Published private(set) var warning: String?
    @Published private(set) var working = false
    private let key: String
    private let notificationID: String
    private let center = UNUserNotificationCenter.current()
    private var closed = false

    init(identity: NestAccountIdentity) {
        let scope = identity.projectHost + "." + identity.storageScope.uuidString.lowercased() + "." + identity.userID.uuidString.lowercased()
        key = "nest.rest.timer.v1." + scope
        notificationID = "nest.rest.finish." + scope
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(NestRestTimer.self, from: data), saved.valid {
            timer = saved
        }
    }

    private func persist(_ value: NestRestTimer?) {
        timer = value
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func cancelAlert() {
        center.removePendingNotificationRequests(withIdentifiers: [notificationID])
        center.removeDeliveredNotifications(withIdentifiers: [notificationID])
    }

    func start(title: String, minutes: Int) async {
        guard !closed, !working else { return }
        if let timer, !timer.finished() {
            warning = "Сначала завершите текущий таймер или остановите его."
            return
        }
        do {
            let next = try NestRestTimer(title: title, minutes: minutes)
            working = true; defer { working = false }
            warning = nil; cancelAlert(); persist(next)
            await scheduleAlert()
        } catch { warning = "Не удалось запустить таймер." }
    }

    func pause() {
        guard !closed, !working, var next = timer else { return }
        next.pause()
        cancelAlert(); persist(next)
    }

    func resume() async {
        guard !closed, !working, var next = timer, next.isPaused else { return }
        working = true; defer { working = false }
        next.resume()
        warning = nil; persist(next)
        await scheduleAlert()
    }

    func stop() {
        guard !closed, !working else { return }
        cancelAlert(); persist(nil); warning = nil
    }

    func close() {
        closed = true
        cancelAlert(); persist(nil); warning = nil
    }

    private func scheduleAlert() async {
        do {
            let settings = await center.notificationSettings()
            var allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            if settings.authorizationStatus == .notDetermined {
                allowed = try await center.requestAuthorization(options: [.alert, .sound])
            }
            guard !closed, let timer, !timer.isPaused else { return }
            let remaining = timer.remaining()
            guard remaining > 0 else { return }
            guard allowed else {
                warning = "Таймер работает, но уведомления отключены в настройках устройства."
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "NEST · Отдых"
            content.body = "Время отдыха завершилось."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(remaining), repeats: false)
            try await center.add(UNNotificationRequest(identifier: notificationID, content: content, trigger: trigger))
            if closed { cancelAlert() }
        } catch {
            if !closed { warning = "Таймер работает, но не удалось поставить уведомление." }
        }
    }
}

@MainActor
struct RestTimerPanel: View {
    @ObservedObject var controller: RestTimerController
    var body: some View {
        if let timer = controller.timer {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = timer.remaining(at: context.date)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(timer.title, systemImage: "timer").font(.subheadline.weight(.medium))
                        Spacer()
                        Text(NestRestTimer.label(seconds: seconds))
                            .font(.title2.monospacedDigit().weight(.semibold))
                            .accessibilityLabel("Осталось " + String(seconds) + " секунд")
                    }
                    ProgressView(value: Double(timer.durationSeconds - seconds), total: Double(timer.durationSeconds))
                    HStack {
                        if seconds > 0 {
                            if timer.isPaused {
                                Button { Task { await controller.resume() } } label: { Label("Продолжить", systemImage: "play.fill") }
                            } else {
                                Button { controller.pause() } label: { Label("Пауза", systemImage: "pause.fill") }
                            }
                            Spacer()
                            Button("Остановить", role: .destructive) { controller.stop() }
                        } else {
                            Label("Время отдыха завершилось", systemImage: "checkmark.circle").font(.caption)
                            Spacer()
                            Button("Готово") { controller.stop() }
                        }
                    }.buttonStyle(.borderless).disabled(controller.working)
                    if let warning = controller.warning { Text(warning).font(.caption).foregroundStyle(.secondary) }
                }
                .padding(12)
                .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            }
        } else if let warning = controller.warning {
            Text(warning).font(.caption).foregroundStyle(.secondary)
        }
    }
}
#endif
