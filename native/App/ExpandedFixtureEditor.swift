#if DEBUG || NEST_FAMILY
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
    @State private var draftID = UUID()
    @State private var draftLoaded = false
    @State private var staleDraft: NestEditorDraft?
    @State private var draftReadFailed = false
    private let draftStore: NestDraftStore?
    private let creationKey: String
    private let initial: NestTaskFields
    private let initialType: String
    private let record: NestVisibleRecord?
    private let save: (String, NestTaskFields, UUID) async throws -> Void
    private let loadFailed: Bool
    private let repeats: [(String, String)] = [
        ("none","Не повторять"),("daily","Ежедневно"),("weekdays","По будням"),
        ("weekly","Еженедельно"),("biweekly","Раз в две недели"),
        ("monthly","Ежемесячно"),("yearly","Ежегодно")
    ]

    init(record: NestVisibleRecord?, defaultOwner: String, defaultDate: String, draftStore: NestDraftStore? = nil, initialKind: String = "task", initialRecurrence: String = "none", creationKey: String = "new-task-event",
         save: @escaping (String, NestTaskFields, UUID) async throws -> Void) {
        self.record = record
        self.save = save
        self.draftStore = draftStore
        self.creationKey = creationKey
        let existing = record.flatMap { try? NestTaskFields(record: $0.record) }
        let value = existing ?? NestTaskFields(owner: defaultOwner == "all" ? "g" : defaultOwner, date: defaultDate, recurrence: initialRecurrence)
        let kind = record?.record.row.data.type ?? initialKind
        initial = value
        initialType = kind
        loadFailed = record != nil && existing == nil
        _fields = State(initialValue: value)
        _type = State(initialValue: kind)
    }

    private var changed: Bool { fields != initial || type != initialType }
    private var valid: Bool { !loadFailed && !draftReadFailed && draftLoaded && staleDraft == nil && (try? fields.validate(type: type)) != nil }
    private var draftKey: String { record.map { "edit-" + $0.id } ?? creationKey }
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
                if let staleDraft {
                    Section("Незавершённый черновик") {
                        Text("Запись изменилась после создания черновика. Автоматически не перезаписываем её.")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(staleDraft.fields.title).textSelection(.enabled)
                        if !staleDraft.fields.notes.isEmpty { Text(staleDraft.fields.notes).textSelection(.enabled) }
                        Button("Удалить старый черновик", role: .destructive) {
                            do {
                                try draftStore?.clear(key: draftKey)
                                self.staleDraft = nil
                            } catch { warning = "Не удалось удалить черновик." }
                        }
                    }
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
                    Text("Напоминания и подзадачи можно настроить после сохранения задачи.").font(.caption).foregroundStyle(.secondary)
                }.listRowBackground(NestTheme.surface)
            }
            .scrollContentBackground(.hidden).background(NestTheme.background)
            .navigationTitle(record == nil ? "Добавить" : "Редактирование")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { if changed { discard = true } else { dismiss() } }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        Task {
                            saving = true
                            defer { saving = false }
                            do {
                                if let draftStore {
                                    try draftStore.save(NestEditorDraft(id: draftID, type: type, fields: fields,
                                        sourceID: record?.id, sourceRevision: record?.record.baseRevision, sourceNonce: record?.localNonce), key: draftKey)
                                }
                                try await save(type, fields, draftID)
                                try? draftStore?.clear(key: draftKey)
                                dismiss()
                            }
                            catch { warning = error.localizedDescription }
                        }
                    }.disabled(saving || !valid || (record != nil && !changed))
                }
            }
            .onAppear { loadDraft() }
            .onChange(of: fields) { _, _ in persistDraft() }
            .onChange(of: type) { _, kind in
                if kind == "event" && fields.date.isEmpty { fields.date = NestCalendar.key(Date()) }
                if kind == "task" { fields.end = "" }
                persistDraft()
            }
            .onChange(of: fields.recurrence) { _, value in
                if value == "none" { fields.repeatUntil = "" }
            }
            .alert("Закрыть без сохранения?", isPresented: $discard) {
                Button("Не сохранять", role: .destructive) {
                    do {
                        if staleDraft == nil && !draftReadFailed { try draftStore?.clear(key: draftKey) }
                        dismiss()
                    }
                    catch { warning = "Не удалось удалить черновик." }
                }
                Button("Продолжить редактирование", role: .cancel) {}
            }
        }.environment(\.locale, Locale(identifier: "ru_RU")).interactiveDismissDisabled(changed || saving)
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 550)
        #endif
    }

    private func loadDraft() {
        guard !draftLoaded else { return }
        defer { draftLoaded = true }
        guard let draftStore else { return }
        do {
            guard let saved = try draftStore.read(NestEditorDraft.self, key: draftKey) else { return }
            guard saved.matches(record) else { staleDraft = saved; return }
            draftID = saved.id
            fields = saved.fields; type = saved.type
        } catch {
            draftReadFailed = true
            warning = "Локальный черновик не прочитан. Он не будет перезаписан."
        }
    }

    private func persistDraft() {
        guard draftLoaded, !saving, staleDraft == nil, !draftReadFailed, !loadFailed, let draftStore else { return }
        do {
            if !changed {
                try draftStore.clear(key: draftKey)
                return
            }
            try draftStore.save(NestEditorDraft(id: draftID, type: type, fields: fields,
                sourceID: record?.id, sourceRevision: record?.record.baseRevision, sourceNonce: record?.localNonce),
                key: draftKey)
        } catch { warning = "Не удалось сохранить черновик на устройстве." }
    }

    private func timeField(_ label: String, value: Binding<String>) -> some View {
        #if os(iOS)
        TextField(label, text: value).keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
        #else
        TextField(label, text: value)
        #endif
    }
}
#endif

