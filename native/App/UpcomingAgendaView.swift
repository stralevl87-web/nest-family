import SwiftUI
import NestCore

struct UpcomingAgendaView: View {
    let entries: [NestOccurrence]
    let hasCurrentItems: Bool
    let openDay: (Date) -> Void
    @State private var manualExpansion: Bool?

    var body: some View {
        if !entries.isEmpty {
            DisclosureGroup(isExpanded: Binding(
                get: { manualExpansion ?? !hasCurrentItems },
                set: { manualExpansion = $0 }
            )) {
                VStack(spacing: 0) {
                    ForEach(entries) { entry in
                        Button {
                            if let date = NestCalendar.date(entry.day) { openDay(date) }
                        } label: {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: entry.row.data.type == "event" ? "calendar" : "checkmark.circle")
                                    .foregroundStyle(NestTheme.accent)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.row.data.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(dateLabel(entry))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if entry.id != entries.last?.id { Divider() }
                    }
                }.padding(.top, 6)
            } label: {
                HStack {
                    Label("Ближайшее", systemImage: "calendar.badge.clock")
                        .font(.headline)
                    Spacer()
                    Text("\(entries.count)").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .background(NestTheme.surface, in: RoundedRectangle(cornerRadius: 16))
            .onChange(of: hasCurrentItems) { _, _ in manualExpansion = nil }
        }
    }

    private func dateLabel(_ entry: NestOccurrence) -> String {
        let date = NestCalendar.date(entry.day)?.formatted(.dateTime.weekday(.abbreviated).day().month(.wide).locale(Locale(identifier: "ru_RU"))) ?? entry.day
        if let time = entry.row.data.time, NestCalendar.hasTime(time) { return date + " · " + time }
        return date
    }
}
