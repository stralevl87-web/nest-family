#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

@MainActor struct FixtureTrashView: View {
    let rows: [NestVisibleRecord]
    let busy: Bool
    let restore: (NestVisibleRecord) async throws -> Void
    @State private var working = false
    @State private var message: String?
    private var deleted: [NestVisibleRecord] {
        rows.filter { $0.record.row.data.deleted == true }
            .sorted { ($0.record.row.data.title, $0.id) < ($1.record.row.data.title, $1.id) }
    }
    var body: some View {
        List {
            if deleted.isEmpty { ContentUnavailableView("Корзина пуста", systemImage: "trash") }
            ForEach(deleted) { record in
                VStack(alignment: .leading, spacing: 8) {
                    Text(record.record.row.data.title).font(.headline)
                    Text(kind(record)).font(.caption).foregroundStyle(.secondary)
                    if record.status == .reviewNeeded || record.status == .awaitingCloudRead {
                        Text("Требуется сверка").font(.caption).foregroundStyle(.orange)
                    } else {
                        Button("Восстановить") {
                            Task {
                                guard !working else { return }
                                working = true
                                defer { working = false }
                                do { try await restore(record); message = nil }
                                catch { message = error.localizedDescription }
                            }
                        }.disabled(busy || working)
                    }
                }.listRowBackground(NestTheme.surface)
            }
            if let message { Text(message).foregroundStyle(.red) }
            Section { Text("Удаление обратимо. Повторяющиеся серии восстанавливаются целиком. Пункты удалённого списка сохраняются и снова появятся после восстановления списка.").font(.footnote) }.listRowBackground(NestTheme.surface)
        }.scrollContentBackground(.hidden).background(NestTheme.background).navigationTitle("Корзина")
    }
    private func kind(_ record: NestVisibleRecord) -> String {
        switch record.record.row.data.type {
        case "task": return record.record.row.data.isRecurring ? "Серия задач" : "Задача"
        case "event": return record.record.row.data.isRecurring ? "Серия событий" : "Событие"
        case "list": return "Список"
        default: return "Пункт списка"
        }
    }
}
#endif
