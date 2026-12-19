#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

@MainActor
struct FixtureListsView: View {
    let rows: [NestVisibleRecord]
    let busy: Bool
    let create: (String, String?, UUID) async throws -> Void
    let update: (NestVisibleRecord, String?, Bool?) async throws -> Void
    let remove: (NestVisibleRecord) -> Void
    var heading = "Списки"
    var linkedRows: [NestVisibleRecord] = []
    var defaultAssignee = "g"
    var schedule: ((NestVisibleRecord, String, String, String) async throws -> Void)? = nil
    @State private var scheduling: NestVisibleRecord?
    var saveDetails: ((NestVisibleRecord, NestListDetails) async throws -> Void)? = nil
    var restTimer: RestTimerController? = nil
    var attachmentFamily: FamilyBetaSession? = nil
    var moveList: ((NestVisibleRecord, NestSpaceLocation?) async throws -> Void)? = nil
    var inputScope = "unfiled"
    var categoryStyleID = "folder"
    var categoryIcon = "folder"
    var initialParent: String? = nil
    @State private var initialParentApplied = false
    private var folderStyle: NestFolderStyle { .category(categoryStyleID) }
    @State private var draftID = UUID()
    @State private var inputLoaded = false
    @State private var loadedInputKey: String?
    @State private var inputReadFailed = false
    @State private var moving: NestVisibleRecord?
    @State private var detailRecord: NestVisibleRecord?
    @State private var parent: String?
    @State private var title = ""
    @State private var editing: NestVisibleRecord?
    @State private var message: String?
    @State private var working = false

    private var lists: [NestVisibleRecord] {
        rows.filter { $0.record.row.data.type == "list" && $0.record.row.data.deleted != true }
            .sorted { $0.record.row.data.title < $1.record.row.data.title }
    }
    private var selected: NestVisibleRecord? { lists.first { $0.id == parent } }
    private var draftKey: String { selected.map { "list-entry-" + $0.id } ?? "list-root-" + inputScope }
    private func completed(_ entry: NestVisibleRecord) -> Bool { NestListTaskLink.completed(entry, rows: linkedRows) }
    private var entries: [NestVisibleRecord] {
        guard let parent, selected != nil else { return [] }
        return rows.filter { $0.record.row.data.type == "entry" && $0.record.row.data.parent == parent && $0.record.row.data.deleted != true }
            .sorted { ((completed($0) ? 1 : 0), $0.record.row.data.title) < ((completed($1) ? 1 : 0), $1.record.row.data.title) }
    }

    var body: some View {
        List {
            if let restTimer {
                RestTimerPanel(controller: restTimer).listRowBackground(NestTheme.surface)
                if selected == nil { RestActivityLibrary(controller: restTimer) }
            }
            if let message {
                Section { Text(message).foregroundStyle(.red) }.listRowBackground(NestTheme.surface)
            }
            if let selected {
                Section {
                    if initialParent == nil { Button { parent = nil } label: { Label("Все списки", systemImage: "chevron.left") } }
                    HStack(spacing: 12) {
                        NestFolderGlyph(icon: "checklist", style: folderStyle, size: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(selected.record.row.data.title).font(.headline)
                            Text("\(entries.filter { completed($0) }.count) из \(entries.count) выполнено")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    ProgressView(value: Double(entries.filter { completed($0) }.count), total: Double(max(1, entries.count)))
                        .tint(folderStyle.ink)
                    Button("Переименовать") { editing = selected }.disabled(blocked(selected))
                    if moveList != nil && attachmentFamily != nil {
                        Button { moving = selected } label: { Label("Переместить список", systemImage: "folder") }.disabled(blocked(selected))
                    }
                    Button("В корзину", role: .destructive) { remove(selected) }.disabled(blocked(selected))
                }.listRowBackground(NestTheme.surface)
                Section("Пункты") {
                    ForEach(entries) { entry in
                        HStack {
                            Button {
                                let done = !completed(entry)
                                Task { await run { try await update(entry, nil, done) } }
                            } label: {
                                Image(systemName: completed(entry) ? "checkmark.circle.fill" : "circle").font(.title2)
                                    .foregroundStyle(completed(entry) ? folderStyle.ink : Color.secondary)
                                    .frame(minWidth: 44, minHeight: 44)
                            }.buttonStyle(.borderless).disabled(blocked(entry))
                                .accessibilityLabel("Изменить выполнение: " + entry.record.row.data.title)
                            Button { editing = entry } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.record.row.data.title).strikethrough(completed(entry))
                                    if let details = try? NestListDetails(record: entry.record) {
                                        if !details.notes.isEmpty { Text(details.notes).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                                        if let minutes = details.minutes { Text("\(minutes) мин").font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                            }.buttonStyle(.borderless).disabled(blocked(entry))
                            Spacer()
                            if let url = (try? NestListDetails(record: entry.record))?.webURL {
                                Link(destination: url) { Image(systemName: "link").frame(minWidth: 32, minHeight: 44) }
                                    .accessibilityLabel("Открыть ссылку")
                            }
                            if saveDetails != nil {
                                Button { detailRecord = entry } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 32, minHeight: 44) }
                                    .buttonStyle(.borderless).disabled(blocked(entry)).accessibilityLabel("Заметка, ссылка и длительность")
                            }
                            if let task = NestListTaskLink.task(for: entry, rows: linkedRows) {
                                Image(systemName: "calendar.badge.checkmark")
                                    .foregroundStyle(NestTheme.accent)
                                    .help("В плане: " + (task.record.row.data.date ?? "Без срока"))
                                    .accessibilityLabel("Запланировано: " + (task.record.row.data.date ?? "Без срока"))
                            } else if schedule != nil && NestListTaskLink.task(for: entry, rows: linkedRows, includeDeleted: true) == nil {
                                Button { scheduling = entry } label: { Image(systemName: "calendar.badge.plus").frame(minWidth: 32, minHeight: 44) }
                                    .buttonStyle(.borderless).disabled(blocked(entry)).accessibilityLabel("Запланировать задачу")
                            }
                            if let restTimer, let details = try? NestListDetails(record: entry.record),
                               let minutes = details.minutes, (1...720).contains(minutes) {
                                Button {
                                    Task { await restTimer.start(title: entry.record.row.data.title, minutes: minutes) }
                                } label: {
                                    Image(systemName: "play.circle.fill").font(.title2).frame(minWidth: 38, minHeight: 44)
                                }.buttonStyle(.borderless).accessibilityLabel("Начать отдых: " + entry.record.row.data.title)
                            }
                            if entry.status != .cloudCopy { Image(systemName: "internaldrive").foregroundStyle(.secondary) }
                            #if os(macOS)
                            Button(role: .destructive) { remove(entry) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).disabled(blocked(entry))
                            #endif
                        }
                        #if os(iOS)
                        .swipeActions { Button(role: .destructive) { remove(entry) } label: { Label("В корзину", systemImage: "trash") }.disabled(blocked(entry)) }
                        #endif
                    }
                }.listRowBackground(NestTheme.surface)
            } else {
                Section(restTimer == nil ? "Семейные списки" : "Свои списки занятий") {
                    if lists.isEmpty {
                        HStack(spacing: 12) {
                            NestFolderGlyph(icon: categoryIcon, style: folderStyle, size: 40)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Пока нет списков").font(.subheadline.weight(.medium))
                                Text("Добавьте первый список ниже.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    ForEach(lists) { list in
                        Button { parent = list.id } label: {
                            HStack {
                                NestFolderGlyph(icon: "list.bullet.rectangle", style: folderStyle, size: 36)
                                Text(list.record.row.data.title).font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color.primary)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }.listRowBackground(NestTheme.surface)
            }
            if initialParent == nil || selected != nil {
            Section(selected == nil ? "Новый список" : "Новый пункт") {
                TextField("Название", text: Binding(get: { title }, set: { value in
                    title = value; persistInput()
                })).disabled(working || !inputLoaded || loadedInputKey != draftKey || inputReadFailed)
                Button("Добавить") {
                    let value = title
                    let target = selected?.id
                    let id = draftID, key = draftKey
                    Task {
                        await run {
                            try attachmentFamily?.drafts.save(NestInputDraft(id: id, title: value), key: key)
                            try await create(value, target, id)
                            try? attachmentFamily?.drafts.clear(key: key)
                            if draftKey == key { title = ""; draftID = UUID() }
                        }
                    }
                }.disabled(working || busy || !inputLoaded || loadedInputKey != draftKey || inputReadFailed || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selected?.status == .reviewNeeded)
            }.listRowBackground(NestTheme.surface)
            }
        }
        .scrollContentBackground(.hidden).background { NestTheme.background.ignoresSafeArea() }
        .navigationTitle(heading)
        .onAppear { if !initialParentApplied { initialParentApplied = true; parent = initialParent } }
        .onChange(of: draftKey, initial: true) { _, _ in restoreInput() }
        .sheet(item: $moving) { record in
            if let attachmentFamily, let moveList {
                FamilyListMoveEditor(family: attachmentFamily, record: record, rows: linkedRows) { destination in
                    try await moveList(record, destination)
                    parent = nil
                }
            }
        }
        .sheet(item: $scheduling) { entry in
            if let schedule {
                ListScheduleEditor(entry: entry, defaultOwner: defaultAssignee) { owner, day, time in
                    try await schedule(entry, owner, day, time)
                }
            }
        }
        .sheet(item: $detailRecord) { record in
            if let saveDetails {
                FamilyListDetailsEditor(record: record, attachmentFamily: attachmentFamily) { details in try await saveDetails(record, details) }
            }
        }
        .sheet(item: $editing) { item in
            FixtureRenameView(initial: item.record.row.data.title) { value in
                try await update(item, value, nil)
            }
        }
    }
    private func restoreInput() {
        inputLoaded = false; inputReadFailed = false
        let key = draftKey
        defer { loadedInputKey = key; inputLoaded = true }
        do {
            if let saved = try attachmentFamily?.drafts.read(NestInputDraft.self, key: draftKey) {
                title = saved.title; draftID = saved.id
            } else { title = ""; draftID = UUID() }
        } catch {
            title = ""; draftID = UUID()
            inputReadFailed = true
            message = "Локальный черновик не прочитан и не будет перезаписан."
        }
    }
    private func persistInput() {
        guard inputLoaded, loadedInputKey == draftKey, !inputReadFailed, let store = attachmentFamily?.drafts else { return }
        do {
            if title.isEmpty { try store.clear(key: draftKey) }
            else { try store.save(NestInputDraft(id: draftID, title: title), key: draftKey) }
        } catch { message = "Не удалось сохранить черновик на устройстве." }
    }

    private func blocked(_ record: NestVisibleRecord) -> Bool {
        busy || working || record.status == .reviewNeeded ||
        NestListTaskLink.task(for: record, rows: linkedRows).map { $0.status == .reviewNeeded } == true
    }
    private func run(_ action: () async throws -> Void) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do { try await action(); message = nil }
        catch { message = error.localizedDescription }
    }
}

@MainActor
struct FixtureRenameView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var saving = false
    @State private var message: String?
    @State private var discard = false
    let initial: String
    let save: (String) async throws -> Void
    init(initial: String, save: @escaping (String) async throws -> Void) {
        self.initial = initial; self.save = save
        _title = State(initialValue: initial)
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Название", text: $title).disabled(saving).listRowBackground(NestTheme.surface)
                if let message { Text(message).foregroundStyle(.red) }
            }.scrollContentBackground(.hidden).background { NestTheme.background.ignoresSafeArea() }.navigationTitle("Переименовать")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") { if title != initial { discard = true } else { dismiss() } }.disabled(saving)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") {
                            Task {
                                saving = true
                                defer { saving = false }
                                do { try await save(title); dismiss() }
                                catch { message = error.localizedDescription }
                            }
                        }.disabled(saving || title == initial || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .alert("Закрыть без сохранения?", isPresented: $discard) {
                    Button("Не сохранять", role: .destructive) { dismiss() }
                    Button("Продолжить", role: .cancel) {}
                }
        }.interactiveDismissDisabled(saving || title != initial)
    }
}
#endif

