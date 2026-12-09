import Combine
import Foundation

/// Watches local schedules only while Psycho is running. It deliberately does
/// not start or stop focus sessions; consumers decide how to present a prompt
/// or honor an automatic-start request.
@MainActor
final class FocusScheduleController: ObservableObject {
    nonisolated static let defaultPollingInterval: TimeInterval = 15
    nonisolated static let defaultMaximumLateness: TimeInterval = 90

    @Published private(set) var isMonitoring = false
    @Published private(set) var lastPromptOccurrence: ScheduledFocusOccurrence?
    @Published private(set) var lastAutomaticOccurrence: ScheduledFocusOccurrence?

    /// Emits a new, due schedule that should ask the person before starting.
    let promptOccurrences = PassthroughSubject<ScheduledFocusOccurrence, Never>()
    /// Emits a new, due schedule that is eligible for an opt-in automatic start.
    let automaticOccurrences = PassthroughSubject<ScheduledFocusOccurrence, Never>()

    private let scheduleProvider: () -> [FocusSchedule]
    private let calendar: Calendar
    private let clock: () -> Date
    private let pollingInterval: TimeInterval
    private let maximumLateness: TimeInterval
    private var timer: Timer?
    private var deliveredOccurrenceDates: [String: Date] = [:]

    init(
        scheduleProvider: @escaping () -> [FocusSchedule],
        calendar: Calendar = .autoupdatingCurrent,
        clock: @escaping () -> Date = Date.init,
        pollingInterval: TimeInterval = FocusScheduleController.defaultPollingInterval,
        maximumLateness: TimeInterval = FocusScheduleController.defaultMaximumLateness
    ) {
        self.scheduleProvider = scheduleProvider
        self.calendar = calendar
        self.clock = clock
        let normalizedPollingInterval = max(pollingInterval, 1)
        self.pollingInterval = normalizedPollingInterval
        self.maximumLateness = max(maximumLateness, normalizedPollingInterval)
    }

    convenience init(
        scheduleStore: FocusScheduleStore,
        calendar: Calendar = .autoupdatingCurrent,
        clock: @escaping () -> Date = Date.init,
        pollingInterval: TimeInterval = FocusScheduleController.defaultPollingInterval,
        maximumLateness: TimeInterval = FocusScheduleController.defaultMaximumLateness
    ) {
        self.init(
            scheduleProvider: { scheduleStore.schedules },
            calendar: calendar,
            clock: clock,
            pollingInterval: pollingInterval,
            maximumLateness: maximumLateness
        )
    }

    func startMonitoring() {
        guard timer == nil else { return }
        isMonitoring = true
        checkForDueOccurrences()
        let timer = Timer(timeInterval: pollingInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkForDueOccurrences()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        isMonitoring = false
    }

    /// Checks the current schedule set and returns only occurrences that have
    /// not already been delivered by this controller instance.
    @discardableResult
    func checkForDueOccurrences(at date: Date? = nil) -> [ScheduledFocusOccurrence] {
        let now = date ?? clock()
        pruneDeliveredOccurrences(before: now)

        // A short grace window covers normal timer jitter and wake-from-sleep
        // without surprising the person with a stale scheduled start.
        let lowerBound = now.addingTimeInterval(-maximumLateness - 0.001)
        let occurrences = scheduleProvider().compactMap { schedule -> ScheduledFocusOccurrence? in
            guard let startsAt = schedule.nextOccurrence(after: lowerBound, calendar: calendar),
                  startsAt <= now
            else { return nil }

            return ScheduledFocusOccurrence(
                scheduleID: schedule.id,
                modeID: schedule.modeID,
                startsAt: startsAt,
                durationMinutes: schedule.durationMinutes,
                action: schedule.action
            )
        }
        .sorted {
            if $0.startsAt != $1.startsAt { return $0.startsAt < $1.startsAt }
            return $0.scheduleID.uuidString < $1.scheduleID.uuidString
        }

        var newlyDue: [ScheduledFocusOccurrence] = []
        for occurrence in occurrences where deliveredOccurrenceDates[occurrence.id] == nil {
            deliveredOccurrenceDates[occurrence.id] = now
            newlyDue.append(occurrence)
            switch occurrence.action {
            case .prompt:
                lastPromptOccurrence = occurrence
                promptOccurrences.send(occurrence)
            case .automatic:
                lastAutomaticOccurrence = occurrence
                automaticOccurrences.send(occurrence)
            }
        }
        return newlyDue
    }

    private func pruneDeliveredOccurrences(before date: Date) {
        let oldestRetainedDate = date.addingTimeInterval(-8 * 24 * 60 * 60)
        deliveredOccurrenceDates = deliveredOccurrenceDates.filter { $0.value >= oldestRetainedDate }
    }
}
