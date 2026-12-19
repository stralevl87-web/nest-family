#if DEBUG || NEST_FAMILY
import SwiftUI
import UniformTypeIdentifiers
import NestCore
#if os(iOS)
import WidgetKit
#endif

private struct ExpenseExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText, .json] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

@MainActor
final class ExpenseDemoModel: ObservableObject {
    static let shared = ExpenseDemoModel()
    static let syncLab = ExpenseDemoModel(isLab: true)
    let isLab: Bool
    private let connection: NestExpenseTestConnection?
    private weak var familySession: FamilyBetaSession?
    private let connectedScope: (family: UUID, account: UUID, projectHost: String)?
    var isConnected: Bool { connectedScope != nil }
    var usesJournal: Bool { isLab || isConnected }
    @Published private(set) var sessionEnded = false
    @Published var automaticExchange = false
    init(isLab: Bool = false, connection: NestExpenseTestConnection? = nil) {
        self.isLab = isLab; self.connection = connection
        connectedScope = connection.map { ($0.family, $0.account, $0.projectHost) }
    }
    init(familySession: FamilyBetaSession, family: UUID, account: UUID) {
        self.isLab = false; self.connection = nil; self.familySession = familySession
        connectedScope = (family, account, "hpwdogwajcpoirekmnep.supabase.co")
        automaticExchange = true
    }
    func closeConnection() async {
        sessionEnded = true; automaticExchange = false
        await connection?.close()
        ledger = .init(); journal = nil; ready = false
    }
    @Published private(set) var journal: NestExpenseSyncJournal?
    @Published private(set) var online = true
    @Published private(set) var syncNotice = ""
    private var journalStore: NestExpenseSyncStore?
    private var lab: NestExpenseSyncLab?
    @Published private(set) var ledger = NestExpenseLedger() { didSet { publishWidgetExpenses() } }
    @Published private(set) var ready = false { didSet { publishWidgetExpenses() } }
    @Published private(set) var busy = false
    @Published var error: String?
    #if os(iOS)
    private var expenseWidgetGeneration = UUID()
    #endif
    private func publishWidgetExpenses() {
        #if os(iOS)
        // Demo and sync-lab ledgers must never reach the real widget.
        guard isConnected, familySession != nil else { return }
        let generation = UUID()
        expenseWidgetGeneration = generation
        let shared = UserDefaults(suiteName: WidgetSnapshot.group)
        guard ready, !sessionEnded, familySession?.closed == false, journal?.base != nil else {
            shared?.removeObject(forKey: NestExpenseWidgetSnapshot.key)
            WidgetCenter.shared.reloadTimelines(ofKind: "NestExpenseQuickDemo")
            return
        }
        let current = ledger, day = Self.day()
        Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) {
                try? NestExpenseWidgetSnapshot.make(ledger: current, day: day)
            }.value
            guard let self, !self.sessionEnded, self.familySession?.closed == false,
                  self.expenseWidgetGeneration == generation, let snapshot else { return }
            self.commitExpenseWidget(snapshot)
        }
        #endif
    }
    #if os(iOS)
    private func commitExpenseWidget(_ snapshot: NestExpenseWidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        let shared = UserDefaults(suiteName: WidgetSnapshot.group)
        if let oldData = shared?.data(forKey: NestExpenseWidgetSnapshot.key),
           let old = try? JSONDecoder().decode(NestExpenseWidgetSnapshot.self, from: oldData),
           snapshot.month == old.month, snapshot.totals == old.totals,
           snapshot.created >= old.created, snapshot.created.timeIntervalSince(old.created) < 900 { return }
        shared?.set(data, forKey: NestExpenseWidgetSnapshot.key)
        WidgetCenter.shared.reloadTimelines(ofKind: "NestExpenseQuickDemo")
    }
    #endif
    private var store: NestExpenseStore?
    static let timeZone = TimeZone(identifier: "Europe/Minsk") ?? .current
    static func day(_ date: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year,.month,.day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func date(_ key: String) -> Date {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return Date() }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) ?? Date()
    }
    func categoryName(_ id: String) -> String {
        ledger.categoryOverride(id)?.name ?? ExpenseDemoCategories.name(id)
    }
    func categoryIcon(_ id: String) -> String { ExpenseDemoCategories.icon(id) }
    func categories(includeArchived: Bool = false, selected: String? = nil) -> [(String,String,String)] {
        var ids = ExpenseDemoCategories.items.map { $0.0 }
        var seen = Set(ids)
        for id in (ledger.categoryOverrides ?? []).map(\.id) + ledger.expenses.map(\.category) + ledger.rules.map(\.category) where seen.insert(id).inserted {
            ids.append(id)
        }
        if let selected, seen.insert(selected).inserted { ids.append(selected) }
        return ids.filter { includeArchived || $0 == selected || ledger.categoryOverride($0)?.archived != true }
            .map { ($0, categoryName($0), categoryIcon($0)) }
    }
    func load() async {
        guard !busy, !sessionEnded else { return }
        busy = true; defer { busy = false }
        do {
            if let scope = connectedScope {
                if journalStore == nil {
                    let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                        .appendingPathComponent("NestExpenseWorkspaceV2", isDirectory: true)
                        .appendingPathComponent(scope.projectHost, isDirectory: true)
                    journalStore = try NestExpenseSyncStore(root: dir, family: scope.family, account: scope.account)
                }
                await reloadJournal()
                ready = true; error = nil
                return
            }
            if isLab {
                if journalStore == nil || lab == nil {
                    let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                        .appendingPathComponent("NestExpenseSyncLabV1", isDirectory: true)
                    journalStore = try NestExpenseSyncStore(root: dir.appendingPathComponent("client"), family: NestExpenseSyncLab.family, account: NestExpenseSyncLab.account)
                    lab = try NestExpenseSyncLab(root: dir.appendingPathComponent("server"))
                }
                await reloadJournal()
                ready = true; error = nil
                do { try await catchUpLab() }
                catch { self.error = "Данные загружены. Автоучёт требует проверки." }
                return
            }
            if store == nil {
                let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                store = try NestExpenseStore(root: dir.appendingPathComponent("NestExpenseDemoV1", isDirectory: true))
            }
            guard let store else { return }
            ledger = await store.snapshot()
            _ = try await store.catchUp(through: Self.day())
            ledger = await store.snapshot()
            ready = true; error = nil
        } catch { ready = false; self.error = "Расходы недоступны: " + error.localizedDescription }
    }
    @discardableResult func change(_ operation: (NestExpenseStore) async throws -> Void) async -> Bool {
        guard ready, !busy else { return false }
        busy = true; defer { busy = false }
        do {
            if usesJournal {
                guard !sessionEnded, let journalStore else { return false }
                let before = await journalStore.snapshot()
                guard before.conflict == nil else {
                    error = "Сначала разрешите конфликт версий."; return false
                }
                let editor = try NestExpenseStore(transient: before.local)
                try await operation(editor)
                let changed = await editor.snapshot()
                try await journalStore.replaceLocal(expected: before.local, with: changed)
                await reloadJournal()
                error = nil
                // Catch-up after the user's save has committed. Failure must
                // not make an already saved purchase appear to have failed.
                do { try await catchUpLab() }
                catch { self.error = "Сохранено. Автоучёт требует проверки." }
                syncNotice = "Изменения сохранены локально."
                return true
            }
            guard let store else { return false }
            try await operation(store)
            ledger = await store.snapshot()
            error = nil
            // A save already committed must never be reported as failed on a
            // subsequent catch-up error (otherwise a retry could duplicate it).
            do {
                _ = try await store.catchUp(through: Self.day())
                ledger = await store.snapshot()
            } catch { self.error = "Сохранено. Автоучёт требует проверки." }
            return true
        } catch NestExpenseLedgerError.restoreConflict {
            self.error = "Восстановление заблокировано: в приложении уже есть данные, отличающиеся от резервной копии. Существующие записи не изменены."
            return false
        } catch { self.error = "Не сохранено: " + error.localizedDescription; return false }
    }
    private func reloadJournal() async {
        guard !sessionEnded, let journalStore else { return }
        let snapshot = await journalStore.snapshot()
        guard !sessionEnded else { return }
        journal = snapshot; ledger = snapshot.local
    }
    private func catchUpLab() async throws {
        guard let journalStore else { return }
        let before = await journalStore.snapshot()
        guard before.conflict == nil else { return }
        let editor = try NestExpenseStore(transient: before.local)
        _ = try await editor.catchUp(through: Self.day())
        let caught = await editor.snapshot()
        if caught != before.local { try await journalStore.replaceLocal(expected: before.local, with: caught) }
        await reloadJournal()
    }
    func syncLabNow() async {
        guard usesJournal, ready, !busy, !sessionEnded, let journalStore else { return }
        let transport: any NestExpenseCloudTransport
        if let familySession { transport = familySession }
        else if let connection { transport = connection }
        else if let lab { transport = lab }
        else { return }
        busy = true; defer { busy = false }
        do {
            try await journalStore.sync(using: transport)
            await reloadJournal()
            do { try await catchUpLab() }
            catch { self.error = "Обмен выполнен. Автоучёт требует проверки." }
            if journal?.conflict != nil { syncNotice = "Конфликт. Обе версии сохранены." }
            else if journal?.dirty == true { syncNotice = "Есть изменения для следующей отправки." }
            else { syncNotice = isLab ? "Синхронизировано с имитацией облака." : "Облачная копия подтверждена." }
        } catch NestCloudError.sessionRejected {
            await closeConnection()
            syncNotice = "Сеанс завершён. Войдите снова; локальная очередь сохранена."
        } catch NestCloudError.unauthorized {
            await closeConnection()
            syncNotice = "Доступ изменён. Войдите снова."
        } catch NestExpenseRPCError.unauthorized {
            await closeConnection()
            syncNotice = "Доступ изменён. Войдите снова."
        } catch {
            await reloadJournal()
            if let network = error as? URLError {
                syncNotice = network.code == .notConnectedToInternet ? "Нет связи. Локальные данные сохранены." : "Ответ сервера не получен. Повторите обмен; данные сохранены."
            } else {
                syncNotice = "Обмен не завершён. Локальные данные сохранены: " + error.localizedDescription
            }
        }
    }
    func setLabOnline(_ value: Bool) async {
        guard !busy, let lab else { return }
        busy = true
        online = value
        await lab.setOnline(value)
        busy = false
        if value { await syncLabNow() }
        else { syncNotice = "Без сети. Можно продолжать вносить расходы." }
    }
    func peerAdd() async {
        guard !busy, let lab else { return }
        busy = true; defer { busy = false }
        do { try await lab.peerAdd(day: Self.day()); syncNotice = "Другое устройство добавило 7,77 BYN. Выполните обмен." }
        catch { syncNotice = "Не удалось изменить тестовую серверную копию." }
    }
    func peerEdit(_ id: UUID) async {
        guard !busy, let lab else { return }
        busy = true; defer { busy = false }
        do { try await lab.peerEdit(id: id); syncNotice = "Другое устройство увеличило выбранный расход на 1 единицу исходной валюты. Выполните обмен." }
        catch { syncNotice = "Изменение невозможно: операция отсутствует на сервере или защищена." }
    }
    func dropLabReply() async {
        guard !busy, let lab else { return }
        await lab.dropNextAcknowledgement()
        syncNotice = "Следующая новая отправка будет записана без получения ответа."
    }
    func resolveLab(reviewed: NestExpenseCloudSnapshot, local: NestExpenseLedger, chosen: NestExpenseLedger) async {
        guard !busy, let journalStore else { return }
        busy = true; defer { busy = false }
        do {
            try await journalStore.resolve(reviewed: reviewed, reviewedLocal: local, chosen: chosen)
            await reloadJournal()
            error = nil
            syncNotice = chosen == reviewed.ledger ? "Выбрана серверная версия. Резервная копия сохранена." : "Выбранная версия сохранена локально. Включите связь и выполните синхронизацию."
        } catch { syncNotice = "Выбор не применён. Обе версии сохранены." }
    }
}

enum ExpenseDemoCategories {
    static let items: [(String,String,String)] = [
        ("food","Продукты","basket"),("housing","Жильё и ЖКХ","house"),("transport","Транспорт","car"),
        ("children","Дети","figure.child"),("education","Образование","graduationcap"),
        ("health","Здоровье","cross.case"),("cafe","Кафе","cup.and.saucer"),
        ("clothes","Одежда","tshirt"),("home","Дом и быт","lamp.table"),
        ("leisure","Отдых","sun.max"),("subscriptions","Подписки","repeat"),
        ("travel","Путешествия","airplane"),("care","Уход","sparkles"),
        ("gifts","Подарки","gift"),("other","Прочее","ellipsis")
    ]
    static func name(_ id: String) -> String { items.first { $0.0 == id }?.1 ?? id }
    static func icon(_ id: String) -> String { items.first { $0.0 == id }?.2 ?? "ellipsis" }
    static let owners = ["a":"Алексей","d":"Диана","g":"Общие","all":"Все"]
    static func money(_ minor: Int64, _ currency: String) -> String {
        NestExpenseInput.decimalString(minor).replacingOccurrences(of: ".", with: ",") + " " + currency
    }
}

@MainActor
struct ExpenseDemoScreen: View {
    @StateObject private var model: ExpenseDemoModel
    @Binding private var quickAddRequest: UUID?
    private let quickEntryActive: Bool
    init(quickAddRequest: Binding<UUID?> = .constant(nil), quickEntryActive: Bool = true, model: ExpenseDemoModel? = nil) {
        _model = StateObject(wrappedValue: model ?? ExpenseDemoModel.shared)
        _quickAddRequest = quickAddRequest; self.quickEntryActive = quickEntryActive
    }
    @Environment(\.scenePhase) private var phase
    @State private var page = 0
    @State private var period = 1
    @State private var currency = "BYN"
    @State private var owner = "all"
    @State private var averageMonths = 6
    @State private var ordinaryOnly = false
    @State private var selected = Date()
    @State private var from = Date()
    @State private var through = Date()
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var exportDocument: ExpenseExportDocument?
    @State private var exportType: UTType = .commaSeparatedText
    @State private var exportName = "NEST-expenses"
    @State private var showingExport = false
    @State private var showingImport = false
    @State private var restoreData: Data?
    @State private var restoreCount = 0
    @State private var confirmRestore = false
    @State private var restoreMessage: String?
    @State private var restoreFailed = false
    @State private var exportMessage: String?
    @State private var categoryFilter = "all"
    @State private var showAllOverviewRows = false
    @State private var showAdd = false
    @State private var showRule = false
    @State private var showCategories = false
    @State private var editingRule: NestExpenseRule?
    @State private var showBudget = false
    @State private var showBudgetHistory = false
    @State private var edit: NestExpense?
    @State private var deleting: NestExpense?
    @State private var refund: NestExpense?
    @State private var occurrence: NestExpenseOccurrence?
    @State private var pausing: NestExpenseRule?
    @State private var ending: NestExpenseRule?
    @State private var lastAdded: UUID?
    @State private var showTrash = false
    @State private var showTable = false
    @State private var showCoverage = false
    @State private var coverage = Date()
    private var today: String { ExpenseDemoModel.day() }
    private var month: String { String(today.prefix(7)) }
    private var range: NestExpenseRange? {
        if period == 4 { return try? NestExpenseCalendar.custom(from: ExpenseDemoModel.day(from), through: ExpenseDemoModel.day(through)) }
        return try? NestExpenseCalendar.range([.week,.month,.quarter,.year][period], containing: ExpenseDemoModel.day(selected))
    }
    private var filtered: [NestExpense] {
        model.ledger.active.filter {
            $0.currency == currency && (owner == "all" || owner == $0.owner) && (!ordinaryOnly || !$0.exceptional)
        }
    }
    private var periodRows: [NestExpense] {
        guard let range else { return [] }
        return filtered.filter { range.contains($0.day) }
    }
    private var historyMatches: [NestExpense] {
        periodRows.filter {
            (categoryFilter == "all" || $0.category == categoryFilter) &&
            NestExpenseSearch.matches($0, query: query, categoryName: model.categoryName($0.category))
        }.sorted { $0.day > $1.day }
    }
    private func exportCSV(all: Bool = false) {
        guard model.ready, !model.busy, !showingExport else { return }
        let rows = all ? model.ledger.active : historyMatches
        guard all || range != nil else { return }
        exportType = .commaSeparatedText
        exportName = (all ? "NEST-expenses-all-" : "NEST-expenses-filtered-") + today
        exportDocument = ExpenseExportDocument(data: NestExpenseExport.csv(rows))
        exportMessage = nil
        showingExport = true
    }
    private func exportBackup() {
        do {
            let data = try JSONEncoder().encode(model.ledger.validated())
            exportType = .json
            exportName = "NEST-expenses-backup-" + today
            exportDocument = ExpenseExportDocument(data: data)
            showingExport = true
        } catch { exportMessage = "Не удалось создать резервную копию: " + error.localizedDescription }
    }
    private func consumeQuickAdd() {
        guard quickEntryActive, quickAddRequest != nil, model.ready, !model.busy else { return }
        quickAddRequest = nil
        // Do not interrupt an editor or file picker already being used.
        guard !showAdd, edit == nil, refund == nil, occurrence == nil, pausing == nil,
              !showCoverage, !showRule, editingRule == nil, !showCategories, !showBudget,
              !showingExport, !showingImport, !confirmRestore, deleting == nil, ending == nil else { return }
        page = 0; selected = Date()
        showAdd = true
    }
    private func sum(_ rows: [NestExpense]) -> Int64? {
        try? rows.reduce(Int64(0)) { try NestExpenseMath.add($0, $1.minor) }
    }
    private func money(_ amount: Int64) -> String { ExpenseDemoCategories.money(amount, currency) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(model.isConnected ? "Облачные расходы · семейная база" : model.isLab ? "Лаборатория · имитация облака на этом устройстве" : NestExpensePlatform.demoLabel).font(.caption).foregroundStyle(.secondary)
                if model.usesJournal { ExpenseSyncLabPanel(model: model) }
                else {
                    NavigationLink { ExpenseConnectedGate() } label: {
                        Label("Облачные расходы", systemImage: "icloud")
                    }.buttonStyle(.borderedProminent)
                    NavigationLink { ExpenseDemoScreen(model: ExpenseDemoModel.syncLab) } label: {
                        Label("Проверка синхронизации", systemImage: "arrow.triangle.2.circlepath")
                    }.buttonStyle(.bordered)
                }
                sectionPicker
                if let error = model.error { Text(error).font(.footnote).foregroundStyle(.red) }
                if let exportMessage { Text(exportMessage).font(.footnote).foregroundStyle(.secondary) }
                if !model.ready {
                    Button("Загрузить") { Task { await model.load() } }.disabled(model.busy)
                } else {
                    filters
                    switch page {
                    case 0: overview
                    case 1: calendarPage
                    case 2: history
                    default: regular
                    }
                }
            }.padding(16).nestExpenseContentWidth()
        }
        .background(NestTheme.background)
        .navigationTitle("Расходы").nestExpenseInlineTitle()
        .tint(NestTheme.accent)
        .environment(\.timeZone, ExpenseDemoModel.timeZone)
        .environment(\.locale, Locale(identifier: "ru_RU"))
        .toolbar {
            ToolbarItem(placement: NestExpensePlatform.toolbarPlacement) {
                Button { showAdd = true } label: { Image(systemName: "plus").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Новый расход").disabled(!model.ready || model.busy)
            }
        }
        .fileExporter(isPresented: $showingExport, document: exportDocument, contentType: exportType, defaultFilename: exportName) { result in
            switch result {
            case .success: exportMessage = "Файл сохранён."
            case .failure(let error): exportMessage = "Не удалось сохранить файл: " + error.localizedDescription
            }
        }
        .fileImporter(isPresented: $showingImport, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
                guard size <= 32_000_000 else { throw NestExpenseLedgerError.sizeLimit }
                let data = try Data(contentsOf: url)
                guard data.count <= 32_000_000 else { throw NestExpenseLedgerError.sizeLimit }
                let incoming = try JSONDecoder().decode(NestExpenseLedger.self, from: data).validated()
                restoreData = data; restoreCount = incoming.expenses.count
                confirmRestore = true
            } catch {
                restoreFailed = true
                restoreMessage = "Не удалось прочитать резервную копию: " + error.localizedDescription
            }
        }
        .task {
            await model.load()
            if model.isConnected, model.automaticExchange { await model.syncLabNow() }
            consumeQuickAdd()
        }
        .task(id: model.automaticExchange) {
            guard model.isConnected, model.automaticExchange else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
                guard !Task.isCancelled else { return }
                if phase == .active, quickEntryActive, !showAdd, edit == nil, refund == nil, occurrence == nil, pausing == nil,
                   !showCoverage, !showRule, editingRule == nil, !showCategories, !showBudget,
                   !showingExport, !showingImport, !confirmRestore, deleting == nil, ending == nil,
                   model.journal?.conflict == nil {
                    await model.syncLabNow()
                }
            }
        }
        .onChange(of: quickAddRequest) { _, _ in consumeQuickAdd() }
        .onChange(of: quickEntryActive) { _, active in if active { consumeQuickAdd() } }
        .onChange(of: model.ready) { _, _ in consumeQuickAdd() }
        .onChange(of: model.busy) { _, busy in if !busy { consumeQuickAdd() } }
        .onChange(of: phase) { _, next in if next == .active { Task { await model.load() } } }
        .sheet(isPresented: $showAdd) {
            ExpenseDemoEditor(model: model, defaultCurrency: currency, defaultOwner: owner == "all" ? "g" : owner,
                              defaultDate: page == 1 ? min(selected, Date()) : Date(), onAdded: { lastAdded = $0 })
        }
        .sheet(item: $edit) { item in
            ExpenseDemoEditor(model: model, defaultCurrency: item.currency, defaultOwner: item.owner,
                              defaultDate: ExpenseDemoModel.date(item.day), existing: item)
        }
        .sheet(item: $refund) { ExpenseRefundEditor(model: model, original: $0) }
        .sheet(item: $occurrence) { ExpenseOccurrenceEditor(model: model, event: $0) }
        .sheet(item: $pausing) { ExpensePauseEditor(model: model, rule: $0) }
        .sheet(isPresented: $showCoverage) {
            NavigationStack {
                Form {
                    DatePicker("Полный учёт ведётся с", selection: $coverage, in: ...Date(), displayedComponents: .date)
                    Text("Укажите дату, начиная с которой учтены все расходы семьи. Неполные месяцы не участвуют в среднем.").font(.caption)
                    Button("Сохранить") {
                        Task { if await model.change({ try await $0.setCoverageStart(ExpenseDemoModel.day(coverage)) }) { showCoverage = false } }
                    }.disabled(model.busy)
                    Button("Не указано", role: .destructive) {
                        Task { if await model.change({ try await $0.setCoverageStart(nil) }) { showCoverage = false } }
                    }.disabled(model.busy)
                }.scrollContentBackground(.hidden).background(NestTheme.background)
                    .navigationTitle("Начало учёта")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showCoverage = false } } }
            }.environment(\.timeZone, ExpenseDemoModel.timeZone).nestExpenseSheetSize()
        }
        .sheet(isPresented: $showRule) { ExpenseDemoRuleEditor(model: model, currency: currency) }
        .sheet(item: $editingRule) { ExpenseDemoRuleEditor(model: model, currency: $0.currency, existing: $0) }
        .sheet(isPresented: $showCategories) { ExpenseCategoryManager(model: model) }
        .sheet(isPresented: $showBudget) { ExpenseDemoBudgetEditor(model: model, currency: currency, month: month) }
        .alert(ending != nil ? "Завершить регулярный расход?" : "Переместить расход в корзину?",
               isPresented: Binding(get: { ending != nil || deleting != nil }, set: { if !$0 { ending = nil; deleting = nil } })) {
            if let rule = ending {
                Button("Завершить", role: .destructive) { Task { await model.change { try await $0.endRule(rule.id, on: today) } } }
            } else if let row = deleting {
                Button("В корзину", role: .destructive) { Task { await model.change { try await $0.setDeleted(row.id, true) } } }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            if let rule = ending { Text(rule.title + " · будущие платежи будут прекращены после сегодняшнего дня.") }
            else if let row = deleting { Text(row.note.isEmpty ? model.categoryName(row.category) : row.note) }
        }
    }
    private var sectionPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Раздел расходов").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                sectionButton("Обзор", icon: "chart.pie", value: 0)
                sectionButton("Календарь", icon: "calendar", value: 1)
                sectionButton("История", icon: "list.bullet.rectangle", value: 2)
                sectionButton("Платежи", icon: "repeat", value: 3)
            }
        }
    }
    private func sectionButton(_ title: String, icon: String, value: Int) -> some View {
        Button { page = value } label: {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(page == value ? NestTheme.accent : Color.primary)
                .background(page == value ? NestTheme.inset : NestTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(page == value ? NestTheme.accent : Color.clear, lineWidth: 1.5))
        }.buttonStyle(.plain)
            .accessibilityAddTraits(page == value ? .isSelected : [])
    }
    private var filters: some View {
        card {
            Label("Чьи расходы", systemImage: "person.2").font(.subheadline.weight(.semibold))
            HStack(spacing: 4) {
                ForEach(["all","a","d","g"], id: \.self) { key in
                    Button { owner = key } label: {
                        Text(ExpenseDemoCategories.owners[key] ?? key)
                            .font(.subheadline.weight(owner == key ? .bold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(owner == key ? NestTheme.inset : Color.clear, in: Capsule())
                            .foregroundStyle(owner == key ? NestTheme.accent : Color.primary)
                            .overlay(Capsule().strokeBorder(owner == key ? NestTheme.accent : Color.clear, lineWidth: 1))
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(owner == key ? .isSelected : [])
                }
            }
            HStack {
                Label("Валюта", systemImage: "banknote")
                Spacer()
                Picker("Валюта", selection: $currency) {
                    ForEach(NestExpenseInput.currencies, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
            }.font(.subheadline)
            if page != 3 { Toggle("Без крупных разовых", isOn: $ordinaryOnly).font(.subheadline) }
            Button("Настроить категории", systemImage: "tag") { showCategories = true }
                .font(.subheadline).disabled(!model.ready || model.busy)
        }
    }
    private var periodPicker: some View {
        card {
            HStack {
                Label("Период", systemImage: "calendar").font(.subheadline.weight(.semibold))
                Spacer()
                Picker("Период", selection: $period) {
                    ForEach(Array(["Неделя","Месяц","Квартал","Год","Свой период"].enumerated()), id: \.offset) { index, title in Text(title).tag(index) }
                }.pickerStyle(.menu).font(.body.weight(.semibold))
            }.frame(minHeight: 44)
            if period == 4 {
                DatePicker("С", selection: $from, displayedComponents: .date)
                DatePicker("По", selection: $through, displayedComponents: .date)
            } else {
                DatePicker("Дата периода", selection: $selected, displayedComponents: .date)
            }
            if let range { Text(displayRange(range)).font(.caption).foregroundStyle(.secondary) }
            else { Text("Проверьте даты периода").font(.caption).foregroundStyle(.red) }
        }
    }
    private func displayRange(_ range: NestExpenseRange) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ExpenseDemoModel.timeZone
        let start = ExpenseDemoModel.date(range.start)
        let end = calendar.date(byAdding: .day, value: -1, to: ExpenseDemoModel.date(range.endExclusive)) ?? start
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = ExpenseDemoModel.timeZone
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter.string(from: start) + " — " + formatter.string(from: end)
    }
    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            periodPicker
            card {
                Text("Учтённые расходы").font(.subheadline).foregroundStyle(.secondary)
                if let total = sum(periodRows), range != nil {
                    Text(money(total)).font(.largeTitle.bold()).monospacedDigit()
                    Text("За вычетом возвратов").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text("Покупки"); Spacer()
                        Text(sum(periodRows.filter { $0.minor > 0 }).map(money) ?? "Ошибка").monospacedDigit()
                    }.font(.subheadline)
                    HStack {
                        Text("Возвраты"); Spacer()
                        Text(sum(periodRows.filter { $0.minor < 0 }).map(money) ?? "Ошибка").monospacedDigit()
                    }.font(.subheadline)
                } else { Text("Недоступно") }
                Button("Добавить расход", systemImage: "plus") { showAdd = true }.buttonStyle(.borderedProminent).disabled(model.busy)
                if let id = lastAdded, model.ledger.active.contains(where: { $0.id == id }) {
                    Button("Отменить последний расход") {
                        Task { if await model.change({ try await $0.setDeleted(id, true) }) { lastAdded = nil } }
                    }.font(.caption)
                }
            }
            card {
                Text("Операции за выбранный период").font(.headline)
                let rows = periodRows.sorted { $0.day > $1.day }
                if rows.isEmpty { Text("Пока нет расходов").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(Array(rows.prefix(showAllOverviewRows ? rows.count : 5))) { row in
                    operationRow(row)
                }
                if rows.count > 5 {
                    Button(showAllOverviewRows ? "Свернуть" : "Показать все (\(rows.count))") {
                        showAllOverviewRows.toggle()
                    }.font(.subheadline.weight(.medium))
                }
            }
            analysisCard
            favoriteCard
            averageCard
            budgetCard
            card {
                Text("По категориям").font(.headline)
                let groups = Dictionary(grouping: periodRows, by: \.category)
                if groups.isEmpty { Text("Пока нет расходов").font(.caption).foregroundStyle(.secondary) }
                ForEach(groups.keys.sorted(), id: \.self) { key in
                    HStack {
                        Label(model.categoryName(key), systemImage: model.categoryIcon(key))
                        Spacer()
                        Text(sum(groups[key] ?? []).map(money) ?? "Ошибка").monospacedDigit()
                    }.font(.subheadline)
                }
            }
        }
    }
    private var analysisCard: some View {
        card {
            Text("Динамика и структура").font(.headline)
            if let range {
                let groups = Dictionary(grouping: periodRows.filter { $0.minor > 0 }, by: \.category)
                let totals = groups.compactMap { key, rows in sum(rows).map { (key, $0) } }.sorted { $0.1 > $1.1 }
                let maxAmount = totals.first?.1 ?? 0
                if totals.isEmpty { Text("Нет покупок за период").font(.caption).foregroundStyle(.secondary) }
                else {
                    Text("Покупки по категориям · без возвратов").font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(totals.prefix(6).enumerated()), id: \.offset) { entry in
                        let item = entry.element
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(model.categoryName(item.0)); Spacer(); Text(money(item.1)).monospacedDigit()
                            }.font(.subheadline)
                            GeometryReader { geometry in
                                Capsule().fill(NestTheme.accent).frame(width: geometry.size.width * CGFloat(Double(item.1) / Double(max(1, maxAmount))))
                            }.frame(height: 6)
                        }
                    }
                }
                if let previous = previousRange(range), let currentTotal = sum(periodRows),
                   let previousTotal = sum(filtered.filter { previous.contains($0.day) }) {
                    Divider()
                    Text("Чистые расходы · сравнение периодов").font(.subheadline.weight(.medium))
                    Text(displayRange(previous)).font(.caption).foregroundStyle(.secondary)
                    HStack { Text("Предыдущий"); Spacer(); Text(money(previousTotal)).monospacedDigit() }.font(.subheadline)
                    HStack { Text("Выбранный"); Spacer(); Text(money(currentTotal)).monospacedDigit() }.font(.subheadline)
                    let (difference, overflow) = currentTotal.subtractingReportingOverflow(previousTotal)
                    if !overflow {
                        HStack { Text("Разница"); Spacer(); Text(money(difference)).monospacedDigit() }.font(.subheadline.bold())
                    }
                    if (model.ledger.coverageStart ?? "9999-12-31") > previous.start {
                        Text("История предыдущего периода может быть неполной.").font(.caption).foregroundStyle(.secondary)
                    }
                    if range.endExclusive > today {
                        Text("Выбранный период может быть ещё не завершён.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
    private func previousRange(_ range: NestExpenseRange) -> NestExpenseRange? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ExpenseDemoModel.timeZone
        let start = ExpenseDemoModel.date(range.start)
        guard let preceding = calendar.date(byAdding: .day, value: -1, to: start) else { return nil }
        if period < 4 { return try? NestExpenseCalendar.range([.week,.month,.quarter,.year][period], containing: ExpenseDemoModel.day(preceding)) }
        let days = calendar.dateComponents([.day], from: start, to: ExpenseDemoModel.date(range.endExclusive)).day ?? 0
        guard days > 0, let earlier = calendar.date(byAdding: .day, value: -days, to: start) else { return nil }
        return try? NestExpenseCalendar.custom(from: ExpenseDemoModel.day(earlier), through: ExpenseDemoModel.day(preceding))
    }
    @ViewBuilder private var favoriteCard: some View {
        let favorites = model.ledger.favorites.filter { $0.currency == currency && (owner == "all" || $0.owner == owner) }
        if !favorites.isEmpty {
            card {
                Text("Избранное · быстро добавить").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(favorites) { row in
                            Button {
                                Task {
                                    var created: UUID?
                                    let ok = await model.change { created = try await $0.repeatFavorite(row.id, day: today) }
                                    if ok { lastAdded = created }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.note.isEmpty ? model.categoryName(row.category) : row.note).font(.caption).lineLimit(1)
                                    Text(money(row.minor)).font(.subheadline.bold()).monospacedDigit()
                                }.padding(9).background(NestTheme.inset, in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).disabled(model.busy)
                        }
                    }
                }
            }
        }
    }
    private var averageCard: some View {
        card {
            HStack {
                Text("Среднее в месяц").font(.headline)
                Spacer()
                Picker("Месяцев", selection: $averageMonths) {
                    ForEach([3,6,12], id: \.self) { Text("\($0) мес.").tag($0) }
                }.pickerStyle(.menu)
            }
            if let mean = try? NestExpenseMath.monthlyAverage(model.ledger.active, count: averageMonths, today: today,
                    coverageStart: model.ledger.coverageStart, owner: owner, includeExceptional: !ordinaryOnly) {
                let amount = NSDecimalNumber(decimal: (mean[currency] ?? 0) / 100)
                Text(amount.doubleValue.formatted(.number.precision(.fractionLength(2))) + " " + currency).font(.title2.bold())
            } else {
                Text("Недостаточно подтверждённой истории полных месяцев").font(.caption).foregroundStyle(.secondary)
            }
            Text("Текущий неполный месяц исключён").font(.caption).foregroundStyle(.secondary)
            Button("Начало учёта" + (model.ledger.coverageStart.map { ": " + $0 } ?? "")) {
                coverage = model.ledger.coverageStart.map { ExpenseDemoModel.date($0) } ?? Date()
                showCoverage = true
            }.font(.caption)
        }
    }
    private var budgetCard: some View {
        card {
            HStack {
                Text("Семейный бюджет · этот месяц").font(.headline)
                Spacer()
                Button { showBudget = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Настроить бюджет")
            }
            if let limit = model.ledger.budget(month: month, currency: currency),
               let status = try? model.ledger.budgetStatus(month: month, currency: currency) {
                Text("Свободно с учётом обязательств").font(.caption).foregroundStyle(.secondary)
                Text(money(status.free)).font(.title.bold()).foregroundStyle(status.free < 0 ? Color.red : NestTheme.accent)
                Text("Остаток лимита: " + money(status.remaining) + " из " + money(limit)).font(.caption)
                Text("Бюджет учитывает всех членов семьи и крупные расходы. Не зависит от фильтров.").font(.caption).foregroundStyle(.secondary)
            } else {
                Button("Установить лимит") { showBudget = true }.font(.subheadline)
            }
            DisclosureGroup("История лимитов", isExpanded: $showBudgetHistory) {
                let revisions = model.ledger.budgets.filter { $0.currency == currency }
                    .sorted { ($0.month ?? $0.effectiveFrom ?? "") > ($1.month ?? $1.effectiveFrom ?? "") }
                if revisions.isEmpty { Text("Лимиты ещё не настроены").font(.caption).foregroundStyle(.secondary) }
                ForEach(Array(revisions.enumerated()), id: \.offset) { entry in
                    let item = entry.element
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item.month.map { "Только " + $0 } ?? item.effectiveFrom.map { "С " + $0 } ?? "Прежний базовый лимит")
                                .font(.subheadline)
                            Text(item.month == nil ? "По умолчанию" : "Месячное исключение").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(item.limit.map(money) ?? "Отключён").font(.subheadline).monospacedDigit()
                    }.padding(.vertical, 4)
                }
                Text("Новые базовые лимиты не меняют прошлые месяцы. Индивидуальные месячные настройки имеют приоритет.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var plannedForCalendar: [NestExpenseOccurrence] {
        guard let month = try? NestExpenseCalendar.range(.month, containing: ExpenseDemoModel.day(selected)),
              let events = try? model.ledger.pending(in: month) else { return [] }
        return events.filter { $0.rule.currency == currency && (owner == "all" || $0.rule.owner == owner) }
    }
    private var calendarPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                ExpenseMonthGrid(selected: $selected, rows: filtered,
                                 planned: plannedForCalendar, currency: currency)
                let key = ExpenseDemoModel.day(selected)
                Text("За день: " + (sum(filtered.filter { $0.day == key }).map(money) ?? "Ошибка")).font(.headline)
                ForEach(filtered.filter { $0.day == key }) { row in operationRow(row) }
                if let range = try? NestExpenseCalendar.custom(from: key, through: key),
                   let pending = try? model.ledger.pending(in: range) {
                    ForEach(pending.filter { $0.rule.currency == currency && (owner == "all" || $0.rule.owner == owner) }) { event in
                        Text("План: " + event.rule.title + " · " + money(event.rule.minor)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let monthRange = try? NestExpenseCalendar.range(.month, containing: ExpenseDemoModel.day(selected)) {
                card {
                    Text("Суммы по дням месяца").font(.headline)
                    let grouped = Dictionary(grouping: filtered.filter { monthRange.contains($0.day) }, by: \.day)
                    ForEach(grouped.keys.sorted(), id: \.self) { key in
                        Button { selected = ExpenseDemoModel.date(key) } label: {
                            HStack { Text(key); Spacer(); Text(sum(grouped[key] ?? []).map(money) ?? "Ошибка").monospacedDigit() }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            periodPicker
            card {
                Label("Поиск и фильтры", systemImage: "line.3.horizontal.decrease.circle").font(.headline)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Название, сумма, категория", text: $query)
                        .focused($searchFocused).nestExpenseSearchSubmit()
                        .onSubmit { searchFocused = false }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").frame(minWidth: 44, minHeight: 44) }
                            .accessibilityLabel("Очистить поиск")
                    }
                }.frame(minHeight: 44)
                Button("Найти", systemImage: "magnifyingglass") { searchFocused = false }
                    .buttonStyle(.bordered).frame(minHeight: 44)
                HStack {
                    Text("Категория")
                    Spacer()
                    Picker("Категория", selection: $categoryFilter) {
                        Text("Все").tag("all")
                        ForEach(model.categories(includeArchived: true).map { $0.0 }, id: \.self) { key in Text(model.categoryName(key)).tag(key) }
                    }.pickerStyle(.menu)
                }
                if !query.isEmpty || categoryFilter != "all" {
                    Button("Сбросить поиск и категорию") { query = ""; categoryFilter = "all" }
                }
            }
            DisclosureGroup("Таблица по категориям", isExpanded: $showTable) {
                categoryTable
            }.padding(12).background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            let matches = historyMatches
            Text("Найдено операций: \(matches.count)").font(.caption).foregroundStyle(.secondary)
            if matches.isEmpty { Text("Нет операций").foregroundStyle(.secondary) }
            ForEach(matches) { operationRow($0) }
            card {
                Label("Экспорт и резервная копия", systemImage: "square.and.arrow.up").font(.headline)
                Button("Экспорт по фильтрам · CSV (\(matches.count))") { exportCSV() }
                    .disabled(range == nil || model.busy || showingExport)
                Text("Учитывает выбранный период, валюту, члена семьи, категорию и поиск.").font(.caption).foregroundStyle(.secondary)
                if range == nil {
                    Text("Проверьте даты периода или выберите экспорт всех операций.").font(.caption).foregroundStyle(.orange)
                } else if matches.isEmpty {
                    Text("По текущим фильтрам нет операций. CSV будет содержать только заголовки.").font(.caption).foregroundStyle(.secondary)
                }
                Button("Экспорт всех операций · CSV (\(model.ledger.active.count))") { exportCSV(all: true) }
                    .disabled(model.busy || showingExport)
                Text("Все даты, валюты и члены семьи, независимо от фильтров. Без корзины и будущих платежей. Подходит для Excel и Numbers.").font(.caption).foregroundStyle(.secondary)
                Button("Сохранить полную копию расходов (JSON)") { exportBackup() }.disabled(model.busy)
                Text("Все локальные расходы, платежи, бюджеты и корзина.").font(.caption).foregroundStyle(.secondary)
                Button("Восстановить из JSON") {
                    restoreMessage = nil; restoreData = nil; restoreFailed = false
                    showingImport = true
                }.disabled(model.busy)
                Text("Только в пустую базу или из полностью совпадающей копии. Существующие записи не перезаписываются.").font(.caption).foregroundStyle(.secondary)
                if let restoreMessage {
                    Label(restoreMessage, systemImage: restoreFailed ? "exclamationmark.shield" : "checkmark.circle")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(restoreFailed ? Color.orange : NestTheme.accent)
                        .nestExpenseStatusAccessibility()
                }
                Color.clear.frame(height: 0)
                .alert("Восстановить копию?", isPresented: $confirmRestore) {
                    Button("Восстановить") {
                        guard let data = restoreData else { return }
                        restoreData = nil
                        Task {
                            if await model.change({ try await $0.restoreEmpty(data) }) {
                                restoreFailed = false
                                restoreMessage = "Копия принята. Существующие записи не перезаписаны."
                            } else {
                                restoreFailed = true
                                restoreMessage = model.error ?? "Восстановление не выполнено. Попробуйте снова."
                                model.error = nil
                            }
                        }
                    }
                    Button("Отмена", role: .cancel) { restoreData = nil }
                } message: { Text("Операций в копии: \(restoreCount). Записи не будут объединяться с существующей базой.") }
            }
            DisclosureGroup("Корзина", isExpanded: $showTrash) {
                ForEach(model.ledger.expenses.filter { model.ledger.deleted.contains($0.id) }) { row in
                    HStack {
                        Text(row.note.isEmpty ? model.categoryName(row.category) : row.note)
                        Spacer()
                        Button("Вернуть") { Task { await model.change { try await $0.setDeleted(row.id, false) } } }.disabled(model.busy)
                    }.font(.subheadline)
                }
            }.padding(12).background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        }
    }
    private var categoryTable: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Выбранный период · " + currency).font(.subheadline.weight(.medium))
            if let range {
                Text(displayRange(range)).font(.caption).foregroundStyle(.secondary)
                let rows = periodRows
                let months = tableMonths(range)
                if rows.isEmpty { Text("Нет расходов за этот период").font(.subheadline).foregroundStyle(.secondary) }
                if months.isEmpty { Text("Сводка за весь период").font(.caption).foregroundStyle(.secondary) }
                else { Text("Помесячно · прокрутите таблицу вправо").font(.caption).foregroundStyle(.secondary) }
                ScrollView(.horizontal) {
                    Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("Категория").gridColumnAlignment(.leading)
                            ForEach(months, id: \.self) { Text($0).font(.caption.bold()) }
                            Text("Итого").bold()
                        }
                        Divider()
                        ForEach(Set(rows.map(\.category)).sorted(), id: \.self) { cat in
                            GridRow {
                                Text(model.categoryName(cat)).gridColumnAlignment(.leading)
                                ForEach(months, id: \.self) { m in
                                    Text(sum(rows.filter { $0.category == cat && $0.day.hasPrefix(m) }).map { NestExpenseInput.decimalString($0) } ?? "Ошибка").monospacedDigit()
                                }
                                Text(sum(rows.filter { $0.category == cat }).map { NestExpenseInput.decimalString($0) } ?? "Ошибка").bold().monospacedDigit()
                            }
                        }
                        Divider()
                        GridRow {
                            Text("Итого").bold().gridColumnAlignment(.leading)
                            ForEach(months, id: \.self) { m in
                                Text(sum(rows.filter { $0.day.hasPrefix(m) }).map { NestExpenseInput.decimalString($0) } ?? "Ошибка").bold().monospacedDigit()
                            }
                            Text(sum(rows).map { NestExpenseInput.decimalString($0) } ?? "Ошибка").bold().monospacedDigit()
                        }
                    }.font(.caption)
                }
                if model.ledger.coverageStart == nil || (model.ledger.coverageStart ?? "") > range.start {
                    Text("История может быть неполной. Нули означают отсутствие записей, а не подтверждённое отсутствие расходов.").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func tableMonths(_ range: NestExpenseRange) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ExpenseDemoModel.timeZone
        guard let start = calendar.dateInterval(of: .month, for: ExpenseDemoModel.date(range.start))?.start,
              let last = calendar.date(byAdding: .day, value: -1, to: ExpenseDemoModel.date(range.endExclusive)),
              let finish = calendar.dateInterval(of: .month, for: last)?.start else { return [] }
        let count = (calendar.dateComponents([.month], from: start, to: finish).month ?? 0) + 1
        guard (1...12).contains(count) else { return [] }
        return (0..<count).compactMap { offset in
            calendar.date(byAdding: .month, value: offset, to: start).map { String(ExpenseDemoModel.day($0).prefix(7)) }
        }
    }
    private func operationRow(_ row: NestExpense) -> some View {
        HStack(spacing: 10) {
            Image(systemName: model.categoryIcon(row.category)).foregroundStyle(NestTheme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.note.isEmpty ? model.categoryName(row.category) : row.note).font(.subheadline.weight(.medium))
                Text(row.day + " · " + (ExpenseDemoCategories.owners[row.owner] ?? row.owner) + (row.recurringKey != nil ? " · регулярный" : "") + (row.exceptional ? " · разовый" : "") + (row.refundOf != nil ? " · возврат" : "")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(ExpenseDemoCategories.money(row.minor, row.currency)).font(.subheadline.weight(.medium)).monospacedDigit()
            Menu {
                if row.recurringKey == nil && row.refundOf == nil && !model.ledger.expenses.contains(where: { $0.refundOf == row.id }) {
                    Button("Изменить") { edit = row }
                }
                if row.minor > 0 {
                    Button((model.ledger.favoriteIDs ?? []).contains(row.id) ? "Убрать из избранного" : "В избранное") {
                        let enabled = !(model.ledger.favoriteIDs ?? []).contains(row.id)
                        Task { await model.change { try await $0.setFavorite(row.id, enabled: enabled) } }
                    }
                    Button("Возврат") { refund = row }
                }
                Button("В корзину", role: .destructive) { deleting = row }
            } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44) }
            .disabled(model.busy)
        }.padding(10).background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
    private var regular: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Новый регулярный расход", systemImage: "plus") { showRule = true }.buttonStyle(.borderedProminent).disabled(model.busy)
            card {
                Text("Расписание").font(.headline)
                ForEach(model.ledger.rules.filter { $0.currency == currency && (owner == "all" || $0.owner == owner) }) { rule in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(rule.title).font(.subheadline.weight(.medium)); Spacer(); Text(money(rule.minor))
                            if rule.end == nil || rule.end! > today {
                                Menu {
                                    Button("Изменить будущие платежи") { editingRule = rule }
                                    Button("Пауза") { pausing = rule }
                                    if rule.start <= today { Button("Завершить", role: .destructive) { ending = rule } }
                                } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                                .disabled(model.busy)
                            }
                        }
                        Text("Каждые \(rule.interval) " + (rule.cadence == .days ? "дн." : "мес.") + " · " + (rule.booking == .automatic ? "Автоучёт" : "Подтверждение")).font(.caption).foregroundStyle(.secondary)
                        Text("С " + rule.start + (rule.end.map { " по " + $0 } ?? "")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let start = model.ledger.rules.map(\.start).min(),
               let monthRange = try? NestExpenseCalendar.range(.month, containing: today),
               let range = try? NestExpenseRange(start: min(start, today), endExclusive: monthRange.endExclusive),
               let events = try? model.ledger.pending(in: range) {
                card {
                    Text("Неучтённые до конца месяца").font(.headline)
                    ForEach(events.filter { $0.rule.currency == currency && (owner == "all" || $0.rule.owner == owner) }) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { Text(event.rule.title); Spacer(); Text(money(event.rule.minor)) }.font(.subheadline)
                            Text(event.day).font(.caption).foregroundStyle(.secondary)
                            HStack {
                                if event.day <= today {
                                    Button("Учесть сегодня") {
                                        Task { await model.change { try await $0.confirm(event.id, scheduledDay: event.day, paidDay: today, today: today) } }
                                    }.buttonStyle(.bordered).disabled(model.busy)
                                    Button("Другая сумма") { occurrence = event }.font(.caption).disabled(model.busy)
                                }
                                Button("Пропустить") {
                                    Task { await model.change { try await $0.skip(event.id, day: event.day) } }
                                }.font(.caption).disabled(model.busy)
                            }
                        }
                    }
                }
            }
        }
    }
    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }
}

@MainActor
private struct ExpenseSyncLabPanel: View {
    @ObservedObject var model: ExpenseDemoModel
    @State private var peerTarget: UUID?
    @State private var review = false
    @State private var chosen: NestExpenseLedger?
    @State private var reviewed: NestExpenseCloudSnapshot?
    @State private var reviewedLocal: NestExpenseLedger?
    private var editable: [NestExpense] {
        (model.journal?.base?.ledger.active ?? []).filter { row in
            row.minor > 0 && row.recurringKey == nil && row.refundOf == nil &&
                !(model.journal?.base?.ledger.expenses.contains { $0.refundOf == row.id } ?? false)
        }
    }
    private var status: String {
        guard let journal = model.journal else { return "Загрузка" }
        if journal.conflict != nil { return "Конфликт версий" }
        if journal.pending != nil { return "Ожидается подтверждение записи" }
        if !model.online || journal.dirty { return "Сохранено локально" }
        return journal.base == nil ? "Первый обмен не выполнен" : model.isLab ? "Синхронизировано (тест)" : "Синхронизировано"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(status, systemImage: model.journal?.conflict != nil ? "exclamationmark.triangle" : "arrow.triangle.2.circlepath")
                .font(.headline)
            Text(model.isLab ? "Данные вымышленные. Здесь имитируются два устройства и сервер внутри одного приложения. Реального подключения к Supabase нет." : "Общая семейная база расходов. Демонстрационные записи не импортируются.").font(.caption).foregroundStyle(.secondary)
            if let journal = model.journal {
                Text("Версия облачной копии: \(journal.base.map { String($0.revision) } ?? "не получена") · Локальных операций: \(journal.local.active.count)")
                    .font(.caption.monospacedDigit())
                if model.isLab && journal.base == nil && journal.conflict == nil {
                    Text("Перед имитацией другого устройства сначала нажмите «Синхронизировать» и дождитесь подтверждения исходной версии.").font(.caption).foregroundStyle(.orange)
                }
                if model.isLab {
                    Toggle("Связь с тестовым облаком", isOn: Binding(get: { model.online }, set: { value in
                        Task { await model.setLabOnline(value) }
                    })).disabled(model.busy)
                } else {
                    Toggle("Автообмен при открытом приложении", isOn: $model.automaticExchange)
                        .disabled(model.busy || journal.base == nil || journal.conflict != nil)
                }
                Button("Синхронизировать", systemImage: "arrow.clockwise") {
                    Task { await model.syncLabNow() }
                }.buttonStyle(.borderedProminent).disabled(model.busy || !model.online || journal.conflict != nil)
                if !model.syncNotice.isEmpty { Text(model.syncNotice).font(.caption) }
                if let remote = journal.conflict {
                    Divider()
                    Text("Сравнение версий").font(.headline)
                    Text("Локальная: \(journal.local.active.count) операций. Серверная: \(remote.ledger.active.count) операций, версия \(remote.revision).")
                        .font(.subheadline)
                    let ids = Set(journal.local.expenses.map(\.id)).union(remote.ledger.expenses.map(\.id))
                    let localRows = Dictionary(uniqueKeysWithValues: journal.local.expenses.map { ($0.id, $0) })
                    let remoteRows = Dictionary(uniqueKeysWithValues: remote.ledger.expenses.map { ($0.id, $0) })
                    let differing = ids.sorted { $0.uuidString < $1.uuidString }.filter {
                        localRows[$0] != remoteRows[$0] || journal.local.deleted.contains($0) != remote.ledger.deleted.contains($0)
                    }
                    ForEach(differing, id: \.self) { id in
                        VStack(alignment: .leading, spacing: 4) {
                            Text((localRows[id]?.note ?? remoteRows[id]?.note ?? "").isEmpty ? "Операция" : (localRows[id]?.note ?? remoteRows[id]?.note ?? "")).font(.subheadline.bold())
                            Text("Локально: " + describe(localRows[id], deleted: journal.local.deleted.contains(id)))
                            Text("На сервере: " + describe(remoteRows[id], deleted: remote.ledger.deleted.contains(id)))
                        }.font(.caption)
                    }
                    if journal.base == nil,
                       let merged = try? NestExpenseLedger.merge(base: .init(), local: journal.local, remote: remote.ledger) {
                        Text("Исходная версия неизвестна. Возможен проверенный вариант объединения: \(merged.active.count) активных операций. Проверьте записи выше.").font(.caption)
                        Button("Объединить обе версии", systemImage: "arrow.triangle.merge") {
                            prepare(remote, journal.local, merged)
                        }.buttonStyle(.borderedProminent).disabled(model.busy)
                    }
                    Button("Оставить локальную версию") { prepare(remote, journal.local, journal.local) }.disabled(model.busy)
                    Button("Принять серверную версию") { prepare(remote, journal.local, remote.ledger) }.disabled(model.busy)
                    DisclosureGroup("Полные данные обеих версий") {
                        Text("Локальная версия").font(.caption.bold())
                        Text(json(journal.local)).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                        Text("Серверная версия").font(.caption.bold())
                        Text(json(remote.ledger)).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                    }
                    Text("Выбор относится ко всей базе расходов, включая категории и бюджет. Другая версия будет сохранена в отдельном файле восстановления.").font(.caption).foregroundStyle(.secondary)

                } else if model.isLab {
                    DisclosureGroup("Имитация другого устройства и сбоя") {
                        Button("Добавить расход на другом устройстве (7,77 BYN)") { Task { await model.peerAdd() } }.disabled(model.busy || journal.base == nil)
                        Picker("Расход для изменения", selection: $peerTarget) {
                            Text("Выберите расход").tag(Optional<UUID>.none)
                            ForEach(editable) { row in
                                Text((row.note.isEmpty ? model.categoryName(row.category) : row.note) + " · " + ExpenseDemoCategories.money(row.minor, row.currency))
                                    .tag(Optional(row.id))
                            }
                        }.pickerStyle(.menu).disabled(model.busy)
                        Button("Изменить выбранный расход на другом устройстве") {
                            if let peerTarget { Task { await model.peerEdit(peerTarget) } }
                        }.disabled(model.busy || !editable.contains { $0.id == peerTarget })
                        Button("Потерять ответ следующей отправки") { Task { await model.dropLabReply() } }.disabled(model.busy)
                    }
                }
            }
        }
        .padding(14).background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        .alert("Подтвердить выбор всей версии?", isPresented: $review) {
            Button("Подтвердить") {
                guard let remote = reviewed, let local = reviewedLocal, let chosen else { return }
                Task { await model.resolveLab(reviewed: remote, local: local, chosen: chosen) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Обе исходные версии будут сохранены в резервной копии. Выбор применяется ко всей базе расходов.") }
    }
    private func prepare(_ remote: NestExpenseCloudSnapshot, _ local: NestExpenseLedger, _ selection: NestExpenseLedger) {
        reviewed = remote; reviewedLocal = local; chosen = selection; review = true
    }
    private func describe(_ row: NestExpense?, deleted: Bool) -> String {
        guard let row else { return "Нет записи" }
        return row.day + " · " + ExpenseDemoCategories.money(row.minor, row.currency) + " · " + row.category + " · " + row.owner + (deleted ? " · в корзине" : "")
    }
    private func json(_ ledger: NestExpenseLedger) -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(ledger) else { return "Не удалось показать данные" }
        return String(decoding: data, as: UTF8.self)
    }
}


/// Shared sign-in for Mac and iPhone. The existing family account is used.
@MainActor
struct ExpenseConnectedGate: View {
    @State private var email = ""
    @State private var password = ""
    @State private var model: ExpenseDemoModel?
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        Group {
            if let model {
                ExpenseConnectedWorkspace(model: model, signOut: {
                    Task { await model.closeConnection(); self.model = nil }
                })
            } else {
                Form {
                    Section("Облачные расходы NEST") {
                        Text("Войдите под существующим семейным аккаунтом. Расходы будут общими на Mac и iPhone. Старые демонстрационные записи не переносятся.").font(.footnote)
                        TextField("Email", text: $email)
                        SecureField("Пароль", text: $password)
                        Button("Войти") { connect() }
                            .disabled(busy || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                        if busy { ProgressView() }
                        if let error { Text(error).foregroundStyle(.red).font(.caption) }
                    }
                }.navigationTitle("Облачные расходы")
            }
        }
    }
    private func connect() {
        let secret = password
        password = ""; busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                let connection = try await NestExpenseTestConnection.connect(
                    project: "https://hpwdogwajcpoirekmnep.supabase.co",
                    publicKey: "sb_publishable_qtMC2CVMVtwSKCcNj1IeZA_CuLflDeF",
                    email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: secret)
                let next = ExpenseDemoModel(connection: connection)
                await next.load()
                guard next.ready else {
                    error = next.error ?? "Не удалось открыть локальную базу."
                    await next.closeConnection(); return
                }
                await next.syncLabNow()
                guard !next.sessionEnded else { error = next.syncNotice; return }
                next.automaticExchange = next.journal?.base != nil && next.journal?.conflict == nil
                model = next
            } catch { self.error = "Не удалось подключить расходы: " + error.localizedDescription }
        }
    }
}
@MainActor
private struct ExpenseConnectedWorkspace: View {
    @ObservedObject var model: ExpenseDemoModel
    let signOut: () -> Void
    var body: some View {
        Group {
            if model.sessionEnded {
                VStack(spacing: 14) {
                    Text("Сеанс завершён").font(.headline)
                    Text(model.syncNotice)
                    Button("Войти снова", action: signOut)
                }.padding()
            } else {
                ExpenseDemoScreen(model: model)
                    .toolbar {
                        ToolbarItem(placement: .automatic) {
                            Button("Выйти", action: signOut).disabled(model.busy)
                        }
                    }
            }
        }
    }
}

#endif

