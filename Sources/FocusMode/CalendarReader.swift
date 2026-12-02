import Combine
import EventKit
import Foundation

struct CalendarEventSummary: Identifiable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool

    var timeText: String {
        if isAllDay { return "All day" }
        let format = Date.FormatStyle.dateTime.hour().minute()
        return "\(startDate.formatted(format)) – \(endDate.formatted(format))"
    }
}

@MainActor
final class CalendarReader: ObservableObject {
    enum AccessState: Equatable {
        case notDetermined
        case denied
        case ready
    }

    @Published private(set) var accessState: AccessState
    @Published private(set) var events: [CalendarEventSummary] = []

    private let eventStore = EKEventStore()

    init() {
        accessState = Self.currentAccessState()
        if accessState == .ready {
            refresh()
        }
    }

    func requestAccess() {
        eventStore.requestFullAccessToEvents { [weak self] granted, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.accessState = Self.currentAccessState()
                if granted, self.accessState == .ready {
                    self.refresh()
                }
            }
        }
    }

    func refresh() {
        guard accessState == .ready else { return }

        let calendar = Calendar.current
        let now = Date()
        let dayStart = calendar.startOfDay(for: now)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return }

        let predicate = eventStore.predicateForEvents(withStart: dayStart, end: nextDay, calendars: nil)
        events = eventStore.events(matching: predicate)
            .filter { $0.endDate >= now }
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                CalendarEventSummary(
                    id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSinceReferenceDate)",
                    title: event.title?.isEmpty == false ? event.title! : "Untitled event",
                    startDate: event.startDate,
                    endDate: event.endDate,
                    isAllDay: event.isAllDay
                )
            }
    }

    private static func currentAccessState() -> AccessState {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined:
            return .notDetermined
        case .fullAccess:
            return .ready
        case .restricted, .denied, .writeOnly:
            return .denied
        @unknown default:
            return .denied
        }
    }
}
