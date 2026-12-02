import AppKit
import Combine
import Foundation

// All mutations occur through the main run loop: SwiftUI actions, a scheduled
// main-run-loop timer, and NSWorkspace observers registered with `.main`.
final class FocusSessionController: ObservableObject, @unchecked Sendable {
    struct AllowedApplication: Identifiable {
        let name: String
        let bundleIdentifier: String
        var id: String { bundleIdentifier }
    }

    enum StopReason {
        case user, emergency, completed
    }

    @Published private(set) var isActive = false
    @Published private(set) var remainingSeconds = 60 * 60
    @Published private(set) var lastRestrictedApplication: String?
    @Published private(set) var activeMode: StudyMode?
    @Published private(set) var isPaused = false
    @Published private(set) var breakRemainingSeconds = 0

    private var sessionLength = 60 * 60
    private var ticker: Timer?
    private var observers: [NSObjectProtocol] = []
    private var isPresentingRestrictionAlert = false
    private let workspace = NSWorkspace.shared
    private let defaults = UserDefaults.standard

    var timeRemainingText: String {
        String(format: "%02d:%02d", remainingSeconds / 60, remainingSeconds % 60)
    }

    var progress: Double {
        1 - Double(remainingSeconds) / Double(sessionLength)
    }

    var statusText: String {
        if isPaused { return "Break active — restrictions will resume automatically" }
        return isActive ? "Restrictions are active" : "Ready to focus"
    }

    var breakRemainingText: String {
        String(format: "%02d:%02d", breakRemainingSeconds / 60, breakRemainingSeconds % 60)
    }

    init() {
        // A crash or quit must never leave the interface claiming restrictions are active.
        defaults.set(false, forKey: "focusModeSessionActive")
    }

    func start(mode: StudyMode) {
        guard !isActive else { return }
        activeMode = mode
        sessionLength = mode.durationMinutes * 60
        remainingSeconds = sessionLength
        lastRestrictedApplication = nil
        isActive = true
        defaults.set(true, forKey: "focusModeSessionActive")
        installWorkspaceObservers()
        restrictCurrentlyRunningApplications()
        launchAvailableStudyApps(for: mode)
        startTicker()
    }

    func stop(reason: StopReason = .user) {
        guard isActive else { return }
        ticker?.invalidate()
        ticker = nil
        removeWorkspaceObservers()
        isActive = false
        activeMode = nil
        isPaused = false
        breakRemainingSeconds = 0
        defaults.set(false, forKey: "focusModeSessionActive")
        if reason == .completed { remainingSeconds = 0 }
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.isPaused {
                if self.breakRemainingSeconds <= 1 {
                    self.resumeRestrictions()
                } else {
                    self.breakRemainingSeconds -= 1
                }
            }
            if self.remainingSeconds <= 1 {
                self.stop(reason: .completed)
            } else {
                self.remainingSeconds -= 1
            }
        }
    }

    func pauseRestrictions(for seconds: Int = 5 * 60) {
        guard isActive, !isPaused else { return }
        removeWorkspaceObservers()
        isPaused = true
        breakRemainingSeconds = seconds
    }

    func resumeRestrictions() {
        guard isActive, isPaused else { return }
        isPaused = false
        breakRemainingSeconds = 0
        installWorkspaceObservers()
        restrictCurrentlyRunningApplications()
    }

    private func installWorkspaceObservers() {
        let center = workspace.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] notification in
                self?.evaluate(notification)
            },
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
                self?.evaluate(notification)
            }
        ]
    }

    private func removeWorkspaceObservers() {
        let center = workspace.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
    }

    private func evaluate(_ notification: Notification) {
        guard isActive,
              let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        restrictIfNeeded(app)
    }

    private func restrictCurrentlyRunningApplications() {
        workspace.runningApplications.forEach(restrictIfNeeded)
    }

    private func restrictIfNeeded(_ app: NSRunningApplication) {
        guard shouldRestrict(app) else { return }
        let applicationName = app.localizedName ?? app.bundleIdentifier ?? "Unknown application"
        lastRestrictedApplication = applicationName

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
        alert.messageText = "Psycho blocked \(applicationName)"
        alert.informativeText = "\(focusReminder)\n\nYour focus session is active. The app was hidden and asked to quit. macOS cannot prevent another user app from launching without device-management controls, so Psycho responds as soon as it detects it."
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

    private func shouldRestrict(_ app: NSRunningApplication) -> Bool {
        guard app != NSRunningApplication.current,
              app.activationPolicy == .regular,
              let bundleIdentifier = app.bundleIdentifier
        else { return false }

        if bundleIdentifier == "com.apple.finder" || bundleIdentifier.hasPrefix("com.apple.") {
            return false
        }
        return !(activeMode?.allowedApplications.contains(where: { $0.bundleIdentifier == bundleIdentifier }) ?? false)
    }

    private func launchAvailableStudyApps(for mode: StudyMode) {
        for app in mode.allowedApplications {
            guard let url = workspace.urlForApplication(withBundleIdentifier: app.bundleIdentifier) else { continue }
            let configuration = NSWorkspace.OpenConfiguration()
            workspace.openApplication(at: url, configuration: configuration) { _, _ in }
        }
    }

}
