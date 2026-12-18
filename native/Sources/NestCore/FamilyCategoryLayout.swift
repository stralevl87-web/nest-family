import Foundation

public struct NestCategoryName: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var title: String
    public init(id: String, title: String) { self.id = id; self.title = title }
}

/// A revisioned ordering and set of names for one family space.
/// Existing identifiers never disappear, so list locations remain valid.
public struct NestCategoryLayout: Codable, Equatable, Sendable, Identifiable {
    public var id: String { space }
    public let space: String
    public let revision: Int
    public var categories: [NestCategoryName]

    public static func initial(_ space: NestFamilySpace) -> Self {
        .init(space: space.id, revision: 0, categories: space.categories.map { .init(id: $0.id, title: $0.title) })
    }
    public init(space: String, revision: Int, categories: [NestCategoryName]) {
        self.space = space; self.revision = revision; self.categories = categories
    }
    public func validate(previous: Self? = nil) throws {
        guard let base = NestFamilySpaces.spaces.first(where: { $0.id == space }),
              revision >= 0, categories.count <= 60 else { throw NestCloudError.invalidResponse }
        let ids = Set(categories.map(\.id))
        let names = Set(categories.map { $0.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru")) })
        guard ids.count == categories.count, names.count == categories.count,
              Set(base.categories.map(\.id)).isSubset(of: ids),
              categories.allSatisfy({ NestSpaceLocation(space: space, category: $0.id).valid &&
                  !$0.title.isEmpty && $0.title == $0.title.trimmingCharacters(in: .whitespacesAndNewlines) &&
                  $0.title.utf16.count <= 80 &&
                  !$0.title.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) })
        else { throw NestCloudError.invalidResponse }
        if let previous {
            guard previous.space == space, previous.revision == revision,
                  Set(previous.categories.map(\.id)).isSubset(of: ids) else { throw NestCloudError.invalidResponse }
        }
    }

    /// Include locally known custom locations even if the layout cannot be
    /// fetched yet. Never strand lists in an inaccessible category.
    public static func resolved(space: NestFamilySpace, layout: Self?, rows: [NestVisibleRecord]) -> [NestSpaceCategory] {
        let selected = layout.flatMap { value in
            value.space == space.id && (try? value.validate()) != nil ? value : nil
        } ?? initial(space)
        var result = selected.categories.map { item in
            NestSpaceCategory(id: item.id, title: item.title,
                icon: space.categories.first(where: { $0.id == item.id })?.icon ?? "folder")
        }
        let known = Set(result.map(\.id))
        let extras = Set(rows.compactMap { row -> String? in
            guard let location = NestFamilySpaces.location(of: row.record), location.space == space.id,
                  row.record.row.data.deleted != true, !known.contains(location.category) else { return nil }
            return location.category
        })
        for id in extras.sorted() {
            result.append(.init(id: id, title: "Дополнительная категория · " + String(id.prefix(6)), icon: "folder"))
        }
        return result
    }
}
