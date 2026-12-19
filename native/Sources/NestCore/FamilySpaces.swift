import Foundation

/// Stable identifiers, separate from the displayed names. Both parents may
/// read and edit these spaces; a space is organization, not an access rule.
public struct NestSpaceLocation: Codable, Equatable, Hashable, Sendable {
    public let space: String
    public let category: String
    public init(space: String, category: String) {
        self.space = space; self.category = category
    }
    public var valid: Bool {
        guard let folder = NestFamilySpaces.spaces.first(where: { $0.id == space }) else { return false }
        return folder.categories.contains(where: { $0.id == category }) ||
            UUID(uuidString: category)?.uuidString.lowercased() == category
    }
}

public struct NestSpaceCategory: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let icon: String
}

public struct NestFamilySpace: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let icon: String
    public let categories: [NestSpaceCategory]
}

public enum NestFamilySpaces {
    public static let alexeyName = "Алексей"
    private static func category(_ id: String, _ title: String, _ icon: String) -> NestSpaceCategory {
        .init(id: id, title: title, icon: icon)
    }
    private static let health = category("health", "Здоровье", "heart.text.square")
    private static let wishlist = category("wishlist", "Вишлисты", "gift")
    private static let purchases = category("purchases", "Необходимые покупки", "cart")
    private static let city = category("city", "Дела в городе", "map")
    private static let rest = category("rest", "Отдых", "cup.and.saucer")
    public static let spaces: [NestFamilySpace] = [
        .init(id: "a", title: NestFamilySpaces.alexeyName, icon: "person.crop.circle", categories: [
            health, purchases, wishlist, category("development", "Развитие и планирование", "book"),
            city, category("home", "Домашние дела", "house"), rest
        ]),
        .init(id: "d", title: "Диана", icon: "person.crop.circle", categories: [
            health, wishlist, category("home", "Бытовые дела", "house"), city, purchases,
            category("development", "Развитие", "book"), rest
        ]),
        .init(id: "v", title: "Варя", icon: "person.crop.circle", categories: [
            health, category("school", "Школа", "graduationcap"),
            category("clubs", "Кружки", "figure.run"), wishlist, purchases,
            category("games", "Развлечения и игры", "gamecontroller")
        ]),
        .init(id: "e", title: "Эля", icon: "person.crop.circle", categories: [
            health, wishlist, category("learning", "Развивашки", "puzzlepiece")
        ]),
        .init(id: "g", title: "Общие", icon: "house", categories: [
            category("children", "Дети", "person.2"), category("home", "Дом", "house"),
            category("leisure", "Досуг", "film"), category("kitchen", "Кухня", "fork.knife"),
            category("repair", "Ремонт вещей", "wrench.and.screwdriver")
        ])
    ]

    public static func location(of record: NestEditableRecord) -> NestSpaceLocation? {
        struct Fields: Decodable { let nestSpace: NestSpaceLocation? }
        guard ["list","task","event"].contains(record.row.data.type),
              let fields = try? JSONDecoder().decode(Fields.self, from: record.payload),
              let location = fields.nestSpace, location.valid else { return nil }
        return location
    }

    public static func move(_ record: NestEditableRecord, to location: NestSpaceLocation?) throws -> NestWriteRequest {
        guard record.row.data.type == "list", record.row.data.deleted != true,
              location?.valid ?? true, NestFamilyContent(record: record).kind == .checklist else { throw NestCloudError.invalidResponse }
        var content = NestFamilyContent(record: record)
        content.folderID = nil
        return try NestWriteRequest(id: record.row.id, base: record.baseRevision,
            payload: NestRawJSON.replacing(record.payload, fields: ["nestSpace": try JSONEncoder().encode(location),
                "nestContent": try JSONEncoder().encode(content)]))
    }

    /// Entries follow their parent. Deleted parents never expose orphaned
    /// entries. Old unfiled lists remain in the existing Lists section.
    public static func lists(in location: NestSpaceLocation?, rows: [NestVisibleRecord]) -> [NestVisibleRecord] {
        let roots = rows.filter {
            $0.record.row.data.type == "list" && $0.record.row.data.deleted != true &&
            self.location(of: $0.record) == location
        }
        let ids = Set(roots.map(\.id))
        return roots + rows.filter {
            $0.record.row.data.type == "entry" && $0.record.row.data.deleted != true &&
            $0.record.row.data.parent.map { ids.contains($0) } == true
        }
    }
}

/// Extra fields on ordinary list entries. The legacy title, checkbox and
/// parent are unchanged. Links are limited to web URLs, not executable schemes.
public struct NestListDetails: Equatable, Sendable {
    public var notes: String
    public var link: String
    public var minutes: Int?
    public init(notes: String = "", link: String = "", minutes: Int? = nil) {
        self.notes = notes; self.link = link; self.minutes = minutes
    }
    public init(record: NestEditableRecord) throws {
        struct Fields: Decodable { let nestNotes: String?; let nestLink: String?; let nestMinutes: Int? }
        let fields = try JSONDecoder().decode(Fields.self, from: record.payload)
        self.init(notes: fields.nestNotes ?? "", link: fields.nestLink ?? "", minutes: fields.nestMinutes)
    }
    public var webURL: URL? {
        guard let c = URLComponents(string: link), ["https","http"].contains(c.scheme?.lowercased() ?? ""),
              let host = c.host, !host.isEmpty, c.user == nil, c.password == nil else { return nil }
        return c.url
    }
    public func validate() throws {
        guard notes.utf16.count <= 3000, link.utf16.count <= 2048,
              link.isEmpty || webURL != nil,
              minutes.map({ (1...720).contains($0) }) ?? true else { throw NestCloudError.invalidResponse }
    }
    public func edit(_ record: NestEditableRecord) throws -> NestWriteRequest {
        guard record.row.data.type == "entry", record.row.data.deleted != true else { throw NestCloudError.invalidResponse }
        try validate()
        return try NestWriteRequest(id: record.row.id, base: record.baseRevision,
            payload: NestRawJSON.replacing(record.payload, fields: [
                "nestNotes": try JSONEncoder().encode(notes),
                "nestLink": try JSONEncoder().encode(link),
                "nestMinutes": try JSONEncoder().encode(minutes)
            ]))
    }
}

