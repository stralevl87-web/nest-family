#if DEBUG
import SwiftUI
import NestCore

/// Explicit read-only authenticated preview. No writes, demo data, shared
/// widget storage, Keychain changes or automatic login. Scope is obtained
/// from the server and pinned for the lifetime of this preview session.
@MainActor
struct ScopedFamilyPreview: View {
    @State private var email = ""
    @State private var password = ""
    @State private var session: NestStoredSession?
    @State private var identity: NestAccountIdentity?
    @State private var rows: [NestVisibleRecord] = []
    @State private var day = Date()
    @State private var owner = "all"
    @State private var tab = 0
    @State private var busy = false
    @State private var message = ""
    @State private var updated: Date?
    @State private var generation = UUID()
    private let project = "https://hpwdogwajcpoirekmnep.supabase.co"
    private let publicKey = "sb_publishable_qtMC2CVMVtwSKCcNj1IeZA_CuLflDeF"
    private let names = ["all":"Все","a":"Алексей","d":"Диана","g":"Общие"]

    private var agenda: [NestOccurrence] {
        NestCalendar.agenda(rows.map { $0.record.row }, day: NestCalendar.key(day), owner: owner)
    }
    private var tasks: [NestOccurrence] { agenda.filter { $0.row.data.type == "task" } }
    private var undated: [NestVisibleRecord] {
        rows.filter { row in
            let item = row.record.row.data
            return item.type == "task" && item.deleted != true && (item.date ?? "").isEmpty &&
                (owner == "all" || item.group == owner)
        }.sorted { NestCalendar.precedes($0.record.row, completed: $0.record.row.data.done == true, $1.record.row, otherCompleted: $1.record.row.data.done == true) }
    }
    private var lists: [NestVisibleRecord] {
        rows.filter { $0.record.row.data.type == "list" && $0.record.row.data.deleted != true }
            .sorted { $0.record.row.data.title < $1.record.row.data.title }
    }

    var body: some View {
        Group {
            if identity == nil {
                NavigationStack {
                    Form {
                        Section("Вход в семейный аккаунт") {
                            TextField("Email", text: $email).textContentType(.username)
                                .textInputAutocapitalization(.never).keyboardType(.emailAddress).autocorrectionDisabled()
                            SecureField("Пароль", text: $password).textContentType(.password)
                            Button("Войти и прочитать данные") { login() }
                                .disabled(busy || email.isEmpty || password.isEmpty)
                        }
                        Section {
                            Label("Только чтение", systemImage: "lock.shield")
                            Text("Пароль и сеанс не сохраняются. Данные не отправляются в виджеты или часы. Записи семьи не изменяются.").font(.caption)
                        }
                        if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                    }.navigationTitle("NEST")
                }
            } else {
                TabView(selection: $tab) {
                    NavigationStack { dashboard }.tabItem { Label("День", systemImage: "sun.max") }.tag(0)
                    NavigationStack { calendar }.tabItem { Label("Календарь", systemImage: "calendar") }.tag(1)
                    NavigationStack { backlog }.tabItem { Label("Без срока", systemImage: "tray") }.tag(2)
                    NavigationStack { listPage }.tabItem { Label("Списки", systemImage: "list.bullet") }.tag(3)
                    NavigationStack { settings }.tabItem { Label("Настройки", systemImage: "gearshape") }.tag(4)
                }
            }
        }
        .tint(Color(red: 0.24, green: 0.43, blue: 0.36))
        .overlay { if busy { ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
    }
    private var searchButton: some View {
        NavigationLink {
            ReadOnlyFamilySearch(rows: rows)
        } label: {
            Image(systemName: "magnifyingglass").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Поиск по всем делам")
        .disabled(busy)
    }
    private var filter: some View {
        Picker("Для кого", selection: $owner) {
            ForEach(["all","a","d","g"], id: \.self) { Text(names[$0] ?? $0).tag($0) }
        }.pickerStyle(.segmented)
    }
    @ViewBuilder private var daySections: some View {
        let timed = agenda.filter { NestCalendar.hasTime($0.row.data.time) && ($0.row.data.type == "event" || !$0.completed) }
        let allDay = agenda.filter { $0.row.data.type == "event" && !NestCalendar.hasTime($0.row.data.time) }
        let untimed = tasks.filter { !$0.completed && !NestCalendar.hasTime($0.row.data.time) }
        let done = tasks.filter(\.completed)
        if !timed.isEmpty { Section("По времени") { ForEach(timed) { item($0.row, completed: $0.completed && $0.row.data.type == "task") } } }
        if !allDay.isEmpty { Section("События на весь день") { ForEach(allDay) { item($0.row, completed: false) } } }
        Section("Задачи без времени") {
            if untimed.isEmpty { Text("Нет задач без времени").foregroundStyle(.secondary) }
            ForEach(untimed) { item($0.row, completed: false) }
        }
        if !done.isEmpty { Section { DisclosureGroup("Выполненные · \(done.count)") { ForEach(done) { item($0.row, completed: true) } } } }
    }
    private var dashboard: some View {
        List {
            Section {
                filter
                DatePicker("Дата", selection: $day, displayedComponents: .date)
                Text("\(tasks.filter(\.completed).count) из \(tasks.count) выполнено").font(.headline)
                ProgressView(value: Double(tasks.filter(\.completed).count), total: Double(max(1,tasks.count)))
            }
            daySections
            notice
        }.navigationTitle("Мой день").toolbar { ToolbarItem(placement: .topBarLeading) { searchButton } }.refreshable { await refresh() }
    }
    private var calendar: some View {
        List {
            Section { filter; DatePicker("Дата", selection: $day, displayedComponents: .date).datePickerStyle(.graphical) }
            daySections
            notice
        }.navigationTitle("Календарь").toolbar { ToolbarItem(placement: .topBarLeading) { searchButton } }
    }
    private var backlog: some View {
        List {
            Section { filter }
            ForEach(undated) { item($0.record.row, completed: $0.record.row.data.done == true) }
            notice
        }.navigationTitle("Без срока").toolbar { ToolbarItem(placement: .topBarLeading) { searchButton } }
    }
    private var listPage: some View {
        List {
            ForEach(lists) { list in
                NavigationLink(list.record.row.data.title) {
                    List {
                        ForEach(rows.filter { $0.record.row.data.type == "entry" && $0.record.row.data.deleted != true && $0.record.row.data.parent == list.id }) { row in
                            item(row.record.row, completed: row.record.row.data.done == true)
                        }
                    }.navigationTitle(list.record.row.data.title)
                }
            }
            notice
        }.navigationTitle("Списки").toolbar { ToolbarItem(placement: .topBarLeading) { searchButton } }
    }
    private var settings: some View {
        Form {
            Section("Семейный аккаунт") {
                Label("Режим чтения", systemImage: "lock.shield")
                Text("Записи: \(rows.count) · удалённых: \(rows.filter { $0.record.row.data.deleted == true }.count)")
                Button("Обновить данные") { Task { await refresh() } }.disabled(busy)
                Button("Выйти", role: .destructive) { signOut() }
            }
            Section("Поиск") {
                NavigationLink("Поиск по делам") {
                    ReadOnlyFamilySearch(rows: rows)
                }
            }
            notice
        }.navigationTitle("Настройки")
    }
    private var notice: some View {
        Section {
            Text("Предпросмотр реальных данных · только чтение").font(.caption).foregroundStyle(.secondary)
            if let updated { Text("Обновлено: " + updated.formatted(date: .abbreviated,time: .shortened)).font(.caption) }
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func item(_ row: NestRow, completed: Bool) -> some View {
        HStack {
            Image(systemName: row.data.type == "event" ? "calendar" : completed ? "checkmark.circle.fill" : "circle").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.data.title).fontWeight(row.data.isImportant && !completed ? .semibold : .regular).strikethrough(completed)
                Text([row.data.time,names[row.data.group]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                if row.data.isImportant && !completed { Label("Важно", systemImage: "flag.fill").font(.caption).foregroundStyle(.orange) }
            }
        }
    }
    private func api() throws -> NestCloud { try NestCloud(project: project, publicKey: publicKey) }

    private func login() {
        guard !busy else { return }
        let p = password; password = ""
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let stamp = generation
        busy = true; message = ""
        Task {
            defer { if stamp == generation { busy = false } }
            do {
                let client = try api()
                let value = try await client.signIn(email: address, password: p)
                let family = try await client.familyScope(token: value.accessToken)
                let account = try NestAccountIdentity(project: project, authenticatedSession: value, familyID: family)
                let raw = try await client.readScoped(family: family, token: value.accessToken)
                let next = try projectRows(raw, account: account)
                guard stamp == generation else { return }
                rows = next; session = .init(session: value); identity = account; updated = Date()
            } catch {
                guard stamp == generation else { return }
                message = "Не удалось открыть семейные данные: " + error.localizedDescription
            }
        }
    }

    private func refresh() async {
        guard !busy, let account = identity, var value = session, let family = account.familyID else { return }
        let stamp = generation
        busy = true; message = ""
        defer { if stamp == generation { busy = false } }
        do {
            let client = try api()
            if value.needsRefresh() {
                let next = try await client.refresh(refreshToken: value.session.refreshToken)
                guard stamp == generation else { return }
                guard account.matchesRenewal(next) else { signOut(); return }
                value = .init(session: next)
                session = value
            }
            let raw = try await client.readScoped(family: family, token: value.session.accessToken)
            let next = try projectRows(raw, account: account)
            guard stamp == generation else { return }
            rows = next; updated = Date()
        } catch {
            guard stamp == generation else { return }
            if case NestCloudError.unauthorized = error { signOut(); message = "Доступ не подтверждён. Войдите снова." }
            else if case NestCloudError.sessionRejected = error { signOut(); message = "Сеанс завершён." }
            else { message = "Не удалось обновить данные. Показан предыдущий снимок. " + error.localizedDescription }
        }
    }
    private func projectRows(_ raw: Data, account: NestAccountIdentity) throws -> [NestVisibleRecord] {
        let snapshot = try NestEditableSnapshot(scope: account.storageScope, rawRead: raw)
        return try NestOfflineProjection.rows(scope: account.storageScope, snapshot: snapshot, queue: NestOutbox(scope: account.storageScope))
    }
    private func signOut() {
        generation = UUID(); session = nil; identity = nil; rows = []
        updated = nil; password = ""; email = ""; message = ""; busy = false; tab = 0
    }
}

private struct ReadOnlyFamilySearch: View {
    let rows: [NestVisibleRecord]
    @State private var query = ""
    var body: some View {
        List {
            TextField("Название, заметка, подзадача", text: $query)
            ForEach(NestLocalSearch.find(rows, query: query)) { row in
                Text(row.record.row.data.title)
            }
        }.navigationTitle("Поиск")
    }
}
#endif
