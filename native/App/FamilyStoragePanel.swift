#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore
import CryptoKit
#if os(macOS)
import AppKit
#endif

@MainActor
struct FamilyStoragePanel: View {
    @ObservedObject var family: FamilyBetaSession
    let rows: [NestVisibleRecord]
    @Environment(\.dismiss) private var dismiss
    @State private var files: [NestAttachment] = []
    @State private var loaded = false
    @State private var working = false
    @State private var cacheSize = 0
    @State private var budget = 1000
    @State private var mode = "balanced"
    @State private var message = ""
    @State private var purge: NestAttachment?
    @State private var duplicates = Set<UUID>()
    @State private var scan = false
    @State private var scannedGroups: [[NestAttachment]] = []
    @State private var exportPrompt = false
    private var used: Int { files.reduce(0) { $0 + $1.bytes } }
    private var ratio: Double { Double(used) / Double(max(1,budget) * 1_000_000) }
    private var trash: [NestAttachment] { files.filter(\.hidden) }
    private func size(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .decimal) }
    private func labels(_ file: NestAttachment) -> (String,String) {
        guard let item = rows.first(where: { UUID(uuidString: $0.id) == file.entryID }) else { return ("Без привязки","Нет локальной записи") }
        let root = item.record.row.data.parent.flatMap { id in rows.first { $0.id == id } } ?? item
        guard let loc = NestFamilySpaces.location(of: root.record),
              let space = NestFamilySpaces.spaces.first(where: { $0.id == loc.space }) else {
            return ("Списки",root.record.row.data.title)
        }
        let category = family.cachedCategoryLayouts().first { $0.space == space.id }?.categories.first { $0.id == loc.category }?.title
            ?? space.categories.first { $0.id == loc.category }?.title ?? "Категория"
        var path = [root.record.row.data.title]
        var id = NestFamilyContent(record: root.record).folderID
        while let key = id, path.count < 13, let folder = rows.first(where: { $0.id == key }) {
            path.insert(folder.record.row.data.title, at: 0)
            id = NestFamilyContent(record: folder.record).folderID
        }
        return (space.title, ([category] + path).joined(separator: " › "))
    }
    private func totals(person: Bool) -> [String:Int] {
        var amounts = [String:Int]()
        for file in files where !file.hidden {
            let (member, path) = labels(file)
            amounts[person ? member : member + " › " + path, default: 0] += file.bytes
        }
        return amounts
    }
    private func breakdown(_ title: String, values: [String:Int]) -> some View {
        DisclosureGroup(title) {
            ForEach(values.keys.sorted(), id: \.self) { name in
                LabeledContent(name, value: size(values[name] ?? 0))
            }
        }
    }
    private func fileRow(_ file: NestAttachment) -> some View {
        let path = labels(file)
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(file.filename, value: size(file.bytes))
            Text(path.0 + " › " + path.1).font(.caption).foregroundStyle(.secondary)
            if file.hidden {
                Button("Удалить навсегда", role: .destructive) { purge = file }.buttonStyle(.borderless)
            } else {
                Button("В корзину") { Task { await hide(file) } }.buttonStyle(.borderless)
            }
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                if working { ProgressView() }
                if !message.isEmpty { Text(message).font(.callout).textSelection(.enabled) }
                if loaded {
                    Section("Вложения NEST") {
                        LabeledContent("Занято", value: size(used) + " / " + size(budget * 1_000_000))
                        ProgressView(value: min(1,ratio)).tint(ratio >= 0.85 ? Color.orange : NestTheme.accent)
                        LabeledContent("Остаток по бюджету", value: size(max(0,budget * 1_000_000 - used)))
                        if ratio >= 0.70 {
                            Text(ratio >= 0.95 ? "Занято 95% или больше. Проверьте корзину." : ratio >= 0.85 ? "Занято более 85%. Проверьте крупные файлы." : "Занято не менее 70%.").foregroundStyle(.orange)
                        }
                        Text("Учитываются файлы семьи и корзина. Общую квоту организации проверьте в Supabase → Usage.").font(.caption).foregroundStyle(.secondary)
                        breakdown("По членам семьи", values: totals(person: true))
                        breakdown("По папкам", values: totals(person: false))
                        DisclosureGroup("Самые крупные файлы") {
                            ForEach(Array(files.filter { !$0.hidden }.sorted { $0.bytes > $1.bytes }.prefix(10))) { file in fileRow(file) }
                        }
                        Button("Найти дубликаты") { scan = true }
                        if !duplicates.isEmpty {
                            ForEach(scannedGroups.indices, id: \.self) { i in
                                DisclosureGroup("Совпадение " + String(i + 1) + " · " + String(scannedGroups[i].count) + " файла") {
                                    ForEach(scannedGroups[i]) { file in fileRow(file) }
                                }
                            }
                        }
                    }
                    Section("Корзина вложений") {
                        LabeledContent("Файлов: " + String(trash.count), value: size(trash.reduce(0) { $0 + $1.bytes }))
                        if !trash.isEmpty {
                            Text("Вернуть вложение можно в исходном разделе. Окончательное удаление доступно по одному файлу.").font(.caption)
                            ForEach(trash) { file in fileRow(file) }
                        }
                    }
                }
                Section("На этом устройстве") {
                    Picker("Бюджет NEST", selection: $budget) {
                        ForEach([100,250,500,750,1000,5000,10000,100000], id: \.self) { n in Text(size(n * 1_000_000)).tag(n) }
                    }
                    Picker("Качество фото", selection: $mode) {
                        Text("Экономное").tag("small")
                        Text("Оптимальное").tag("balanced")
                        Text("Оригинал JPEG/PNG").tag("original")
                    }
                    LabeledContent("Кэш до 100 МБ", value: size(cacheSize))
                    Button("Очистить кэш") { Task { await clearCache() } }.disabled(cacheSize == 0)
                    Text("Очередь загрузки и облачные файлы сохранятся.").font(.caption).foregroundStyle(.secondary)
                }
                #if os(macOS)
                Section("Экспорт") {
                    Button("Сохранить семейный архив…") { exportPrompt = true }.disabled(!loaded)
                    Text("Локальная копия записей, загруженного журнала расходов и доступных вложений без корзины. Папка сохраняется без шифрования.").font(.caption)
                }
                #endif
            }.formStyle(.grouped).disabled(working)
            .navigationTitle("Хранилище")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(working) }
                ToolbarItem(placement: .primaryAction) { Button("Обновить") { Task { await refresh() } }.disabled(working) }
            }
            .task {
                let saved = UserDefaults.standard.integer(forKey: family.storageKey + ".budget")
                if (1...100000).contains(saved) { budget = saved }
                mode = UserDefaults.standard.string(forKey: family.storageKey + ".mode") ?? "balanced"
                await refresh()
            }
            .onChange(of: budget) { _, n in UserDefaults.standard.set(n, forKey: family.storageKey + ".budget") }
            .onChange(of: mode) { _, n in UserDefaults.standard.set(n, forKey: family.storageKey + ".mode") }
            .onChange(of: family.closed) { _, closed in if closed { files = []; dismiss() } }
            .confirmationDialog("Удалить файл навсегда?", isPresented: Binding(get: { purge != nil }, set: { if !$0 { purge = nil } }), titleVisibility: .visible, presenting: purge) { item in
                Button("Удалить навсегда", role: .destructive) { Task { await erase(item) } }
                Button("Отмена", role: .cancel) {}
            } message: { item in Text(item.filename + " будет удалён для всей семьи. После подтверждения восстановление невозможно даже при обрыве связи.") }
            .confirmationDialog("Сравнить содержимое файлов одинакового размера?", isPresented: $scan, titleVisibility: .visible) {
                Button("Сравнить") { Task { await compare() } }
            } message: { Text("Проверка может расходовать трафик. Ничего не удаляется.") }
            #if os(macOS)
            .confirmationDialog("Сохранить копии на Mac?", isPresented: $exportPrompt, titleVisibility: .visible) {
                Button("Выбрать папку") { Task { await exportArchive() } }
            } message: { Text("Вложения будут скачаны заново. Выберите приватную папку.") }
            #endif
        }.interactiveDismissDisabled(working)
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 540)
        #endif
    }
    private func refresh() async {
        guard !working else { return }
        working = true; defer { working = false }
        cacheSize = await family.viewedFiles.size()
        do {
            let transport = try await family.attachmentTransport()
            let index = try await transport.inventory()
            guard !family.closed else { return }
            files = index; loaded = true; message = ""; duplicates = []
        } catch { loaded = false; message = "Не удалось получить объём. Проверьте подключение и установку Storage v3." }
    }
    private func clearCache() async {
        do { try await family.viewedFiles.clear(); cacheSize = await family.viewedFiles.size(); message = "Кэш очищен." }
        catch { message = "Не удалось очистить кэш." }
    }
    private func hide(_ file: NestAttachment) async {
        guard !working else { return }
        working = true; defer { working = false }
        do {
            let transport = try await family.attachmentTransport()
            try await transport.setHidden(file, hidden: true)
            await family.viewedFiles.remove(file)
            files = try await transport.inventory()
            cacheSize = await family.viewedFiles.size()
            duplicates = []; message = "Файл перемещён в корзину."
        } catch { message = "Проверьте состояние файла через «Обновить»." }
    }
    private func erase(_ file: NestAttachment) async {
        guard !working, file.hidden else { return }
        working = true; defer { working = false }
        do {
            let transport = try await family.attachmentTransport()
            try await transport.purge(file)
            await family.viewedFiles.remove(file)
            files.removeAll { $0.id == file.id }
            cacheSize = await family.viewedFiles.size()
            message = "Удаление подтверждено хранилищем."
        } catch { message = "Удаление не подтверждено. Обновите список. Если файл остался в корзине, повторите удаление." }
    }
    private func compare() async {
        guard !working else { return }
        working = true; defer { working = false }
        duplicates = []
        var hashes = [Data:[UUID]]()
        var failures = 0
        let groups = Dictionary(grouping: files.filter { !$0.hidden }, by: { $0.bytes })
        for group in groups.values where group.count > 1 {
            for file in group {
                guard !family.closed else { return }
                do {
                    let transport = try await family.attachmentTransport()
                    let bytes = try await transport.download(file)
                    let digest = Data(SHA256.hash(data: bytes))
                    hashes[digest,default:[]].append(file.id)
                } catch { failures += 1 }
            }
        }
        let matches = hashes.values.filter { $0.count > 1 }
        let byID = Dictionary(uniqueKeysWithValues: files.map { ($0.id,$0) })
        scannedGroups = matches.map { ids in ids.compactMap { byID[$0] } }
        duplicates = Set(matches.flatMap { $0 })
        message = "Файлов с копиями: \(duplicates.count). Не удалось проверить: \(failures)."
    }
    #if os(macOS)
    private func exportArchive() async {
        guard !working, !family.closed else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.canCreateDirectories = true; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let base = panel.url else { return }
        let scoped = base.startAccessingSecurityScopedResource()
        defer { if scoped { base.stopAccessingSecurityScopedResource() } }
        working = true; defer { working = false }
        let folder = base.appendingPathComponent("NEST-" + UUID().uuidString, isDirectory: true)
        do {
            let transport = try await family.attachmentTransport()
            let inventory = try await transport.inventory()
            let index = inventory.filter { !$0.hidden }
            let backup = try await family.workspace.backup()
            guard !family.closed else { return }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions:0o700])
            let partial = folder.appendingPathComponent("INCOMPLETE.txt")
            try Data("Экспорт не завершён".utf8).write(to: partial)
            try await Task.detached {
                try JSONEncoder().encode(backup).write(to: folder.appendingPathComponent("workspace.json"), options: .atomic)
            }.value
            var failed = [String]()
            if let model = family.expenseModel {
                if !model.ready { await model.load() }
                if model.ready, model.journal?.base != nil, !model.sessionEnded, !family.closed {
                    try JSONEncoder().encode(model.ledger).write(to: folder.appendingPathComponent("expenses.json"), options: .atomic)
                } else { failed.append("expenses.json") }
            } else { failed.append("expenses.json") }
            try JSONEncoder().encode(index).write(to: folder.appendingPathComponent("files.json"), options: .atomic)
            for (offset,file) in index.enumerated() {
                guard !family.closed else { return }
                message = "Сохранение вложений: \(offset + 1) из \(index.count)"
                do {
                    let channel = try await family.attachmentTransport()
                    let data = try await channel.download(file)
                    guard !family.closed else { return }
                    let target = folder.appendingPathComponent(file.id.uuidString + "." + file.mime.suffix)
                    try await Task.detached { try data.write(to: target, options: .atomic) }.value
                } catch { failed.append(file.id.uuidString + " " + file.filename) }
            }
            if failed.isEmpty { try FileManager.default.removeItem(at: partial) }
            else { try Data(failed.joined(separator: "\n").utf8).write(to: partial, options: .atomic) }
            message = failed.isEmpty ? "Архив сохранён. Вложений: \(index.count)." : "Копия неполная. Проверьте INCOMPLETE.txt."
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch { message = "Не удалось завершить экспорт. Папка может содержать частичную копию." }
    }
    #endif
}
#endif
