import Foundation

/// The first native form covers the shared basic PWA fields. Reminder and
/// checklist configuration are separate features; existing bytes are retained.
public struct NestTaskFields: Codable, Equatable, Sendable {
    public var title: String
    public var notes: String
    public var owner: String
    public var date: String
    public var time: String
    public var end: String
    public var priority: String
    public var recurrence: String
    public var repeatUntil: String

    public init(title: String = "", notes: String = "", owner: String = "g",
                date: String = "", time: String = "", end: String = "",
                priority: String = "normal", recurrence: String = "none", repeatUntil: String = "") {
        self.title = title; self.notes = notes; self.owner = owner
        self.date = date; self.time = time; self.end = end
        self.priority = priority; self.recurrence = recurrence; self.repeatUntil = repeatUntil
    }

    public init(record: NestEditableRecord) throws {
        let item = record.row.data
        let raw = try NestRawJSON.members(record.payload)
        let end = raw.first(where: { $0.0 == "end" }).flatMap { try? JSONDecoder().decode(String.self, from: $0.1) } ?? ""
        self.init(title: item.title, notes: item.notes ?? "", owner: item.group,
            date: item.date ?? "", time: item.time ?? "", end: end,
            priority: item.priority ?? "normal", recurrence: item.recurrence ?? "none",
            repeatUntil: item.repeatUntil ?? "")
    }

    private static func validTime(_ time: String) -> Bool {
        time.isEmpty || time.range(of: "^(?:[01][0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) != nil
    }

    public func validate(type: String) throws {
        guard ["task", "event"].contains(type), ["a", "d", "g"].contains(owner),
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.utf16.count <= 180, notes.utf16.count <= 3000,
              ["normal", "high"].contains(priority),
              ["none", "daily", "weekdays", "weekly", "biweekly", "monthly", "yearly"].contains(recurrence),
              date.isEmpty || NestCalendar.date(date) != nil,
              repeatUntil.isEmpty || NestCalendar.date(repeatUntil) != nil,
              Self.validTime(time), Self.validTime(end),
              type != "event" || !date.isEmpty,
              time.isEmpty || !date.isEmpty,
              recurrence == "none" || !date.isEmpty,
              recurrence != "none" || repeatUntil.isEmpty,
              repeatUntil.isEmpty || repeatUntil >= date,
              end.isEmpty || (type == "event" && !time.isEmpty && end >= time)
        else { throw NestCloudError.invalidResponse }
    }

    private func values(type: String) -> [String: String] {
        var result = ["title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "notes": notes, "owner": owner, "date": date,
            "repeat": recurrence, "repeatUntil": repeatUntil]
        if type == "event" { result["time"] = time; result["end"] = end }
        else { result["priority"] = priority; result["time"] = time }
        return result
    }

    public func create(type: String, id: UUID = UUID()) throws -> NestWriteRequest {
        try validate(type: type)
        let key = id.uuidString.lowercased()
        var object: [String: Any] = values(type: type)
        object["id"] = key; object["type"] = type
        object["done"] = false; object["deleted"] = false
        if type == "task" { object["completedDates"] = [String]() }
        let payload = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        _ = try NestEditableRecord(id: key, revision: 0, payload: payload)
        return try NestWriteRequest(id: key, base: 0, payload: payload)
    }

    public func edit(_ record: NestEditableRecord) throws -> NestWriteRequest {
        let type = record.row.data.type
        guard record.row.data.deleted != true else { throw NestCloudError.invalidResponse }
        try validate(type: type)
        if NestListTaskLink.source(of: record) != nil {
            guard recurrence == "none", !date.isEmpty else { throw NestCloudError.invalidResponse }
        }
        let previous = try Self(record: record)
        let original = previous.values(type: type)
        let revised = values(type: type)
        var fields: [String: Data] = [:]
        for (key, value) in revised where original[key] != value {
            fields[key] = try JSONEncoder().encode(value)
        }
        // Until reminders/checklists have native editors, block schedule
        // changes that would invalidate their existing configuration.
        let raw = try JSONSerialization.jsonObject(with: record.payload) as? [String: Any] ?? [:]
        let hasReminders = !(raw["reminderTime"] as? String ?? "").isEmpty ||
            !(raw["reminderOffsets"] as? [Any] ?? []).isEmpty
        let hasSubtasks = !(raw["subtasks"] as? [Any] ?? []).isEmpty
        guard !(hasReminders && (date.isEmpty || (type == "event" && time.isEmpty))),
              !(hasSubtasks && recurrence != "none")
        else { throw NestCloudError.invalidResponse }
        // Avoid silently reinterpreting historical completion across a series
        // change. A dedicated recurrence migration is needed for that case.
        if previous.recurrence != recurrence &&
            (record.row.data.done == true || !(record.row.data.completedDates ?? []).isEmpty) {
            throw NestCloudError.invalidResponse
        }
        let payload = try NestRawJSON.replacing(record.payload, fields: fields)
        _ = try NestEditableRecord(id: record.row.id, revision: record.baseRevision, payload: payload)
        return try NestWriteRequest(id: record.row.id, base: record.baseRevision, payload: payload)
    }
}
