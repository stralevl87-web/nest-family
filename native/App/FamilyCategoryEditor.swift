#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

@MainActor
struct FamilyCategoryEditor: View {
    let family: FamilyBetaSession
    let space: NestFamilySpace
    let onSaved: (NestCategoryLayout) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var original: NestCategoryLayout?
    @State private var names: [NestCategoryName] = []
    @State private var newTitle = ""
    @State private var working = false
    @State private var error: String?

    private var candidate: NestCategoryLayout? {
        guard let original else { return nil }
        let value = NestCategoryLayout(space: space.id, revision: original.revision, categories: names)
        return (try? value.validate(previous: original)) != nil ? value : nil
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Категории") {
                    ForEach(Array(names.indices), id: \.self) { index in
                        HStack {
                            NestFolderGlyph(icon: space.categories.first(where: { $0.id == names[index].id })?.icon ?? "folder", style: .category(names[index].id), size: 32)
                            TextField("Название", text: $names[index].title)
                            Button { names.swapAt(index, index - 1) } label: {
                                Image(systemName: "chevron.up")
                            }.buttonStyle(.borderless).disabled(index == 0)
                            Button { names.swapAt(index, index + 1) } label: {
                                Image(systemName: "chevron.down")
                            }.buttonStyle(.borderless).disabled(index == names.count - 1)
                        }
                    }
                }
                if original != nil {
                    Section("Новая категория") {
                        TextField("Название", text: $newTitle)
                        Button("Добавить") {
                            names.append(.init(id: UUID().uuidString.lowercased(),
                                title: newTitle.trimmingCharacters(in: .whitespacesAndNewlines)))
                            newTitle = ""
                        }.disabled(names.count >= 60 || newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if candidate == nil { Text("Названия должны быть уникальными, от 1 до 80 символов.").font(.caption).foregroundStyle(.secondary) }
                }
                if working { ProgressView() }
                if let error {
                    Text(error).foregroundStyle(.red)
                    if original == nil { Button("Повторить") { Task { await load() } }.disabled(working) }
                }
            }.disabled(working)
            .navigationTitle("Категории · " + space.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(working) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        guard let candidate else { return }
                        Task {
                            working = true; defer { working = false }
                            do {
                                let saved = try await family.writeCategoryLayout(candidate)
                                onSaved(saved); dismiss()
                            } catch { self.error = "Изменения не подтверждены. Повторите сохранение или заново откройте редактор." }
                        }
                    }.disabled(working || candidate == nil || candidate?.categories == original?.categories)
                }
            }
            .task { await load() }
        }.interactiveDismissDisabled(working)
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 500)
        #endif
    }
    private func load() async {
        guard !working else { return }
        working = true; defer { working = false }
        do {
            let layouts = try await family.readCategoryLayouts()
            let value = layouts.first { $0.space == space.id } ?? .initial(space)
            original = value; names = value.categories; error = nil
        } catch { self.error = "Не удалось загрузить настройки категорий. Проверьте интернет." }
    }
}

@MainActor
struct FamilyListMoveEditor: View {
    let family: FamilyBetaSession
    let record: NestVisibleRecord
    let rows: [NestVisibleRecord]
    let save: (NestSpaceLocation?) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var layouts: [NestCategoryLayout] = []
    @State private var destination: NestSpaceLocation?
    @State private var working = false
    @State private var error: String?
    @State private var expanded: Set<String> = []

    init(family: FamilyBetaSession, record: NestVisibleRecord, rows: [NestVisibleRecord],
         save: @escaping (NestSpaceLocation?) async throws -> Void) {
        self.family = family; self.record = record; self.rows = rows; self.save = save
        let current = NestFamilySpaces.location(of: record.record)
        _destination = State(initialValue: current)
        _expanded = State(initialValue: current.map { Set([$0.space]) } ?? [])
    }
    var body: some View {
        NavigationStack {
            List {
                Section { Text(record.record.row.data.title).font(.headline) }
                Button { destination = nil } label: { option("Обычные списки", selected: destination == nil) }.buttonStyle(.plain)
                ForEach(NestFamilySpaces.spaces) { space in
                    DisclosureGroup(isExpanded: Binding(get: { expanded.contains(space.id) }, set: {
                        if $0 { expanded.insert(space.id) } else { expanded.remove(space.id) }
                    })) {
                        ForEach(NestCategoryLayout.resolved(space: space, layout: layouts.first { $0.space == space.id }, rows: rows)) { category in
                            let location = NestSpaceLocation(space: space.id, category: category.id)
                            Button { destination = location } label: { option(category.title, selected: destination == location) }.buttonStyle(.plain)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            NestFolderGlyph(icon: space.icon, style: .family(space.id), size: 32)
                            Text(space.title).foregroundStyle(Color.primary)
                        }
                    }
                }
                if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
                if working { ProgressView() }
            }
            .navigationTitle("Переместить список")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(working) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Переместить") {
                        Task {
                            working = true; defer { working = false }
                            do { try await save(destination); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    }.disabled(working || destination == NestFamilySpaces.location(of: record.record))
                }
            }
            .task {
                layouts = family.cachedCategoryLayouts()
                do { layouts = try await family.readCategoryLayouts() }
                catch { self.error = "Показаны известные категории. Новые категории обновятся при подключении." }
            }
        }.interactiveDismissDisabled(working)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 500)
        #endif
    }
    private func option(_ title: String, selected: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(NestTheme.accent) }
        }.contentShape(Rectangle())
    }
}
#endif
