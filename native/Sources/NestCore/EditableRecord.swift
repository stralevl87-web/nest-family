import Foundation

/// Split only at top-level separators. JSONDecoder validates the complete
/// input separately; untouched value bytes (including large numbers) survive.
enum NestRawJSON {
    static func parts(_ data: Data, open: UInt8, close: UInt8, separator: UInt8) throws -> [Data] {
        let bytes = Array(data)
        let spaces: Set<UInt8> = [9, 10, 13, 32]
        guard let first = bytes.firstIndex(where: { !spaces.contains($0) }),
              let last = bytes.lastIndex(where: { !spaces.contains($0) }),
              first < last, bytes[first] == open, bytes[last] == close
        else { throw NestCloudError.invalidResponse }
        var start = first + 1, depth = 0
        var quoted = false, escaped = false
        var result: [Data] = []
        for i in (first + 1)..<last {
            let b = bytes[i]
            if quoted {
                if escaped { escaped = false }
                else if b == 92 { escaped = true }
                else if b == 34 { quoted = false }
                continue
            }
            if b == 34 { quoted = true }
            else if b == 123 || b == 91 { depth += 1 }
            else if b == 125 || b == 93 { depth -= 1 }
            else if b == separator && depth == 0 {
                result.append(Data(bytes[start..<i]))
                start = i + 1
            }
            guard depth >= 0 else { throw NestCloudError.invalidResponse }
        }
        guard !quoted, depth == 0 else { throw NestCloudError.invalidResponse }
        let tail = Data(bytes[start..<last])
        if !result.isEmpty || tail.contains(where: { !spaces.contains($0) }) { result.append(tail) }
        return result
    }

    static func members(_ data: Data) throws -> [(String, Data)] {
        guard (try JSONSerialization.jsonObject(with: data)) is [String: Any]
        else { throw NestCloudError.invalidResponse }
        var seen = Set<String>()
        return try parts(data, open: 123, close: 125, separator: 44).map { member in
            let wrapped = Data([123]) + member + Data([125])
            let pair = try parts(wrapped, open: 123, close: 125, separator: 58)
            guard pair.count == 2 else { throw NestCloudError.invalidResponse }
            let key = try JSONDecoder().decode(String.self, from: pair[0])
            guard seen.insert(key).inserted else { throw NestCloudError.invalidResponse }
            return (key, pair[1])
        }
    }

    static func replacing(_ data: Data, fields: [String: Data]) throws -> Data {
        var members = try members(data)
        for key in fields.keys.sorted() {
            guard let value = fields[key] else { continue }
            if let index = members.firstIndex(where: { $0.0 == key }) { members[index].1 = value }
            else { members.append((key, value)) }
        }
        var output = Data([123])
        for (index, member) in members.enumerated() {
            if index > 0 { output.append(44) }
            output.append(try JSONEncoder().encode(member.0))
            output.append(58)
            output.append(member.1)
        }
        output.append(125)
        return output
    }
}

/// Editable source must be a full raw server record, never the lossy
/// NestItem projection or the legacy read cache.
public struct NestEditableRecord: Sendable {
    public let row: NestRow
    public let payload: Data
    public let baseRevision: Int

    public init(id: String, revision: Int, payload: Data) throws {
        let request = try NestWriteRequest(id: id, base: revision, payload: payload)
        _ = try NestRawJSON.members(payload)
        guard revision >= 0 else { throw NestCloudError.invalidResponse }
        let envelope = Data("{\"id\":".utf8) + (try JSONEncoder().encode(id))
            + Data(",\"rev\":\(max(1, revision)),\"data\":".utf8) + request.originalPayload + Data([125])
        let row = try JSONDecoder().decode(NestRow.self, from: envelope)
        guard row.valid else { throw NestCloudError.invalidResponse }
        self.row = row
        self.payload = payload
        self.baseRevision = revision
    }

    public static func decodeRead(_ data: Data) throws -> [Self] {
        guard data.count <= 20 * 1024 * 1024 else { throw NestCloudError.invalidResponse }
        let decoded = try JSONDecoder().decode([NestRow].self, from: data)
        let parts = try NestRawJSON.parts(data, open: 91, close: 93, separator: 44)
        guard decoded.allSatisfy({ $0.valid }), parts.count == decoded.count,
              Set(decoded.map(\.id)).count == decoded.count else { throw NestCloudError.invalidResponse }
        return try zip(decoded, parts).map { row, raw in
            let members = try NestRawJSON.members(raw)
            guard let payload = members.first(where: { $0.0 == "data" })?.1
            else { throw NestCloudError.invalidResponse }
            return try Self(id: row.id, revision: row.rev, payload: payload)
        }
    }

    /// Only task/event title and notes in this first edit flow.
    /// Do not edit tombstones, list entries, or unsupported fields.
    public func edit(title: String, notes: String) throws -> NestWriteRequest {
        guard ["task", "event"].contains(row.data.type), row.data.deleted != true,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw NestCloudError.invalidResponse }
        let updated = try NestRawJSON.replacing(payload, fields: [
            "title": try JSONEncoder().encode(title),
            "notes": try JSONEncoder().encode(notes)
        ])
        return try NestWriteRequest(id: row.id, base: baseRevision, payload: updated)
    }

    /// Match the PWA tombstone contract. Preserve all other fields, including
    /// recurrence and completed dates. No hard delete, cascade or new ID.
    public func setDeleted(_ deleted: Bool) throws -> NestWriteRequest {
        guard ["task", "event", "list", "entry"].contains(row.data.type),
              (row.data.deleted == true) != deleted else { throw NestCloudError.invalidResponse }
        return try NestWriteRequest(id: row.id, base: baseRevision,
            payload: NestRawJSON.replacing(payload, fields: ["deleted": try JSONEncoder().encode(deleted)]))
    }

    public func setCompleted(_ completed: Bool, on day: String) throws -> NestWriteRequest {
        guard row.data.type == "task", row.data.deleted != true,
              NestCalendar.date(day) != nil else { throw NestCloudError.invalidResponse }
        var fields: [String: Data] = [:]
        if row.data.isRecurring {
            guard NestCalendar.occurs(row.data, on: day) else { throw NestCloudError.invalidResponse }
            var dates = row.data.completedDates ?? []
            if completed {
                if !dates.contains(day) { dates.append(day) }
            } else { dates.removeAll { $0 == day } }
            fields["completedDates"] = try JSONEncoder().encode(dates)
        } else {
            fields["done"] = try JSONEncoder().encode(completed)
        }
        return try NestWriteRequest(id: row.id, base: baseRevision,
            payload: NestRawJSON.replacing(payload, fields: fields))
    }
}
