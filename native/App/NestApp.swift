import SwiftUI
import WidgetKit
import NestCore

@MainActor final class FamilyStore: ObservableObject {
    @Published private(set) var rows: [NestRow] = []
    @Published private(set) var busy = false
    @Published private(set) var signedIn = false
    @Published private(set) var updated: Date?
    @Published var error: String?
    private var cloud: NestCloud?
    private var token: String?
    private var expires = Date.distantPast
    private var generation = UUID()
    private let project = "https://hpwdogwajcpoirekmnep.supabase.co"
    private let publicKey = "sb_publishable_qtMC2CVMVtwSKCcNj1IeZA_CuLflDeF"

    func signIn(email: String, password: String) async {
        guard !busy else { return }
        busy = true; error = nil
        let g = generation
        defer { if generation == g { busy = false } }
        do {
            let api = try NestCloud(project: project, publicKey: publicKey)
            let session = try await api.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            let result = try await api.read(token: session.accessToken)
            guard generation == g else { return }
            cloud = api; token = session.accessToken; expires = Date().addingTimeInterval(Double(session.expiresIn))
            signedIn = true; apply(result)
        } catch { if generation == g { self.error = error.localizedDescription } }
    }
    func refresh() async {
        guard !busy, signedIn, let api = cloud, let token else { return }
        guard expires > Date() else { signOut(); error = "Сеанс завершён. Войдите снова."; return }
        busy = true; error = nil
        let g = generation
        defer { if generation == g { busy = false } }
        do {
            let result = try await api.read(token: token)
            guard generation == g else { return }
            apply(result)
        } catch {
            guard generation == g else { return }
            if case NestCloudError.unauthorized = error { signOut() }
            self.error = error.localizedDescription
        }
    }
    private func apply(_ result: [NestRow]) {
        rows = result; updated = Date()
        if let data = try? JSONEncoder().encode(WidgetSnapshot.make(rows: result)) {
            UserDefaults(suiteName: WidgetSnapshot.group)?.set(data, forKey: WidgetSnapshot.storageKey)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    func signOut() {
        generation = UUID(); busy = false; signedIn = false; token = nil; cloud = nil; rows = []; updated = nil; error = nil
        UserDefaults(suiteName: WidgetSnapshot.group)?.removeObject(forKey: WidgetSnapshot.storageKey)
        WidgetCenter.shared.reloadAllTimelines()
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
            if let error = store.error { Text(error).foregroundStyle(.red) }
        }
    }
    private var dashboard: some View {
        List {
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
