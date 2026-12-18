import Foundation

public struct NestSubtask: Codable, Equatable, Sendable {
    public var title: String
    public var done: Bool
    public init(title: String, done: Bool = false) { self.title = title; self.done = done }
}

/// List entries are independent records, ordered after their parent in the
/// outbox when created offline. Parent deletion is intentionally not exposed.
public enum NestListFields {
    public static func create(title: String, parent: String? = nil, location: NestSpaceLocation? = nil, id: UUID = UUID()) throws -> NestWriteRequest {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.utf16.count <= 180,
              parent.map({ UUID(uuidString: $0) != nil }) ?? true,
              location.map({ $0.valid && parent == nil }) ?? true
        else { throw NestCloudError.invalidResponse }
        let key = id.uuidString.lowercased()
        var object: [String: Any] = ["id": key, "type": parent == nil ? "list" : "entry",
                                    "title": title, "done": false, "deleted": false]
        if let parent { object["parent"] = parent }
        if let location { object["nestSpace"] = ["space": location.space, "category": location.category] }
        return try NestWriteRequest(id: key, base: 0, payload: JSONSerialization.data(withJSONObject: object))
    }

    public static func edit(_ record: NestEditableRecord, title: String? = nil, done: Bool? = nil) throws -> NestWriteRequest {
        let item = record.row.data
        guard ["list","entry"].contains(item.type), item.deleted != true,
              done == nil || item.type == "entry" else { throw NestCloudError.invalidResponse }
        var fields: [String: Data] = [:]
        if let title {
            let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.utf16.count <= 180 else { throw NestCloudError.invalidResponse }
            fields["title"] = try JSONEncoder().encode(value)
        }
        if let done { fields["done"] = try JSONEncoder().encode(done) }
        guard !fields.isEmpty else { throw NestCloudError.invalidResponse }
        return try NestWriteRequest(id: item.id, base: record.baseRevision,
            payload: NestRawJSON.replacing(record.payload, fields: fields))
    }
}

/// Configuration only; notification delivery is not enabled by this model.
public struct NestTaskExtras: Equatable, Sendable {
    public static let allowedOffsets = [0,5,15,30,60,1440]
    public var reminderTime: String
    public var reminderOffsets: [Int]
    public var reminderTz: String
    public var subtasks: [NestSubtask]

    public init(reminderTime: String = "", reminderOffsets: [Int] = [],
                reminderTz: String = TimeZone.current.identifier, subtasks: [NestSubtask] = []) {
        self.reminderTime = reminderTime; self.reminderOffsets = reminderOffsets
        self.reminderTz = reminderTz; self.subtasks = subtasks
    }

    public init(record: NestEditableRecord) throws {
        struct Fields: Decodable {
            let reminderTime: String?
            let reminderOffsets: [Int]?
            let reminderTz: String?
            let subtasks: [NestSubtask]?
        }
        let value = try JSONDecoder().decode(Fields.self, from: record.payload)
        self.init(reminderTime: value.reminderTime ?? "", reminderOffsets: value.reminderOffsets ?? [],
                  reminderTz: value.reminderTz ?? TimeZone.current.identifier, subtasks: value.subtasks ?? [])
    }

    public func edit(_ record: NestEditableRecord) throws -> NestWriteRequest {
        let item = record.row.data
        guard ["task","event"].contains(item.type), item.deleted != true,
              TimeZone(identifier: reminderTz) != nil,
              reminderTime.isEmpty || reminderTime.range(of: "^(?:[01][0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) != nil,
              Set(reminderOffsets).count == reminderOffsets.count,
              reminderOffsets.allSatisfy({ Self.allowedOffsets.contains($0) }),
              reminderTime.isEmpty || (item.type == "task" && NestCalendar.date(item.date ?? "") != nil),
              reminderOffsets.isEmpty || (item.type == "event" && NestCalendar.date(item.date ?? "") != nil && !(item.time ?? "").isEmpty),
              subtasks.count <= 30, Set(subtasks.map(\.title)).count == subtasks.count,
              subtasks.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.title.utf16.count <= 120 }),
              subtasks.isEmpty || (item.type == "task" && !item.isRecurring)
        else { throw NestCloudError.invalidResponse }
        let previous = try Self(record: record)
        var fields: [String: Data] = [:]
        if previous.reminderTime != reminderTime { fields["reminderTime"] = try JSONEncoder().encode(reminderTime) }
        if previous.reminderOffsets != reminderOffsets { fields["reminderOffsets"] = try JSONEncoder().encode(reminderOffsets.sorted()) }
        if previous.reminderTz != reminderTz || previous.reminderTime != reminderTime || previous.reminderOffsets != reminderOffsets {
            fields["reminderTz"] = try JSONEncoder().encode(reminderTz)
        }
        if previous.subtasks != subtasks {
            // Preserve opaque fields on existing subtasks with unchanged titles.
            let raw = try NestRawJSON.members(record.payload).first(where: { $0.0 == "subtasks" })?.1
            let old = try raw.map { try NestRawJSON.parts($0, open: 91, close: 93, separator: 44) } ?? []
            guard old.count == previous.subtasks.count else { throw NestCloudError.invalidResponse }
            var data = Data([91])
            for (index, task) in subtasks.enumerated() {
                if index > 0 { data.append(44) }
                if let prior = previous.subtasks.firstIndex(where: { $0.title == task.title }) {
                    data.append(try NestRawJSON.replacing(old[prior], fields: ["done": try JSONEncoder().encode(task.done)]))
                } else { data.append(try JSONEncoder().encode(task)) }
            }
            data.append(93)
            fields["subtasks"] = data
        }
        return try NestWriteRequest(id: item.id, base: record.baseRevision,
            payload: NestRawJSON.replacing(record.payload, fields: fields))
    }
}
