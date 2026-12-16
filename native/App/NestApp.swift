import SwiftUI
import WidgetKit
import NestCore

@MainActor final class FamilyStore: ObservableObject {
    @Published private(set) var rows: [NestRow] = []
    @Published private(set) var busy = false
    @Published private(set) var signedIn = false
    @Published private(set) var updated: Date?
    @Published var error: String?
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
        defer { if generation == g { busy = false } }
        do {
            guard let value = try vault.load() else {
                UserDefaults.standard.set(false, forKey: restoreKey)
                return
            }
            let client = try api()
            stored = value; cloud = client; signedIn = true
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
        clearWidget()
        busy = true; error = nil
        let g = generation
        defer { if generation == g { busy = false } }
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
        defer { if generation == g { busy = false } }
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
        // Save the rotated token before starting any further network operation.
        persist(NestStoredSession(session: next))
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
            if persistenceWarning {
                error = (error ?? "") + " Сеанс не сохранён на устройстве."
            }
        }
    }
    private func apply(_ result: [NestRow]) {
        rows = result; updated = Date()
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
        clearWidget()
        do { try vault.clear() }
        catch { self.error = "Автовход отключён. Не удалось удалить сохранённый сеанс из Keychain." }
    }
}

@main struct NestApp: App {
    @StateObject private var store = FamilyStore()
    var body: some Scene { WindowGroup { HomeView(store: store) } }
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
    private var undated: [NestRow] { store.rows.filter { $0.data.type == "task" && $0.data.deleted != true && $0.data.done != true && ($0.data.date ?? "").isEmpty && (owner == "all" || $0.data.group == owner) } }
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
        .task { await store.restore() }
        .onChange(of: scenePhase) { _, phase in if phase == .active && store.signedIn { Task { await store.refresh() } } }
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
            if let error = store.error {
                Text(error).foregroundStyle(.red)
                Button("Повторить восстановление сеанса") { Task { await store.restore(force: true) } }.disabled(store.busy)
            }
        }
    }
    private var dashboard: some View {
        List {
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
                if let updated = store.updated { Text("Обновлено: \(updated.formatted(date: .omitted, time: .shortened))").font(.footnote) }
                if let error = store.error { Text(error).foregroundStyle(.red) }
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
                Text(row.data.title).strikethrough(completed)
                Text([row.data.time, names[row.data.group]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
}
