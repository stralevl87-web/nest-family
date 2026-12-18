#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

private struct RestChoice: Identifiable {
    let id = UUID()
    let title: String
    let minutes: Int
}

@MainActor
struct RestActivityLibrary: View {
    @ObservedObject var controller: RestTimerController
    @State private var expanded: Set<String> = ["calm"]
    @State private var choice: RestChoice?
    @State private var custom = false

    private var active: Bool {
        controller.working || controller.timer.map { !$0.finished() } == true
    }

    var body: some View {
        Section("Выбрать занятие") {
            ForEach(NestRestCatalog.groups) { group in
                DisclosureGroup(isExpanded: Binding(
                    get: { expanded.contains(group.id) },
                    set: { if $0 { expanded.insert(group.id) } else { expanded.remove(group.id) } }
                )) {
                    ForEach(group.activities) { activity in
                        HStack(spacing: 8) {
                            NestFolderGlyph(icon: activity.icon, style: .rest(group.id), size: 32)
                            Text(activity.title).font(.subheadline)
                            Spacer(minLength: 4)
                            Button { choice = RestChoice(title: activity.title, minutes: activity.minutes) } label: {
                                Text("\(activity.minutes) мин").font(.caption.monospacedDigit())
                                    .padding(7)
                                    .background(NestTheme.inset, in: RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(.borderless).disabled(active)
                                .accessibilityLabel("Изменить время: " + activity.title)
                            Button {
                                Task { await controller.start(title: activity.title, minutes: activity.minutes) }
                            } label: {
                                Image(systemName: "play.circle.fill").font(.title2)
                                    .foregroundStyle(NestFolderStyle.rest(group.id).ink)
                                    .frame(minWidth: 40, minHeight: 44)
                            }.buttonStyle(.borderless).disabled(active)
                                .accessibilityLabel("Начать: " + activity.title)
                        }
                    }
                } label: {
                    HStack(spacing: 9) {
                        NestFolderGlyph(icon: group.icon, style: .rest(group.id), size: 36)
                        Text(group.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                    }
                }
            }
            Button { custom = true } label: { Label("Свой вариант", systemImage: "plus.circle") }.disabled(active)
            Text("Нажмите ▶ для запуска или на минуты, чтобы выбрать другое время.").font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: $choice) { selected in
            RestChoiceEditor(title: selected.title, minutes: selected.minutes, editableTitle: false, controller: controller)
        }
        .sheet(isPresented: $custom) {
            RestChoiceEditor(title: "", minutes: 15, editableTitle: true, controller: controller)
        }
        .listRowBackground(NestTheme.surface)
    }
}

@MainActor
private struct RestChoiceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var minutes: Int
    let editableTitle: Bool
    @ObservedObject var controller: RestTimerController

    init(title: String, minutes: Int, editableTitle: Bool, controller: RestTimerController) {
        _title = State(initialValue: title)
        _minutes = State(initialValue: minutes)
        self.editableTitle = editableTitle; self.controller = controller
    }

    var body: some View {
        NavigationStack {
            Form {
                if editableTitle { TextField("Чем хочется заняться?", text: $title) }
                else { Text(title).font(.headline) }
                Section("Продолжительность") {
                    Stepper("\(minutes) мин", value: $minutes, in: 1...720)
                    HStack {
                        ForEach([5,10,15,20,30,60], id: \.self) { value in
                            Button("\(value)") { minutes = value }
                                .buttonStyle(.borderless)
                                .padding(5)
                                .background(minutes == value ? NestTheme.inset : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                if let warning = controller.warning { Text(warning).font(.caption).foregroundStyle(.secondary) }
            }
            .navigationTitle("Время для отдыха")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Начать") {
                        Task {
                            await controller.start(title: title, minutes: minutes)
                            if let timer = controller.timer, !timer.finished() { dismiss() }
                        }
                    }.disabled(controller.working || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.utf16.count > 180)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
    }
}
#endif
