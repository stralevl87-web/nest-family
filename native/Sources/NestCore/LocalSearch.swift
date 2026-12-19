import Foundation

/// Local, case-insensitive search. Tombstones and entries of hidden parents
/// are excluded exactly as in the family web client.
public enum NestLocalSearch {
    public static func find(_ rows: [NestVisibleRecord], query: String, owner: String = "all", type: String = "all", limit: Int = 100) -> [NestVisibleRecord] {
        guard ["all","a","d","g","a+g","d+g"].contains(owner),
              ["all","task","event","list","entry"].contains(type), limit > 0 else { return [] }
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map { fold(String($0)) }
        guard !terms.isEmpty else { return [] }
        let lists = Dictionary(rows.filter { $0.record.row.data.type == "list" && $0.record.row.data.deleted != true }
            .map { ($0.id, $0.record.row.data.title) }, uniquingKeysWith: { first, _ in first })
        let names = ["a":"Алексей","d":"Диана","g":"Общие"]
        return Array(rows.filter { row in
            let item = row.record.row.data
            let group = ["task","event"].contains(item.type) ? item.group : "g"
            guard item.deleted != true, type == "all" || type == item.type,
                  NestCalendar.matchesOwner(group, filter: owner),
                  item.type != "entry" || item.parent.flatMap({ lists[$0] }) != nil else { return false }
            let subtasks = (try? NestTaskExtras(record: row.record))?.subtasks.map(\.title) ?? []
            let content = NestFamilyContent(record: row.record)
            let details = try? NestListDetails(record: row.record)
            let baseFields = [item.title, item.notes ?? "", names[group] ?? "", item.date ?? "", item.parent.flatMap { lists[$0] } ?? ""]
            let extraFields = [content.text, content.url, details?.notes ?? "", details?.link ?? ""]
            let fields = baseFields + extraFields + subtasks
            let haystack = fold(fields.joined(separator: " "))
            return terms.allSatisfy { haystack.contains($0) }
        }.sorted {
            let order = $0.record.row.data.title.localizedStandardCompare($1.record.row.data.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }.prefix(min(limit,100)))
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru_RU"))
    }
}

