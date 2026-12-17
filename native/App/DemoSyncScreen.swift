#if DEBUG
import SwiftUI
import NestCore

/// Synthetic two-device synchronization lab. No real auth or network access.
/// Every run uses a new isolated pair of workspaces.
@MainActor
struct DemoSyncScreen: View {
    @State private var lab: Lab?
    @State private var rows: [NestVisibleRecord] = []
    @State private var otherRows: [NestVisibleRecord] = []
    @State private var conflict: NestStoredConflict?
    @State private var pending = 0
    @State private var online = true
    @State private var busy = false
    @State private var message = ""
    @State private var localTitle = ""
    @State private var remoteTitle = ""
    @State private var showChoice = false

    private struct Lab {
        let server: DemoSyncServer
        let first: NestLocalWorkspace
        let second: NestLocalWorkspace
    }

    var body: some View {
        Form {
            Section {
                Label("Изолированная модель двух устройств", systemImage: "lock.shield")
                Text("Сервер имитируется внутри приложения. Семейная база не используется.").font(.caption)
                Button(lab == nil ? "Начать тест" : "Новый независимый тест") { run { try await start() } }
            }
            if let lab {
                Section("Устройство A") {
                    ForEach(rows) { row in
                        VStack(alignment: .leading) {
                            Text(row.record.row.data.title)
                            Text(row.status == .reviewNeeded ? "Конфликт" : row.status == .pending ? "Локально" : row.status == .awaitingCloudRead ? "Ожидает чтения" : "Подтверждено")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    TextField("Новое название A", text: $localTitle)
                    Button("Сохранить локально") {
                        run {
                            guard let row = rows.first else { throw NestCloudError.invalidResponse }
                            rows = try await lab.first.saveEdit(of: row, title: localTitle, notes: row.record.row.data.notes ?? "")
                            try await updatePending(lab)
                            message = "Изменение сохранено в очереди A."
                        }
                    }.disabled(localTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || conflict != nil)
                    Text("Операций в очереди: \(pending)")
                    Button("Синхронизировать A") { run { try await syncA(lab) } }
                }
                Section("Устройство B") {
                    ForEach(otherRows) { Text($0.record.row.data.title) }
                    TextField("Новое название B", text: $remoteTitle)
                    Button("Изменить и синхронизировать B") {
                        run {
                            let current = try await lab.second.syncCycle()
                            guard current.conflict == nil, let row = current.rows.first else { throw NestCloudError.invalidResponse }
                            otherRows = try await lab.second.saveEdit(of: row, title: remoteTitle, notes: row.record.row.data.notes ?? "")
                            otherRows = try await lab.second.syncCycle().rows
                            message = "Изменение B подтверждено сервером."
                        }
                    }.disabled(remoteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Обновить B") { run { otherRows = try await lab.second.syncCycle().rows } }
                }
                Section("Сеть и ошибки") {
                    Toggle("Сервер доступен", isOn: Binding(get: { online }, set: { value in
                        online = value
                        run { await lab.server.setAvailable(value) }
                    }))
                    Button("Потерять следующий ответ после записи") {
                        run { await lab.server.loseNextReply(); message = "Следующий ответ записи будет потерян." }
                    }
                }
                if let conflict {
                    Section("Разрешение конфликта") {
                        Text("Локальная версия: " + (rows.first { $0.id == conflict.operation.id }?.record.row.data.title ?? "—"))
                        Text("Серверная версия: " + (rows.first { $0.id == conflict.operation.id }?.remote?.row.data.title ?? "—"))
                        Button("Выбрать версию") { showChoice = true }
                            .confirmationDialog("Какую версию сохранить?", isPresented: $showChoice, titleVisibility: .visible) {
                                Button("Сохранить серверную") {
                                    run { try await resolve(lab, conflict, useRemote: true) }
                                }
                                Button("Сохранить локальную", role: .destructive) {
                                    run { try await resolve(lab, conflict, useRemote: false) }
                                }
                                Button("Отмена", role: .cancel) {}
                            } message: { Text("Обе версии сохраняются в истории конфликта. Локальная версия требует следующей синхронизации.") }
                    }
                }
            }
            if !message.isEmpty { Section { Text(message).font(.footnote) } }
        }
        .navigationTitle("Тест синхронизации")
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() }
            catch {
                message = "Операция не подтверждена: " + error.localizedDescription
                if let lab {
                    if let current = try? await lab.first.restore() { rows = current }
                    try? await updatePending(lab)
                }
            }
        }
    }
    private func start() async throws {
        let server = DemoSyncServer()
        let identity = try SharedDemoWorkspace.demoIdentity()
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("NestSyncLabV1", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let a = NestLocalWorkspace(root: base.appendingPathComponent("A"), identity: identity, transport: server)
        let b = NestLocalWorkspace(root: base.appendingPathComponent("B"), identity: identity, transport: server)
        _ = try await a.createTask(type: "task", fields: .init(title: "Тестовая задача", date: NestCalendar.key(Date())))
        let first = try await a.syncCycle()
        let second = try await b.syncCycle()
        lab = Lab(server: server, first: a, second: b)
        rows = first.rows; otherRows = second.rows; conflict = nil; pending = first.remaining
        localTitle = ""; remoteTitle = ""; online = true
        message = "Оба устройства получили одинаковую запись."
    }
    private func updatePending(_ lab: Lab) async throws {
        let backup = try await lab.first.backup()
        pending = backup.outbox.pending.count
        conflict = backup.outbox.conflict
    }
    private func syncA(_ lab: Lab) async throws {
        let result = try await lab.first.syncCycle()
        rows = result.rows; conflict = result.conflict; pending = result.remaining
        message = result.conflict == nil ? "Подтверждено: \(result.accepted). В очереди: \(result.remaining)." : "Обнаружен конфликт. Данные не перезаписаны."
    }
    private func resolve(_ lab: Lab, _ conflict: NestStoredConflict, useRemote: Bool) async throws {
        let choice: NestConflictChoice
        if useRemote { choice = .useRemote }
        else {
            let local = conflict.stagedDraft ?? conflict.operation
            choice = .submitReviewedPayload(local.payload)
        }
        rows = try await lab.first.resolveConflict(nonce: conflict.operation.nonce, reviewedResponse: conflict.rawResponse, choice: choice)
        try await updatePending(lab)
        message = useRemote ? "Выбрана серверная версия." : "Локальная версия поставлена в очередь для новой записи."
    }
}
#endif
