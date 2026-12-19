#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

private extension NestContentKind {
    var title: String {
        switch self {
        case .checklist: return "Список"
        case .folder: return "Подпапка"
        case .note: return "Заметка"
        case .link: return "Ссылка"
        case .files: return "Фото и документы"
        }
    }
    var icon: String {
        switch self {
        case .checklist: return "checklist"
        case .folder: return "folder"
        case .note: return "note.text"
        case .link: return "link"
        case .files: return "paperclip"
        }
    }
}

@MainActor
struct FamilyCategoryContentView: View {
    let location: NestSpaceLocation
    let title: String
    let icon: String
    let rows: [NestVisibleRecord]
    let busy: Bool
    let family: FamilyBetaSession?
    let createEntry: (String, String?, UUID) async throws -> Void
    let update: (NestVisibleRecord, String?, Bool?) async throws -> Void
    let remove: (NestVisibleRecord) -> Void
    let saveDetails: (NestVisibleRecord, NestListDetails) async throws -> Void
    let schedule: (NestVisibleRecord, String, String, String) async throws -> Void
    let saveContent: (NestVisibleRecord?, String, NestFamilyContent, NestSpaceLocation, UUID) async throws -> Void
    let saveTask: (NestVisibleRecord?, String, NestTaskFields, NestSpaceLocation, String?, UUID) async throws -> Void
    var restTimer: RestTimerController? = nil
    var moveList: ((NestVisibleRecord, NestSpaceLocation?) async throws -> Void)? = nil
    var folderID: String? = nil

    private struct EditorRoute: Identifiable {
        let id = UUID()
        var record: NestVisibleRecord? = nil
        var kind: NestContentKind? = nil
        var taskType: String? = nil
        var recurring = false
    }
    @State private var editor: EditorRoute?
    @State private var attachment: NestVisibleRecord?
    @State private var query = ""
    @State private var onlyFavorites = false
    @State private var error: String?
    @State private var changing = false

    private var items: [NestVisibleRecord] {
        let values = NestFamilyContent.items(in: location, folderID: folderID, rows: rows)
        return values.filter { row in
            let content = NestFamilyContent(record: row.record)
            if onlyFavorites && !content.favorite { return false }
            let text = [row.record.row.data.title, row.record.row.data.notes ?? "", content.text, content.url].joined(separator: " ")
            return query.isEmpty || text.localizedCaseInsensitiveContains(query)
        }
    }
    private var defaultOwner: String { ["a","d"].contains(location.space) ? location.space : "g" }
    private var scope: String { location.space + "-" + location.category + "-" + (folderID ?? "root") }
    private var disabled: Bool { busy || changing || family?.closed == true }

    var body: some View {
        List {
            if let restTimer, folderID == nil {
                RestTimerPanel(controller: restTimer).listRowBackground(NestTheme.surface)
                RestActivityLibrary(controller: restTimer)
            }
            if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    NestFolderGlyph(icon: icon, style: .category(location.category), size: 46)
                    Text(query.isEmpty && !onlyFavorites ? "Папка пока пуста" : "Ничего не найдено").font(.headline)
                    if query.isEmpty && !onlyFavorites {
                        #if os(macOS)
                        Text("Нажмите «Добавить» над списком.").font(.caption).foregroundStyle(.secondary)
                        #else
                        Text("Нажмите +, чтобы добавить записи.").font(.caption).foregroundStyle(.secondary)
                        #endif
                    }
                }.padding(.vertical, 8).listRowBackground(NestTheme.surface)
            }
            ForEach(items) { row in
                itemRow(row)
                    .listRowBackground(NestTheme.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(NestTheme.background)
        .navigationTitle(title)
        .searchable(text: $query, prompt: "Поиск в папке")
        #if os(macOS)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 12) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Button { onlyFavorites.toggle() } label: {
                    Image(systemName: onlyFavorites ? "star.fill" : "star")
                }
                .help(onlyFavorites ? "Все записи" : "Избранное")
                .accessibilityLabel(onlyFavorites ? "Все записи" : "Избранное")
                Menu { creationActions } label: {
                    Label("Добавить", systemImage: "plus").labelStyle(.titleAndIcon)
                }
                .fixedSize()
                .disabled(disabled)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(NestTheme.surface)
        }
        #else
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { onlyFavorites.toggle() } label: {
                    Image(systemName: onlyFavorites ? "star.fill" : "star")
                }.accessibilityLabel(onlyFavorites ? "Все записи" : "Избранное")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu { creationActions } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                .accessibilityLabel("Добавить в папку").disabled(disabled)
            }
        }
        #endif
        .sheet(item: $editor) { route in
            if let type = route.taskType {
                ExpandedFixtureEditor(record: route.record, defaultOwner: defaultOwner,
                    defaultDate: NestCalendar.key(Date()), draftStore: family?.drafts,
                    initialKind: type, initialRecurrence: route.recurring ? "weekly" : "none",
                    creationKey: "space-task-" + scope + "-" + type) { kind, fields, id in
                        try await saveTask(route.record, kind, fields, location, folderID, id)
                    }
            } else if let kind = route.kind {
                FamilyContentEditor(record: route.record, kind: kind, folderID: folderID,
                    draftStore: family?.drafts, scope: scope) { name, content, id in
                        try await saveContent(route.record, name, content, location, id)
                    }
            }
        }
        .sheet(item: $attachment) { row in
            if let family { FamilyAttachmentView(family: family, entry: row) }
        }
    }

    @ViewBuilder private var creationActions: some View {
        ForEach(NestContentKind.allCases, id: \.rawValue) { kind in
            Button { editor = EditorRoute(kind: kind) } label: { Label(kind.title, systemImage: kind.icon) }
        }
        Divider()
        Button { editor = EditorRoute(taskType: "task") } label: { Label("Задача", systemImage: "checkmark.circle") }
        Button { editor = EditorRoute(taskType: "event") } label: { Label("Событие", systemImage: "calendar.badge.plus") }
        Button { editor = EditorRoute(taskType: "event", recurring: true) } label: { Label("Повторяющееся занятие", systemImage: "calendar.badge.clock") }
    }

    @ViewBuilder private func itemRow(_ row: NestVisibleRecord) -> some View {
        let content = NestFamilyContent(record: row.record)
        let type = row.record.row.data.type
        HStack(spacing: 8) {
            if type == "task" || type == "event" {
                Button { editor = EditorRoute(record: row, taskType: type) } label: {
                    label(row, symbol: type == "task" ? "checkmark.circle" : "calendar", subtitle: [row.record.row.data.date, row.record.row.data.time].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                }.buttonStyle(.borderless).disabled(row.status == .reviewNeeded)
            } else {
                switch content.kind {
                case .folder:
                    NavigationLink {
                        FamilyCategoryContentView(location: location, title: row.record.row.data.title, icon: "folder",
                            rows: rows, busy: busy, family: family, createEntry: createEntry, update: update,
                            remove: remove, saveDetails: saveDetails, schedule: schedule, saveContent: saveContent,
                            saveTask: saveTask, moveList: moveList, folderID: row.id)
                    } label: { label(row, symbol: content.kind.icon, subtitle: "") }
                case .checklist:
                    NavigationLink {
                        FixtureListsView(rows: rows.filter { $0.id == row.id || $0.record.row.data.parent == row.id },
                            busy: busy, create: createEntry, update: update, remove: remove,
                            heading: row.record.row.data.title, linkedRows: rows, defaultAssignee: defaultOwner,
                            schedule: schedule, saveDetails: saveDetails, restTimer: nil,
                            attachmentFamily: family, moveList: moveList, inputScope: scope,
                            categoryStyleID: location.category, categoryIcon: icon, initialParent: row.id)
                    } label: { label(row, symbol: content.kind.icon, subtitle: "") }
                case .files:
                    Button { attachment = row } label: {
                        label(row, symbol: content.kind.icon, subtitle: row.status == .cloudCopy ? "Фото и PDF" : "Ожидает синхронизации")
                    }.buttonStyle(.borderless).disabled(family == nil || row.status == .reviewNeeded)
                case .note:
                    Button { editor = EditorRoute(record: row, kind: content.kind) } label: {
                        label(row, symbol: content.kind.icon, subtitle: content.text)
                    }.buttonStyle(.borderless).disabled(row.status == .reviewNeeded)
                case .link:
                    if let url = content.webURL {
                        Link(destination: url) { label(row, symbol: content.kind.icon, subtitle: content.url) }
                    } else {
                        Button { editor = EditorRoute(record: row, kind: content.kind) } label: {
                            label(row, symbol: content.kind.icon, subtitle: "Проверьте ссылку")
                        }.buttonStyle(.borderless)
                    }
                }
            }
            Menu {
                if type == "list" {
                    Button { editor = EditorRoute(record: row, kind: content.kind) } label: { Label("Редактировать", systemImage: "pencil") }
                    Button {
                        var next = content
                        next.favorite.toggle()
                        Task { await change { try await saveContent(row, row.record.row.data.title, next, location, UUID()) } }
                    } label: { Label(content.favorite ? "Убрать из избранного" : "В избранное", systemImage: "star") }
                }
                Button(role: .destructive) {
                    if content.kind == .folder && !NestFamilyContent.items(in: location, folderID: row.id, rows: rows).isEmpty {
                        error = "Сначала освободите подпапку. Записи не удалены."
                    } else { remove(row) }
                } label: { Label("В корзину", systemImage: "trash") }
            } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 32, minHeight: 36) }
            .buttonStyle(.borderless).disabled(disabled || row.status == .reviewNeeded)
            .accessibilityLabel("Действия с записью")
        }
    }

    private func label(_ row: NestVisibleRecord, symbol: String, subtitle: String) -> some View {
        HStack(spacing: 9) {
            NestFolderGlyph(icon: symbol, style: .category(location.category), size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.record.row.data.title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
            if NestFamilyContent(record: row.record).favorite {
                Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
            }
            if row.status != .cloudCopy { Image(systemName: "internaldrive").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func change(_ action: () async throws -> Void) async {
        guard !changing else { return }
        changing = true; defer { changing = false }
        do { try await action(); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

@MainActor
private struct FamilyContentEditor: View {
    private struct Draft: Codable {
        var id: UUID
        var title: String
        var content: NestFamilyContent
        var sourceRevision: Int? = nil
        var sourceNonce: UUID? = nil
    }
    let record: NestVisibleRecord?
    let kind: NestContentKind
    let folderID: String?
    let draftStore: NestDraftStore?
    let scope: String
    let save: (String, NestFamilyContent, UUID) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Draft
    @State private var busy = false
    @State private var error: String?
    @State private var loaded = false
    @State private var unreadable = false
    @State private var discardDraft = false

    init(record: NestVisibleRecord?, kind: NestContentKind, folderID: String?,
         draftStore: NestDraftStore?, scope: String, save: @escaping (String, NestFamilyContent, UUID) async throws -> Void) {
        self.record = record; self.kind = kind; self.folderID = folderID
        self.draftStore = draftStore; self.scope = scope; self.save = save
        _draft = State(initialValue: Draft(id: UUID(), title: record?.record.row.data.title ?? "",
            content: record.map { NestFamilyContent(record: $0.record) } ?? .init(kind: kind, folderID: folderID),
            sourceRevision: record?.record.baseRevision, sourceNonce: record?.localNonce))
    }
    private var key: String { record.map { "space-content-edit-" + $0.id } ?? ("space-content-" + scope + "-" + kind.rawValue) }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Название", text: $draft.title)
                if kind == .note || kind == .link {
                    TextField("Заметка", text: $draft.content.text, axis: .vertical).lineLimit(4...12)
                }
                if kind == .link { TextField("https://…", text: $draft.content.url) }
                Toggle("Избранное", isOn: $draft.content.favorite)
                if kind == .files { Text("Сохраните раздел и откройте его, чтобы выбрать фотографии и файлы.").font(.caption).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            }.disabled(busy || unreadable || !loaded)
            .navigationTitle(kind.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        Task {
                            busy = true; defer { busy = false }
                            do {
                                try draftStore?.save(draft, key: key)
                                try await save(draft.title, draft.content, draft.id)
                                try? draftStore?.clear(key: key)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(busy || unreadable || !loaded || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (try? draft.content.validate()) == nil)
                }
            }
            .onAppear {
                guard !loaded else { return }
                defer { loaded = true }
                do {
                    if let stored = try draftStore?.read(Draft.self, key: key) {
                        guard stored.content.kind == kind, stored.content.folderID == draft.content.folderID,
                              stored.sourceRevision == record?.record.baseRevision, stored.sourceNonce == record?.localNonce else { throw NestCloudError.invalidResponse }
                        draft = stored
                    }
                } catch { unreadable = true; self.error = "Не удалось прочитать черновик. Он не будет перезаписан." }
            }
            .toolbar {
                if unreadable { ToolbarItem { Button("Удалить черновик", role: .destructive) { discardDraft = true } } }
            }
            .confirmationDialog("Удалить старый черновик?", isPresented: $discardDraft) {
                Button("Удалить", role: .destructive) {
                    do { try draftStore?.clear(key: key); unreadable = false; error = nil }
                    catch { self.error = error.localizedDescription }
                }
                Button("Отмена", role: .cancel) {}
            }
            .onChange(of: draft.title) { _, _ in persist() }
            .onChange(of: draft.content) { _, _ in persist() }
        }.interactiveDismissDisabled(busy)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 340)
        #endif
    }
    private func persist() {
        guard loaded, !unreadable, !busy else { return }
        do { try draftStore?.save(draft, key: key) }
        catch { self.error = "Не удалось сохранить черновик на устройстве." }
    }
}
#endif
