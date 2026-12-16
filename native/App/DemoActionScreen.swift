#if DEBUG
import SwiftUI
import NestCore
import WidgetKit

struct DemoActionScreen: View {
    @State private var board: NestDemoActionBoard?
    @State private var error: String?
    @Environment(\.scenePhase) private var phase
    var body: some View {
        List {
            Section("Отдельный тест") {
                Text("Эти три задачи предназначены только для проверки интерактивного виджета. Они не входят в семейные дела.")
                    .font(.footnote)
                if let board {
                    Text("Выполнено: \(board.completed.count) из 3")
                    ForEach(NestDemoActionBoard.ids, id: \.self) { id in
                        Button {
                            do {
                                self.board = try DemoActionStore.access(id: id, day: board.day,
                                    version: board.version, desired: !board.completed.contains(id))
                                error = nil
                                WidgetCenter.shared.reloadTimelines(ofKind: DemoActionStore.kind)
                            } catch { self.error = error.localizedDescription }
                        } label: {
                            Label(DemoActionStore.titles[id] ?? id,
                                  systemImage: board.completed.contains(id) ? "checkmark.circle.fill" : "circle")
                        }
                    }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Button("Обновить") { refresh() }
            }
        }
        .navigationTitle("Тест виджета")
        .task { refresh() }
        .onChange(of: phase) { _, value in if value == .active { refresh() } }
    }
    private func refresh() {
        do { board = try DemoActionStore.access(); error = nil }
        catch { self.error = error.localizedDescription }
        WidgetCenter.shared.reloadTimelines(ofKind: DemoActionStore.kind)
    }
}
#endif
