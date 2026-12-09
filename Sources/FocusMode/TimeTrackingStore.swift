import Combine
import Foundation

enum FocusSessionEndReason: String, Codable, CaseIterable {
    case completed
    case emergency
    case user
    case interrupted
}

struct FocusedInterval: Codable, Hashable, Identifiable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date

    init(id: UUID = UUID(), startedAt: Date, endedAt: Date) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    var focusedSeconds: TimeInterval {
        max(endedAt.timeIntervalSince(startedAt), 0)
    }

    func focusedSeconds(overlapping interval: DateInterval) -> TimeInterval {
        let start = max(startedAt, interval.start)
        let end = min(endedAt, interval.end)
        return max(end.timeIntervalSince(start), 0)
    }
}

struct FocusSessionRecord: Codable, Hashable, Identifiable {
    let id: UUID
    let modeID: UUID
    let modeName: String
    let startedAt: Date
    let endedAt: Date
    let focusedIntervals: [FocusedInterval]
    let endReason: FocusSessionEndReason

    var focusedSeconds: TimeInterval {
        focusedIntervals.reduce(0) { $0 + $1.focusedSeconds }
    }

    func focusedSeconds(overlapping interval: DateInterval) -> TimeInterval {
        focusedIntervals.reduce(0) { $0 + $1.focusedSeconds(overlapping: interval) }
    }
}

enum TimeTrackingPeriod: String, CaseIterable, Identifiable {
    case day
    case week
    case month
    case year

    var id: String { rawValue }

    func dateInterval(containing date: Date, calendar: Calendar) -> DateInterval {
        let component: Calendar.Component
        switch self {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        }
        return calendar.dateInterval(of: component, for: date) ?? DateInterval(start: date, duration: 0)
    }
}

struct TimeTrackingModeTotal: Hashable, Identifiable {
    let modeID: UUID
    let modeName: String
    let focusedSeconds: TimeInterval

    var id: String { "\(modeID.uuidString)-\(modeName)" }
}

struct TimeTrackingSummary: Hashable {
    let period: TimeTrackingPeriod
    let dateInterval: DateInterval
    let focusedSeconds: TimeInterval
    let sessionCount: Int
    let completedSessionCount: Int
    let modeTotals: [TimeTrackingModeTotal]
}

@MainActor
final class TimeTrackingStore: ObservableObject {
    @Published private(set) var records: [FocusSessionRecord]

    private let historyURL: URL
    private let backupURL: URL
    private let inProgressURL: URL
    private var inProgress: InProgressFocusSession?

    init(storageDirectory: URL? = nil, now: Date = Date()) {
        let directory = storageDirectory ?? Self.applicationSupportDirectoryURL()
        historyURL = directory.appendingPathComponent("focus-history.json")
        backupURL = directory.appendingPathComponent("focus-history.backup.json")
        inProgressURL = directory.appendingPathComponent("focus-session-in-progress.json")
        records = (
            Self.loadHistory(from: historyURL)
                ?? Self.loadHistory(from: backupURL)
        )?.records ?? []
        recoverInProgressSession(now: now)
    }

    func start(mode: StudyMode, at date: Date = Date()) {
        guard inProgress == nil else { return }
        inProgress = InProgressFocusSession(
            id: UUID(),
            modeID: mode.id,
            modeName: mode.name,
            startedAt: date,
            focusedIntervals: [],
            activeIntervalStartedAt: date,
            lastUpdatedAt: date
        )
        saveInProgress()
    }

    func pause(at date: Date = Date()) {
        guard var inProgress else { return }
        inProgress.pause(at: date)
        self.inProgress = inProgress
        saveInProgress()
    }

    func resume(at date: Date = Date()) {
        guard var inProgress else { return }
        inProgress.resume(at: date)
        self.inProgress = inProgress
        saveInProgress()
    }

    func checkpoint(at date: Date = Date()) {
        guard var inProgress else { return }
        inProgress.checkpoint(at: date)
        self.inProgress = inProgress
        saveInProgress()
    }

    func finish(reason: FocusSessionEndReason, at date: Date = Date()) {
        guard var inProgress else { return }
        inProgress.pause(at: date)
        let record = inProgress.record(reason: reason, endingAt: date)
        self.inProgress = nil
        records.append(record)
        records.sort { $0.endedAt > $1.endedAt }
        saveHistory()
        removeInProgress()
    }

    func clearHistory() {
        records = []
        saveHistory()
    }

    func summary(
        for period: TimeTrackingPeriod,
        containing date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> TimeTrackingSummary {
        let dateInterval = period.dateInterval(containing: date, calendar: calendar)
        var totals: [ModeKey: TimeInterval] = [:]
        var sessionCount = 0
        var completedSessionCount = 0

        for record in records {
            let seconds = record.focusedSeconds(overlapping: dateInterval)
            guard seconds > 0 else { continue }
            sessionCount += 1
            if record.endReason == .completed {
                completedSessionCount += 1
            }
            let key = ModeKey(id: record.modeID, name: record.modeName)
            totals[key, default: 0] += seconds
        }

        let modeTotals = totals.map { key, seconds in
            TimeTrackingModeTotal(modeID: key.id, modeName: key.name, focusedSeconds: seconds)
        }
        .sorted {
            if $0.focusedSeconds == $1.focusedSeconds {
                return $0.modeName.localizedCaseInsensitiveCompare($1.modeName) == .orderedAscending
            }
            return $0.focusedSeconds > $1.focusedSeconds
        }

        return TimeTrackingSummary(
            period: period,
            dateInterval: dateInterval,
            focusedSeconds: modeTotals.reduce(0) { $0 + $1.focusedSeconds },
            sessionCount: sessionCount,
            completedSessionCount: completedSessionCount,
            modeTotals: modeTotals
        )
    }

    private func recoverInProgressSession(now _: Date) {
        guard var saved = Self.loadInProgress(from: inProgressURL) else { return }
        saved.pause(at: saved.lastUpdatedAt)
        let record = saved.record(reason: .interrupted, endingAt: saved.lastUpdatedAt)
        inProgress = nil
        if record.focusedSeconds > 0 {
            records.append(record)
            records.sort { $0.endedAt > $1.endedAt }
            saveHistory()
        }
        removeInProgress()
    }

    private func saveHistory() {
        let history = FocusHistory(version: 1, records: records)
        guard let data = try? JSONEncoder.pretty.encode(history) else { return }
        try? FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: historyURL, options: .atomic)
        try? data.write(to: backupURL, options: .atomic)
    }

    private func saveInProgress() {
        guard let inProgress,
              let data = try? JSONEncoder.pretty.encode(inProgress)
        else { return }
        try? FileManager.default.createDirectory(at: inProgressURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: inProgressURL, options: .atomic)
    }

    private func removeInProgress() {
        try? FileManager.default.removeItem(at: inProgressURL)
    }

    private static func applicationSupportDirectoryURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Psycho", isDirectory: true)
    }

    private static func loadHistory(from url: URL) -> FocusHistory? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(FocusHistory.self, from: data)
    }

    private static func loadInProgress(from url: URL) -> InProgressFocusSession? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(InProgressFocusSession.self, from: data)
    }
}

private struct FocusHistory: Codable {
    let version: Int
    let records: [FocusSessionRecord]
}

private struct InProgressFocusSession: Codable {
    let id: UUID
    let modeID: UUID
    let modeName: String
    let startedAt: Date
    var focusedIntervals: [FocusedInterval]
    var activeIntervalStartedAt: Date?
    var lastUpdatedAt: Date

    mutating func pause(at date: Date) {
        let safeDate = max(date, lastUpdatedAt)
        if let activeIntervalStartedAt, safeDate > activeIntervalStartedAt {
            focusedIntervals.append(FocusedInterval(startedAt: activeIntervalStartedAt, endedAt: safeDate))
        }
        activeIntervalStartedAt = nil
        lastUpdatedAt = safeDate
    }

    mutating func resume(at date: Date) {
        let safeDate = max(date, lastUpdatedAt)
        guard activeIntervalStartedAt == nil else {
            lastUpdatedAt = safeDate
            return
        }
        activeIntervalStartedAt = safeDate
        lastUpdatedAt = safeDate
    }

    mutating func checkpoint(at date: Date) {
        lastUpdatedAt = max(date, lastUpdatedAt)
    }

    func record(reason: FocusSessionEndReason, endingAt date: Date) -> FocusSessionRecord {
        FocusSessionRecord(
            id: id,
            modeID: modeID,
            modeName: modeName,
            startedAt: startedAt,
            endedAt: max(date, lastUpdatedAt),
            focusedIntervals: focusedIntervals,
            endReason: reason
        )
    }
}

private struct ModeKey: Hashable {
    let id: UUID
    let name: String
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
