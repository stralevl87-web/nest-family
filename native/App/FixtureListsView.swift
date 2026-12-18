#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

@MainActor
struct FixtureListsView: View {
    let rows: [NestVisibleRecord]
    let busy: Bool
    let create: (String, String?) async throws -> Void
    let update: (NestVisibleRecord, String?, Bool?) async throws -> Void
    let remove: (NestVisibleRecord) -> Void
    var heading = "Списки"
    var saveDetails: ((NestVisibleRecord, NestListDetails) async throws -> Void)? = nil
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
    private var entries: [NestVisibleRecord] {
        guard let parent, selected != nil else { return [] }
        return rows.filter { $0.record.row.data.type == "entry" && $0.record.row.data.parent == parent && $0.record.row.data.deleted != true }
            .sorted { (($0.record.row.data.done == true ? 1 : 0), $0.record.row.data.title) < (($1.record.row.data.done == true ? 1 : 0), $1.record.row.data.title) }
    }

    var body: some View {
        List {
            if let message {
                Section { Text(message).foregroundStyle(.red) }.listRowBackground(NestTheme.surface)
            }
            if let selected {
                Section {
                    Button { parent = nil; title = "" } label: { Label("Все списки", systemImage: "chevron.left") }
                    Text(selected.record.row.data.title).font(.title2.bold())
                    Text("\(entries.filter { $0.record.row.data.done == true }.count) из \(entries.count) выполнено").font(.caption)
                    Button("Переименовать") { editing = selected }.disabled(blocked(selected))
                    Button("В корзину", role: .destructive) { remove(selected) }.disabled(blocked(selected))
                }.listRowBackground(NestTheme.surface)
                Section("Пункты") {
                    ForEach(entries) { entry in
                        HStack {
                            Button {
                                let done = entry.record.row.data.done != true
                                Task { await run { try await update(entry, nil, done) } }
                            } label: {
                                Image(systemName: entry.record.row.data.done == true ? "checkmark.circle.fill" : "circle").font(.title2).frame(minWidth: 44, minHeight: 44)
                            }.buttonStyle(.borderless).disabled(blocked(entry))
                                .accessibilityLabel("Изменить выполнение: " + entry.record.row.data.title)
                            Button { editing = entry } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.record.row.data.title).strikethrough(entry.record.row.data.done == true)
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
                Section("Семейные списки") {
                    ForEach(lists) { list in
                        Button { parent = list.id; title = "" } label: {
                            HStack {
                                Label(list.record.row.data.title, systemImage: "list.bullet.rectangle")
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                        }
                    }
                }.listRowBackground(NestTheme.surface)
            }
            Section(selected == nil ? "Новый список" : "Новый пункт") {
                TextField("Название", text: $title).disabled(working || busy)
                Button("Добавить") {
                    let value = title
                    let target = selected?.id
                    Task {
                        await run { try await create(value, target); title = "" }
                    }
                }.disabled(working || busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selected?.status == .reviewNeeded)
            }.listRowBackground(NestTheme.surface)
        }
        .scrollContentBackground(.hidden).background { NestTheme.background.ignoresSafeArea() }
        .navigationTitle(heading)
        .sheet(item: $detailRecord) { record in
            if let saveDetails {
                FamilyListDetailsEditor(record: record) { details in try await saveDetails(record, details) }
            }
        }
        .sheet(item: $editing) { item in
            FixtureRenameView(initial: item.record.row.data.title) { value in
                try await update(item, value, nil)
            }
        }
    }
    private func blocked(_ record: NestVisibleRecord) -> Bool {
        busy || working || record.status == .reviewNeeded || record.status == .awaitingCloudRead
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
