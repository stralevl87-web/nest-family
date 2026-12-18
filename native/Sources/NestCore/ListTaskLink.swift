import Foundation

/// One linked non-repeating task per entry. The task is the sole source of
/// completion while active. The entry retains its own checklist state when
/// not scheduled. No automatic cascade or duplicate task creation.
public enum NestListTaskLink {
    public static func taskID(for entryID: String) -> UUID? {
        guard let source = UUID(uuidString: entryID) else { return nil }
        var bytes = source.uuid
        // Reserve UUID version 8 for the linked task, independent of retries.
        bytes.6 = (bytes.6 & 0x0f) | 0x80
        let target = UUID(uuid: bytes)
        return target == source ? nil : target
    }

    public static func source(of record: NestEditableRecord) -> String? {
        struct Fields: Decodable { let nestSourceEntry: String? }
        guard record.row.data.type == "task",
              let fields = try? JSONDecoder().decode(Fields.self, from: record.payload),
              let id = fields.nestSourceEntry, taskID(for: id)?.uuidString.lowercased() == record.row.id else { return nil }
        return id
    }

    public static func task(for entry: NestVisibleRecord, rows: [NestVisibleRecord], includeDeleted: Bool = false) -> NestVisibleRecord? {
        guard entry.record.row.data.type == "entry", let id = taskID(for: entry.id)?.uuidString.lowercased() else { return nil }
        return rows.first { $0.id == id && source(of: $0.record) == entry.id &&
            (includeDeleted || $0.record.row.data.deleted != true) }
    }

    public static func completed(_ entry: NestVisibleRecord, rows: [NestVisibleRecord]) -> Bool {
        if let linked = task(for: entry, rows: rows) { return linked.record.row.data.done == true }
        return entry.record.row.data.done == true
    }

    public static func create(entry: NestEditableRecord, owner: String, day: String, time: String = "") throws -> NestWriteRequest {
        guard entry.row.data.type == "entry", entry.row.data.deleted != true,
              let id = taskID(for: entry.row.id), NestCalendar.date(day) != nil else { throw NestCloudError.invalidResponse }
        let details = try NestListDetails(record: entry)
        let fields = NestTaskFields(title: entry.row.data.title, notes: details.notes, owner: owner, date: day, time: time)
        let task = try fields.create(type: "task", id: id)
        let payload = try NestRawJSON.replacing(task.originalPayload, fields: [
            "nestSourceEntry": try JSONEncoder().encode(entry.row.id),
            "done": try JSONEncoder().encode(entry.row.data.done == true)
        ])
        return try NestWriteRequest(id: task.id, base: 0, payload: payload)
    }
}
