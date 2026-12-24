import AppKit
import Combine
import Foundation
import UserNotifications

// All mutations occur through the main run loop: SwiftUI actions, a scheduled
// main-run-loop timer, and NSWorkspace observers registered with `.main`.
@MainActor
final class FocusSessionController: ObservableObject {
    struct AllowedApplication: Identifiable {
        let name: String
        let bundleIdentifier: String
        var id: String { bundleIdentifier }
    }

    enum StopReason {
        case user, emergency, completed
    }

    @Published private(set) var isActive = false
    @Published private(set) var remainingSeconds = 0
    @Published private(set) var activeMode: StudyMode?
    @Published private(set) var isPaused = false
    @Published private(set) var breakRemainingSeconds = 0
    @Published private(set) var isAwaitingPomodoroBreakConfirmation = false
    @Published private(set) var isPomodoro = false
    @Published private(set) var selectedEndDate: Date?
    @Published private(set) var suggestedEndDate: Date
    /// Kept in memory only long enough for the dashboard to acknowledge a completed session.
    @Published private(set) var completedModeName: String?

    private var sessionLength = 1
    private var sessionEndDate: Date?
    private var pomodoroSessionEndDate: Date?
    private var isPomodoroCycleBreak = false
    private var ticker: Timer?
    private var suggestedEndTimeTicker: Timer?
    private var observers: [NSObjectProtocol] = []
    private var isPresentingRestrictionAlert = false
    private weak var timeTracking: TimeTrackingStore?
    private var lastTrackingCheckpoint: Date?
    private let workspace = NSWorkspace.shared
    private let defaults = UserDefaults.standard

    var timeRemainingText: String {
        String(format: "%02d:%02d", remainingSeconds / 60, remainingSeconds % 60)
    }

    var minutesRemainingText: String {
        let minutes = Int(ceil(Double(remainingSeconds) / 60))
        return "\(max(minutes, 0)) min"
    }

    var progress: Double {
        min(max(1 - Double(remainingSeconds) / Double(sessionLength), 0), 1)
    }

    var remainingProgress: Double {
        min(max(Double(remainingSeconds) / Double(sessionLength), 0), 1)
    }

    var breakRemainingText: String {
        String(format: "%02d:%02d", breakRemainingSeconds / 60, breakRemainingSeconds % 60)
    }

    var selectedEndTimeText: String {
        Self.endTimeFormatter.string(from: endDateForSession)
    }

    var canStartSession: Bool {
        endDateForSession > Date()
    }

    var editableEndDate: Date {
        endDateForSession
    }

    static let pomodoroFocusSeconds = 25 * 60
    static let pomodoroBreakSeconds = 5 * 60
    static let pomodoroSessionSeconds = 60 * 60

    static func requestPomodoroNotificationAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .notDetermined:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound])
            } catch {
                NSLog("Unable to request Pomodoro notification authorization: %@", error.localizedDescription)
                return false
            }
        case .denied, .ephemeral:
            return false
        @unknown default:
            return false
        }
    }

    init(timeTracking: TimeTrackingStore? = nil) {
        self.timeTracking = timeTracking
        suggestedEndDate = Self.nextWholeHour(after: Date())
        // A crash or quit must never leave the interface claiming restrictions are active.
        defaults.set(false, forKey: "focusModeSessionActive")
        startSuggestedEndTimeTicker()
    }

    func start(mode: StudyMode) {
        _ = start(mode: mode, endingAt: endDateForSession)
    }

    func startPomodoro(mode: StudyMode) {
        _ = start(
            mode: mode,
            endingAt: Date().addingTimeInterval(TimeInterval(Self.pomodoroFocusSeconds)),
            isPomodoro: true
        )
    }

    @discardableResult
    func start(mode: StudyMode, endingAt endDate: Date, isPomodoro: Bool = false) -> Bool {
        guard !isActive else { return false }
        let now = Date()
        guard endDate > now else { return false }
        activeMode = mode
        self.isPomodoro = isPomodoro
        isPomodoroCycleBreak = false
        isAwaitingPomodoroBreakConfirmation = false
        pomodoroSessionEndDate = isPomodoro
            ? now.addingTimeInterval(TimeInterval(Self.pomodoroSessionSeconds))
            : nil
        sessionEndDate = endDate
        sessionLength = max(secondsRemaining(until: endDate, from: now), 1)
        remainingSeconds = sessionLength
        completedModeName = nil
        isActive = true
        timeTracking?.start(mode: mode, at: now)
        lastTrackingCheckpoint = now
        defaults.set(true, forKey: "focusModeSessionActive")
        installWorkspaceObservers()
        restrictCurrentlyRunningApplications()
        startTicker()
        return true
    }

    func stop(reason: StopReason = .user) {
        guard isActive else { return }
        let modeName = activeMode?.name
        if reason == .completed {
            completedModeName = modeName
        }
        timeTracking?.finish(reason: trackingEndReason(for: reason), at: Date())
        lastTrackingCheckpoint = nil
        ticker?.invalidate()
        ticker = nil
        removeWorkspaceObservers()
        isActive = false
        activeMode = nil
        sessionEndDate = nil
        pomodoroSessionEndDate = nil
        selectedEndDate = nil
        refreshSuggestedEndTime()
        isPaused = false
        breakRemainingSeconds = 0
        isAwaitingPomodoroBreakConfirmation = false
        isPomodoro = false
        isPomodoroCycleBreak = false
        defaults.set(false, forKey: "focusModeSessionActive")
        if reason == .completed {
            remainingSeconds = 0
        }
    }

    func clearCompletionMessage() {
        completedModeName = nil
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTicker()
            }
        }
    }

    private func handleTicker() {
        if let pomodoroSessionEndDate, pomodoroSessionEndDate <= Date() {
            stop(reason: .completed)
            return
        }
        if isPaused {
            if isPomodoroCycleBreak {
                if !isAwaitingPomodoroBreakConfirmation {
                    if breakRemainingSeconds <= 1 {
                        breakRemainingSeconds = 0
                        isAwaitingPomodoroBreakConfirmation = true
                    } else {
                        breakRemainingSeconds -= 1
                    }
                }
            } else if breakRemainingSeconds <= 1 {
                resumeRestrictions()
            } else {
                breakRemainingSeconds -= 1
            }
        }
        updateCountdown()
    }

    func prepareEndTime(now: Date = Date()) {
        guard selectedEndDate == nil || !canStartSession else { return }
        selectedEndDate = Self.nextWholeHour(after: now)
    }

    func adjustEndTime(by minutes: Int) {
        prepareEndTime()
        guard let selectedEndDate else { return }
        let adjustedDate = Calendar.current.date(byAdding: .minute, value: minutes, to: selectedEndDate)
        guard let adjustedDate, adjustedDate > Date() else { return }
        self.selectedEndDate = adjustedDate
    }

    func setEndTime(_ date: Date) {
        guard !isActive else { return }
        if date > Date() {
            selectedEndDate = date
        } else {
            selectedEndDate = Calendar.current.date(byAdding: .day, value: 1, to: date)
        }
    }

    private func updateCountdown() {
        guard let sessionEndDate else { return }
        if isPaused && isPomodoroCycleBreak {
            return
        }
        let now = Date()
        if !isPaused,
           let lastTrackingCheckpoint,
           now.timeIntervalSince(lastTrackingCheckpoint) >= 60 {
            timeTracking?.checkpoint(at: now)
            self.lastTrackingCheckpoint = now
        }
        let seconds = secondsRemaining(until: sessionEndDate, from: now)
        remainingSeconds = seconds
        if seconds == 0 {
            if isPomodoro {
                beginPomodoroBreak(at: now)
            } else {
                stop(reason: .completed)
            }
        }
    }

    private func beginPomodoroBreak(at date: Date) {
        timeTracking?.pause(at: date)
        lastTrackingCheckpoint = date
        removeWorkspaceObservers()
        isPaused = true
        isPomodoroCycleBreak = true
        breakRemainingSeconds = Self.pomodoroBreakSeconds
        isAwaitingPomodoroBreakConfirmation = false
        sendPomodoroBreakNotification()
    }

    private func startNextPomodoroCycle() {
        let now = Date()
        if let pomodoroSessionEndDate, pomodoroSessionEndDate <= now {
            stop(reason: .completed)
            return
        }
        timeTracking?.resume(at: now)
        lastTrackingCheckpoint = now
        isPaused = false
        isPomodoroCycleBreak = false
        breakRemainingSeconds = 0
        isAwaitingPomodoroBreakConfirmation = false
        sessionEndDate = now.addingTimeInterval(TimeInterval(Self.pomodoroFocusSeconds))
        sessionLength = Self.pomodoroFocusSeconds
        remainingSeconds = Self.pomodoroFocusSeconds
        installWorkspaceObservers()
        restrictCurrentlyRunningApplications()
    }

    private func sendPomodoroBreakNotification() {
        let content = UNMutableNotificationContent()
        content.title = "Pomodoro complete"
        content.body = "Take a 5-minute break. Psycho will ask when you are ready to start the next focus session."
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "pomodoro-break-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NSLog("Unable to send Pomodoro break notification: %@", error.localizedDescription)
            }
        }
    }

    private func secondsRemaining(until endDate: Date, from now: Date) -> Int {
        Int(ceil(max(endDate.timeIntervalSince(now), 0)))
    }

    private var endDateForSession: Date {
        selectedEndDate ?? suggestedEndDate
    }

    private func startSuggestedEndTimeTicker() {
        suggestedEndTimeTicker?.invalidate()
        suggestedEndTimeTicker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshSuggestedEndTime()
            }
        }
    }

    private func refreshSuggestedEndTime() {
        guard selectedEndDate == nil else { return }
        let nextEndDate = Self.nextWholeHour(after: Date())
        guard nextEndDate != suggestedEndDate else { return }
        suggestedEndDate = nextEndDate
    }

    private static func nextWholeHour(after date: Date) -> Date {
        Calendar.current.nextDate(
            after: date,
            matching: DateComponents(minute: 0, second: 0),
            matchingPolicy: .nextTime,
            direction: .forward
        ) ?? date.addingTimeInterval(60 * 60)
    }

    private static let endTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    func pauseRestrictions(for seconds: Int = 5 * 60) {
        guard isActive, !isPaused else { return }
        let now = Date()
        timeTracking?.pause(at: now)
        lastTrackingCheckpoint = now
        removeWorkspaceObservers()
        isPaused = true
        breakRemainingSeconds = seconds
    }

    func resumeRestrictions() {
        guard isActive, isPaused else { return }
        if isPomodoroCycleBreak {
            startNextPomodoroCycle()
            return
        }
        let now = Date()
        timeTracking?.resume(at: now)
        lastTrackingCheckpoint = now
        isPaused = false
        breakRemainingSeconds = 0
        installWorkspaceObservers()
        restrictCurrentlyRunningApplications()
    }

    func confirmPomodoroBreakFinished() {
        guard isAwaitingPomodoroBreakConfirmation else { return }
        startNextPomodoroCycle()
    }

    func deferPomodoroBreak() {
        guard isAwaitingPomodoroBreakConfirmation else { return }
        isAwaitingPomodoroBreakConfirmation = false
        breakRemainingSeconds = 60
    }

    private func installWorkspaceObservers() {
        let center = workspace.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] notification in
                guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let processIdentifier = application.processIdentifier
                Task { @MainActor [weak self, processIdentifier] in
                    self?.evaluate(processIdentifier: processIdentifier)
                }
            },
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
                guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let processIdentifier = application.processIdentifier
                Task { @MainActor [weak self, processIdentifier] in
                    self?.evaluate(processIdentifier: processIdentifier)
                }
            }
        ]
    }

    private func removeWorkspaceObservers() {
        let center = workspace.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
    }

    private func evaluate(processIdentifier: pid_t) {
        guard isActive,
              let app = workspace.runningApplications.first(where: { $0.processIdentifier == processIdentifier })
        else { return }
        restrictIfNeeded(app)
    }

    private func restrictCurrentlyRunningApplications() {
        workspace.runningApplications.forEach(restrictIfNeeded)
    }

    private func restrictIfNeeded(_ app: NSRunningApplication) {
        guard shouldRestrict(app) else { return }
        let applicationName = app.localizedName ?? app.bundleIdentifier ?? "Unknown application"

        // Hiding is reversible and protects unsaved work. A normal terminate request may
        // present the application's own save dialog. This app never uses forceTerminate().
        app.hide()
        _ = app.terminate()
        Task { @MainActor [weak self, applicationName] in
            self?.presentRestrictionAlert(for: applicationName)
        }
    }

    @MainActor
    private func presentRestrictionAlert(for applicationName: String) {
        guard !isPresentingRestrictionAlert else { return }
        isPresentingRestrictionAlert = true

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Focus blocked \(applicationName)"
        alert.informativeText = "\(focusReminder)\n\nYour focus session is active. The app was hidden and asked to quit. macOS cannot prevent another user app from launching without device-management controls, so Focus responds as soon as it detects it."
        alert.addButton(withTitle: "Return to Focus")
        alert.addButton(withTitle: "Emergency Stop")

        let complete: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            self.isPresentingRestrictionAlert = false
            if response == .alertSecondButtonReturn {
                self.stop(reason: .emergency)
            }
        }

        if let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) {
            alert.beginSheetModal(for: window, completionHandler: complete)
        } else {
            complete(alert.runModal())
        }
    }

    private var focusReminder: String {
        [
            "One small return to the task is enough.",
            "Protect the attention you chose to give yourself.",
            "Your next focused minute still counts.",
            "You can come back to this later; stay with the task now."
        ].randomElement()!
    }

    private func trackingEndReason(for reason: StopReason) -> FocusSessionEndReason {
        switch reason {
        case .completed:
            .completed
        case .emergency:
            .emergency
        case .user:
            .user
        }
    }

    private func shouldRestrict(_ app: NSRunningApplication) -> Bool {
        guard app != NSRunningApplication.current,
              app.activationPolicy == .regular,
              let bundleIdentifier = app.bundleIdentifier
        else { return false }

        guard ApplicationRestrictionPolicy.isEligibleForFocusMode(bundleIdentifier: bundleIdentifier) else {
            return false
        }
        return !(activeMode?.allowedApplications.contains(where: { $0.bundleIdentifier == bundleIdentifier }) ?? false)
    }

}
