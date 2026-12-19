import Foundation

/// Typed content in the existing family record stream. Folder cards are
/// ordinary list records on the wire so older clients still preserve them.
public enum NestContentKind: String, Codable, CaseIterable, Sendable {
    case checklist, folder, note, link, files
}

public struct NestFamilyContent: Codable, Equatable, Sendable {
    public var kind: NestContentKind
    public var folderID: String?
    public var favorite: Bool
    public var text: String
    public var url: String

    public init(kind: NestContentKind = .checklist, folderID: String? = nil,
                favorite: Bool = false, text: String = "", url: String = "") {
        self.kind = kind; self.folderID = folderID; self.favorite = favorite
        self.text = text; self.url = url
    }

    public init(record: NestEditableRecord) {
        struct Fields: Decodable { let nestContent: NestFamilyContent? }
        self = (try? JSONDecoder().decode(Fields.self, from: record.payload))?.nestContent ?? .init()
    }

    public var webURL: URL? { NestListDetails(link: url).webURL }

    public func validate() throws {
        guard folderID.map({ UUID(uuidString: $0)?.uuidString.lowercased() == $0 }) ?? true,
              text.utf16.count <= 3000, url.utf16.count <= 2048,
              (kind == .link ? webURL != nil : url.isEmpty),
              kind == .note || kind == .link || text.isEmpty
        else { throw NestCloudError.invalidResponse }
    }

    public func create(title: String, location: NestSpaceLocation, id: UUID) throws -> NestWriteRequest {
        try validate()
        let base = try NestListFields.create(title: title, location: location, id: id)
        return try NestWriteRequest(id: base.id, base: 0,
            payload: NestRawJSON.replacing(base.originalPayload, fields: ["nestContent": try JSONEncoder().encode(self)]))
    }

    public func edit(_ record: NestEditableRecord, title: String) throws -> NestWriteRequest {
        try validate()
        let old = NestFamilyContent(record: record)
        guard record.row.data.type == "list", record.row.data.deleted != true,
              NestFamilySpaces.location(of: record) != nil, old.kind == kind, old.folderID == folderID
        else { throw NestCloudError.invalidResponse }
        let base = try NestListFields.edit(record, title: title)
        return try NestWriteRequest(id: base.id, base: base.base,
            payload: NestRawJSON.replacing(base.originalPayload, fields: ["nestContent": try JSONEncoder().encode(self)]))
    }

    /// Only real folders within the same category count as parents. If an old
    /// client removed a folder or moved it, recover its children at the root.
    public static func validParent(_ id: String?, in location: NestSpaceLocation, rows: [NestVisibleRecord]) -> Bool {
        guard let id else { return true }
        var next: String? = id
        var seen = Set<String>()
        while let key = next {
            guard seen.insert(key).inserted, seen.count <= 12,
                  let parent = rows.first(where: { $0.id == key }),
                  parent.record.row.data.type == "list", parent.record.row.data.deleted != true,
                  NestFamilySpaces.location(of: parent.record) == location,
                  NestFamilyContent(record: parent.record).kind == .folder
            else { return false }
            next = NestFamilyContent(record: parent.record).folderID
        }
        return true
    }

    public static func items(in location: NestSpaceLocation, folderID: String?, rows: [NestVisibleRecord]) -> [NestVisibleRecord] {
        rows.filter { row in
            guard row.record.row.data.deleted != true,
                  NestFamilySpaces.location(of: row.record) == location else { return false }
            let parent = NestFamilyContent(record: row.record).folderID
            if parent == row.id || !validParent(parent, in: location, rows: rows) { return folderID == nil }
            return parent == folderID
        }.sorted {
            let lhs = NestFamilyContent(record: $0.record), rhs = NestFamilyContent(record: $1.record)
            if lhs.favorite != rhs.favorite { return lhs.favorite }
            if (lhs.kind == .folder) != (rhs.kind == .folder) { return lhs.kind == .folder }
            let order = $0.record.row.data.title.localizedStandardCompare($1.record.row.data.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
