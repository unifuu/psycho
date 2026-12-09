import Combine
import Foundation

enum FocusScheduleAction: String, Codable, CaseIterable, Sendable {
    case prompt
    case automatic
}

enum FocusScheduleRecurrence: String, Codable, CaseIterable, Sendable {
    case daily
    case weekdays
    case weekends
    case weekly
    case custom
}

struct FocusSchedule: Codable, Hashable, Identifiable, Sendable {
    static let minimumDurationMinutes = 5
    static let maximumDurationMinutes = 12 * 60
    static let allWeekdays = Set(1...7)
    static let workWeekdays: Set<Int> = [2, 3, 4, 5, 6]
    static let weekendDays: Set<Int> = [1, 7]

    var id: UUID
    var modeID: UUID
    var recurrence: FocusScheduleRecurrence
    /// Calendar weekday numbers: 1 is Sunday and 7 is Saturday.
    var daysOfWeek: Set<Int>
    /// Minutes after midnight in the user's local calendar.
    var startMinute: Int
    var durationMinutes: Int
    var action: FocusScheduleAction
    var isEnabled: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case modeID
        case recurrence
        case daysOfWeek
        case startMinute
        case durationMinutes
        case action
        case isEnabled
    }

    init(
        id: UUID = UUID(),
        modeID: UUID,
        recurrence: FocusScheduleRecurrence,
        daysOfWeek: Set<Int> = [],
        startMinute: Int,
        durationMinutes: Int,
        action: FocusScheduleAction = .prompt,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.modeID = modeID
        self.recurrence = recurrence
        self.daysOfWeek = daysOfWeek.filter { Self.allWeekdays.contains($0) }
        self.startMinute = startMinute
        self.durationMinutes = durationMinutes
        self.action = action
        self.isEnabled = isEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            modeID: try container.decode(UUID.self, forKey: .modeID),
            recurrence: try container.decode(FocusScheduleRecurrence.self, forKey: .recurrence),
            daysOfWeek: try container.decodeIfPresent(Set<Int>.self, forKey: .daysOfWeek) ?? [],
            startMinute: try container.decode(Int.self, forKey: .startMinute),
            durationMinutes: try container.decode(Int.self, forKey: .durationMinutes),
            action: try container.decodeIfPresent(FocusScheduleAction.self, forKey: .action) ?? .prompt,
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        )
    }

    var activeDaysOfWeek: Set<Int> {
        switch recurrence {
        case .daily:
            Self.allWeekdays
        case .weekdays:
            Self.workWeekdays
        case .weekends:
            Self.weekendDays
        case .weekly, .custom:
            daysOfWeek
        }
    }

    var isValid: Bool {
        guard (0..<(24 * 60)).contains(startMinute),
              (Self.minimumDurationMinutes...Self.maximumDurationMinutes).contains(durationMinutes)
        else { return false }

        switch recurrence {
        case .weekly:
            return activeDaysOfWeek.count == 1
        case .daily, .weekdays, .weekends, .custom:
            return !activeDaysOfWeek.isEmpty
        }
    }

    func nextOccurrence(after date: Date, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        guard isEnabled, isValid else { return nil }
        let activeDays = activeDaysOfWeek
        let startOfCurrentDay = calendar.startOfDay(for: date)
        let hour = startMinute / 60
        let minute = startMinute % 60

        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfCurrentDay),
                  activeDays.contains(calendar.component(.weekday, from: day)),
                  let occurrence = calendar.date(
                    bySettingHour: hour,
                    minute: minute,
                    second: 0,
                    of: day,
                    matchingPolicy: .nextTime,
                    repeatedTimePolicy: .first,
                    direction: .forward
                  )
            else { continue }

            if occurrence > date {
                return occurrence
            }
        }
        return nil
    }
}

struct ScheduledFocusOccurrence: Hashable, Identifiable, Sendable {
    let scheduleID: UUID
    let modeID: UUID
    let startsAt: Date
    let durationMinutes: Int
    let action: FocusScheduleAction

    var id: String {
        "\(scheduleID.uuidString)-\(Int(startsAt.timeIntervalSince1970))"
    }
}

enum FocusSchedulePlanner {
    static func nextOccurrence(
        in schedules: [FocusSchedule],
        after date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> ScheduledFocusOccurrence? {
        schedules.compactMap { schedule in
            guard let startsAt = schedule.nextOccurrence(after: date, calendar: calendar) else { return nil }
            return ScheduledFocusOccurrence(
                scheduleID: schedule.id,
                modeID: schedule.modeID,
                startsAt: startsAt,
                durationMinutes: schedule.durationMinutes,
                action: schedule.action
            )
        }
        .min { $0.startsAt < $1.startsAt }
    }
}

struct FocusScheduleConfiguration: Codable, Equatable {
    static let currentVersion = 1

    var version: Int
    var schedules: [FocusSchedule]

    init(version: Int = Self.currentVersion, schedules: [FocusSchedule] = []) {
        self.version = version
        self.schedules = schedules
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        schedules = try container.decodeIfPresent([FocusSchedule].self, forKey: .schedules) ?? []
    }
}

@MainActor
final class FocusScheduleStore: ObservableObject {
    @Published private(set) var configuration: FocusScheduleConfiguration

    private let storageURL: URL
    private let backupURL: URL

    var schedules: [FocusSchedule] {
        configuration.schedules
    }

    init(storageURL: URL? = nil, backupURL: URL? = nil) {
        let resolvedStorageURL = storageURL ?? Self.defaultStorageURL()
        let resolvedBackupURL = backupURL ?? resolvedStorageURL
            .deletingLastPathComponent()
            .appendingPathComponent("focus-schedules.backup.json")
        self.storageURL = resolvedStorageURL
        self.backupURL = resolvedBackupURL

        configuration = Self.normalized(
            Self.loadConfiguration(from: resolvedStorageURL)
                ?? Self.loadConfiguration(from: resolvedBackupURL)
                ?? FocusScheduleConfiguration()
        )
        save()
    }

    func replace(schedules: [FocusSchedule]) {
        configuration.schedules = Self.normalizedSchedules(schedules)
        configuration.version = FocusScheduleConfiguration.currentVersion
        save()
    }

    func upsert(_ schedule: FocusSchedule) {
        guard schedule.isValid else { return }
        var schedules = self.schedules
        if let index = schedules.firstIndex(where: { $0.id == schedule.id }) {
            schedules[index] = schedule
        } else {
            schedules.append(schedule)
        }
        replace(schedules: schedules)
    }

    func remove(id: UUID) {
        replace(schedules: schedules.filter { $0.id != id })
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(configuration) else { return }
        let directory = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: storageURL, options: .atomic)
        try? data.write(to: backupURL, options: .atomic)
    }

    private static func defaultStorageURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Psycho", isDirectory: true)
            .appendingPathComponent("focus-schedules.json")
    }

    private static func loadConfiguration(from url: URL) -> FocusScheduleConfiguration? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(FocusScheduleConfiguration.self, from: data)
    }

    private static func normalized(_ configuration: FocusScheduleConfiguration) -> FocusScheduleConfiguration {
        FocusScheduleConfiguration(
            version: FocusScheduleConfiguration.currentVersion,
            schedules: normalizedSchedules(configuration.schedules)
        )
    }

    private static func normalizedSchedules(_ schedules: [FocusSchedule]) -> [FocusSchedule] {
        var seenIDs = Set<UUID>()
        return schedules.filter { schedule in
            guard schedule.isValid, seenIDs.insert(schedule.id).inserted else { return false }
            return true
        }
    }
}
