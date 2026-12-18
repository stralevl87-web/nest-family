#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

@MainActor
struct FixtureExtrasEditor: View {
    @Environment(\.dismiss) private var dismiss
    let record: NestVisibleRecord
    let save: (NestTaskExtras) async throws -> Void
    private let initial: NestTaskExtras
    private let validSource: Bool
    @State private var extras: NestTaskExtras
    @State private var newSubtask = ""
    @State private var saving = false
    @State private var discard = false
    @State private var message: String?
    private let offsets = [0:"В момент начала",5:"За 5 минут",15:"За 15 минут",30:"За 30 минут",60:"За час",1440:"За сутки"]

    init(record: NestVisibleRecord, save: @escaping (NestTaskExtras) async throws -> Void) {
        self.record = record; self.save = save
        let decoded = try? NestTaskExtras(record: record.record)
        validSource = decoded != nil
        let value = decoded ?? NestTaskExtras()
        initial = value; _extras = State(initialValue: value)
    }

    private var changed: Bool { extras != initial || !newSubtask.isEmpty }
    var body: some View {
        NavigationStack {
            Form {
                Section("Напоминания") {
                    if record.record.row.data.type == "task" {
                        TextField("Время (ЧЧ:ММ)", text: $extras.reminderTime).keyboardType(.numbersAndPunctuation)
                    } else {
                        ForEach(NestTaskExtras.allowedOffsets, id: \.self) { offset in
                            Toggle(offsets[offset] ?? String(offset), isOn: Binding(
                                get: { extras.reminderOffsets.contains(offset) },
                                set: { enabled in
                                    if enabled { if !extras.reminderOffsets.contains(offset) { extras.reminderOffsets.append(offset) } }
                                    else { extras.reminderOffsets.removeAll { $0 == offset } }
                                }))
                        }
                    }
                    Text("Часовой пояс: " + extras.reminderTz).font(.caption)
                    Text("Демо: параметры сохраняются, уведомления не отправляются.").font(.caption).foregroundStyle(.secondary)
                }.disabled(saving || !validSource)
                if record.record.row.data.type == "task" {
                    Section("Подзадачи") {
                        if record.record.row.data.isRecurring {
                            Text("Подзадачи доступны для разовых задач.").foregroundStyle(.secondary)
                        }
                        ForEach(extras.subtasks.indices, id: \.self) { index in
                            Toggle(extras.subtasks[index].title, isOn: $extras.subtasks[index].done)
                        }.onDelete { extras.subtasks.remove(atOffsets: $0) }
                        if !record.record.row.data.isRecurring {
                            TextField("Новая подзадача", text: $newSubtask)
                            Button("Добавить подзадачу") {
                                let title = newSubtask.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !title.isEmpty, title.utf16.count <= 120,
                                      extras.subtasks.count < 30,
                                      !extras.subtasks.contains(where: { $0.title == title }) else {
                                    message = "Проверьте длину, количество и уникальность названия."
                                    return
                                }
                                extras.subtasks.append(NestSubtask(title: title))
                                newSubtask = ""; message = nil
                            }.disabled(newSubtask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }.disabled(saving || !validSource)
                }
                if !validSource { Text("Не удалось безопасно открыть параметры.").foregroundStyle(.red) }
                if let message { Text(message).foregroundStyle(.red) }
            }
            .navigationTitle("Дополнительно")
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
                            do { try await save(extras); dismiss() }
                            catch { message = error.localizedDescription }
                        }
                    }.disabled(saving || !validSource || extras == initial || !newSubtask.isEmpty)
                }
            }
            .confirmationDialog("Закрыть без сохранения?", isPresented: $discard) {
                Button("Не сохранять", role: .destructive) { dismiss() }
                Button("Продолжить", role: .cancel) {}
            }
        }.interactiveDismissDisabled(changed || saving)
    }
}
#endif
