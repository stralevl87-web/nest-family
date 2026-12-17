import Foundation

/// Exclusive delivery choice for one device. The production default is
/// the existing PWA push service. Local delivery is allowed only for fixtures
/// or after independently confirming that web push was disabled for this device.
/// Never infer this confirmation from a local switch or network failure.
public enum NestReminderDelivery: Sendable {
    case existingWebPush
    case unavailable
    case isolatedFixture
    case nativeOnlyConfirmed
}

public struct NestReminderOccurrence: Equatable, Sendable, Identifiable {
    public let id: String
    public let recordID: String
    public let day: String
    public let fireAt: Date
    public let title: String
}

public struct NestReminderPlan: Sendable {
    public let occurrences: [NestReminderOccurrence]
    public let omittedCount: Int
}

public enum NestReminderPlanner {
    /// Limit local schedules below the platform's pending notification budget.
    public static let maxPending = 48

    public static func plan(records: [NestEditableRecord], person: String,
                            delivery: NestReminderDelivery, now: Date = Date(),
                            horizonDays: Int = 7) throws -> NestReminderPlan {
        guard ["a","d"].contains(person), (1...14).contains(horizonDays) else {
            throw NestCloudError.invalidResponse
        }
        let allowLocal: Bool
        switch delivery {
        case .existingWebPush, .unavailable:
            return NestReminderPlan(occurrences: [], omittedCount: 0)
        case .isolatedFixture: allowLocal = true
        case .nativeOnlyConfirmed: allowLocal = false
        }
        guard Set(records.map { $0.row.id }).count == records.count else {
            throw NestCloudError.duplicateIDs
        }
        var result: [NestReminderOccurrence] = []
        let end = now.addingTimeInterval(Double(horizonDays) * 86400)
        for record in records {
            let item = record.row.data
            guard (allowLocal || record.baseRevision > 0), item.deleted != true,
                  ["task","event"].contains(item.type),
                  item.group == person || item.group == "g" else { continue }
            let extras = try NestTaskExtras(record: record)
            guard !extras.reminderTime.isEmpty || !extras.reminderOffsets.isEmpty else { continue }
            guard let zone = TimeZone(identifier: extras.reminderTz) else { throw NestCloudError.invalidResponse }
            let calendar = NestCalendar.calendar(zone: zone)
            let start = calendar.startOfDay(for: now)
            let time = item.type == "task" ? extras.reminderTime : (item.time ?? "")
            guard let clock = clockParts(time) else { continue }
            let offsets = item.type == "task" ? [0] : Array(Set(extras.reminderOffsets)).sorted()
            guard offsets.allSatisfy({ NestTaskExtras.allowedOffsets.contains($0) }) else {
                throw NestCloudError.invalidResponse
            }
            // Include an extra occurrence day for reminders fired 24 hours early.
            for step in 0...(horizonDays + 2) {
                guard let date = calendar.date(byAdding: .day, value: step, to: start) else { continue }
                let day = NestCalendar.key(date, calendar: calendar)
                guard NestCalendar.occurs(item, on: day, calendar: calendar),
                      item.type != "task" || !item.completed(on: day) else { continue }
                // DST gap: skip nonexistent wall-clock times, rather than
                // silently moving the notification. Repeated hour: first instance.
                guard let anchor = calendar.date(bySettingHour: clock.0, minute: clock.1, second: 0,
                    of: date, matchingPolicy: .strict, repeatedTimePolicy: .first, direction: .forward),
                    NestCalendar.key(anchor, calendar: calendar) == day else { continue }
                for offset in offsets {
                    let fire = anchor.addingTimeInterval(-Double(offset) * 60)
                    guard fire > now, fire <= end else { continue }
                    let id = "nest-reminder-v1:" + person + ":" + item.id + ":" + day + ":" + String(offset)
                    result.append(NestReminderOccurrence(id: id, recordID: item.id, day: day, fireAt: fire, title: item.title))
                }
            }
        }
        result.sort { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }
        return NestReminderPlan(occurrences: Array(result.prefix(maxPending)), omittedCount: max(0, result.count - maxPending))
    }

    private static func clockParts(_ time: String) -> (Int, Int)? {
        guard time.range(of: "^(?:[01][0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) != nil else { return nil }
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return (parts[0], parts[1])
    }
}

/// Reconciliation is side-effect-free. Never touch unrelated requests.
public struct NestReminderDelta: Sendable {
    public let remove: [String]
    public let upsert: [NestReminderOccurrence]

    public static func make(existing: [NestReminderOccurrence], desired: NestReminderPlan) throws -> Self {
        let old = existing.filter { $0.id.hasPrefix("nest-reminder-v1:") }
        let next = desired.occurrences
        guard next.allSatisfy({ $0.id.hasPrefix("nest-reminder-v1:") }),
              Set(old.map(\.id)).count == old.count,
              Set(next.map(\.id)).count == next.count else { throw NestCloudError.invalidResponse }
        let lookup = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let keys = Set(next.map(\.id))
        return Self(remove: old.map(\.id).filter { !keys.contains($0) }.sorted(),
                    upsert: next.filter { lookup[$0.id] != $0 })
    }
}
