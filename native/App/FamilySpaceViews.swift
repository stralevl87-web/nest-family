import SwiftUI
import NestCore

struct FamilySpaceStrip: View {
    let open: (NestFamilySpace) -> Void
    var body: some View {
        HStack(spacing: 6) {
            ForEach(NestFamilySpaces.spaces) { space in
                Button { open(space) } label: {
                    VStack(spacing: 5) {
                        NestFamilyGlyph(member: space.id, size: 32)
                        Text(space.title).font(.caption.weight(.medium))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .padding(.vertical, 5)
                    .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(NestFolderStyle.family(space.id).ink.opacity(0.13), lineWidth: 1) }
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
    let saveContent: (NestVisibleRecord?, String, NestFamilyContent, NestSpaceLocation, UUID) async throws -> Void
    let saveTask: (NestVisibleRecord?, String, NestTaskFields, NestSpaceLocation, String?, UUID) async throws -> Void
    var restTimer: RestTimerController? = nil
    var attachmentFamily: FamilyBetaSession? = nil
    var moveList: ((NestVisibleRecord, NestSpaceLocation?) async throws -> Void)? = nil
    var widgetLocation: NestSpaceLocation? = nil
    var widgetFolderID: String? = nil
    @State private var widgetFolderOpened = false
    @State private var routedFolderID: String?
    @State private var layouts: [NestCategoryLayout] = []
    @State private var editingCategories = false
    @Environment(\.dismiss) private var dismiss
    @State private var selectedCategory: NestSpaceCategory?
    @State private var deleting: NestVisibleRecord?
    let deleteRecord: (NestVisibleRecord) async throws -> Void
    var closePane: (() -> Void)? = nil
    @State private var error: String?

    private var categories: [NestSpaceCategory] {
        NestCategoryLayout.resolved(space: space, layout: layouts.first { $0.space == space.id }, rows: rows)
    }

    private var listCounts: [String: Int] {
        var counts: [String: Int] = [:]
        for row in rows where row.record.row.data.deleted != true {
            if let location = NestFamilySpaces.location(of: row.record), location.space == space.id {
                counts[location.category, default: 0] += 1
            }
        }
        return counts
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        NestFamilyGlyph(member: space.id, size: 50)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(space.title).font(.title2.bold())
                            Text("Семейная папка").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if attachmentFamily != nil {
                            Button { editingCategories = true } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.headline).foregroundStyle(NestTheme.accent)
                                    .frame(width: 44, height: 44)
                                    .background(NestTheme.inset, in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(.plain).accessibilityLabel("Настроить категории")
                        }
                    }
                    .padding(14)
                    .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 18))

                    let counts = listCounts
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 145, maximum: 280), spacing: 10, alignment: .top)], spacing: 10) {
                        ForEach(categories) { category in
                            Button { selectedCategory = category } label: {
                                categoryCard(category, count: counts[category.id, default: 0])
                            }.buttonStyle(.plain)
                        }
                    }
                    if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                }
                .padding(14)
                .frame(maxWidth: 840)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .task {
                if let attachmentFamily { layouts = attachmentFamily.cachedCategoryLayouts() }
                if !widgetFolderOpened, let widgetLocation, widgetLocation.space == space.id {
                    widgetFolderOpened = true
                    routedFolderID = widgetFolderID
                    selectedCategory = categories.first { $0.id == widgetLocation.category }
                }
                guard let attachmentFamily else { return }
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
                let destinationID = widgetLocation == location ? routedFolderID : nil
                let destinationTitle = destinationID.flatMap { id in rows.first { $0.id == id }?.record.row.data.title } ?? category.title
                FamilyCategoryContentView(location: location, title: destinationTitle, icon: destinationID == nil ? category.icon : "folder",
                    rows: rows, busy: busy, family: attachmentFamily,
                    createEntry: { title, parent, id in try await create(title, parent, nil, id) },
                    update: update, remove: { deleting = $0 }, saveDetails: saveDetails,
                    schedule: schedule, saveContent: saveContent, saveTask: saveTask,
                    restTimer: category.id == "rest" || category.id == "leisure" ? restTimer : nil,
                    moveList: moveList, folderID: destinationID)

            }
            .onChange(of: selectedCategory) { _, category in if category == nil { routedFolderID = nil } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { if let closePane { closePane() } else { dismiss() } } }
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

    private func categoryCard(_ category: NestSpaceCategory, count: Int) -> some View {
        let style = NestFolderStyle.category(category.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                NestFolderGlyph(icon: category.icon, style: style, size: 40)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.medium))
                    .foregroundStyle(style.ink).accessibilityHidden(true)
            }
            Text(category.title).font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 4) {
                Image(systemName: "tray").accessibilityHidden(true)
                Text(String(count)).monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(style.ink.opacity(0.18), lineWidth: 1) }
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(category.title + ", записей: " + String(count))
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
                        Text(NestFamilySpaces.alexeyName).tag("a")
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
                        Text(key == "a" ? NestFamilySpaces.alexeyName : "Диана")
                    }.padding(8).frame(maxWidth: .infinity)
                        .background(current == key ? NestTheme.inset : NestTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).accessibilityAddTraits(current == key ? .isSelected : [])
            }
        }
    }
}

