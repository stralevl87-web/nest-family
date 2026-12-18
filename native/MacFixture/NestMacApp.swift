import SwiftUI
import NestCore

@main
struct NestMacApp: App {
    var body: some Scene {
        Window("NEST", id: "main") {
            #if DEBUG || NEST_FAMILY
            FamilyBetaGate(exit: {})
            #else
            Text("Требуется рабочая сборка NEST")
            #endif
        }
            .defaultSize(width: 1100, height: 760)
    }
}

#if DEBUG || NEST_FAMILY
@MainActor
struct MacDashboard: View {
    @ObservedObject var family: FamilyBetaSession
    let exit: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var workspace: NestLocalWorkspace?
    @State private var rows: [NestVisibleRecord] = []
    @State private var owner = "all"
    @State private var day = Date()
    @State private var page: String? = "today"
    @State private var title = ""
    @State private var newOwner = "g"
    @State private var important = false
    @State private var query = ""
    @State private var busy = false
    @State private var error: String?
    @State private var deleting: NestVisibleRecord?
    @AppStorage("nest.mac.fixture.appearance") private var appearance = 0

    private let names = ["a":"Алексей","d":"Диана","g":"Общие","all":"Все"]
    private var dateKey: String { NestCalendar.key(day) }
    private var agenda: [NestOccurrence] {
        NestCalendar.agenda(rows.map { $0.record.row }, day: dateKey, owner: owner)
    }
    private var visible: [NestVisibleRecord] {
        if page == "trash" { return rows.filter { $0.record.row.data.deleted == true } }
        if page == "search" { return NestLocalSearch.find(rows, query: query, owner: owner) }
        if page == "undated" {
            return rows.filter { row in
                let item = row.record.row.data
                return item.type == "task" && item.deleted != true && (item.date ?? "").isEmpty &&
                    (owner == "all" || owner == item.group)
            }.sorted { NestCalendar.precedes($0.record.row, completed: $0.record.row.data.done == true, $1.record.row, otherCompleted: $1.record.row.data.done == true) }
        }
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        return agenda.compactMap { byID[$0.row.id] }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                Label("Мой день", systemImage: "sun.max").tag("today")
                Label("Без срока", systemImage: "tray").tag("undated")
                Label("Поиск", systemImage: "magnifyingglass").tag("search")
                Label("Корзина", systemImage: "trash").tag("trash")
                #if DEBUG || NEST_FAMILY
                Label("Расходы", systemImage: "wallet.bifold").tag("expenses")
                #endif
            }.navigationTitle("NEST")
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
        } detail: {
            #if DEBUG || NEST_FAMILY
            if page == "expenses" {
                NavigationStack {
                    if let model = family.expenseModel { ExpenseDemoScreen(model: model) }
                    else { Text("Сеанс завершён. Войдите снова.") }
                }
            } else {
                taskDetail
            }
            #else
            taskDetail
            #endif
        }
        .tint(NestTheme.accent)
        .environment(\.locale, Locale(identifier: "ru_RU"))
        .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Picker("Тема", selection: $appearance) {
                    Text("Системная").tag(0); Text("Светлая").tag(1); Text("Тёмная").tag(2)
                }.pickerStyle(.menu).help("Оформление NEST")
                Button("Выйти", action: exit).disabled(busy)
            }
        }
        .task {
            await start()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
                if phase == .active, page != "expenses", deleting == nil { await exchange() }
            }
        }
        .confirmationDialog("Переместить в корзину?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { row in
            Button("В корзину", role: .destructive) { perform { try await $0.setDeleted(of: row, deleted: true) } }
            Button("Отмена", role: .cancel) {}
        } message: { row in Text(row.record.row.data.title) }
    }
    private var taskDetail: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(page == "trash" ? "Корзина" : page == "search" ? "Поиск" : page == "undated" ? "Без срока" : "Мой день")
                        .font(.largeTitle.bold())
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                }
                if page != "trash" {
                    HStack {
                        Picker("Для кого", selection: $owner) {
                            ForEach(["all","a","d","g"], id: \.self) { key in Text(names[key] ?? key).tag(key) }
                        }.pickerStyle(.segmented)
                        if page == "today" {
                            DatePicker("Дата", selection: $day, displayedComponents: .date).labelsHidden()
                        }
                    }
                }
                if page == "today" || page == "undated" {
                    HStack {
                        TextField("Новая задача", text: $title)
                            .onSubmit { add() }
                        Picker("Для кого", selection: $newOwner) {
                            ForEach(["a","d","g"], id: \.self) { key in Text(names[key] ?? key).tag(key) }
                        }.labelsHidden()
                        Toggle("Важно", isOn: $important)
                        Button("Добавить") { add() }.disabled(busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                if page == "search" { TextField("Название, заметка или подзадача", text: $query) }
                List {
                    ForEach(visible) { row in
                        let item = row.record.row.data
                        HStack {
                            if page != "trash" && item.type == "task" && page != "search" {
                                Button {
                                    perform { try await $0.saveCompletion(of: row, completed: !item.completed(on: dateKey), day: dateKey) }
                                } label: {
                                    Image(systemName: item.completed(on: dateKey) ? "checkmark.circle.fill" : "circle")
                                }.buttonStyle(.borderless).disabled(busy)
                            }
                            VStack(alignment: .leading) {
                                Text(item.title).fontWeight(item.isImportant && !item.completed(on: dateKey) ? .semibold : .regular)
                                Text([item.time, names[item.group]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if page != "trash" && item.type == "task" {
                                Button {
                                    perform { active in
                                        var fields = try NestTaskFields(record: row.record)
                                        fields.priority = item.isImportant ? "normal" : "high"
                                        return try await active.saveFields(of: row, fields: fields)
                                    }
                                } label: { Image(systemName: item.isImportant ? "flag.fill" : "flag").foregroundStyle(item.isImportant ? Color.orange : Color.secondary) }
                                .buttonStyle(.borderless).disabled(busy).help(item.isImportant ? "Снять важность" : "Отметить важным")
                            }
                            if page == "trash" {
                                Button("Восстановить") { perform { try await $0.setDeleted(of: row, deleted: false) } }.disabled(busy)
                            } else {
                                Button(role: .destructive) { deleting = row } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless).disabled(busy)
                            }
                        }
                    }
                    if visible.isEmpty { Text("Нет записей").foregroundStyle(.secondary) }
                }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                if family.persistenceWarning { Text("Вход не сохранён в Keychain. После перезапуска может потребоваться авторизация.").font(.caption).foregroundStyle(.secondary) }
                HStack {
                    Text(family.status).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Синхронизировать") { Task { await exchange() } }.disabled(busy || family.closed)
                }
                if let conflict = family.conflict {
                    DisclosureGroup("Конфликт задачи — выберите версию") {
                        Text(String(decoding: (conflict.stagedDraft ?? conflict.operation).payload, as: UTF8.self)).font(.caption).textSelection(.enabled)
                        Text(String(decoding: conflict.rawResponse, as: UTF8.self)).font(.caption).textSelection(.enabled)
                        HStack {
                            Button("Оставить серверную") { resolve(conflict, remote: true) }
                            Button("Оставить локальную") { resolve(conflict, remote: false) }
                        }.disabled(busy)
                    }
                }
            }.padding(20).background(NestTheme.background)
    }

    private func start() async {
        guard workspace == nil, !busy else { return }
        busy = true; defer { busy = false }
        do {
            rows = try await family.access { try await $0.restore() }
            workspace = family.workspace
        } catch { self.error = error.localizedDescription }
    }
    private func exchange() async {
        guard !busy, workspace != nil, !family.closed else { return }
        busy = true; defer { busy = false }
        do { rows = try await family.sync(); error = nil }
        catch { self.error = error.localizedDescription; if family.closed { rows = []; workspace = nil } }
    }
    private func resolve(_ conflict: NestStoredConflict, remote: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { rows = try await family.resolve(conflict, remote: remote); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
    private func add() {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let fields = NestTaskFields(title: value, owner: newOwner, date: page == "undated" ? "" : dateKey, priority: important ? "high" : "normal")
        perform { active in
            let next = try await active.createTask(type: "task", fields: fields)
            title = ""
            important = false
            return next
        }
    }
    private func perform(_ operation: @escaping (NestLocalWorkspace) async throws -> [NestVisibleRecord]) {
        guard !busy, workspace != nil, !family.closed else { return }
        busy = true
        Task {
            defer { busy = false }
            do { rows = try await family.access(operation); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}

#endif
