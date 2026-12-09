import Foundation
import XCTest
@testable import FocusMode

@MainActor
final class FocusScheduleTests: XCTestCase {
    private let modeID = UUID(uuidString: "4D92E89A-817A-4D5D-8B10-6757A2CB74A8")!

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    func testDailyScheduleMovesToTheNextDayAfterTodaysTime() throws {
        let schedule = FocusSchedule(
            modeID: modeID,
            recurrence: .daily,
            startMinute: 9 * 60,
            durationMinutes: 60
        )
        let after = try date(year: 2025, month: 1, day: 5, hour: 10, minute: 0)

        let occurrence = try XCTUnwrap(schedule.nextOccurrence(after: after, calendar: utcCalendar))

        XCTAssertEqual(occurrence, try date(year: 2025, month: 1, day: 6, hour: 9, minute: 0))
    }

    func testWeekdayAndWeekendSchedulesChooseTheCorrectDays() throws {
        let weekdaySchedule = FocusSchedule(
            modeID: modeID,
            recurrence: .weekdays,
            startMinute: 9 * 60,
            durationMinutes: 60
        )
        let weekendSchedule = FocusSchedule(
            modeID: modeID,
            recurrence: .weekends,
            startMinute: 9 * 60,
            durationMinutes: 60
        )
        let fridayAfterStart = try date(year: 2025, month: 1, day: 3, hour: 10, minute: 0)

        XCTAssertEqual(
            weekdaySchedule.nextOccurrence(after: fridayAfterStart, calendar: utcCalendar),
            try date(year: 2025, month: 1, day: 6, hour: 9, minute: 0)
        )
        XCTAssertEqual(
            weekendSchedule.nextOccurrence(after: fridayAfterStart, calendar: utcCalendar),
            try date(year: 2025, month: 1, day: 4, hour: 9, minute: 0)
        )
    }

    func testWeeklyScheduleUsesItsSelectedWeekday() throws {
        let schedule = FocusSchedule(
            modeID: modeID,
            recurrence: .weekly,
            daysOfWeek: [4],
            startMinute: 8 * 60 + 30,
            durationMinutes: 90,
            action: .automatic
        )
        let monday = try date(year: 2025, month: 1, day: 6, hour: 8, minute: 0)

        let occurrence = try XCTUnwrap(schedule.nextOccurrence(after: monday, calendar: utcCalendar))

        XCTAssertEqual(occurrence, try date(year: 2025, month: 1, day: 8, hour: 8, minute: 30))
    }

    func testCustomScheduleUsesOnlyTheSelectedDays() throws {
        let schedule = FocusSchedule(
            modeID: modeID,
            recurrence: .custom,
            daysOfWeek: [3, 5],
            startMinute: 11 * 60,
            durationMinutes: 45
        )
        let monday = try date(year: 2025, month: 1, day: 6, hour: 12, minute: 0)

        let occurrence = try XCTUnwrap(schedule.nextOccurrence(after: monday, calendar: utcCalendar))

        XCTAssertEqual(occurrence, try date(year: 2025, month: 1, day: 7, hour: 11, minute: 0))
    }

    func testInvalidDurationAndWeeklyDaysAreRejected() {
        let invalidDuration = FocusSchedule(
            modeID: modeID,
            recurrence: .daily,
            startMinute: 0,
            durationMinutes: FocusSchedule.minimumDurationMinutes - 1
        )
        let invalidWeeklySchedule = FocusSchedule(
            modeID: modeID,
            recurrence: .weekly,
            daysOfWeek: [2, 3],
            startMinute: 0,
            durationMinutes: 60
        )

        XCTAssertFalse(invalidDuration.isValid)
        XCTAssertFalse(invalidWeeklySchedule.isValid)
        XCTAssertTrue(
            FocusSchedule(
                modeID: modeID,
                recurrence: .daily,
                startMinute: 0,
                durationMinutes: FocusSchedule.maximumDurationMinutes
            ).isValid
        )
        XCTAssertFalse(
            FocusSchedule(
                modeID: modeID,
                recurrence: .daily,
                startMinute: 0,
                durationMinutes: FocusSchedule.maximumDurationMinutes + 1
            ).isValid
        )
    }

    func testConfigurationMigratesAFileWithoutVersion() throws {
        let data = Data(
            """
            {
              "schedules": [
                {
                  "id": "\(UUID().uuidString)",
                  "modeID": "\(modeID.uuidString)",
                  "recurrence": "daily",
                  "daysOfWeek": [1, 2, 3, 4, 5, 6, 7],
                  "startMinute": 540,
                  "durationMinutes": 60
                }
              ]
            }
            """.utf8
        )

        let configuration = try JSONDecoder().decode(FocusScheduleConfiguration.self, from: data)

        XCTAssertEqual(configuration.version, 1)
        XCTAssertEqual(configuration.schedules.count, 1)
        XCTAssertEqual(configuration.schedules.first?.recurrence, .daily)
        XCTAssertEqual(configuration.schedules.first?.action, .prompt)
        XCTAssertEqual(configuration.schedules.first?.isEnabled, true)
    }

    func testPlannerReturnsTheEarliestEnabledSchedule() throws {
        let early = FocusSchedule(
            modeID: modeID,
            recurrence: .daily,
            startMinute: 9 * 60,
            durationMinutes: 30
        )
        let late = FocusSchedule(
            modeID: modeID,
            recurrence: .daily,
            startMinute: 10 * 60,
            durationMinutes: 30
        )
        let after = try date(year: 2025, month: 1, day: 5, hour: 8, minute: 0)

        let occurrence = FocusSchedulePlanner.nextOccurrence(
            in: [late, early],
            after: after,
            calendar: utcCalendar
        )

        XCTAssertEqual(occurrence?.scheduleID, early.id)
        XCTAssertEqual(occurrence?.action, .prompt)
    }

    func testControllerPublishesPromptAndAutomaticOccurrencesOnlyOnce() throws {
        let promptSchedule = FocusSchedule(
            modeID: modeID,
            recurrence: .daily,
            startMinute: 9 * 60,
            durationMinutes: 30,
            action: .prompt
        )
        let automaticSchedule = FocusSchedule(
            modeID: modeID,
            recurrence: .daily,
            startMinute: 9 * 60,
            durationMinutes: 30,
            action: .automatic
        )
        let now = try date(year: 2025, month: 1, day: 5, hour: 9, minute: 0)
        let controller = FocusScheduleController(
            scheduleProvider: { [promptSchedule, automaticSchedule] in
                [promptSchedule, automaticSchedule]
            },
            calendar: utcCalendar,
            pollingInterval: 15,
            maximumLateness: 60
        )

        let firstPoll = controller.checkForDueOccurrences(at: now)
        let secondPoll = controller.checkForDueOccurrences(at: now.addingTimeInterval(15))

        XCTAssertEqual(firstPoll.map(\.scheduleID).sorted { $0.uuidString < $1.uuidString }, [promptSchedule.id, automaticSchedule.id].sorted { $0.uuidString < $1.uuidString })
        XCTAssertTrue(secondPoll.isEmpty)
        XCTAssertEqual(controller.lastPromptOccurrence?.scheduleID, promptSchedule.id)
        XCTAssertEqual(controller.lastAutomaticOccurrence?.scheduleID, automaticSchedule.id)
    }

    func testControllerDoesNotDeliverStaleOccurrences() throws {
        let schedule = FocusSchedule(
            modeID: modeID,
            recurrence: .daily,
            startMinute: 9 * 60,
            durationMinutes: 30
        )
        let controller = FocusScheduleController(
            scheduleProvider: { [schedule] in
                [schedule]
            },
            calendar: utcCalendar,
            pollingInterval: 15,
            maximumLateness: 60
        )
        let wellAfterStart = try date(year: 2025, month: 1, day: 5, hour: 9, minute: 3)

        XCTAssertTrue(controller.checkForDueOccurrences(at: wellAfterStart).isEmpty)
    }

    func testStoreRestoresTheBackupWhenItsPrimaryFileCannotBeDecoded() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PsychoScheduleTests-\(UUID().uuidString)", isDirectory: true)
        let primaryURL = directory.appendingPathComponent("focus-schedules.json")
        let backupURL = directory.appendingPathComponent("focus-schedules.backup.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not JSON".utf8).write(to: primaryURL)
        let schedule = FocusSchedule(
            modeID: modeID,
            recurrence: .daily,
            startMinute: 9 * 60,
            durationMinutes: 30
        )
        let backup = FocusScheduleConfiguration(schedules: [schedule])
        try JSONEncoder().encode(backup).write(to: backupURL)

        let store = FocusScheduleStore(storageURL: primaryURL, backupURL: backupURL)

        XCTAssertEqual(store.schedules, [schedule])
        XCTAssertNoThrow(try JSONDecoder().decode(FocusScheduleConfiguration.self, from: Data(contentsOf: primaryURL)))
    }

    private func date(year: Int, month: Int, day: Int, hour: Int, minute: Int) throws -> Date {
        try XCTUnwrap(
            utcCalendar.date(
                from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
            )
        )
    }
}
