#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore

private struct AvailabilityDraft: Identifiable {
    let id: UUID
    let revision: Int
    let block: NestBusyBlock
}

@MainActor
struct FamilyAvailabilityPanel: View {
    let family: FamilyBetaSession
    let day: String
    @Environment(\.scenePhase) private var phase
    @State private var records: [NestAvailabilityRecord] = []
    @State private var expanded = false
    @State private var all = false
    @State private var loading = false
    @State private var loaded = false
    @State private var error: String?
    @State private var draft: AvailabilityDraft?
    @State private var deleting: NestAvailabilityRecord?

    private var daily: [NestAvailabilityRecord] {
        records.filter { $0.block.occurs(on: day) }.sorted { $0.block.startMinute < $1.block.startMinute }
    }
    private var displayed: [NestAvailabilityRecord] {
        all ? records.sorted { ($0.block.firstDay, $0.block.startMinute) < ($1.block.firstDay, $1.block.startMinute) } : daily
    }
    private func label(_ owner: UUID) -> String { owner == family.identity.userID ? "Я" : "Супруг(а)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { expanded.toggle() } label: {
                HStack {
                    Label("Занятость", systemImage: "clock")
                        .font(.headline)
                    Spacer()
                    if loading { ProgressView().controlSize(.small) }
                    else if loaded { Text("\(daily.count)").monospacedDigit().foregroundStyle(.secondary) }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if loaded && !expanded {
                ForEach(daily.prefix(3)) { record in
                    let b = record.block
                    Text(label(b.ownerID) + " · " + NestBusyBlock.timeLabel(b.startMinute) + "–" + NestBusyBlock.timeLabel(b.endMinute))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if daily.isEmpty { Text("Нет периодов в расписании").font(.caption).foregroundStyle(.secondary) }
                if daily.count > 3 { Text("Ещё \(daily.count - 3)").font(.caption).foregroundStyle(.secondary) }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.secondary)
                Button("Повторить") { Task { await refresh() } }.font(.caption).disabled(loading)
            }
            if expanded {
                Toggle("Все периоды и серии", isOn: $all).font(.subheadline)
                ForEach(displayed) { record in
                    let b = record.block
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(b.displayTitle(for: family.identity.userID)).font(.subheadline.weight(.medium))
                                Text(label(b.ownerID) + " · " + NestBusyBlock.timeLabel(b.startMinute) + "–" + NestBusyBlock.timeLabel(b.endMinute))
                                    .font(.caption).foregroundStyle(.secondary)
                                if all { Text(b.firstDay + (b.weekdays.isEmpty ? "" : " · еженедельно")).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if b.ownerID == family.identity.userID {
                                Button { draft = AvailabilityDraft(id: b.id, revision: record.revision, block: b) } label: {
                                    Image(systemName: "pencil").frame(minWidth: 36, minHeight: 38)
                                }.buttonStyle(.plain).accessibilityLabel("Изменить период")
                                Button(role: .destructive) { deleting = record } label: {
                                    Image(systemName: "trash").frame(minWidth: 36, minHeight: 38)
                                }.buttonStyle(.plain).accessibilityLabel("Удалить период")
                            }
                        }
                        if b.visibility == .busy && b.ownerID == family.identity.userID {
                            Label("Семье видно только время", systemImage: "eye.slash").font(.caption).foregroundStyle(.secondary)
                        }
                        if daily.contains(where: { $0.id != record.id && b.overlaps($0.block, on: day) }) {
                            Label("Пересечение времени", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Divider()
                }
                Button {
                    let block = NestBusyBlock(ownerID: family.identity.userID, title: "", firstDay: day, startMinute: 540, endMinute: 600)
                    draft = AvailabilityDraft(id: block.id, revision: 0, block: block)
                } label: { Label("Добавить период", systemImage: "plus.circle") }
                    .disabled(!loaded || loading || family.closed)
                Button("Обновить") { Task { await refresh() } }.font(.caption).disabled(loading)
                Text("Изменение расписания требует подключения к интернету.").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(12).background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        .task {
            await refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                if phase == .active && draft == nil && deleting == nil { await refresh() }
            }
        }
        .onChange(of: phase) { _, value in
            if value == .active && draft == nil { Task { await refresh() } }
        }
        .sheet(item: $draft, onDismiss: { Task { await refresh() } }) { selected in
            AvailabilityEditor(initial: selected, existing: records.map(\.block)) { block in
                try await family.writeAvailability(id: selected.id, base: selected.revision, block: block)
            }
        }
        .confirmationDialog("Удалить период или всю серию?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { record in
            Button("Удалить", role: .destructive) {
                Task {
                    do { try await family.writeAvailability(id: record.id, base: record.revision, block: nil); await refresh() }
                    catch { self.error = "Не удалось удалить. Обновите расписание и повторите." }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { record in Text(record.block.title) }
    }

    private func refresh() async {
        guard !loading, !family.closed else { return }
        loading = true; defer { loading = false }
        do { records = try await family.readAvailability(); loaded = true; error = nil }
        catch {
            // Do not display cached full titles after access/visibility could have changed.
            records = []; loaded = false
            self.error = "Расписание пока недоступно. Проверьте связь."
        }
    }
}

@MainActor
private struct AvailabilityEditor: View {
    let initial: AvailabilityDraft
    let existing: [NestBusyBlock]
    let save: (NestBusyBlock) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var block: NestBusyBlock
    @State private var start: String
    @State private var end: String
    @State private var repeatWeekly: Bool
    @State private var limit: Bool
    @State private var until: Date
    @State private var saving = false
    @State private var error: String?
    private let c = NestCalendar.calendar()
    private let weekdayNames = ["Пн","Вт","Ср","Чт","Пт","Сб","Вс"]

    init(initial: AvailabilityDraft, existing: [NestBusyBlock], save: @escaping (NestBusyBlock) async throws -> Void) {
        self.initial = initial; self.existing = existing; self.save = save
        _block = State(initialValue: initial.block)
        _start = State(initialValue: NestBusyBlock.timeLabel(initial.block.startMinute))
        _end = State(initialValue: NestBusyBlock.timeLabel(initial.block.endMinute))
        _repeatWeekly = State(initialValue: !initial.block.weekdays.isEmpty)
        _limit = State(initialValue: initial.block.repeatUntil != nil)
        _until = State(initialValue: NestCalendar.date(initial.block.repeatUntil ?? initial.block.firstDay) ?? Date())
    }
    private func minute(_ value: String) -> Int? {
        guard value.range(of: "^(?:[01][0-9]|2[0-3]):[0-5][0-9]$|^24:00$", options: .regularExpression) != nil else { return nil }
        let p = value.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return nil }
        return p[0] * 60 + p[1]
    }
    private var candidate: NestBusyBlock? {
        guard let s = minute(start), let e = minute(end) else { return nil }
        var next = block
        next.startMinute = s; next.endMinute = e
        next.title = next.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if repeatWeekly {
            guard !next.weekdays.isEmpty else { return nil }
            next.weekdays.sort()
            next.repeatUntil = limit ? NestCalendar.key(until) : nil
        } else {
            next.weekdays = []; next.repeatUntil = nil; next.excludedDays = []
        }
        guard (try? next.validate()) != nil else { return nil }
        return next
    }
    private var dayBinding: Binding<Date> {
        Binding(get: { NestCalendar.date(block.firstDay) ?? Date() }, set: { block.firstDay = NestCalendar.key($0) })
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Период") {
                    TextField("Название", text: $block.title)
                    DatePicker("Дата начала", selection: dayBinding, displayedComponents: .date)
                    TextField("Начало (ЧЧ:ММ)", text: $start)
                    TextField("Окончание (ЧЧ:ММ)", text: $end)
                }
                Section("Повторение") {
                    Toggle("Еженедельно", isOn: $repeatWeekly)
                    if repeatWeekly {
                        HStack(spacing: 5) {
                            ForEach(1...7, id: \.self) { weekday in
                                Button {
                                    if block.weekdays.contains(weekday) { block.weekdays.removeAll { $0 == weekday } }
                                    else { block.weekdays.append(weekday) }
                                } label: {
                                    Text(weekdayNames[weekday-1]).font(.caption.weight(.medium))
                                        .padding(7)
                                        .background(block.weekdays.contains(weekday) ? NestTheme.inset : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                }.buttonStyle(.plain).accessibilityAddTraits(block.weekdays.contains(weekday) ? .isSelected : [])
                            }
                        }
                        Toggle("Дата окончания серии", isOn: $limit)
                        if limit { DatePicker("До", selection: $until, displayedComponents: .date) }
                        if !block.excludedDays.isEmpty { Text("Исключений: \(block.excludedDays.count)").font(.caption) }
                    }
                }
                Section("Видимость для семьи") {
                    Picker("Показывать", selection: $block.visibility) {
                        Text("Полностью").tag(NestBusyVisibility.full)
                        Text("Только занятость").tag(NestBusyVisibility.busy)
                    }
                    Text(block.visibility == .full ? "Семья увидит название и время." : "Семья увидит только время, без названия.").font(.caption)
                }
                if let next = candidate, existing.contains(where: { $0.id != next.id && next.overlaps($0, on: next.firstDay) }) {
                    Label("В первый день есть пересечение с другим периодом.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle(initial.revision == 0 ? "Новая занятость" : "Изменить занятость")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        guard let next = candidate else { return }
                        Task {
                            saving = true; defer { saving = false }
                            do { try await save(next); dismiss() }
                            catch { self.error = "Не удалось подтвердить сохранение. Повторите без закрытия редактора или обновите расписание." }
                        }
                    }.disabled(saving || candidate == nil)
                }
            }
        }.interactiveDismissDisabled(saving)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 500)
        #endif
    }
}
#endif
