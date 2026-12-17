import Foundation

/// Watch-local durable cache and desired-state queue. Never treats local intent
/// as a confirmed phone change. No credentials, and no production transport.
public struct NestWatchPendingEdit: Codable, Identifiable, Sendable {
    public let original: NestDemoCompanionTask
    public let desired: Bool
    public var attempted: Bool
    public var id: String { original.id }
}

public struct NestWatchOfflineState: Codable, Sendable {
    public private(set) var tasks: [NestDemoCompanionTask] = []
    public private(set) var pending: [NestWatchPendingEdit] = []
    public private(set) var fetchedAt: Date?
    public init() {}

    public var valid: Bool {
        tasks.count <= 100 && pending.count <= 100 &&
        tasks.allSatisfy { $0.valid } &&
        Set(tasks.map(\.id)).count == tasks.count &&
        Set(tasks.map(\.day)).count <= 1 &&
        pending.allSatisfy { $0.original.valid && $0.original.completed != $0.desired } &&
        Set(pending.map(\.id)).count == pending.count &&
        (fetchedAt?.timeIntervalSinceReferenceDate.isFinite ?? true) &&
        (fetchedAt != nil || (tasks.isEmpty && pending.isEmpty))
    }

    /// Replace only on a successful, validated read. Never discard unsatisfied
    /// intent just because a task changed or disappeared on the phone.
    public mutating func accept(_ reply: NestDemoCompanionReply, now: Date = Date()) throws {
        _ = try reply.encode()
        guard reply.error == nil, now.timeIntervalSinceReferenceDate.isFinite,
              fetchedAt.map({ now >= $0 }) ?? true else { throw NestCloudError.invalidResponse }
        tasks = reply.tasks
        fetchedAt = now
        pending.removeAll { edit in
            tasks.contains { $0.id == edit.id && $0.day == edit.original.day && $0.completed == edit.desired }
        }
    }

    public func visible(today: String) -> [NestDemoCompanionTask] {
        tasks.filter { $0.day == today }.map { task in
            let edit = pending.first { $0.id == task.id && $0.original.day == task.day && $0.original.token == task.token }
            return NestDemoCompanionTask(id: task.id, title: task.title, owner: task.owner,
                day: task.day, token: task.token, completed: edit?.desired ?? task.completed, priority: task.priority, time: task.time)
        }.sorted {
            NestCalendar.orderKey(time: $0.time, important: $0.important, completed: $0.completed, title: $0.title, id: $0.id) <
            NestCalendar.orderKey(time: $1.time, important: $1.important, completed: $1.completed, title: $1.title, id: $1.id)
        }
    }

    public mutating func toggle(id: String, today: String) throws {
        guard valid, let task = tasks.first(where: { $0.id == id && $0.day == today }) else {
            throw NestCloudError.invalidResponse
        }
        if let index = pending.firstIndex(where: { $0.id == id }) {
            guard !pending[index].attempted, pending[index].original.token == task.token, pending[index].original.day == today else {
                throw NestCloudError.invalidResponse
            }
            pending.remove(at: index)
        } else {
            guard pending.count < 100 else { throw NestCloudError.invalidResponse }
            pending.append(.init(original: task, desired: !task.completed, attempted: false))
        }
    }

    /// Only send after a fresh successful phone read. A lost reply is resolved
    /// by another read, never by blindly applying a toggle again.
    public func nextRequest(today: String) -> NestDemoCompanionRequest? {
        guard let edit = pending.first(where: { edit in
            edit.original.day == today && tasks.contains {
                $0.id == edit.id && $0.day == today && $0.token == edit.original.token &&
                $0.completed == edit.original.completed
            }
        }) else { return nil }
        return NestDemoCompanionRequest(task: edit.original)
    }

    public func conflicts(today: String) -> [NestWatchPendingEdit] {
        pending.filter { edit in
            edit.original.day != today || !tasks.contains {
                $0.id == edit.id && $0.day == today && $0.token == edit.original.token
            }
        }
    }

    public mutating func markAttempted(id: String) throws {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { throw NestCloudError.invalidResponse }
        pending[i].attempted = true
    }

    /// Discard only a conflict after an explicit user decision. An uncertain
    /// in-flight edit cannot be undone locally as if it never reached the phone.
    public mutating func discardConflict(id: String, today: String) throws {
        guard conflicts(today: today).contains(where: { $0.id == id }) else { throw NestCloudError.invalidResponse }
        pending.removeAll { $0.id == id }
    }

    public func encode() throws -> Data {
        guard valid else { throw NestCloudError.invalidResponse }
        let data = try JSONEncoder().encode(self)
        guard data.count <= 256_000 else { throw NestCloudError.invalidResponse }
        return data
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 256_000 else { throw NestCloudError.invalidResponse }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.valid else { throw NestCloudError.invalidResponse }
        return value
    }
}
