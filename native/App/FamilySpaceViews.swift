import SwiftUI
import NestCore

struct FamilySpaceStrip: View {
    let open: (NestFamilySpace) -> Void
    var body: some View {
        HStack(spacing: 6) {
            ForEach(NestFamilySpaces.spaces) { space in
                Button { open(space) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: space.icon).font(.title2)
                        Text(space.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .padding(.vertical, 4)
                    .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Открыть папку: " + space.title)
            }
        }
    }
}

@MainActor
struct FamilySpaceFolderView: View {
    let space: NestFamilySpace
    let rows: [NestVisibleRecord]
    let busy: Bool
    let create: (String, String?, NestSpaceLocation?, UUID) async throws -> Void
    let update: (NestVisibleRecord, String?, Bool?) async throws -> Void
    let saveDetails: (NestVisibleRecord, NestListDetails) async throws -> Void
    let schedule: (NestVisibleRecord, String, String, String) async throws -> Void
    var restTimer: RestTimerController? = nil
    var attachmentFamily: FamilyBetaSession? = nil
    var moveList: ((NestVisibleRecord, NestSpaceLocation?) async throws -> Void)? = nil
    @State private var layouts: [NestCategoryLayout] = []
    @State private var editingCategories = false
    @Environment(\.dismiss) private var dismiss
    @State private var selectedCategory: NestSpaceCategory?
    @State private var deleting: NestVisibleRecord?
    let deleteRecord: (NestVisibleRecord) async throws -> Void
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(NestCategoryLayout.resolved(space: space, layout: layouts.first { $0.space == space.id }, rows: rows)) { category in
                    let location = NestSpaceLocation(space: space.id, category: category.id)
                    Button { selectedCategory = category } label: {
                        HStack {
                            Label(category.title, systemImage: category.icon)
                            Spacer()
                            Text("\(NestFamilySpaces.lists(in: location, rows: rows).filter { $0.record.row.data.type == "list" }.count)")
                                .foregroundStyle(.secondary).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .listRowBackground(NestTheme.surface)
                }
                if attachmentFamily != nil {
                    Button { editingCategories = true } label: { Label("Настроить категории", systemImage: "slider.horizontal.3") }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .task {
                guard let attachmentFamily else { return }
                layouts = attachmentFamily.cachedCategoryLayouts()
                if let updated = try? await attachmentFamily.readCategoryLayouts() { layouts = updated }
            }
            .sheet(isPresented: $editingCategories) {
                if let attachmentFamily {
                    FamilyCategoryEditor(family: attachmentFamily, space: space) { saved in
                        layouts.removeAll { $0.space == saved.space }
                        layouts.append(saved)
                    }
                }
            }
            .navigationTitle(space.title)
            .scrollContentBackground(.hidden)
            .background(NestTheme.background)
            .navigationDestination(item: $selectedCategory) { category in
                let location = NestSpaceLocation(space: space.id, category: category.id)
                FixtureListsView(
                    rows: NestFamilySpaces.lists(in: location, rows: rows),
                    busy: busy,
                    create: { title, parent, id in try await create(title, parent, parent == nil ? location : nil, id) },
                    update: update, remove: { deleting = $0 },
                    heading: category.title, linkedRows: rows, defaultAssignee: ["a","d"].contains(space.id) ? space.id : "g", schedule: schedule, saveDetails: saveDetails, restTimer: category.id == "rest" || category.id == "leisure" ? restTimer : nil, attachmentFamily: attachmentFamily, moveList: moveList, inputScope: space.id + "-" + category.id
                )
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .confirmationDialog("Переместить в корзину?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { record in
                Button("В корзину", role: .destructive) {
                    Task {
                        do { try await deleteRecord(record); error = nil }
                        catch { self.error = error.localizedDescription }
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: { record in Text(record.record.row.data.title) }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 480)
        #endif
    }
}

@MainActor
struct FamilyListDetailsEditor: View {
    let record: NestVisibleRecord
    let attachmentFamily: FamilyBetaSession?
    @State private var showingAttachments = false
    let save: (NestListDetails) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var details: NestListDetails
    @State private var duration: String
    @State private var busy = false
    @State private var error: String?

    init(record: NestVisibleRecord, attachmentFamily: FamilyBetaSession? = nil, save: @escaping (NestListDetails) async throws -> Void) {
        self.record = record; self.save = save; self.attachmentFamily = attachmentFamily
        let current = (try? NestListDetails(record: record.record)) ?? NestListDetails()
        _details = State(initialValue: current)
        _duration = State(initialValue: current.minutes.map { String($0) } ?? "")
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Заметка") { TextEditor(text: $details.notes).frame(minHeight: 100) }
                Section("Ссылка") {
                    TextField("https://…", text: $details.link)
                    if let url = details.webURL { Link("Открыть ссылку", destination: url) }
                }
                if attachmentFamily != nil {
                    Section("Файлы") {
                        Button { showingAttachments = true } label: {
                            Label("Фото, скриншоты и PDF", systemImage: "paperclip")
                        }.disabled(busy || record.status != .cloudCopy)
                        if record.status != .cloudCopy {
                            Text("Вложения доступны после синхронизации пункта списка.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Продолжительность") {
                    TextField("Минуты (необязательно)", text: $duration)
                    Text("От 1 до 720 минут.").font(.caption).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle(record.record.row.data.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        Task {
                            busy = true; defer { busy = false }
                            do {
                                var next = details
                                let value = duration.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !value.isEmpty && Int(value) == nil { throw NestCloudError.invalidResponse }
                                next.minutes = Int(value)
                                try next.validate()
                                try await save(next)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(busy)
                }
            }
        }.sheet(isPresented: $showingAttachments) {
            if let attachmentFamily { FamilyAttachmentView(family: attachmentFamily, entry: record) }
        }.interactiveDismissDisabled(busy)
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 370)
        #endif
    }
}

@MainActor
struct ListScheduleEditor: View {
    let entry: NestVisibleRecord
    let save: (String, String, String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var owner: String
    @State private var date = Date()
    @State private var hasTime = false
    @State private var time = Date()
    @State private var busy = false
    @State private var error: String?

    init(entry: NestVisibleRecord, defaultOwner: String, save: @escaping (String, String, String) async throws -> Void) {
        self.entry = entry; self.save = save
        _owner = State(initialValue: ["a","d","g"].contains(defaultOwner) ? defaultOwner : "g")
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Задача") { Text(entry.record.row.data.title) }
                Section("Когда и для кого") {
                    Picker("Для кого", selection: $owner) {
                        Text("Лёша").tag("a")
                        Text("Диана").tag("d")
                        Text("Общие").tag("g")
                    }
                    DatePicker("Дата", selection: $date, displayedComponents: .date)
                    Toggle("Указать время", isOn: $hasTime)
                    if hasTime { DatePicker("Время", selection: $time, displayedComponents: .hourAndMinute) }
                }
                Text("Выполнение в списке и календаре будет общим.").font(.caption).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .disabled(busy)
            .navigationTitle("Запланировать")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("В план") {
                        Task {
                            busy = true; defer { busy = false }
                            let parts = NestCalendar.calendar().dateComponents([.hour,.minute], from: time)
                            let clock = hasTime ? String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0) : ""
                            do { try await save(owner, NestCalendar.key(date), clock); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    }.disabled(busy)
                }
            }
        }.interactiveDismissDisabled(busy)
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
    }
}

struct DayProfileChoice: View {
    var current = ""
    let select: (String) -> Void
    var body: some View {
        HStack {
            Text("Я —").font(.subheadline).foregroundStyle(.secondary)
            ForEach(["a","d"], id: \.self) { key in
                Button {
                    select(key)
                } label: {
                    HStack(spacing: 4) {
                        if current == key { Image(systemName: "checkmark") }
                        Text(key == "a" ? "Лёша" : "Диана")
                    }.padding(8).frame(maxWidth: .infinity)
                        .background(current == key ? NestTheme.inset : NestTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).accessibilityAddTraits(current == key ? .isSelected : [])
            }
        }
    }
}
