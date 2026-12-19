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
    @State private var quickDraftID = UUID()
    @State private var quickDraftLoaded = false
    @State private var quickDraftReadFailed = false
    @State private var newOwner = "g"
    @State private var important = false
    @State private var query = ""
    @State private var busy = false
    @State private var syncCadence = NestSyncCadence()
    @State private var syncing = false
    @State private var error: String?
    @State private var deleting: NestVisibleRecord?
    @State private var renaming: NestVisibleRecord?
    @State private var creatingExpanded = false
    @State private var selectedSpace: NestFamilySpace?
    @AppStorage("nest.mac.fixture.appearance") private var appearance = 0

    private let names = ["a":"Алексей","d":"Диана","g":"Общие","all":"Все","a+g":"Мои + общие","d+g":"Мои + общие"]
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
                    NestCalendar.matchesOwner(item.group, filter: owner)
            }.sorted { NestCalendar.precedes($0.record.row, completed: $0.record.row.data.done == true, $1.record.row, otherCompleted: $1.record.row.data.done == true) }
        }
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        return agenda.compactMap { byID[$0.row.id] }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                Section("Семья") {
                    Label("День", systemImage: "sun.max").tag("today")
                    Label("Календарь", systemImage: "calendar").tag("calendar")
                    Label("Расходы", systemImage: "wallet.bifold").tag("expenses")
                    Label("Списки", systemImage: "list.bullet").tag("lists")
                    Label("Настройки", systemImage: "gearshape").tag("settings")
                }
                Section("Дополнительно") {
                    Label("Без срока", systemImage: "tray").tag("undated")
                    Label("Поиск", systemImage: "magnifyingglass").tag("search")
                    Label("Корзина", systemImage: "trash").tag("trash")
                }
            }.navigationTitle("NEST")
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
        } detail: {
            #if DEBUG || NEST_FAMILY
            if page == "expenses" {
                NavigationStack {
                    if let model = family.expenseModel { ExpenseDemoScreen(model: model) }
                    else { Text("Сеанс завершён. Войдите снова.") }
                }
            } else if page == "lists" {
                NavigationStack {
                    FixtureListsView(rows: NestFamilySpaces.lists(in: nil, rows: rows), busy: busy || workspace == nil, create: createList, update: updateList, remove: { deleting = $0 }, linkedRows: rows, schedule: scheduleEntry, saveDetails: saveListDetails, attachmentFamily: family, moveList: moveSpaceList)
                }
            } else if page == "settings" {
                settingsDetail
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
                await autoSyncTick()
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
        }
        .onChange(of: title) { _, _ in persistQuickDraft() }
        .onChange(of: newOwner) { _, _ in persistQuickDraft() }
        .onChange(of: important) { _, _ in persistQuickDraft() }
        .onChange(of: day) { _, _ in persistQuickDraft() }
        .onChange(of: page) { _, _ in persistQuickDraft() }
        .onChange(of: phase) { _, value in
            if value == .active {
                syncCadence.wake()
                if workspace == nil { Task { await start() } }
            }
        }
        .confirmationDialog("Переместить в корзину?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { row in
            Button("В корзину", role: .destructive) { perform { try await $0.setDeleted(of: row, deleted: true) } }
            Button("Отмена", role: .cancel) {}
        } message: { row in Text(row.record.row.data.title) }
        .sheet(item: $selectedSpace) { space in
            FamilySpaceFolderView(space: space, rows: rows, busy: busy || workspace == nil,
                create: createSpaceList, update: updateList, saveDetails: saveListDetails, schedule: scheduleEntry, saveContent: saveSpaceContent, saveTask: saveSpaceTask, restTimer: family.restTimer, attachmentFamily: family, moveList: moveSpaceList,
                deleteRecord: deleteSpaceRecord)
        }
        .sheet(item: $renaming) { row in
            if ["task","event"].contains(row.record.row.data.type) {
                ExpandedFixtureEditor(record: row, defaultOwner: newOwner, defaultDate: dateKey, draftStore: family.drafts) { type, fields, id in
                    try await saveExpanded(row, type: type, fields: fields, id: id)
                }
            } else {
                FixtureRenameView(initial: row.record.row.data.title) { value in
                    try await renameRecord(row, title: value)
                }.frame(minWidth: 360, minHeight: 200)
            }
        }
        .sheet(isPresented: $creatingExpanded) {
            ExpandedFixtureEditor(record: nil, defaultOwner: newOwner, defaultDate: page == "undated" ? "" : dateKey, draftStore: family.drafts) { type, fields, id in
                try await saveExpanded(nil, type: type, fields: fields, id: id)
            }
        }
    }

    @State private var showingStorage = false
    private var settingsDetail: some View {
        Form {
            Section("Оформление") {
                Picker("Тема", selection: $appearance) {
                    Text("Системная").tag(0)
                    Text("Светлая").tag(1)
                    Text("Тёмная").tag(2)
                }
            }
            Section {
                Button { showingStorage = true } label: {
                    Label("Хранилище", systemImage: "externaldrive")
                }.sheet(isPresented: $showingStorage) {
                    FamilyStoragePanel(family: family, rows: rows)
                }
            }
            Section("Мой профиль") {
                DayProfileChoice(current: family.dayProfile) { profile in family.selectDayProfile(profile); owner = family.personalFilter; newOwner = profile }
            }
            Section("Семейная база") {
                Text(family.status)
                Button("Синхронизировать") { Task { await exchange() } }.disabled(busy || syncing || family.closed)
                if let error { Text(error).foregroundStyle(.red) }
                if family.persistenceWarning { Text("После перезапуска может потребоваться повторный вход.") }
                if let conflict = family.conflict {
                    Text("Конфликт записи — выберите версию")
                    Text(String(decoding: (conflict.stagedDraft ?? conflict.operation).payload, as: UTF8.self)).textSelection(.enabled)
                    Text(String(decoding: conflict.rawResponse, as: UTF8.self)).textSelection(.enabled)
                    Button("Оставить серверную") { resolve(conflict, remote: true) }.disabled(busy)
                    Button("Оставить локальную") { resolve(conflict, remote: false) }.disabled(busy)
                }
                Button("Выйти", action: exit).disabled(busy)
            }
        }.formStyle(.grouped).padding(20)
    }

    private func createList(_ title: String, _ parent: String?, _ id: UUID) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { try await $0.createList(title: title, parent: parent, id: id) }
    }

    private func createSpaceList(_ title: String, _ parent: String?, _ location: NestSpaceLocation?, _ id: UUID) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { try await $0.createList(title: title, parent: parent, location: location, id: id) }
    }

    private func saveSpaceContent(_ record: NestVisibleRecord?, _ title: String, _ content: NestFamilyContent, _ location: NestSpaceLocation, _ id: UUID) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { workspace in
            if let record { return try await workspace.saveSpaceContent(of: record, title: title, content: content) }
            return try await workspace.createSpaceContent(title: title, content: content, location: location, id: id)
        }
    }

    private func saveSpaceTask(_ record: NestVisibleRecord?, _ type: String, _ fields: NestTaskFields, _ location: NestSpaceLocation, _ folderID: String?, _ id: UUID) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { workspace in
            if let record { return try await workspace.saveFields(of: record, fields: fields) }
            return try await workspace.createTask(type: type, fields: fields, id: id, location: location, folderID: folderID)
        }
    }

    private func moveSpaceList(_ record: NestVisibleRecord, _ location: NestSpaceLocation?) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { try await $0.moveList(record, to: location) }
    }

    private func saveListDetails(_ record: NestVisibleRecord, _ details: NestListDetails) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { try await $0.saveListDetails(of: record, details: details) }
    }

    private func deleteSpaceRecord(_ record: NestVisibleRecord) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { try await $0.setDeleted(of: record, deleted: true) }
    }

    private func scheduleEntry(_ entry: NestVisibleRecord, _ owner: String, _ day: String, _ time: String) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { try await $0.scheduleEntry(entry, owner: owner, day: day, time: time) }
    }

    private func updateList(_ record: NestVisibleRecord, _ title: String?, _ done: Bool?) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { try await $0.saveList(of: record, title: title, done: done) }
    }

    private func renameRecord(_ record: NestVisibleRecord, title: String) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { active in
            var fields = try NestTaskFields(record: record.record)
            fields.title = title
            return try await active.saveFields(of: record, fields: fields)
        }
    }

    private var taskDetail: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(page == "trash" ? "Корзина" : page == "search" ? "Поиск" : page == "undated" ? "Без срока" : page == "calendar" ? "Календарь" : "День")
                        .font(.largeTitle.bold())
                    Spacer()
                    if syncing { ProgressView().controlSize(.small) }
                }
                if page == "today" {
                    FamilySpaceStrip { selectedSpace = $0 }
                    if workspace != nil, family.dayProfile.isEmpty {
                        DayProfileChoice { profile in family.selectDayProfile(profile); owner = family.personalFilter; newOwner = profile }
                    }
                    if workspace != nil {
                        RestTimerPanel(controller: family.restTimer)
                        FamilyAvailabilityPanel(family: family, day: dateKey)
                    }
                }
                if page != "trash" {
                    HStack {
                        Picker("Для кого", selection: $owner) {
                            ForEach(family.personalFilter == "all" ? ["all","a","d","g"] : [family.personalFilter,"all","a","d","g"], id: \.self) { key in Text(names[key] ?? key).tag(key) }
                        }.pickerStyle(.segmented)
                        if page == "today" {
                            DatePicker("Дата", selection: $day, displayedComponents: .date).labelsHidden()
                        }
                    }
                }
                if page == "calendar" {
                    FamilyMonthCalendar(selection: $day, rows: rows, owner: owner)
                        .frame(maxWidth: 420)
                }
                if page == "today" || page == "undated" || page == "calendar" {
                    HStack {
                        TextField("Новая задача", text: $title)
                            .disabled(busy || !quickDraftLoaded || quickDraftReadFailed)
                            .onSubmit { add() }
                        Picker("Для кого", selection: $newOwner) {
                            ForEach(["a","d","g"], id: \.self) { key in Text(names[key] ?? key).tag(key) }
                        }.labelsHidden()
                        Toggle("Важно", isOn: $important)
                        Button("Добавить") { add() }.disabled(busy || !quickDraftLoaded || quickDraftReadFailed || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button { creatingExpanded = true } label: { Label("Задача / событие", systemImage: "plus.circle") }.disabled(busy || workspace == nil)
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
                            if page != "trash" && (item.type == "task" || item.type == "event") {
                                Button { renaming = row } label: { Image(systemName: "pencil") }
                                    .buttonStyle(.borderless).disabled(busy).help("Переименовать")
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
                if page == "today", workspace != nil {
                    UpcomingAgendaView(entries: NestCalendar.upcoming(rows.map { $0.record.row }, after: dateKey, owner: owner),
                                       hasCurrentItems: NestCalendar.hasActiveAgenda(agenda),
                                       openDay: { day = $0 })
                        .id(dateKey + ":" + owner)
                }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                if family.persistenceWarning { Text("Вход не сохранён в Keychain. После перезапуска может потребоваться авторизация.").font(.caption).foregroundStyle(.secondary) }
                HStack {
                    Text(!family.networkAvailable ? "Офлайн · локальная копия" : syncing ? "Синхронизация…" : family.pending > 0 ? "Сохранено локально · в очереди: \(family.pending)" : family.status).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Синхронизировать") { Task { await exchange() } }.disabled(busy || syncing || family.closed)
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
            owner = family.personalFilter
            if !family.dayProfile.isEmpty { newOwner = family.dayProfile }
            restoreQuickDraft()
        } catch { self.error = error.localizedDescription }
    }
    private func autoSyncTick() async {
        let permitted = !busy && !syncing && workspace != nil && !family.closed && phase == .active &&
            deleting == nil && renaming == nil && !creatingExpanded && family.conflict == nil
        if syncCadence.shouldRun(now: Date(), online: family.networkAvailable, pending: family.pending > 0, permitted: permitted) {
            await exchange()
        }
    }

    private func exchange() async {
        guard !busy, !syncing, workspace != nil, !family.closed else { return }
        syncing = true; defer { syncing = false }
        var failure: String?
        do {
            _ = try await family.sync()
            syncCadence.completed(now: Date(), success: true)
        } catch {
            failure = error.localizedDescription
            syncCadence.completed(now: Date(), success: false)
        }
        while busy && !family.closed {
            do { try await Task.sleep(nanoseconds: 20_000_000) } catch { return }
        }
        guard !family.closed else { rows = []; workspace = nil; return }
        busy = true; defer { busy = false }
        do {
            rows = try await family.access { try await $0.restore() }
            error = failure
        } catch { self.error = error.localizedDescription }
    }

    private func resolve(_ conflict: NestStoredConflict, remote: Bool) {
        guard !busy, !syncing else { return }
        busy = true
        Task {
            defer { busy = false }
            do { rows = try await family.resolve(conflict, remote: remote); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
    private func saveExpanded(_ record: NestVisibleRecord?, type: String, fields: NestTaskFields, id: UUID) async throws {
        guard workspace != nil, !family.closed else { throw NestCloudError.sessionRejected }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard !family.closed else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await family.access { active in
            if let record { return try await active.saveFields(of: record, fields: fields) }
            return try await active.createTask(type: type, fields: fields, id: id)
        }
    }

    private var quickDraftFields: NestTaskFields {
        .init(title: title, owner: newOwner, date: page == "undated" ? "" : dateKey, priority: important ? "high" : "normal")
    }
    private func restoreQuickDraft() {
        guard !quickDraftLoaded else { return }
        defer { quickDraftLoaded = true }
        do {
            if let draft = try family.drafts.read(NestEditorDraft.self, key: "mac-quick-task") {
                guard draft.sourceID == nil, draft.type == "task" else { throw NestCloudError.invalidResponse }
                quickDraftID = draft.id
                title = draft.fields.title; newOwner = draft.fields.owner; important = draft.fields.priority == "high"
                if let date = NestCalendar.date(draft.fields.date) { day = date }
                else { page = "undated" }
            }
        } catch {
            quickDraftReadFailed = true
            self.error = "Локальный черновик не прочитан и не будет перезаписан."
        }
    }
    private func persistQuickDraft() {
        guard quickDraftLoaded, !quickDraftReadFailed, !family.closed else { return }
        guard ["today","calendar","undated"].contains(page ?? "") else { return }
        do {
            if title.isEmpty { try family.drafts.clear(key: "mac-quick-task") }
            else { try family.drafts.save(NestEditorDraft(id: quickDraftID, type: "task", fields: quickDraftFields), key: "mac-quick-task") }
        } catch { self.error = "Не удалось сохранить черновик на устройстве." }
    }
    private func add() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              quickDraftLoaded, !quickDraftReadFailed else { return }
        let fields = quickDraftFields
        let id = quickDraftID
        perform { active in
            try family.drafts.save(NestEditorDraft(id: id, type: "task", fields: fields), key: "mac-quick-task")
            let next = try await active.createTask(type: "task", fields: fields, id: id)
            try? family.drafts.clear(key: "mac-quick-task")
            title = ""; important = false; quickDraftID = UUID()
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

