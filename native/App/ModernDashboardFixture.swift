#if DEBUG
import SwiftUI
import NestCore

/// Isolated, durable UI prototype. No cloud, credentials, notifications or
/// widget writes. Launch explicitly with --modern-ui-fixture.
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
    @State private var appearance = 0
    @State private var ready = false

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
            NavigationStack { settings }
                .tabItem { Label("Настройки", systemImage: "gearshape") }.tag(3)
        }
        .tint(accent)
        .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
        .task { await load() }
        .sheet(item: $editing) { record in
            FixtureTaskEditor(record: record) { title, notes in
                try await save(record, title: title, notes: notes)
            }
        }
    }

    private var familyFilter: some View {
        Picker("Чьи дела", selection: $owner) {
            ForEach(owners, id: \.self) { key in
                Text(names[key] ?? key).tag(key)
            }
        }
        .pickerStyle(.segmented)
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
                notice
                dateStrip
                familyFilter
                summary
                if ready { dayContent }
            }.padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Мой день")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Сегодня") { selectedDate = Date() }
            }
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
    }

    private var settings: some View {
        Form {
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
                            .font(.caption).foregroundStyle(.secondary)
                        if record.status != .cloudCopy {
                            Label(statusLabel(record.status), systemImage: record.status == .reviewNeeded ? "exclamationmark.triangle" : "internaldrive")
                                .font(.caption2).foregroundStyle(.secondary)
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
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func save(_ record: NestVisibleRecord, title: String, notes: String) async throws {
        guard !busy, let workspace else { throw NestCloudError.invalidResponse }
        busy = true
        defer { busy = false }
        rows = try await workspace.saveEdit(of: record, title: title, notes: notes)
    }

    private func toggle(_ record: NestVisibleRecord, completed: Bool, on selectedDay: String) async {
        guard !busy, let workspace else { return }
        busy = true
        defer { busy = false }
        do {
            rows = try await workspace.saveCompletion(of: record, completed: completed, day: selectedDay)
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
private struct FixtureTaskEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var notes: String
    @State private var saving = false
    @State private var warning: String?
    @State private var discard = false
    let record: NestVisibleRecord
    let save: (String, String) async throws -> Void

    init(record: NestVisibleRecord, save: @escaping (String, String) async throws -> Void) {
        self.record = record
        self.save = save
        _title = State(initialValue: record.record.row.data.title)
        _notes = State(initialValue: record.record.row.data.notes ?? "")
    }
    private var changed: Bool {
        title != record.record.row.data.title || notes != (record.record.row.data.notes ?? "")
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Основное") {
                    TextField("Название", text: $title)
                    TextField("Заметки", text: $notes, axis: .vertical).lineLimit(3...8)
                }.disabled(saving)
                if let warning { Text(warning).foregroundStyle(.red) }
                Section { Text("Сохранение локально · демо").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Редактирование")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { if changed { discard = true } else { dismiss() } }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        Task {
                            saving = true
                            defer { saving = false }
                            do { try await save(title, notes); dismiss() }
                            catch { warning = error.localizedDescription }
                        }
                    }.disabled(saving || !changed || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Закрыть без сохранения?", isPresented: $discard, titleVisibility: .visible) {
                Button("Не сохранять", role: .destructive) { dismiss() }
                Button("Продолжить редактирование", role: .cancel) {}
            }
        }.interactiveDismissDisabled(changed || saving)
    }
}
#endif
