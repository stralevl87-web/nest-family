import SwiftUI
import WatchConnectivity
import NestCore

@main struct NestWatchCompanionApp: App {
    var body: some Scene { WindowGroup { CompanionToday() } }
}

@MainActor private final class CompanionModel: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var tasks: [NestDemoCompanionTask] = []
    @Published private(set) var busy = false
    @Published private(set) var reachable = false
    @Published private(set) var loaded = false
    @Published private(set) var error: String?
    private var generation = UUID()

    func start() {
        guard WCSession.isSupported() else { error = "Связь с iPhone недоступна"; return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        reachable = WCSession.default.isReachable
    }
    func refresh() { send(NestDemoCompanionRequest()) }
    func toggle(_ task: NestDemoCompanionTask) { send(NestDemoCompanionRequest(task: task)) }

    private func send(_ request: NestDemoCompanionRequest) {
        guard !busy else { return }
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            reachable = false; error = "iPhone недоступен. Изменение не отправлено."; return
        }
        do {
            let data = try request.encode()
            busy = true; error = nil
            let current = UUID(); generation = current
            WCSession.default.sendMessageData(data, replyHandler: { [weak self] data in
                Task { @MainActor in self?.receive(data, generation: current) }
            }, errorHandler: { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.generation == current else { return }
                    self.busy = false
                    self.error = "Нет подтверждения. Обновите список перед повтором."
                }
            })
        } catch { self.error = error.localizedDescription }
    }

    private func receive(_ data: Data, generation current: UUID) {
        guard generation == current else { return }
        busy = false
        do {
            let reply = try NestDemoCompanionReply.decode(data)
            if let message = reply.error { error = message; return }
            tasks = reply.tasks; loaded = true; error = nil
        } catch { self.error = "Ответ iPhone не подтверждён. Обновите список." }
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let available = session.isReachable
        Task { @MainActor in
            self.reachable = available
            if available { self.refresh() }
        }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let available = session.isReachable
        Task { @MainActor in
            self.reachable = available
            if available { self.refresh() }
        }
    }
}

private struct CompanionToday: View {
    @StateObject private var model = CompanionModel()
    @Environment(\.scenePhase) private var phase
    @State private var owner = "all"
    private var visible: [NestDemoCompanionTask] {
        model.tasks.filter { owner == "all" || $0.owner == owner }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(model.reachable ? "Связь с iPhone" : "Нет связи",
                          systemImage: model.reachable ? "iphone" : "iphone.slash")
                        .font(.caption2).foregroundStyle(model.reachable ? Color.green : Color.secondary)
                    Button("Обновить") { model.refresh() }.disabled(model.busy)
                    if model.busy { ProgressView() }
                    if let error = model.error { Text(error).font(.caption2).foregroundStyle(.orange) }
                    if model.loaded {
                        Text("\(visible.filter(\.completed).count)/\(visible.count)").font(.headline.monospacedDigit())
                        Picker("Для кого", selection: $owner) {
                            Text("Все").tag("all")
                            Text("Алексей").tag("a")
                            Text("Диана").tag("d")
                            Text("Общие").tag("g")
                        }
                    }
                }
                Section("Задачи iPhone") {
                    if model.loaded && visible.isEmpty { Text("Нет задач").foregroundStyle(.secondary) }
                    ForEach(visible) { task in
                        Button { model.toggle(task) } label: {
                            Label(task.title, systemImage: task.completed ? "checkmark.circle.fill" : "circle")
                                .strikethrough(task.completed)
                                .font(.subheadline)
                        }.disabled(model.busy || !model.reachable || model.error != nil)
                    }
                }
                Section { Text("Связанный тест · без семейной базы").font(.caption2).foregroundStyle(.secondary) }
            }.navigationTitle("NEST")
        }
        .task { model.start() }
        .onChange(of: phase) { _, value in if value == .active { model.refresh() } }
    }
}
