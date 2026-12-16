#if DEBUG
import Foundation
import Darwin
import NestCore
import AppIntents
import WidgetKit

/// App and extension use the same isolated file, not the family workspace.
/// A separate advisory lock survives atomic replacement of the data file.
enum DemoActionStore {
    static let kind = "NestDemoInteractive"
    static let titles = ["order": "Забрать заказ", "appointment": "Записаться на приём", "groceries": "Купить продукты"]

    static func access(id: String? = nil, day: String = "", version: UUID? = nil,
                       desired: Bool = false) throws -> NestDemoActionBoard {
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.group) else {
            throw NestCloudError.invalidResponse
        }
        let dir = root.appendingPathComponent("NestInteractiveSyntheticV1", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("board.json")
        let fd = Darwin.open(dir.appendingPathComponent("board.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw NestCloudError.invalidResponse }
        defer { Darwin.close(fd) }
        guard Darwin.flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw NestCloudError.invalidResponse }
        defer { _ = Darwin.flock(fd, LOCK_UN) }
        let today = NestCalendar.key(Date())
        var board: NestDemoActionBoard
        var save = false
        if FileManager.default.fileExists(atPath: file.path) {
            let data = try Data(contentsOf: file)
            guard data.count <= 8192 else { throw NestCloudError.invalidResponse }
            board = try JSONDecoder().decode(NestDemoActionBoard.self, from: data)
            guard board.valid else { throw NestCloudError.invalidResponse }
            if board.day != today { board = NestDemoActionBoard(day: today); save = true }
        } else {
            board = NestDemoActionBoard(day: today); save = true
        }
        if let id {
            guard let version else { throw NestCloudError.invalidResponse }
            if try board.apply(id: id, day: day, version: version, completed: desired, today: today) { save = true }
        }
        if save { try JSONEncoder().encode(board).write(to: file, options: .atomic) }
        return board
    }
}

struct DemoCompleteIntent: AppIntent {
    static var title: LocalizedStringResource = "Изменить тестовую задачу"
    static var openAppWhenRun: Bool = false
    @Parameter(title: "Задача") var taskID: String
    @Parameter(title: "Дата") var day: String
    @Parameter(title: "Версия") var version: String
    @Parameter(title: "Выполнено") var desired: Bool

    init() {}
    init(id: String, board: NestDemoActionBoard) {
        taskID = id
        day = board.day
        version = board.version.uuidString
        desired = !board.completed.contains(id)
    }

    func perform() async throws -> some IntentResult {
        defer { WidgetCenter.shared.reloadTimelines(ofKind: DemoActionStore.kind) }
        guard let token = UUID(uuidString: version) else { throw NestCloudError.invalidResponse }
        _ = try DemoActionStore.access(id: taskID, day: day, version: token, desired: desired)
        return .result()
    }
}
#endif
