import SwiftUI
import UIKit
import WidgetKit
import NestCore
import Network

@MainActor final class FamilyStore: ObservableObject {
    @Published private(set) var rows: [NestRow] = []
    @Published private(set) var busy = false
    @Published private(set) var signedIn = false
    @Published private(set) var updated: Date?
    @Published var error: String?
    @Published private(set) var usingCache = false
    @Published private(set) var cacheWarning: String?
    @Published private(set) var networkAvailable: Bool?
    private let readCache = ReadCache()
    private let monitor = NWPathMonitor()
    private var retryAfterBusy = false
    private var foreground = false

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in self?.networkChanged(available) }
        }
        monitor.start(queue: DispatchQueue(label: "nest.network"))
    }
    deinit { monitor.cancel() }
    func setForeground(_ active: Bool) {
        foreground = active
        if active && signedIn { requestRefresh() }
    }
    private func networkChanged(_ available: Bool) {
        let previous = networkAvailable
        networkAvailable = available
        if available && previous == false && foreground && signedIn { requestRefresh() }
    }
    private func requestRefresh() {
        if busy { retryAfterBusy = true; return }
        Task { await refresh() }
    }
    private func finish(_ g: UUID) {
        guard generation == g else { return }
        busy = false
        if retryAfterBusy {
            retryAfterBusy = false
            if foreground && signedIn && networkAvailable != false { requestRefresh() }
        }
    }
    private let vault = SessionVault()
    // Only a non-secret opt-in marker lives in defaults. A failed delete must not
    // allow a previously signed-out account to be restored on next launch.
    private let restoreKey = "nest.auth.restoreAllowed.v1"
    private var cloud: NestCloud?
    private var stored: NestStoredSession?
    private var generation = UUID()
    private var attemptedRestore = false
    private var persistenceWarning = false
    private let project = "https://hpwdogwajcpoirekmnep.supabase.co"
    private let publicKey = "sb_publishable_qtMC2CVMVtwSKCcNj1IeZA_CuLflDeF"

    private func api() throws -> NestCloud {
        try NestCloud(project: project, publicKey: publicKey)
    }
    private func persist(_ value: NestStoredSession) {
        stored = value
        do {
            try vault.save(value)
            UserDefaults.standard.set(true, forKey: restoreKey)
            persistenceWarning = false
        } catch {
            UserDefaults.standard.set(false, forKey: restoreKey)
            persistenceWarning = true
        }
    }
    private func showPersistenceWarning() {
        if persistenceWarning {
            error = "Не удалось сохранить сеанс на устройстве. После перезапуска может потребоваться вход."
        }
    }
    func restore(force: Bool = false) async {
        guard !busy, !signedIn, force || !attemptedRestore else { return }
        attemptedRestore = true
        guard UserDefaults.standard.bool(forKey: restoreKey) else { return }
        busy = true; error = nil
        let g = generation
        defer { finish(g) }
        do {
            guard let value = try vault.load() else {
                UserDefaults.standard.set(false, forKey: restoreKey)
                return
            }
            let client = try api()
            stored = value; cloud = client; signedIn = true
            restoreCache(for: value)
            try await loadRows(api: client, generation: g)
            guard generation == g else { return }
            showPersistenceWarning()
        } catch { handle(error, generation: g) }
    }
    func signIn(email: String, password: String) async {
        guard !busy, !signedIn else { return }
        // Do not leave the old account eligible for automatic restore.
        UserDefaults.standard.set(false, forKey: restoreKey)
        attemptedRestore = true
        clearLocalCache()
        clearWidget()
        busy = true; error = nil
        let g = generation
        defer { finish(g) }
        do {
            let client = try api()
            let session = try await client.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            guard generation == g else { return }
            persist(NestStoredSession(session: session))
            cloud = client; signedIn = true
            try await loadRows(api: client, generation: g)
            guard generation == g else { return }
            showPersistenceWarning()
        } catch { handle(error, generation: g) }
    }
    func refresh() async {
        guard !busy, signedIn, let client = cloud, stored != nil else { return }
        busy = true; error = nil
        let g = generation
        defer { finish(g) }
        do {
            if persistenceWarning, let value = stored { persist(value) }
            try await loadRows(api: client, generation: g)
            guard generation == g else { return }
            showPersistenceWarning()
        } catch { handle(error, generation: g) }
    }
    private func renew(api: NestCloud, generation g: UUID) async throws {
        guard generation == g, let value = stored else { throw CancellationError() }
        let next = try await api.refresh(refreshToken: value.session.refreshToken)
        guard generation == g else { throw CancellationError() }
        // An unexpected account change must never reuse the prior cache scope.
        if let oldID = value.session.user?.id {
            guard let newID = next.user?.id,
                  let prior = UUID(uuidString: oldID), UUID(uuidString: newID) == prior else {
                throw NestCloudError.sessionRejected
            }
        }
        // Save the rotated token before starting any further network operation.
        persist(NestStoredSession(session: next, cacheScope: value.cacheScope ?? UUID()))
    }
    private func loadRows(api: NestCloud, generation g: UUID) async throws {
        guard generation == g, let initial = stored else { throw CancellationError() }
        var renewed = false
        if initial.needsRefresh() {
            try await renew(api: api, generation: g)
            renewed = true
        }
        guard generation == g, let current = stored else { throw CancellationError() }
        let result: [NestRow]
        do {
            result = try await api.read(token: current.session.accessToken)
        } catch NestCloudError.unauthorized {
            // At most one refresh per operation; a second rejection is surfaced.
            guard !renewed else { throw NestCloudError.unauthorized }
            try await renew(api: api, generation: g)
            guard generation == g, let next = stored else { throw CancellationError() }
            result = try await api.read(token: next.session.accessToken)
        }
        guard generation == g else { throw CancellationError() }
        apply(result)
    }
    private func handle(_ failure: Error, generation g: UUID) {
        guard generation == g else { return }
        if case NestCloudError.sessionRejected = failure {
            signOut()
            if error == nil { error = "Сеанс завершён. Войдите снова." }
        } else {
            // Network errors, HTTP 429/5xx, and ambiguous auth errors do not
            // erase credentials or the last successfully downloaded rows.
            error = failure.localizedDescription
            if updated != nil { usingCache = true }
            if persistenceWarning {
                error = (error ?? "") + " Сеанс не сохранён на устройстве."
            }
        }
    }
    private func restoreCache(for value: NestStoredSession) {
        guard let scope = value.cacheScope else { return }
        do {
            guard let snapshot = try readCache.load(scope: scope) else { return }
            rows = snapshot.rows; updated = snapshot.fetchedAt; usingCache = true
        } catch {
            cacheWarning = "Локальная копия недоступна. Требуется загрузка из облака."
        }
    }
    private func clearLocalCache() {
        cacheWarning = nil
        do { try readCache.clear() }
        catch { cacheWarning = "Не удалось удалить локальную копию. Доступ к ней заблокирован для нового сеанса." }
    }
    private func apply(_ result: [NestRow]) {
        let now = Date()
        rows = result; updated = now; usingCache = false; cacheWarning = nil
        if let scope = stored?.cacheScope, !persistenceWarning {
            do { try readCache.save(NestReadSnapshot(scope: scope, fetchedAt: now, rows: result)) }
            catch { cacheWarning = "Не удалось сохранить локальную копию. Данные доступны до закрытия приложения." }
        }
        if let data = try? JSONEncoder().encode(WidgetSnapshot.make(rows: result)) {
            UserDefaults(suiteName: WidgetSnapshot.group)?.set(data, forKey: WidgetSnapshot.storageKey)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    private func clearWidget() {
        UserDefaults(suiteName: WidgetSnapshot.group)?.removeObject(forKey: WidgetSnapshot.storageKey)
        WidgetCenter.shared.reloadAllTimelines()
    }
    func signOut() {
        generation = UUID(); attemptedRestore = true
        UserDefaults.standard.set(false, forKey: restoreKey)
        busy = false; signedIn = false; stored = nil; cloud = nil
        rows = []; updated = nil; error = nil; persistenceWarning = false
        usingCache = false; retryAfterBusy = false
        clearLocalCache()
        clearWidget()
        do { try vault.clear() }
        catch { self.error = "Автовход отключён. Не удалось удалить сохранённый сеанс из Keychain." }
    }
}

#if DEBUG
private final class NestDemoLaunchDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let args = ProcessInfo.processInfo.arguments
        let enabled = !args.contains("--test-hub") && !args.contains("--family-preview") && !args.contains("--normal-mode") && !args.contains("--offline-edit-fixture") &&
            (args.contains("--modern-ui-fixture") || UserDefaults.standard.bool(forKey: "nest.debug.modern-demo-enabled"))
        if enabled {
            DemoPhoneCompanion.shared.activate()
        }
        return true
    }
}
#endif

@main struct NestApp: App {
    @StateObject private var store = FamilyStore()
    #if DEBUG
    @UIApplicationDelegateAdaptor(NestDemoLaunchDelegate.self) private var demoLaunchDelegate
    private let modernDemo: Bool
    private let offlineDemo: Bool
    private let familyPreview: Bool
    private let normalMode: Bool
    init() {
        let args = ProcessInfo.processInfo.arguments
        let defaults = UserDefaults.standard
        let key = "nest.debug.modern-demo-enabled"
        offlineDemo = args.contains("--offline-edit-fixture")
        familyPreview = args.contains("--family-preview")
        normalMode = args.contains("--normal-mode")
        if !args.contains("--modern-ui-fixture") || normalMode || offlineDemo || familyPreview || args.contains("--test-hub") {
            defaults.removeObject(forKey: key)
            UserDefaults(suiteName: WidgetSnapshot.group)?.removeObject(forKey: "nest-demo-widget-summary-v1")
            UserDefaults(suiteName: WidgetSnapshot.group)?.removeObject(forKey: "nest-demo-workspace-enabled-v1")
            WidgetCenter.shared.reloadTimelines(ofKind: "NestDemoTasks")
            WidgetCenter.shared.reloadTimelines(ofKind: "NestDemoToday")
        } else if args.contains("--modern-ui-fixture") {
            defaults.set(true, forKey: key)
        }
        modernDemo = defaults.bool(forKey: key)
    }
    #endif
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if normalMode {
                HomeView(store: store)
            } else if offlineDemo {
                OfflineEditFixture()
            } else {
                if ProcessInfo.processInfo.arguments.contains("--test-hub") || familyPreview || ProcessInfo.processInfo.arguments.contains("--modern-ui-fixture") {
                    NativeTestHub(initial: familyPreview ? .preview : modernDemo ? .demo : .menu)
                } else {
                    FamilyBetaGate(exit: {})
                }
            }
            #else
            HomeView(store: store)
            #endif
        }
    }
}
struct HomeView: View {
    @ObservedObject var store: FamilyStore
    @State private var email = ""
    @State private var password = ""
    @State private var owner = "all"
    @State private var date = Date()
    @Environment(\.scenePhase) private var scenePhase
    private let accent = Color(red: 0.25, green: 0.41, blue: 0.34)
    private let names = ["all":"Все","a":"Алексей","d":"Диана","g":"Общие"]
    private var agenda: [NestOccurrence] { NestCalendar.agenda(store.rows, day: NestCalendar.key(date), owner: owner) }
    private var tasks: [NestOccurrence] { agenda.filter { $0.row.data.type == "task" } }
    private var events: [NestOccurrence] { agenda.filter { $0.row.data.type == "event" } }
    private var undated: [NestRow] { store.rows.filter { $0.data.type == "task" && $0.data.deleted != true && $0.data.done != true && ($0.data.date ?? "").isEmpty && (owner == "all" || $0.data.group == owner) }.sorted { NestCalendar.precedes($0, completed: false, $1, otherCompleted: false) } }
    var body: some View {
        NavigationStack {
            Group {
                if !store.signedIn { login } else { dashboard }
            }
            .navigationTitle("NEST.")
            .toolbar {
                if store.signedIn {
                    ToolbarItem(placement: .topBarTrailing) { Button("Выйти") { store.signOut() } }
                }
            }
        }
        .tint(accent)
        .task { store.setForeground(scenePhase == .active); await store.restore() }
        .onChange(of: scenePhase) { _, phase in store.setForeground(phase == .active) }
        .onOpenURL { url in
            guard let group = NestWidgetRoute.owner(from: url) else { return }
            owner = group
            date = Date()
        }
    }
    private var login: some View {
        Form {
            Section {
                TextField("Email", text: $email).textContentType(.username).textInputAutocapitalization(.never).keyboardType(.emailAddress).autocorrectionDisabled()
                SecureField("Пароль", text: $password).textContentType(.password)
                Button {
                    let p = password; password = ""
                    Task { await store.signIn(email: email, password: p) }
                } label: { if store.busy { ProgressView() } else { Text("Войти в NEST") } }
                .disabled(store.busy || email.isEmpty || password.isEmpty)
            } header: { Text("Семейный аккаунт") }
            Section { Text("Предварительная нативная версия: только чтение. Вход и редактирование в PWA остаются независимыми.").font(.footnote) }
            if let warning = store.cacheWarning { Text(warning).font(.footnote).foregroundStyle(.secondary) }
            if let error = store.error {
                Text(error).foregroundStyle(.red)
                Button("Повторить восстановление сеанса") { Task { await store.restore(force: true) } }.disabled(store.busy)
            }
        }
    }
    private var dashboard: some View {
        List {
            if store.usingCache || store.networkAvailable == false {
                Section {
                    Label(store.networkAvailable == false ? "Нет подключения" : "Локальная копия", systemImage: "wifi.slash")
                        .foregroundStyle(.secondary)
                    Text("Изменения из облака могут быть ещё не загружены.").font(.caption)
                }
            }
            if store.updated == nil {
                Section {
                    Text("Данные ещё не загружены").font(.headline)
                    if let error = store.error { Text(error).foregroundStyle(.secondary) }
                    Button("Повторить загрузку") { Task { await store.refresh() } }.disabled(store.busy)
                    if store.busy { ProgressView() }
                }
            } else {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Ваш день").font(.headline)
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(tasks.filter(\.completed).count)/\(tasks.count)").font(.system(size: 38, weight: .semibold, design: .rounded))
                        Text("выполнено").foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(tasks.filter(\.completed).count), total: Double(max(1,tasks.count)))
                    DatePicker("Дата", selection: $date, displayedComponents: .date)
                    Picker("Для кого", selection: $owner) {
                        ForEach(["all","a","d","g"], id: \.self) { Text(names[$0] ?? $0).tag($0) }
                    }.pickerStyle(.segmented)
                }.padding(.vertical, 8)
            }
            Section("События") {
                if events.isEmpty { Text("Нет событий").foregroundStyle(.secondary) }
                ForEach(events) { occurrence in item(occurrence.row, completed: false) }
            }
            Section("Задачи") {
                if tasks.isEmpty { Text("Нет задач").foregroundStyle(.secondary) }
                ForEach(tasks) { occurrence in item(occurrence.row, completed: occurrence.completed) }
            }
            if !undated.isEmpty { Section("Без срока") { ForEach(undated) { item($0, completed: false) } } }
            }
            Section {
                if let updated = store.updated { Text("Синхронизация: \(updated.formatted(date: .abbreviated, time: .shortened))").font(.footnote) }
                if let error = store.error { Text(error).foregroundStyle(.red) }
                if let warning = store.cacheWarning { Text(warning).font(.footnote).foregroundStyle(.secondary) }
                Text("Режим чтения · изменения в веб-версии").font(.footnote).foregroundStyle(.secondary)
                Link("Открыть веб-версию", destination: URL(string: "https://stralevl87-web.github.io/nest-family/")!)
            }
        }
        .refreshable { await store.refresh() }
    }
    private func item(_ row: NestRow, completed: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: row.data.type == "event" ? "calendar" : (completed ? "checkmark.circle.fill" : "circle"))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.data.title).fontWeight(row.data.isImportant && !completed ? .semibold : .regular).strikethrough(completed)
                if row.data.isImportant && !completed { Label("Важно", systemImage: "flag.fill").font(.caption).foregroundStyle(.orange) }
                Text([row.data.time, names[row.data.group]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
}
