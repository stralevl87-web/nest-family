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
    @Published private(set) var diagnostic = "Сеанс ещё не активирован"
    private var generation = UUID()
    private var offline = NestWatchOfflineState()
    private var storageReady = false
    private let fixture = ProcessInfo.processInfo.arguments.contains("--offline-companion-fixture")
    @Published private(set) var pendingCount = 0
    @Published private(set) var conflictCount = 0

    private var today: String { NestCalendar.key(Date()) }
    private func file() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return root.appendingPathComponent(fixture ? "nest-watch-offline-fixture-v1.json" : "nest-watch-companion-cache-v1.json")
    }
    private func showState() {
        tasks = offline.visible(today: today)
        loaded = offline.fetchedAt != nil
        pendingCount = offline.pending.count
        conflictCount = offline.conflicts(today: today).count
    }
    private func persist(_ next: NestWatchOfflineState) throws {
        try next.encode().write(to: file(), options: [.atomic, .completeFileProtection])
        offline = next
        showState()
    }
    private func restore() throws {
        let url = try file()
        if FileManager.default.fileExists(atPath: url.path) {
            offline = try NestWatchOfflineState.decode(Data(contentsOf: url))
        }
        if fixture && (offline.fetchedAt == nil || (offline.pending.isEmpty && offline.visible(today: today).isEmpty)) {
            let titles = ["Купить продукты", "Забрать заказ", "Проверить календарь"]
            let owners = ["g","a","d"]
            let sample = titles.enumerated().map { index, title in
                NestDemoCompanionTask(id: String(format: "00000000-0000-4000-8000-%012d", index + 901),
                    title: title, owner: owners[index], day: today,
                    token: String(repeating: String(index + 1), count: 64), completed: false, priority: index == 1 ? "high" : "normal")
            }
            var next = offline
            try next.accept(.init(tasks: sample))
            try persist(next)
        }
        storageReady = true
        showState()
    }
    func isPending(_ id: String) -> Bool { offline.pending.contains { $0.id == id } }
    func canToggle(_ task: NestDemoCompanionTask) -> Bool {
        storageReady && !busy && !offline.pending.contains { $0.id == task.id && ($0.attempted || $0.original.token != task.token || $0.original.day != today) }
    }
    var conflicts: [NestWatchPendingEdit] { offline.conflicts(today: today) }
    func discard(_ id: String) {
        guard storageReady, !busy else { return }
        do {
            var next = offline
            try next.discardConflict(id: id, today: today)
            try persist(next)
        } catch { self.error = error.localizedDescription }
    }
    private var timeoutTask: Task<Void, Never>?
    @Published private(set) var requestStatus = "Запросов ещё не было"

    private func inspect(_ session: WCSession = .default) {
        reachable = session.activationState == .activated && session.isReachable
        let state = session.activationState.rawValue
        diagnostic = "WC: \(state) · iPhone: \(session.isCompanionAppInstalled ? "да" : "нет") · связь: \(reachable ? "да" : "нет")"
    }

    func start() {
        if !storageReady {
            do { try restore() } catch { self.error = "Локальные данные недоступны: " + error.localizedDescription; return }
        }
        if fixture {
            diagnostic = "Изолированный офлайн-тест"
            requestStatus = "Данные только на часах"
            reachable = false
            return
        }
        guard WCSession.isSupported() else { error = "Связь с iPhone недоступна"; return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        inspect()
    }
    func refresh() {
        guard storageReady else { start(); return }
        showState()
        if fixture { return }
        inspect()
        if WCSession.default.activationState != .activated { start(); return }
        send(NestDemoCompanionRequest())
    }
    func toggle(_ task: NestDemoCompanionTask) {
        guard canToggle(task) else { return }
        do {
            var next = offline
            try next.toggle(id: task.id, today: today)
            try persist(next)
            error = nil
            requestStatus = "Сохранено на часах"
            if !fixture && reachable { refresh() }
        } catch { self.error = error.localizedDescription }
    }

    private func send(_ request: NestDemoCompanionRequest) {
        guard !busy, storageReady, !fixture else { return }
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            reachable = false; error = "iPhone недоступен. Очередь сохранена."; return
        }
        do {
            let data = try request.encode()
            if let task = request.task {
                var next = offline
                try next.markAttempted(id: task.id)
                try persist(next)
            }
            busy = true; error = nil
            let current = UUID(); generation = current
            requestStatus = request.task == nil ? "Запрашиваю задачи…" : "Отправляю изменение…"
            timeoutTask?.cancel()
            timeoutTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
                guard let self, self.generation == current, self.busy else { return }
                self.generation = UUID()
                self.busy = false
                self.requestStatus = "Ответ не получен"
                self.error = "iPhone не ответил. Обновите список перед повтором."
            }
            WCSession.default.sendMessageData(data, replyHandler: { [weak self] data in
                Task { @MainActor in self?.receive(data, generation: current, request: request) }
            }, errorHandler: { [weak self] _error in
                Task { @MainActor in
                    guard let self, self.generation == current else { return }
                    self.timeoutTask?.cancel()
                    self.generation = UUID()
                    self.busy = false
                    self.requestStatus = "Ошибка обмена"
                    self.error = "Нет подтверждения: \(String(_error.localizedDescription.prefix(160)))"
                }
            })
        } catch { self.error = error.localizedDescription }
    }

    private func receive(_ data: Data, generation current: UUID, request: NestDemoCompanionRequest) {
        guard generation == current else { return }
        timeoutTask?.cancel()
        generation = UUID()
        busy = false
        requestStatus = "Ответ получен"
        do {
            let reply = try NestDemoCompanionReply.decode(data)
            if let message = reply.error { error = message; return }
            var next = offline
            try next.accept(reply)
            try persist(next)
            error = nil
            // A successful read is the only starting point for retrying an
            // uncertain write. Stop after each write and obtain a fresh read.
            if let sent = request.task {
                if offline.pending.contains(where: { $0.id == sent.id }) {
                    self.error = "Изменение не подтверждено. Обновите список."
                    return
                }
                if !offline.pending.isEmpty { refresh() }
            } else if let next = offline.nextRequest(today: today) {
                send(next)
            }
        } catch { self.error = "Ответ iPhone не подтверждён. Обновите список." }
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let available = session.isReachable
        Task { @MainActor in
            self.inspect()
            if let error { self.error = error.localizedDescription }
            else if available { self.refresh() }
        }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let available = session.isReachable
        Task { @MainActor in
            self.inspect()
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
                    Text(model.diagnostic).font(.caption2).foregroundStyle(.secondary)
                    Button("Обновить") { model.refresh() }.disabled(model.busy)
                    if model.busy { ProgressView() }
                    Text(model.requestStatus).font(.caption2).foregroundStyle(.secondary)
                    if let error = model.error { Text(error).font(.caption2).foregroundStyle(.orange) }
                    if model.pendingCount > 0 {
                        Label("В очереди: \(model.pendingCount)", systemImage: "clock").font(.caption2).foregroundStyle(.orange)
                    }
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
                            VStack(alignment: .leading, spacing: 2) {
                                Label(task.title, systemImage: task.completed ? "checkmark.circle.fill" : "circle")
                                    .strikethrough(task.completed).font(.subheadline)
                                if task.important && !task.completed { Label("Важно", systemImage: "flag.fill").font(.caption2).foregroundStyle(.orange) }
                                if let time = task.time, NestCalendar.hasTime(time) { Text(time).font(.caption2).foregroundStyle(.secondary) }
                                if model.isPending(task.id) { Text("Ожидает синхронизации").font(.caption2).foregroundStyle(.orange) }
                            }
                        }.disabled(!model.canToggle(task))
                    }
                }
                if model.conflictCount > 0 {
                    Section("Требуется проверка") {
                        ForEach(model.conflicts) { edit in
                            VStack(alignment: .leading) {
                                Text(edit.original.title).font(.caption)
                                Text("На телефоне задача изменилась или день завершился.").font(.caption2)
                                Button("Отменить локальное изменение", role: .destructive) { model.discard(edit.id) }
                                    .disabled(model.busy)
                            }
                        }
                    }
                }
                Section { Text("Связанный тест · без семейной базы").font(.caption2).foregroundStyle(.secondary) }
            }.navigationTitle("NEST")
        }
        .task { model.start() }
        .onChange(of: phase) { _, value in if value == .active { model.refresh() } }
    }
}
