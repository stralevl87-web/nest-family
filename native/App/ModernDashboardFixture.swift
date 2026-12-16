#if DEBUG
import SwiftUI
import NestCore
import WidgetKit

/// Isolated UI prototype. No cloud, credentials or notifications.
/// Only the separate debug widget summary key is written.
@MainActor
struct ModernDashboardFixture: View {
    @State private var workspace: NestLocalWorkspace?
    @State private var rows: [NestVisibleRecord] = []
    @State private var owner = "all"
    @State private var selectedDate = Date()
    @State private var tab = 0
    @State private var showCompleted = false
    @State private var busy = false
    @State private var error: String?
    @State private var editing: NestVisibleRecord?
    @State private var creating = false
    @State private var extrasRecord: NestVisibleRecord?
    @AppStorage("nest.modern.fixture.appearance") private var appearance = 0
    @State private var ready = false
    @Environment(\.scenePhase) private var scenePhase

    private let accent = Color(red: 0.24, green: 0.43, blue: 0.36)
    private let owners = ["all", "a", "d", "g"]
    private let names = ["all": "Все", "a": "Алексей", "d": "Диана", "g": "Общие"]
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
                (item.date ?? "").isEmpty && (owner == "all" || item.group == owner)
        }.sorted { $0.record.row.data.title < $1.record.row.data.title }
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { today }
                .tabItem { Label("День", systemImage: "sun.max") }.tag(0)
            NavigationStack { calendar }
                .tabItem { Label("Календарь", systemImage: "calendar") }.tag(1)
            NavigationStack { backlog }
                .tabItem { Label("Без срока", systemImage: "tray") }.tag(2)
            NavigationStack {
                FixtureListsView(rows: rows, busy: busy || !ready, create: createList, update: updateList)
            }.tabItem { Label("Списки", systemImage: "list.bullet") }.tag(4)
            NavigationStack { settings }
                .tabItem { Label("Настройки", systemImage: "gearshape") }.tag(3)
        }
        .tint(accent)
        .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
        .task { await load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { publishDemoSummary() }
        }
        .onOpenURL { url in
            guard url.scheme == "nest-family", url.host == "demo",
                  url.query == nil, url.fragment == nil, url.user == nil,
                  url.password == nil, url.port == nil,
                  owners.contains(String(url.path.dropFirst())),
                  url.path == "/" + String(url.path.dropFirst()) else { return }
            owner = String(url.path.dropFirst())
            selectedDate = Date()
            tab = 0
        }
        .sheet(item: $editing) { record in
            ExpandedFixtureEditor(record: record, defaultOwner: owner, defaultDate: day) { type, fields in
                try await save(record, type: type, fields: fields)
            }
        }
        .sheet(item: $extrasRecord) { record in
            FixtureExtrasEditor(record: record) { extras in
                try await saveExtras(record, extras: extras)
            }
        }
        .sheet(isPresented: $creating) {
            ExpandedFixtureEditor(record: nil, defaultOwner: owner, defaultDate: tab == 2 ? "" : day) { type, fields in
                try await save(nil, type: type, fields: fields)
            }
        }
    }

    private var addButton: some View {
        Button { creating = true } label: {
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
                                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(owner == key ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Чьи дела")
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Демо · данные только на устройстве", systemImage: "internaldrive")
                .font(.caption)
                .foregroundStyle(.secondary)
            if busy { ProgressView().accessibilityLabel("Загрузка") }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
                Button("Повторить загрузку") { Task { await load() } }
                    .disabled(busy)
            }
        }
    }

    private var today: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                dateStrip
                familyFilter
                summary
                if ready { dayContent }
                notice
            }.padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Мой день")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Сегодня") { selectedDate = Date() }
            }
            ToolbarItem(placement: .topBarTrailing) { addButton }
        }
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Выполнено за день").font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text("\(done) из \(tasks.count)")
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                Spacer()
                Image(systemName: "checkmark.circle").font(.title2).foregroundStyle(accent)
                    .accessibilityHidden(true)
            }
            ProgressView(value: Double(done), total: Double(max(1, tasks.count)))
                .accessibilityLabel("Выполнение задач")
                .accessibilityValue("\(done) из \(tasks.count)")
            Text("Осталось \(tasks.count - done) · Событий \(events.count)")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }

    private var dayContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("События").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                if events.isEmpty { empty("Нет событий", icon: "calendar") }
                else {
                    ForEach(events) { item in occurrenceRow(item) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Задачи").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text("\(tasks.count - done)").font(.subheadline).foregroundStyle(.secondary)
                }
                if tasks.filter({ !$0.completed }).isEmpty {
                    empty("Нет незавершённых задач", icon: "checkmark.seal")
                }
                ForEach(tasks.filter { !$0.completed }) { item in occurrenceRow(item) }
                if done > 0 {
                    DisclosureGroup("Выполненные · \(done)", isExpanded: $showCompleted) {
                        ForEach(tasks.filter(\.completed)) { item in occurrenceRow(item) }
                    }
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private var calendar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                notice
                familyFilter
                DatePicker("Дата", selection: $selectedDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.locale, Locale(identifier: "ru"))
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                if ready { dayContent }
            }.padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Календарь")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { addButton } }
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
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Без срока")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { addButton } }
    }

    private var settings: some View {
        Form {
            Section("Интерактивный виджет") {
                NavigationLink("Тест виджета") { DemoActionScreen() }
            }
            Section("Оформление") {
                Picker("Тема", selection: $appearance) {
                    Text("Как в системе").tag(0)
                    Text("Светлая").tag(1)
                    Text("Тёмная").tag(2)
                }
            }
            Section("Данные") {
                Label("Изолированное демо", systemImage: "lock.shield")
                Text("Изменения сохраняются локально. Семейная база и рабочее приложение не затрагиваются.")
                Button("Перечитать локальные данные") { Task { await load() } }.disabled(busy)
            }
        }.navigationTitle("Настройки")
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
        let blocked = busy || record.status == .reviewNeeded || record.status == .awaitingCloudRead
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
                        Text(item.title).font(.body.weight(.medium))
                            .foregroundStyle(.primary).strikethrough(completed && item.type == "task")
                        Text([item.time, names[item.group]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Color.primary.opacity(0.78))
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
            }
        }
        .padding(10)
        .frame(minHeight: 56)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15))
    }

    private func empty(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func statusLabel(_ status: NestEditStatus) -> String {
        switch status {
        case .cloudCopy: return "Облачная копия"
        case .pending: return "Сохранено локально"
        case .reviewNeeded: return "Требуется проверка"
        case .awaitingCloudRead: return "Ожидает обновления"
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
            let active: NestLocalWorkspace
            if let workspace { active = workspace }
            else {
                let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let session = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"fixture","refresh_token":"fixture","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000201"}}"#.utf8))
                let identity = try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: session)
                active = NestLocalWorkspace(root: root.appendingPathComponent("NestModernSynthetic", isDirectory: true), identity: identity)
                workspace = active
            }
            let restored = try await active.restore()
            if restored.isEmpty {
                rows = try await active.acceptRead(Self.seed())
            } else { rows = restored }
            ready = true
            publishDemoSummary()
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func save(_ record: NestVisibleRecord?, type: String, fields: NestTaskFields) async throws {
        guard !busy, let workspace else { throw NestCloudError.invalidResponse }
        busy = true
        defer { busy = false }
        if let record { rows = try await workspace.saveFields(of: record, fields: fields) }
        else { rows = try await workspace.createTask(type: type, fields: fields) }
        publishDemoSummary()
    }

    private func createList(_ title: String, _ parent: String?) async throws {
        guard !busy, let workspace else { throw NestCloudError.invalidResponse }
        busy = true
        defer { busy = false }
        rows = try await workspace.createList(title: title, parent: parent)
        publishDemoSummary()
    }

    private func updateList(_ record: NestVisibleRecord, _ title: String?, _ done: Bool?) async throws {
        guard !busy, let workspace else { throw NestCloudError.invalidResponse }
        busy = true
        defer { busy = false }
        rows = try await workspace.saveList(of: record, title: title, done: done)
        publishDemoSummary()
    }

    private func saveExtras(_ record: NestVisibleRecord, extras: NestTaskExtras) async throws {
        guard !busy, let workspace else { throw NestCloudError.invalidResponse }
        busy = true
        defer { busy = false }
        rows = try await workspace.saveExtras(of: record, extras: extras)
        publishDemoSummary()
    }

    private func toggle(_ record: NestVisibleRecord, completed: Bool, on selectedDay: String) async {
        guard !busy, let workspace else { return }
        busy = true
        defer { busy = false }
        do {
            rows = try await workspace.saveCompletion(of: record, completed: completed, day: selectedDay)
            publishDemoSummary()
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func publishDemoSummary() {
        guard ready,
              let data = try? JSONEncoder().encode(WidgetSnapshot.make(rows: rows.map { $0.record.row })),
              let defaults = UserDefaults(suiteName: WidgetSnapshot.group) else { return }
        defaults.set(data, forKey: "nest-demo-widget-summary-v1")
        WidgetCenter.shared.reloadTimelines(ofKind: "NestDemoToday")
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

#endif
