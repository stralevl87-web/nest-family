#if DEBUG
import Foundation
import Darwin
import CryptoKit
import NestCore
import WidgetKit
import AppIntents

private enum DemoWorkspaceError: LocalizedError {
    case unavailable, busy, stale, invalidMigration
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Демо-хранилище недоступно. Откройте NEST."
        case .busy: return "Хранилище занято. Повторите действие."
        case .stale: return "Задача изменилась. Обновите виджет."
        case .invalidMigration: return "Не удалось проверить копию демоданных. Исходные данные сохранены."
        }
    }
}

struct DemoWidgetTask: Identifiable {
    let id: String
    let title: String
    let owner: String
    let day: String
    let token: String
    let completed: Bool
    let important: Bool
    let time: String?

    init(_ row: NestVisibleRecord, day: String) {
        id = row.id
        title = row.record.row.data.title
        owner = row.record.row.data.group
        self.day = day
        completed = row.record.row.data.completed(on: day)
        important = row.record.row.data.isImportant
        time = row.record.row.data.time
        var bytes = Data("\(row.id)|\(day)|\(row.record.baseRevision)|\(row.localNonce?.uuidString ?? "-")|".utf8)
        bytes.append(row.record.payload)
        token = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

/// Only DEBUG synthetic data. Both processes must hold the same lock
/// for the entire workspace transaction, including durable read and write.
@MainActor enum SharedDemoWorkspace {
    static let kind = "NestDemoTasks"
    static let enabledKey = "nest-demo-workspace-enabled-v1"

    static func access(prepare: Bool = false, publish: Bool = true,
                       _ operation: (NestLocalWorkspace) async throws -> [NestVisibleRecord]) async throws -> [NestVisibleRecord] {
        let fm = FileManager.default
        guard let group = fm.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.group),
              let defaults = UserDefaults(suiteName: WidgetSnapshot.group) else { throw DemoWorkspaceError.unavailable }
        let root = group.appendingPathComponent("NestModernSharedV1", isDirectory: true)
        let fd = Darwin.open(group.appendingPathComponent("nest-modern-shared.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw DemoWorkspaceError.unavailable }
        defer { Darwin.close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw DemoWorkspaceError.busy }
        defer { _ = flock(fd, LOCK_UN) }
        let identity = try demoIdentity()
        if prepare && !fm.fileExists(atPath: root.path) {
            let privateRoot = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("NestModernSynthetic", isDirectory: true)
            if fm.fileExists(atPath: privateRoot.path) {
                let staged = group.appendingPathComponent("NestModernMigration-" + UUID().uuidString, isDirectory: true)
                defer { try? fm.removeItem(at: staged) }
                try fm.copyItem(at: privateRoot, to: staged)
                let original = try await NestLocalWorkspace(root: privateRoot, identity: identity).restore()
                let copy = try await NestLocalWorkspace(root: staged, identity: identity).restore()
                guard original.count == copy.count,
                      zip(original, copy).allSatisfy({ pair in
                          pair.0.id == pair.1.id && pair.0.record.payload == pair.1.record.payload &&
                          pair.0.record.baseRevision == pair.1.record.baseRevision &&
                          pair.0.localNonce == pair.1.localNonce && pair.0.status == pair.1.status
                      }) else { throw DemoWorkspaceError.invalidMigration }
                try fm.moveItem(at: staged, to: root)
            }
        }
        guard prepare || defaults.bool(forKey: enabledKey) else { throw DemoWorkspaceError.unavailable }
        if !prepare && !fm.fileExists(atPath: root.path) { throw DemoWorkspaceError.unavailable }
        let rows = try await operation(NestLocalWorkspace(root: root, identity: identity))
        if prepare { defaults.set(true, forKey: enabledKey) }
        if publish {
            if let data = try? JSONEncoder().encode(WidgetSnapshot.make(rows: rows.map { $0.record.row })) {
                defaults.set(data, forKey: "nest-demo-widget-summary-v1")
            }
            WidgetCenter.shared.reloadTimelines(ofKind: "NestDemoToday")
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        return rows
    }

    static func demoIdentity() throws -> NestAccountIdentity {
        let session = try JSONDecoder().decode(NestSession.self, from: Data(#"{"access_token":"fixture","refresh_token":"fixture","expires_in":3600,"user":{"id":"00000000-0000-4000-8000-000000000201"}}"#.utf8))
        return try NestAccountIdentity(project: "https://fixture.supabase.co", authenticatedSession: session)
    }

    static func backupData() async throws -> Data {
        var result: Data?
        _ = try await access(publish: false) { workspace in
            let backup = try await workspace.backup()
            result = try backup.encode(identity: demoIdentity())
            return try await workspace.restore()
        }
        guard let result else { throw DemoWorkspaceError.unavailable }
        return result
    }

    static func tasks() async throws -> [DemoWidgetTask] {
        let rows = try await access(publish: false) { try await $0.restore() }
        let day = NestCalendar.key(Date())
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        return NestCalendar.agenda(rows.map { $0.record.row }, day: day)
            .compactMap { occurrence -> DemoWidgetTask? in
                guard let row = byID[occurrence.row.id], row.record.row.data.type == "task",
                      row.status == .cloudCopy || row.status == .pending else { return nil }
                return DemoWidgetTask(row, day: day)
            }
    }

    static func complete(id: String, day: String, token: String, desired: Bool) async throws {
        _ = try await access { workspace in
            let rows = try await workspace.restore()
            guard day == NestCalendar.key(Date()),
                  let row = rows.first(where: { $0.id == id }),
                  row.record.row.data.type == "task",
                  NestCalendar.occurs(row.record.row.data, on: day),
                  row.status == .cloudCopy || row.status == .pending else { throw DemoWorkspaceError.stale }
            let current = DemoWidgetTask(row, day: day)
            guard current.token == token else { throw DemoWorkspaceError.stale }
            guard current.completed != desired else { return rows }
            return try await workspace.saveCompletion(of: row, completed: desired, day: day)
        }
    }
}

struct DemoWorkspaceCompleteIntent: AppIntent {
    static var title: LocalizedStringResource = "Отметить демозадачу"
    static var openAppWhenRun: Bool = false
    @Parameter(title: "Задача") var taskID: String
    @Parameter(title: "Дата") var day: String
    @Parameter(title: "Версия") var token: String
    @Parameter(title: "Выполнено") var desired: Bool
    init() {}
    init(task: DemoWidgetTask) {
        taskID = task.id; day = task.day; token = task.token; desired = !task.completed
    }
    func perform() async throws -> some IntentResult {
        defer { WidgetCenter.shared.reloadTimelines(ofKind: "NestDemoTasks") }
        try await SharedDemoWorkspace.complete(id: taskID, day: day, token: token, desired: desired)
        return .result()
    }
}
#endif
