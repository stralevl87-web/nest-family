#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

struct FixtureSearchView: View {
    let rows: [NestVisibleRecord]
    let open: (NestVisibleRecord) -> Void
    @State private var query = ""
    @State private var owner = "all"
    @State private var type = "all"
    private var results: [NestVisibleRecord] { NestLocalSearch.find(rows, query: query, owner: owner, type: type) }
    var body: some View {
        List {
            Section {
                TextField("Название, заметка, подзадача…", text: $query)
                    .textInputAutocapitalization(.never)
                Picker("Для кого", selection: $owner) {
                    Text("Все").tag("all")
                    Text("Алексей").tag("a")
                    Text("Диана").tag("d")
                    Text("Общие").tag("g")
                }
                Picker("Тип", selection: $type) {
                    Text("Все").tag("all")
                    Text("Задачи").tag("task")
                    Text("События").tag("event")
                    Text("Списки").tag("list")
                    Text("Пункты списков").tag("entry")
                }
            }.listRowBackground(NestTheme.surface)
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Введите часть названия или заметки. Поиск работает без интернета.").foregroundStyle(.secondary)
            } else {
                Section("Найдено: \(results.count)\(results.count == 100 ? "+" : "")") {
                    if results.isEmpty { Text("Ничего не найдено").foregroundStyle(.secondary) }
                    ForEach(results) { row in
                        Button { open(row) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(row.record.row.data.title)
                                Text([row.record.row.data.date, row.record.row.data.notes].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }.disabled(row.status == .reviewNeeded || row.status == .awaitingCloudRead)
                    }
                }.listRowBackground(NestTheme.surface)
            }
        }.scrollContentBackground(.hidden).background(NestTheme.background).navigationTitle("Поиск")
    }
}
#endif
