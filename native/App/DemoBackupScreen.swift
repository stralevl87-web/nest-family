#if DEBUG
import SwiftUI
import UniformTypeIdentifiers
import NestCore

private struct DemoBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents, bytes.count <= NestWorkspaceBackup.maxBytes else {
            throw NestCloudError.invalidResponse
        }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor struct DemoBackupScreen: View {
    @State private var document: DemoBackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var busy = false
    @State private var message = ""
    @State private var backup: NestWorkspaceBackup?
    @State private var rows: [NestVisibleRecord] = []

    var body: some View {
        Form {
            Section("Резервная копия") {
                Button("Экспортировать JSON") { exportBackup() }.disabled(busy)
                Button("Открыть и проверить копию") { importing = true }.disabled(busy)
                Text("В копии сохраняются исходные записи и локальная очередь. Пароли и токены не включаются. Не публикуйте файл.").font(.caption)
            }
            if let backup {
                Section("Предварительная проверка") {
                    Text(backup.created.formatted(date: .abbreviated, time: .shortened))
                    Text("Записей: \(rows.count) · операций: \(backup.outbox.pending.count)")
                    ForEach(rows.prefix(20)) { row in
                        Text(row.record.row.data.title).font(.caption)
                    }
                    Button("Восстановить в отдельную копию") { recover(backup) }.disabled(busy)
                    Text("Текущие задачи не заменяются. Восстановление выполняется в новом локальном каталоге.").font(.caption)
                }
            }
            if !message.isEmpty { Section { Text(message).font(.footnote) } }
        }
        .navigationTitle("Резервные копии")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "NEST-demo-backup") { result in
            switch result {
            case .success: message = "Копия экспортирована."
            case .failure(let error): message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            backup = nil
            rows = []
            do {
                let url = try result.get()
                let granted = url.startAccessingSecurityScopedResource()
                defer { if granted { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= NestWorkspaceBackup.maxBytes else { throw NestCloudError.invalidResponse }
                let identity = try SharedDemoWorkspace.demoIdentity()
                let candidate = try NestWorkspaceBackup.decode(Data(contentsOf: url), identity: identity)
                rows = try candidate.preview(identity: identity)
                backup = candidate
                message = "Файл проверен. Рабочие данные не изменены."
            } catch { message = "Импорт отклонён: " + error.localizedDescription }
        }
    }

    private func exportBackup() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                document = DemoBackupDocument(data: try await SharedDemoWorkspace.backupData())
                exporting = true
            } catch { message = error.localizedDescription }
        }
    }
    private func recover(_ backup: NestWorkspaceBackup) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let root = base.appendingPathComponent("NestRecoveryCopies", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                let restored = try await backup.restoreCopy(identity: SharedDemoWorkspace.demoIdentity(), to: root)
                message = "Отдельная копия восстановлена и проверена: \(restored.count) записей. Текущие данные не изменены."
            } catch { message = "Восстановление отклонено: " + error.localizedDescription }
        }
    }
}
#endif
