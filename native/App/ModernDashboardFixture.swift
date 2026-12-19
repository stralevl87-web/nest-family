#if DEBUG || NEST_FAMILY
import SwiftUI
import UIKit
import NestCore
import WidgetKit

/// Isolated UI prototype. No cloud, credentials or notifications.
/// DEBUG shared workspace, isolated from all real accounts.
@MainActor
struct ModernDashboardFixture: View {
    let family: FamilyBetaSession?
    let exit: (() -> Void)?
    @Binding private var quickExpenseRequest: UUID?
    @Binding private var widgetOwner: String?
    @Binding private var widgetRequest: NestFamilyWidgetRequest?
    @State private var widgetLocation: NestSpaceLocation?
    @State private var widgetFolderID: String?
    @State private var widgetQuick = false
    @State private var widgetFolderChooser = false
    @State private var widgetPhotos = false
    @State private var openFoldersAfterPhotos = false
    @State private var spaceAfterChooser: NestFamilySpace?
    @State private var creationDraftKey = "new-task-event"
    @State private var initialCreationKind = "task"
    init(family: FamilyBetaSession? = nil, exit: (() -> Void)? = nil, quickExpenseRequest: Binding<UUID?> = .constant(nil), widgetOwner: Binding<String?> = .constant(nil), widgetRequest: Binding<NestFamilyWidgetRequest?> = .constant(nil)) {
        self.family = family; self.exit = exit; _quickExpenseRequest = quickExpenseRequest; _widgetOwner = widgetOwner; _widgetRequest = widgetRequest
    }
    @State private var syncCadence = NestSyncCadence()
    @State private var syncing = false
    @State private var online = true
    @State private var familyStatus = ""
    @State private var pending = 0
    @State private var conflict: NestStoredConflict?
    @State private var showConflict = false
    @State private var rows: [NestVisibleRecord] = []
    @State private var owner = "all"
    @State private var selectedDate = Date()
    @State private var tab = 0
    @State private var showCompleted = false
    @State private var busy = false
    @State private var error: String?
    @State private var editing: NestVisibleRecord?
    @State private var creating = false
    @State private var creatingUndated = false
    @State private var extrasRecord: NestVisibleRecord?
    @State private var deleting: NestVisibleRecord?
    @State private var listEditing: NestVisibleRecord?
    @State private var paneSpace: NestFamilySpace?
    @State private var selectedSpace: NestFamilySpace?
    @AppStorage("nest.modern.fixture.appearance") private var appearance = 0
    @State private var ready = false
    @State private var selectedInitialFilter = false
    @Environment(\.scenePhase) private var scenePhase

    private let accent = NestTheme.accent
    private var owners: [String] {
        let basic = ["all", "a", "d", "g"]
        if let family, family.personalFilter != "all" { return [family.personalFilter] + basic }
        return basic
    }
    private let names = ["all": "Все", "a": "Алексей", "d": "Диана", "g": "Общие", "a+g": "Мои + общ.", "d+g": "Мои + общ."]
    private var day: String { NestCalendar.key(selectedDate) }
    private var agenda: [NestOccurrence] {
        NestCalendar.agenda(rows.map { $0.record.row }, day: day, owner: owner)
    }
    private var tasks: [NestOccurrence] { agenda.filter { $0.row.data.type == "task" } }
    private var events: [NestOccurrence] { agenda.filter { $0.row.data.type == "event" } }
    private var done: Int { tasks.filter(\.completed).count }
    private var undated: [NestVisibleRecord] {
        rows.filter {
            let item = $0.record.row.data
            return item.type == "task" && item.deleted != true &&
                (item.date ?? "").isEmpty && NestCalendar.matchesOwner(item.group, filter: owner)
        }.sorted { NestCalendar.precedes($0.record.row, completed: $0.record.row.data.done == true, $1.record.row, otherCompleted: $1.record.row.data.done == true) }
    }

    var body: some View {
        adaptiveDashboard
        .tint(accent)
        .environment(\.locale, Locale(identifier: "ru_RU"))
        .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
        .task {
            await load()
            guard family != nil else { return }
            while !Task.isCancelled {
                await autoSyncTick()
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                syncCadence.wake()
                if !ready { Task { await load() } }
            }
        }
        .onChange(of: quickExpenseRequest, initial: true) { _, request in
            if request != nil { paneSpace = nil; tab = 5 }
        }
        .onChange(of: widgetOwner, initial: true) { _, value in
            if let value, owners.contains(value) { paneSpace = nil; selectedInitialFilter = true; owner = value; selectedDate = Date(); tab = 0; widgetOwner = nil }
        }
        .onChange(of: widgetRequest, initial: true) { _, _ in consumeWidgetRequest() }
        .onChange(of: ready) { _, _ in consumeWidgetRequest() }
        .confirmationDialog("Быстрые действия", isPresented: $widgetQuick, titleVisibility: .visible) {
            Button("Задача") { openWidgetRoute(.task) }
            Button("Событие") { openWidgetRoute(.event) }
            Button("Расход") { quickExpenseRequest = UUID() }
            Button("Фото и документы") { openWidgetRoute(.photos) }
            Button("Отмена", role: .cancel) {}
        }
        .sheet(isPresented: $widgetFolderChooser, onDismiss: {
            if let space = spaceAfterChooser, family?.closed == false {
                widgetLocation = nil; widgetFolderID = nil; selectedSpace = space
            }
            spaceAfterChooser = nil
        }) {
            NavigationStack {
                List(NestFamilySpaces.spaces) { space in
                    Button {
                        spaceAfterChooser = space
                        widgetFolderChooser = false
                    } label: { Label(space.title, systemImage: space.icon) }
                }.navigationTitle("Семейные папки")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { widgetFolderChooser = false } } }
            }
        }
        .sheet(isPresented: $widgetPhotos, onDismiss: {
            if openFoldersAfterPhotos, family?.closed == false { widgetFolderChooser = true }
            openFoldersAfterPhotos = false
        }) {
            if let family {
                WidgetFileDestinationPicker(rows: rows, family: family) {
                    openFoldersAfterPhotos = true
                    widgetPhotos = false
                }
            }
        }
        .onOpenURL { url in
            if family != nil, let group = NestWidgetRoute.owner(from: url) {
                selectedInitialFilter = true; owner = group; selectedDate = Date(); tab = 0; return
            }
            guard family == nil, url.scheme == "nest-family", url.host == "demo",
                  url.query == nil, url.fragment == nil, url.user == nil,
                  url.password == nil, url.port == nil,
                  owners.contains(String(url.path.dropFirst())),
                  url.path == "/" + String(url.path.dropFirst()) else { return }
            owner = String(url.path.dropFirst())
            selectedDate = Date()
            tab = 0
        }
        .alert(deleting?.record.row.data.isRecurring == true ? "Переместить всю повторяющуюся серию в корзину?" : "Переместить в корзину?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { record in
            Button("В корзину", role: .destructive) {
                Task {
                    do { try await setDeleted(record, deleted: true) }
                    catch { self.error = error.localizedDescription }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { record in Text(record.record.row.data.title) }
        .sheet(item: $editing) { record in
            ExpandedFixtureEditor(record: record, defaultOwner: ["a+g","d+g"].contains(owner) ? String(owner.prefix(1)) : owner, defaultDate: day, draftStore: family?.drafts) { type, fields, id in
                try await save(record, type: type, fields: fields, id: id)
            }
        }
        .sheet(item: $selectedSpace, onDismiss: { widgetLocation = nil; widgetFolderID = nil }) { space in
            spaceView(space)
        }
        .sheet(item: $listEditing) { record in
            FixtureRenameView(initial: record.record.row.data.title) { title in
                try await updateList(record, title, nil)
            }
        }
        .sheet(item: $extrasRecord) { record in
            FixtureExtrasEditor(record: record) { extras in
                try await saveExtras(record, extras: extras)
            }
        }
        .sheet(isPresented: $creating) {
            ExpandedFixtureEditor(record: nil, defaultOwner: ["a+g","d+g"].contains(owner) ? String(owner.prefix(1)) : owner, defaultDate: creatingUndated ? "" : day, draftStore: family?.drafts, initialKind: initialCreationKind, creationKey: creationDraftKey) { type, fields, id in
                try await save(nil, type: type, fields: fields, id: id)
            }
        }
    }

    @AppStorage("nest.ipad.sidebar.collapsed") private var collapsed = false
    @Environment(\.dynamicTypeSize) private var textSize

    private var adaptiveDashboard: some View {
        GeometryReader { bounds in
            let wide = UIDevice.current.userInterfaceIdiom == .pad && bounds.size.width >= 800
            let sideWidth: CGFloat = wide ? (collapsed ? 76 : min(258, bounds.size.width * 0.28)) : 0
            HStack(spacing: 0) {
                if wide {
                    tabletSidebar.frame(width: sideWidth)
                    Divider()
                }
                dashboardTabs(wide: wide, columns: wide && bounds.size.width - sideWidth >= 700 && !textSize.isAccessibilitySize)
                    .opacity(paneSpace == nil ? 1 : 0)
                    .allowsHitTesting(paneSpace == nil)
                    .accessibilityHidden(paneSpace != nil)
                    .overlay {
                        if let space = paneSpace {
                            spaceView(space, close: { paneSpace = nil })
                                .id(space.id)
                                .background(NestTheme.background)
                        }
                    }
            }
        }
    }

    private func dashboardTabs(wide: Bool, columns: Bool) -> some View {
        TabView(selection: $tab) {
            NavigationStack { today(wide: wide, columns: columns) }
                .toolbar(wide ? Visibility.hidden : Visibility.automatic, for: .tabBar)
                .tabItem { Label("День", systemImage: "sun.max") }.tag(0)
            NavigationStack { calendar }
                .toolbar(wide ? Visibility.hidden : Visibility.automatic, for: .tabBar)
                .tabItem { Label("Календарь", systemImage: "calendar") }.tag(1)
            NavigationStack {
                if family == nil {
                    ExpenseDemoScreen(quickAddRequest: $quickExpenseRequest, quickEntryActive: tab == 5)
                } else if let model = family?.expenseModel {
                    ExpenseDemoScreen(quickAddRequest: $quickExpenseRequest, quickEntryActive: tab == 5, model: model)
                } else {
                    Text("Сеанс завершён. Войдите снова.")
                }
            }.toolbar(wide ? Visibility.hidden : Visibility.automatic, for: .tabBar)
                .tabItem { Label("Расходы", systemImage: "wallet.bifold") }.tag(5)
            NavigationStack {
                FixtureListsView(rows: NestFamilySpaces.lists(in: nil, rows: rows), busy: busy || !ready, create: createList, update: updateList, remove: { deleting = $0 }, linkedRows: rows, schedule: scheduleEntry, saveDetails: saveListDetails, attachmentFamily: family, moveList: moveSpaceList)
                    .toolbarBackground(NestTheme.background, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
                    .toolbar { ToolbarItem(placement: .topBarLeading) { searchButton } }
            }.toolbar(wide ? Visibility.hidden : Visibility.automatic, for: .tabBar)
                .tabItem { Label("Списки", systemImage: "list.bullet") }.tag(4)
            NavigationStack {
                settings
                    .toolbarBackground(NestTheme.background, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
            }
                .toolbar(wide ? Visibility.hidden : Visibility.automatic, for: .tabBar)
                .tabItem { Label(family == nil ? "Ещё" : "Настройки", systemImage: "gearshape") }.tag(3)
        }
    }

    private func spaceView(_ space: NestFamilySpace, close: (() -> Void)? = nil) -> some View {
        FamilySpaceFolderView(space: space, rows: rows, busy: busy || !ready,
                create: createSpaceList, update: updateList, saveDetails: saveListDetails, schedule: scheduleEntry, saveContent: saveSpaceContent, saveTask: saveSpaceTask, restTimer: family?.restTimer, attachmentFamily: family, moveList: moveSpaceList, widgetLocation: widgetLocation, widgetFolderID: widgetFolderID,
                deleteRecord: { try await setDeleted($0, deleted: true) }, closePane: close)
    }

    private var tabletSidebar: some View {
        VStack(spacing: 0) {
            HStack {
                if !collapsed {
                    Text("NEST").font(.headline).foregroundStyle(accent)
                    Spacer()
                }
                Button { collapsed.toggle() } label: {
                    Image(systemName: "sidebar.left").font(.title3)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(collapsed ? "Развернуть меню" : "Свернуть меню")
            }
            .padding(.horizontal, collapsed ? 0 : 16)
            ScrollView {
                VStack(spacing: 5) {
                    sidebarTab("День", "sun.max", 0)
                    sidebarTab("Календарь", "calendar", 1)
                    sidebarTab("Расходы", "wallet.bifold", 5)
                    sidebarTab("Списки", "list.bullet", 4)
                    sidebarTab(family == nil ? "Ещё" : "Настройки", "gearshape", 3)
                    Divider().padding(.vertical, 8)
                    if !collapsed {
                        Text("Семейные папки").font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 10).padding(.bottom, 4)
                    }
                    ForEach(NestFamilySpaces.spaces) { space in
                        sidebarRow(space.title, selected: paneSpace?.id == space.id,
                                   action: { paneSpace = space }) {
                            NestFamilyGlyph(member: space.id, size: 40)
                        }
                    }
                }.padding(.horizontal, 8).padding(.vertical, 8)
            }
        }
        .background(NestTheme.adaptive(0xF4EFE5, 0x2A3B35).ignoresSafeArea())
    }

    private func sidebarTab(_ name: String, _ symbol: String, _ index: Int) -> some View {
        sidebarRow(name, selected: paneSpace == nil && tab == index, action: {
            paneSpace = nil
            tab = index
        }) {
            Image(systemName: symbol).font(.title3).foregroundStyle(accent)
                .frame(width: 40, height: 40)
        }
    }

    private func sidebarRow<Glyph: View>(_ name: String, selected: Bool,
        action: @escaping () -> Void, @ViewBuilder glyph: () -> Glyph) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                glyph()
                if !collapsed {
                    Text(name).fontWeight(selected ? .semibold : .regular)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(selected ? accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func consumeWidgetRequest() {
        guard ready, family?.closed == false, let request = widgetRequest else { return }
        // A deep link must not close a user's open editor or overwrite a draft.
        guard !creating, editing == nil, selectedSpace == nil, listEditing == nil,
              extrasRecord == nil, !widgetPhotos, !widgetFolderChooser, quickExpenseRequest == nil, !busy else {
            widgetRequest = nil
            return
        }
        widgetRequest = nil
        paneSpace = nil
        openWidgetRoute(request.route)
    }

    private func openWidgetRoute(_ route: NestFamilyWidgetRoute) {
        guard ready, family?.closed == false else { return }
        switch route {
        case .task, .event:
            tab = 0; selectedDate = Date(); creatingUndated = false
            initialCreationKind = route == .event ? "event" : "task"
            creationDraftKey = "widget-new-" + initialCreationKind
            creating = true
        case .quick: widgetQuick = true
        case .photos: widgetPhotos = true
        case .expenses: tab = 5
        case .schedule: tab = 1; selectedDate = Date()
        case .folders: widgetFolderChooser = true
        case .day(let filter):
            selectedInitialFilter = true
            owner = owners.contains(filter) ? filter : "all"
            selectedDate = Date(); tab = 0
        case .folder(let location, let id):
            guard let record = rows.first(where: { $0.id == id && $0.record.row.data.deleted != true }),
                  NestFamilySpaces.location(of: record.record) == location,
                  NestFamilyContent(record: record.record).kind == .folder,
                  let space = NestFamilySpaces.spaces.first(where: { $0.id == location.space }) else {
                widgetFolderChooser = true; return
            }
            tab = 0; widgetLocation = location; widgetFolderID = id; selectedSpace = space
        }
    }

    private var searchButton: some View {
        NavigationLink {
            searchPage
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.headline)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Поиск по всем делам")
        .disabled(!ready || busy)
    }

    private var searchPage: some View {
        FixtureSearchView(rows: rows, open: { record in
            guard ready, !busy else { return }
            if ["list","entry"].contains(record.record.row.data.type) { listEditing = record }
            else { editing = record }
        })
    }

    private var addButton: some View {
        Button { creationDraftKey = "new-task-event"; initialCreationKind = "task"; creatingUndated = false; creating = true } label: {
            Image(systemName: "plus").font(.headline).frame(minWidth: 44, minHeight: 44)
        }.accessibilityLabel("Добавить задачу или событие")
            .disabled(!ready || busy)
    }

    private var familyFilter: some View {
        HStack(spacing: 4) {
            ForEach(owners, id: \.self) { key in
                Button {
                    owner = key
                } label: {
                    Text(names[key] ?? key)
                        .font(.subheadline.weight(owner == key ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(owner == key ? Color.primary : Color.primary.opacity(0.78))
                        .background {
                            if owner == key {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(NestTheme.surface)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(owner == key ? .isSelected : [])
            }
        }
        .padding(4)
        .background(NestTheme.inset, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Чьи дела")
    }

    @ViewBuilder private var notice: some View {
        if UIDevice.current.userInterfaceIdiom != .pad || !ready || !online || pending > 0 || error != nil {
            syncNotice
        }
        if UIDevice.current.userInterfaceIdiom == .pad && conflict != nil {
            Label("Конфликт изменений. Откройте настройки.", systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(.orange)
        }
    }

    private var syncNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(!online ? "Офлайн · локальная копия" : syncing ? "Синхронизация…" : pending > 0 ? "Сохранено локально · в очереди: \(pending)" : "Семейная база", systemImage: !online ? "wifi.slash" : syncing ? "arrow.triangle.2.circlepath" : pending > 0 ? "internaldrive" : "checkmark.icloud")
                .font(.caption)
                .foregroundStyle(.secondary)
            if syncing { ProgressView().controlSize(.small).accessibilityLabel("Синхронизация") }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
                Button("Повторить") { Task { if ready { await familyAction(sync: true) } else { await load() } } }
                    .disabled(busy)
            }
        }
    }

    private func today(wide: Bool, columns: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                dateStrip
                if !wide { FamilySpaceStrip { selectedSpace = $0 } }
                if let family, ready, family.dayProfile.isEmpty {
                    DayProfileChoice { profile in family.selectDayProfile(profile); owner = family.personalFilter }
                }
                if let family, ready {
                    RestTimerPanel(controller: family.restTimer)
                    FamilyAvailabilityPanel(family: family, day: day)
                }
                familyFilter
                summary
                let next = ready ? NestCalendar.upcoming(rows.map { $0.record.row }, after: day, owner: owner) : []
                if columns && !next.isEmpty {
                    HStack(alignment: .top, spacing: 16) {
                        selectedAgenda.frame(maxWidth: .infinity, alignment: .leading)
                        upcomingPanel(next, expanded: true)
                            .frame(minWidth: 285, idealWidth: 325, maxWidth: 355)
                    }
                } else {
                    selectedAgenda
                    if !next.isEmpty { upcomingPanel(next, expanded: false) }
                }
            }.padding(16)
        }
        .background(NestTheme.background)
        .navigationTitle("Мой день")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { searchButton }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Сегодня") { selectedDate = Date() }
            }
            ToolbarItem(placement: .topBarTrailing) { addButton }
        }
    }

    private var selectedAgenda: some View {
        VStack(alignment: .leading, spacing: 12) {
            if ready { dayContent }
            NavigationLink {
                backlog
            } label: {
                HStack {
                    Label("Без срока", systemImage: "tray")
                    Spacer()
                    Text("\(undated.count)").monospacedDigit().foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }.font(.subheadline).padding(8)
            }.buttonStyle(.plain)
            notice
        }
    }

    private func upcomingPanel(_ entries: [NestOccurrence], expanded: Bool) -> some View {
        UpcomingAgendaView(entries: entries,
                           hasCurrentItems: !expanded && NestCalendar.hasActiveAgenda(agenda),
                           openDay: { selectedDate = $0 })
            .id(day + ":" + owner + (expanded ? ":wide" : ":compact"))
    }

    private var dateStrip: some View {
        HStack(spacing: 8) {
            Button { moveDay(-1) } label: {
                Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("Предыдущий день")
            Spacer(minLength: 0)
            Text(selectedDate.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "ru"))))
                .font(.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { moveDay(1) } label: {
                Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("Следующий день")
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "checkmark.circle").foregroundStyle(accent).accessibilityHidden(true)
                Text("\(done) из \(tasks.count)").font(.headline).monospacedDigit()
                Text("выполнено").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("Событий: \(events.count)").font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(done), total: Double(max(1, tasks.count)))
                .accessibilityLabel("Выполнение задач")
                .accessibilityValue("\(done) из \(tasks.count)")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 22))
    }

    private var dayContent: some View {
        let timed = agenda.filter { NestCalendar.hasTime($0.row.data.time) && ($0.row.data.type == "event" || !$0.completed) }
        let allDay = events.filter { !NestCalendar.hasTime($0.row.data.time) }
        let untimed = tasks.filter { !$0.completed && !NestCalendar.hasTime($0.row.data.time) }
        return VStack(alignment: .leading, spacing: 18) {
            if !timed.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("По времени").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    ForEach(timed) { occurrenceRow($0) }
                }
            }
            if !allDay.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("События на весь день").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    ForEach(allDay) { occurrenceRow($0) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Задачи без времени").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text("\(untimed.count)").font(.subheadline).foregroundStyle(.secondary)
                }
                if untimed.isEmpty { empty("Нет задач без времени", icon: "checkmark.seal") }
                ForEach(untimed) { occurrenceRow($0) }
                if done > 0 {
                    DisclosureGroup("Выполненные · \(done)", isExpanded: $showCompleted) {
                        ForEach(tasks.filter(\.completed)) { occurrenceRow($0) }
                    }
                    .padding(12)
                    .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private var calendar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                notice
                familyFilter
                FamilyMonthCalendar(selection: $selectedDate, rows: rows, owner: owner)
                if ready { dayContent }
            }.padding(16)
        }
        .background(NestTheme.background)
        .navigationTitle("Календарь")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { searchButton }
            ToolbarItem(placement: .topBarTrailing) { addButton }
        }
    }

    private var backlog: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                notice
                familyFilter
                if ready {
                    if undated.isEmpty { empty("Нет задач без срока", icon: "tray") }
                    ForEach(undated) { record in
                        taskRow(record, completed: record.record.row.data.done == true)
                    }
                }
            }.padding(16)
        }
        .background(NestTheme.background)
        .navigationTitle("Без срока")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { searchButton }
            ToolbarItem(placement: .topBarTrailing) {
                Button { creationDraftKey = "new-task-event"; initialCreationKind = "task"; creatingUndated = true; creating = true } label: {
                    Image(systemName: "plus").font(.headline).frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("Добавить задачу без срока").disabled(!ready || busy)
            }
        }
    }

    @State private var showingStorage = false
    private var settings: some View {
        Form {
            Section("Оформление") {
                Picker("Тема", selection: $appearance) {
                    Text("Как в системе").tag(0)
                    Text("Светлая").tag(1)
                    Text("Тёмная").tag(2)
                }
            }.listRowBackground(NestTheme.surface)
            if let family {
                Section {
                    Button { showingStorage = true } label: {
                        Label("Хранилище", systemImage: "externaldrive")
                    }.sheet(isPresented: $showingStorage) {
                        FamilyStoragePanel(family: family, rows: rows)
                    }
                }.listRowBackground(NestTheme.surface)
                Section("Мой профиль") {
                DayProfileChoice(current: family.dayProfile) { profile in family.selectDayProfile(profile); owner = family.personalFilter }
                }.listRowBackground(NestTheme.surface)
                Section("Семейная синхронизация") {
                    Text(familyStatus).font(.footnote)
                    if family.persistenceWarning {
                        Text("Не удалось сохранить вход в Keychain. После перезапуска может потребоваться авторизация.").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("В очереди: \(pending)")
                    Button("Обновить из облака") { Task { await familyAction(sync: false) } }.disabled(busy || syncing)
                    Button("Синхронизировать сейчас") { Task { await familyAction(sync: true) } }.disabled(busy || syncing || conflict != nil)
                    if let conflict {
                        NavigationLink("Разрешить конфликт") {
                            familyConflict(conflict)
                        }
                    }
                    Text("Изменения синхронизируются автоматически при открытом приложении. При отсутствии связи сохраняются локально.").font(.caption)
                }.listRowBackground(NestTheme.surface)
            }
            Section("Данные") {
                NavigationLink("Поиск по всем делам") { searchPage }
                NavigationLink {
                    FixtureTrashView(rows: rows, busy: busy || !ready, restore: { try await setDeleted($0, deleted: false) })
                } label: {
                    HStack {
                        Label("Корзина", systemImage: "trash")
                        Spacer()
                        Text("\(rows.filter { $0.record.row.data.deleted == true }.count)").foregroundStyle(.secondary)
                    }
                }
                if let exit { Button("Выйти") { exit() }.disabled(busy) }
                Button("Перечитать локальные данные") { Task { await load() } }.disabled(busy)
            }.listRowBackground(NestTheme.surface)
        }.scrollContentBackground(.hidden)
            .background { NestTheme.background.ignoresSafeArea() }
            .navigationTitle("Настройки")
    }

    private func occurrenceRow(_ item: NestOccurrence) -> some View {
        Group {
            if let record = rows.first(where: { $0.id == item.row.id }) {
                taskRow(record, completed: item.completed)
            }
        }
    }

    private func taskRow(_ record: NestVisibleRecord, completed: Bool) -> some View {
        let item = record.record.row.data
        let blocked = busy || record.status == .reviewNeeded
        return HStack(alignment: .center, spacing: 8) {
            if item.type == "task" {
                Button {
                    let selectedDay = day
                    Task { await toggle(record, completed: !completed, on: selectedDay) }
                } label: {
                    Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(accent)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .disabled(blocked)
                .accessibilityLabel(completed ? "Отменить выполнение: " + item.title : "Выполнить: " + item.title)
            } else {
                Image(systemName: "calendar").font(.title2).foregroundStyle(accent)
                    .frame(minWidth: 44, minHeight: 44).accessibilityHidden(true)
            }
            Button { editing = record } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).font(.body.weight(item.isImportant && !completed ? .semibold : .medium))
                            .foregroundStyle(.primary).strikethrough(completed && item.type == "task")
                        Text([item.time, names[item.group]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Color.primary.opacity(0.78))
                        if item.isImportant && !completed {
                            Label("Важно", systemImage: "flag.fill").font(.caption.weight(.medium)).foregroundStyle(Color.orange)
                        }
                        if record.status != .cloudCopy {
                            Label(statusLabel(record.status), systemImage: record.status == .reviewNeeded ? "exclamationmark.triangle" : "internaldrive")
                                .font(.caption).foregroundStyle(Color.primary.opacity(0.78))
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(blocked)
            .accessibilityHint("Открыть редактор")
        }
        .contextMenu {
            if !blocked {
                Button { extrasRecord = record } label: {
                    Label("Напоминания и подзадачи", systemImage: "bell")
                }
                Button(role: .destructive) { deleting = record } label: { Label("В корзину", systemImage: "trash") }
            }
        }
        .padding(10)
        .frame(minHeight: 56)
        .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 15))
        .overlay(alignment: .leading) {
            if item.isImportant && !completed {
                Capsule().fill(Color.orange).frame(width: 3).padding(.vertical, 12).accessibilityHidden(true)
            }
        }
    }

    private func empty(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func statusLabel(_ status: NestEditStatus) -> String {
        switch status {
        case .cloudCopy: return "Облачная копия"
        case .pending: return "Сохранено локально"
        case .reviewNeeded: return "Требуется проверка"
        case .awaitingCloudRead: return "Ожидает обновления"
        }
    }

    private func access(_ operation: (NestLocalWorkspace) async throws -> [NestVisibleRecord]) async throws -> [NestVisibleRecord] {
        if let family {
            let result = try await family.access(operation)
            updateFamilyState(family)
            return result
        }
        throw NestCloudError.invalidResponse
    }

    private func updateFamilyState(_ family: FamilyBetaSession) {
        pending = family.pending
        conflict = family.conflict
        familyStatus = family.status
    }

    private func autoSyncTick() async {
        guard let family else { return }
        if online != family.networkAvailable { online = family.networkAvailable }
        let permitted = ready && !busy && !syncing && !family.closed && scenePhase == .active &&
            editing == nil && !creating && listEditing == nil && extrasRecord == nil &&
            deleting == nil && conflict == nil && !showConflict
        if syncCadence.shouldRun(now: Date(), online: family.networkAvailable, pending: pending > 0, permitted: permitted) {
            await familyAction(sync: true, manual: false)
        }
    }

    private func familyAction(sync: Bool, manual: Bool = true) async {
        guard let family, !busy, !syncing, !family.closed else { return }
        syncing = true
        defer { syncing = false }
        var failure: String?
        do {
            if sync { _ = try await family.sync() }
            else { _ = try await family.refresh() }
            syncCadence.completed(now: Date(), success: true)
        } catch {
            failure = error.localizedDescription
            syncCadence.completed(now: Date(), success: false)
        }
        // A user may have saved another draft while HTTP was in flight.
        // Reproject the durable local store, never assign the old network result.
        while busy && !family.closed {
            do { try await Task.sleep(nanoseconds: 20_000_000) } catch { return }
        }
        guard !family.closed else { rows = []; ready = false; return }
        busy = true; defer { busy = false }
        do {
            rows = try await family.access { try await $0.restore() }
            updateFamilyState(family)
            if manual { family.refreshWidgets(rows) }
            error = failure
            if let failure { familyStatus = "Локальные изменения сохранены. " + failure }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func familyConflict(_ reviewed: NestStoredConflict) -> some View {
        Form {
            Section("Локальная версия") {
                Text(String(decoding: (reviewed.stagedDraft ?? reviewed.operation).payload, as: UTF8.self)).font(.caption.monospaced()).textSelection(.enabled)
            }.listRowBackground(NestTheme.surface)
            Section("Ответ сервера") {
                Text(String(decoding: reviewed.rawResponse, as: UTF8.self)).font(.caption.monospaced()).textSelection(.enabled)
            }.listRowBackground(NestTheme.surface)
            Section {
                Text("Выбирается вся запись. Обе версии сохраняются в истории. Если серверная версия уже изменилась, выбор будет отклонён.")
                Button("Выбрать версию") { showConflict = true }.disabled(busy || syncing || conflict == nil)
                    .alert("Какую версию оставить?", isPresented: $showConflict) {
                        Button("Серверную") { Task { await resolveFamily(reviewed, remote: true) } }
                        Button("Локальную", role: .destructive) { Task { await resolveFamily(reviewed, remote: false) } }
                        Button("Отмена", role: .cancel) {}
                    }
                Text(familyStatus).font(.footnote)
            }.listRowBackground(NestTheme.surface)
        }.navigationTitle("Конфликт")
    }

    private func resolveFamily(_ reviewed: NestStoredConflict, remote: Bool) async {
        guard let family, !busy, !syncing else { return }
        busy = true
        defer { busy = false }
        do {
            rows = try await family.resolve(reviewed, remote: remote)
            updateFamilyState(family)
        } catch {
            if family.closed { rows = []; ready = false }
            familyStatus = error.localizedDescription
        }
    }

    private func setDeleted(_ record: NestVisibleRecord, deleted: Bool) async throws {
        guard ready, !busy else { throw NestCloudError.invalidResponse }
        busy = true
        defer { busy = false }
        rows = try await access { workspace in
            try await workspace.setDeleted(of: record, deleted: deleted)
        }
    }

    private func moveDay(_ amount: Int) {
        selectedDate = NestCalendar.calendar().date(byAdding: .day, value: amount, to: selectedDate) ?? selectedDate
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if let family {
                rows = try await family.access { try await $0.restore() }
                updateFamilyState(family)
            } else {
                throw NestCloudError.invalidResponse
            }
            if !selectedInitialFilter, let family { owner = family.personalFilter; selectedInitialFilter = true }
            ready = true
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func save(_ record: NestVisibleRecord?, type: String, fields: NestTaskFields, id: UUID) async throws {
        guard ready else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard ready, family?.closed != true else { throw NestCloudError.sessionRejected }
        busy = true
        defer { busy = false }
        rows = try await access { workspace in
            if let record { return try await workspace.saveFields(of: record, fields: fields) }
            return try await workspace.createTask(type: type, fields: fields, id: id)
        }
    }

    private func createList(_ title: String, _ parent: String?, _ id: UUID) async throws {
        guard ready else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard ready, family?.closed != true else { throw NestCloudError.sessionRejected }
        busy = true
        defer { busy = false }
        rows = try await access { try await $0.createList(title: title, parent: parent, id: id) }
    }

    private func createSpaceList(_ title: String, _ parent: String?, _ location: NestSpaceLocation?, _ id: UUID) async throws {
        guard ready else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard ready, family?.closed != true else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await access { try await $0.createList(title: title, parent: parent, location: location, id: id) }
    }

    private func saveSpaceContent(_ record: NestVisibleRecord?, _ title: String, _ content: NestFamilyContent, _ location: NestSpaceLocation, _ id: UUID) async throws {
        guard ready, family?.closed != true else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard ready, family?.closed != true else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await access { workspace in
            if let record { return try await workspace.saveSpaceContent(of: record, title: title, content: content) }
            return try await workspace.createSpaceContent(title: title, content: content, location: location, id: id)
        }
    }

    private func saveSpaceTask(_ record: NestVisibleRecord?, _ type: String, _ fields: NestTaskFields, _ location: NestSpaceLocation, _ folderID: String?, _ id: UUID) async throws {
        guard ready, family?.closed != true else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard ready, family?.closed != true else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await access { workspace in
            if let record { return try await workspace.saveFields(of: record, fields: fields) }
            return try await workspace.createTask(type: type, fields: fields, id: id, location: location, folderID: folderID)
        }
    }

    private func moveSpaceList(_ record: NestVisibleRecord, _ location: NestSpaceLocation?) async throws {
        guard ready else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard ready, family?.closed != true else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await access { try await $0.moveList(record, to: location) }
    }

    private func saveListDetails(_ record: NestVisibleRecord, _ details: NestListDetails) async throws {
        guard ready else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard ready, family?.closed != true else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await access { try await $0.saveListDetails(of: record, details: details) }
    }

    private func scheduleEntry(_ entry: NestVisibleRecord, _ owner: String, _ day: String, _ time: String) async throws {
        guard ready else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard ready, family?.closed != true else { throw NestCloudError.sessionRejected }
        busy = true; defer { busy = false }
        rows = try await access { try await $0.scheduleEntry(entry, owner: owner, day: day, time: time) }
    }

    private func updateList(_ record: NestVisibleRecord, _ title: String?, _ done: Bool?) async throws {
        guard ready else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard ready, family?.closed != true else { throw NestCloudError.sessionRejected }
        busy = true
        defer { busy = false }
        rows = try await access { try await $0.saveList(of: record, title: title, done: done) }
    }

    private func saveExtras(_ record: NestVisibleRecord, extras: NestTaskExtras) async throws {
        guard ready else { throw NestCloudError.invalidResponse }
        while busy { try await Task.sleep(nanoseconds: 20_000_000) }
        guard ready, family?.closed != true else { throw NestCloudError.sessionRejected }
        busy = true
        defer { busy = false }
        rows = try await access { try await $0.saveExtras(of: record, extras: extras) }
    }

    private func toggle(_ record: NestVisibleRecord, completed: Bool, on selectedDay: String) async {
        guard !busy, ready else { return }
        busy = true
        defer { busy = false }
        do {
            rows = try await access { try await $0.saveCompletion(of: record, completed: completed, day: selectedDay) }
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private static func seed() throws -> Data {
        let day = NestCalendar.key(Date())
        let tomorrow = NestCalendar.key(NestCalendar.calendar().date(byAdding: .day, value: 1, to: Date()) ?? Date())
        let examples: [(String, String, String, String?, String?, Bool)] = [
            ("Семейный завтрак", "event", "g", day, "08:30", false),
            ("Забрать заказ", "task", "a", day, "12:00", false),
            ("Записаться на приём", "task", "d", day, nil, false),
            ("Купить продукты", "task", "g", day, nil, false),
            ("Проверить календарь", "task", "a", day, nil, true),
            ("Прогулка", "event", "g", tomorrow, "15:00", false),
            ("Разобрать документы", "task", "g", nil, nil, false)
        ]
        let objects: [[String: Any]] = examples.enumerated().map { index, example in
            let id = String(format: "00000000-0000-4000-8000-%012d", index + 301)
            var item: [String: Any] = ["id": id, "title": example.0, "type": example.1,
                "owner": example.2, "done": example.5, "notes": "", "futureField": true]
            if let date = example.3 { item["date"] = date }
            if let time = example.4 { item["time"] = time }
            return ["id": id, "rev": 1, "data": item]
        }
        return try JSONSerialization.data(withJSONObject: objects)
    }
}


@MainActor
private struct WidgetFileDestinationPicker: View {
    let rows: [NestVisibleRecord]
    let family: FamilyBetaSession
    let chooseSpace: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: NestVisibleRecord?
    private var targets: [NestVisibleRecord] {
        rows.filter { $0.record.row.data.type == "list" && $0.record.row.data.deleted != true &&
            $0.status != .reviewNeeded && NestFamilyContent(record: $0.record).kind == .files &&
            NestFamilySpaces.location(of: $0.record) != nil }
            .sorted { $0.record.row.data.title < $1.record.row.data.title }
    }
    var body: some View {
        NavigationStack {
            List {
                Section("Куда добавить фото или PDF") {
                    ForEach(targets) { row in
                        Button { selected = row } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.record.row.data.title)
                                if let location = NestFamilySpaces.location(of: row.record),
                                   let space = NestFamilySpaces.spaces.first(where: { $0.id == location.space }) {
                                    Text(space.title).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if targets.isEmpty { Text("Создайте раздел «Фото и документы» в нужной папке.").foregroundStyle(.secondary) }
                    Button("Открыть семейные папки", action: chooseSpace)
                }
            }.navigationTitle("Добавить вложение")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
                .sheet(item: $selected) { row in FamilyAttachmentView(family: family, entry: row) }
        }
    }
}
#endif

