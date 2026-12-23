import Foundation
import XCTest
@testable import PsychoMode

@MainActor
final class TimeTrackingStoreTests: XCTestCase {
    func testBreaksAreExcludedFromFocusedTime() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TimeTrackingStore(storageDirectory: directory)
        let mode = makeMode()
        let start = date("2026-12-07T10:00:00Z")

        store.start(mode: mode, at: start)
        store.pause(at: date("2026-12-07T10:10:00Z"))
        store.resume(at: date("2026-12-07T10:15:00Z"))
        store.finish(reason: .completed, at: date("2026-12-07T10:25:00Z"))

        let record = try XCTUnwrap(store.records.first)
        XCTAssertEqual(record.focusedSeconds, 20 * 60, accuracy: 0.001)
        XCTAssertEqual(record.focusedIntervals.count, 2)
    }

    func testSummarySplitsFocusedTimeAcrossDays() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TimeTrackingStore(storageDirectory: directory)
        let mode = makeMode()

        store.start(mode: mode, at: date("2026-12-07T23:50:00Z"))
        store.finish(reason: .completed, at: date("2026-12-08T00:10:00Z"))

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let firstDay = store.summary(for: .day, containing: date("2026-12-07T12:00:00Z"), calendar: calendar)
        let secondDay = store.summary(for: .day, containing: date("2026-12-08T12:00:00Z"), calendar: calendar)

        XCTAssertEqual(firstDay.focusedSeconds, 10 * 60, accuracy: 0.001)
        XCTAssertEqual(secondDay.focusedSeconds, 10 * 60, accuracy: 0.001)
        XCTAssertEqual(firstDay.modeTotals.first?.modeName, mode.name)
    }

    func testInterruptedRecoveryStopsAtTheLastCheckpoint() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let mode = makeMode()
        let startedAt = date("2026-12-07T10:00:00Z")
        let checkpoint = date("2026-12-07T10:12:00Z")

        let firstStore = TimeTrackingStore(storageDirectory: directory)
        firstStore.start(mode: mode, at: startedAt)
        firstStore.checkpoint(at: checkpoint)

        let recoveredStore = TimeTrackingStore(storageDirectory: directory, now: date("2026-12-07T11:00:00Z"))
        let record = try XCTUnwrap(recoveredStore.records.first)
        XCTAssertEqual(record.endReason, .interrupted)
        XCTAssertEqual(record.endedAt, checkpoint)
        XCTAssertEqual(record.focusedSeconds, 12 * 60, accuracy: 0.001)
    }

    func testLoadsBackupWhenPrimaryHistoryCannotBeDecoded() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let mode = makeMode()
        let store = TimeTrackingStore(storageDirectory: directory)

        store.start(mode: mode, at: date("2026-12-07T10:00:00Z"))
        store.finish(reason: .completed, at: date("2026-12-07T10:10:00Z"))
        try Data("invalid JSON".utf8).write(
            to: directory.appendingPathComponent("focus-history.json"),
            options: .atomic
        )

        let recoveredStore = TimeTrackingStore(storageDirectory: directory)
        XCTAssertEqual(recoveredStore.records.count, 1)
        XCTAssertEqual(try XCTUnwrap(recoveredStore.records.first).focusedSeconds, 10 * 60, accuracy: 0.001)
    }

    private func makeMode() -> StudyMode {
        StudyMode(id: UUID(), name: "Deep Work", allowedApplications: [])
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }
}
