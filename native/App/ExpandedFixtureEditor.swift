#if DEBUG
import SwiftUI
import NestCore

@MainActor
struct ExpandedFixtureEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var fields: NestTaskFields
    @State private var type: String
    @State private var saving = false
    @State private var warning: String?
    @State private var discard = false
    private let initial: NestTaskFields
    private let initialType: String
    private let record: NestVisibleRecord?
    private let save: (String, NestTaskFields) async throws -> Void
    private let loadFailed: Bool
    private let repeats: [(String, String)] = [
        ("none","Не повторять"),("daily","Ежедневно"),("weekdays","По будням"),
        ("weekly","Еженедельно"),("biweekly","Раз в две недели"),
        ("monthly","Ежемесячно"),("yearly","Ежегодно")
    ]

    init(record: NestVisibleRecord?, defaultOwner: String, defaultDate: String,
         save: @escaping (String, NestTaskFields) async throws -> Void) {
        self.record = record
        self.save = save
        let existing = record.flatMap { try? NestTaskFields(record: $0.record) }
        let value = existing ?? NestTaskFields(owner: defaultOwner == "all" ? "g" : defaultOwner, date: defaultDate)
        let kind = record?.record.row.data.type ?? "task"
        initial = value
        initialType = kind
        loadFailed = record != nil && existing == nil
        _fields = State(initialValue: value)
        _type = State(initialValue: kind)
    }

    private var changed: Bool { fields != initial || type != initialType }
    private var valid: Bool { !loadFailed && (try? fields.validate(type: type)) != nil }
    private var dateBinding: Binding<Date> {
        Binding(get: { NestCalendar.date(fields.date) ?? Date() },
                set: { fields.date = NestCalendar.key($0) })
    }
    private var endDateBinding: Binding<Date> {
        Binding(get: { NestCalendar.date(fields.repeatUntil) ?? NestCalendar.date(fields.date) ?? Date() },
                set: { fields.repeatUntil = NestCalendar.key($0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                if loadFailed {
                    Text("Не удалось безопасно открыть запись.").foregroundStyle(.red)
                }
                Section("Основное") {
                    if record == nil {
                        Picker("Тип", selection: $type) {
                            Text("Задача").tag("task")
                            Text("Событие").tag("event")
                        }.pickerStyle(.segmented)
                    }
                    TextField("Название", text: $fields.title)
                    Picker("Для кого", selection: $fields.owner) {
                        Text("Алексей").tag("a")
                        Text("Диана").tag("d")
                        Text("Общие").tag("g")
                    }
                    if type == "task" {
                        Picker("Приоритет", selection: $fields.priority) {
                            Text("Обычный").tag("normal")
                            Text("Важно").tag("high")
                        }
                    }
                }.listRowBackground(NestTheme.surface).disabled(saving || loadFailed)
                Section("Дата и повторение") {
                    Toggle("Указать дату", isOn: Binding(
                        get: { !fields.date.isEmpty },
                        set: { enabled in
                            fields.date = enabled ? NestCalendar.key(Date()) : ""
                            if !enabled { fields.recurrence = "none"; fields.repeatUntil = ""; fields.time = "" }
                        }))
                        .disabled(type == "event")
                    if !fields.date.isEmpty {
                        DatePicker("Дата", selection: dateBinding, displayedComponents: .date)
                        Picker("Повторять", selection: $fields.recurrence) {
                            ForEach(repeats, id: \.0) { option in Text(option.1).tag(option.0) }
                        }
                        if fields.recurrence != "none" {
                            Toggle("Дата окончания серии", isOn: Binding(
                                get: { !fields.repeatUntil.isEmpty },
                                set: { fields.repeatUntil = $0 ? fields.date : "" }))
                            if !fields.repeatUntil.isEmpty {
                                DatePicker("Повторять до", selection: endDateBinding, displayedComponents: .date)
                            }
                            Text("Изменения относятся ко всей серии.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !fields.date.isEmpty {
                        timeField(type == "event" ? "Начало (ЧЧ:ММ)" : "Время (необязательно, ЧЧ:ММ)", value: $fields.time)
                    }
                    if type == "event" { timeField("Окончание (ЧЧ:ММ)", value: $fields.end) }
                }.listRowBackground(NestTheme.surface).disabled(saving || loadFailed)
                Section("Заметки") {
                    TextField("Добавить заметку", text: $fields.notes, axis: .vertical).lineLimit(3...8)
                }.listRowBackground(NestTheme.surface).disabled(saving || loadFailed)
                if let warning { Text(warning).foregroundStyle(.red) }
                if !valid && !fields.title.isEmpty {
                    Text("Проверьте дату, время, повторение и длину полей.").font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Label("Сохранение локально · демо", systemImage: "internaldrive")
                    Text("Напоминания и подзадачи пока не редактируются здесь.").font(.caption).foregroundStyle(.secondary)
                }.listRowBackground(NestTheme.surface)
            }
            .scrollContentBackground(.hidden).background(NestTheme.background)
            .navigationTitle(record == nil ? "Добавить" : "Редактирование")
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
                            do { try await save(type, fields); dismiss() }
                            catch { warning = error.localizedDescription }
                        }
                    }.disabled(saving || !valid || (record != nil && !changed))
                }
            }
            .onChange(of: type) { _, kind in
                if kind == "event" && fields.date.isEmpty { fields.date = NestCalendar.key(Date()) }
                if kind == "task" { fields.end = "" }
            }
            .onChange(of: fields.recurrence) { _, value in
                if value == "none" { fields.repeatUntil = "" }
            }
            .confirmationDialog("Закрыть без сохранения?", isPresented: $discard, titleVisibility: .visible) {
                Button("Не сохранять", role: .destructive) { dismiss() }
                Button("Продолжить редактирование", role: .cancel) {}
            }
        }.environment(\.locale, Locale(identifier: "ru_RU")).interactiveDismissDisabled(changed || saving)
    }

    private func timeField(_ label: String, value: Binding<String>) -> some View {
        TextField(label, text: value).keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
    }
}
#endif
