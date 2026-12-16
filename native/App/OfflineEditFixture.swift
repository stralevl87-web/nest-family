#if DEBUG
import SwiftUI
import NestCore

/// Explicit simulator launch argument only; never shown in the normal app.
/// Separate synthetic scope, no credentials, network, or production cache.
struct OfflineEditFixture: View {
    @State private var record: NestEditableRecord?
    @State private var title = ""
    @State private var notes = ""
    @State private var pending = false
    @State private var latestNonce: UUID?
    @State private var busy = false
    @State private var message = ""
    private let id = "00000000-0000-4000-8000-000000000101"
    private let scope = UUID(uuidString: "00000000-0000-4000-8000-000000000102")!

    private func store() throws -> NestOutboxFile {
        let root = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        return NestOutboxFile(directory: root.appendingPathComponent("NestSyntheticFixture", isDirectory: true), scope: scope)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Тестовые данные · без облака") {
                    TextField("Название", text: $title).disabled(busy)
                    TextField("Заметки", text: $notes, axis: .vertical).disabled(busy)
                    Button("Сохранить локально") { Task { await save() } }
                        .disabled(busy || record == nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if pending {
                        Label("Сохранено локально · ожидает отправки", systemImage: "internaldrive")
                        Text("Можно продолжать редактировать без интернета.").font(.caption)
                    }
                    if !message.isEmpty { Text(message).font(.footnote) }
                }
                Section {
                    Button("Перечитать локальную очередь") { Task { await restore() } }.disabled(busy)
                }
            }.navigationTitle("NEST · Fixture")
        }.task { await restore() }
    }

    @MainActor private func restore() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let original = try NestEditableRecord(id: id, revision: 1,
                payload: Data("{\"id\":\"\(id)\",\"type\":\"task\",\"title\":\"Тестовая задача\",\"notes\":\"\",\"future\":true}".utf8))
            let queue = try await store().load()
            if let operation = queue.latestEdit(id: id) {
                latestNonce = operation.nonce
                record = try NestEditableRecord(id: operation.id, revision: operation.base, payload: operation.payload)
                pending = true
            } else {
                latestNonce = nil
                record = original
                pending = false
            }
            title = record?.row.data.title ?? ""
            notes = record?.row.data.notes ?? ""
            message = ""
        } catch { record = nil; message = "Локальная очередь недоступна: \(error.localizedDescription)" }
    }

    @MainActor private func save() async {
        guard !busy, let record else { return }
        busy = true
        defer { busy = false }
        do {
            let request = try record.edit(title: title, notes: notes)
            let next = try NestEditableRecord(id: request.id, revision: request.base, payload: request.originalPayload)
            if let latestNonce {
                try await store().stageEdit(request, expectedNonce: latestNonce)
            } else {
                try await store().enqueue(request)
            }
            self.latestNonce = request.nonce
            self.record = next
            pending = true
            message = ""
        } catch { message = "Не сохранено: \(error.localizedDescription)" }
    }
}
#endif
