import Foundation

/// DEBUG companion fixture wire data. Never carries credentials or raw records.
public struct NestDemoCompanionTask: Codable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let owner: String
    public let day: String
    public let token: String
    public let completed: Bool
    // Optional for compatibility with old watch caches and wire packets.
    public let priority: String?
    public let time: String?
    public var important: Bool { priority == "high" }
    public init(id: String, title: String, owner: String, day: String, token: String, completed: Bool, priority: String? = nil, time: String? = nil) {
        self.id = id; self.title = title; self.owner = owner; self.day = day
        self.token = token; self.completed = completed; self.priority = priority; self.time = time
    }
    public var valid: Bool {
        UUID(uuidString: id) != nil && !title.isEmpty && title.count <= 180 &&
        ["a","d","g"].contains(owner) && NestCalendar.date(day) != nil &&
        (priority == nil || priority == "normal" || priority == "high") &&
        (time == nil || time == "" || NestCalendar.hasTime(time)) &&
        token.utf8.count == 64 && token.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

public struct NestDemoCompanionRequest: Codable, Sendable {
    public let action: String
    public let task: NestDemoCompanionTask?
    public init(task: NestDemoCompanionTask? = nil) {
        self.task = task
        action = task == nil ? "read" : "complete"
    }
    public func encode() throws -> Data {
        guard (action == "read" && task == nil) || (action == "complete" && task?.valid == true)
        else { throw NestCloudError.invalidResponse }
        return try JSONEncoder().encode(self)
    }
    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 4096 else { throw NestCloudError.invalidResponse }
        let request = try JSONDecoder().decode(Self.self, from: data)
        _ = try request.encode()
        return request
    }
}

public struct NestDemoCompanionReply: Codable, Sendable {
    public let tasks: [NestDemoCompanionTask]
    public let error: String?
    public init(tasks: [NestDemoCompanionTask], error: String? = nil) {
        self.tasks = tasks; self.error = error
    }
    public func encode() throws -> Data {
        guard tasks.count <= 100, tasks.allSatisfy({ $0.valid }),
              Set(tasks.map(\.id)).count == tasks.count,
              Set(tasks.map(\.day)).count <= 1,
              (error?.count ?? 0) <= 300 else { throw NestCloudError.invalidResponse }
        let data = try JSONEncoder().encode(self)
        guard data.count <= 60000 else { throw NestCloudError.invalidResponse }
        return data
    }
    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 60000 else { throw NestCloudError.invalidResponse }
        let reply = try JSONDecoder().decode(Self.self, from: data)
        _ = try reply.encode()
        return reply
    }
}
