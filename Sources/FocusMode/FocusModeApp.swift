import AppKit
import SwiftUI
import UserNotifications

@main
struct PsychoApp: App {
    @NSApplicationDelegateAdaptor(PsychoApplicationDelegate.self) private var applicationDelegate
    @StateObject private var modeStore: ModeStore
    @StateObject private var session: FocusSessionController
    @StateObject private var timeTracking: TimeTrackingStore
    @StateObject private var scheduleStore: FocusScheduleStore
    @StateObject private var scheduleController: FocusScheduleController
    @StateObject private var calendarReader: CalendarReader
    @StateObject private var agentAccess: AgentAccessStore
    @StateObject private var localConnector: LocalConnectorServer

    init() {
        let modeStore = ModeStore()
        let timeTracking = TimeTrackingStore()
        let session = FocusSessionController(timeTracking: timeTracking)
        let scheduleStore = FocusScheduleStore()
        let scheduleController = FocusScheduleController(scheduleStore: scheduleStore)
        let agentAccess = AgentAccessStore()
        let agentControl = AgentControlService(modeStore: modeStore, session: session, accessStore: agentAccess)
        _modeStore = StateObject(wrappedValue: modeStore)
        _session = StateObject(wrappedValue: session)
        _timeTracking = StateObject(wrappedValue: timeTracking)
        _scheduleStore = StateObject(wrappedValue: scheduleStore)
        _scheduleController = StateObject(wrappedValue: scheduleController)
        _calendarReader = StateObject(wrappedValue: CalendarReader())
        _agentAccess = StateObject(wrappedValue: agentAccess)
        _localConnector = StateObject(wrappedValue: LocalConnectorServer(accessStore: agentAccess, controlService: agentControl))
        // A regular activation policy is required for the app to remain visible in Dock.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Psycho") {
            ContentView(
                session: session,
                modeStore: modeStore,
                timeTracking: timeTracking,
                scheduleController: scheduleController,
                calendarReader: calendarReader,
                agentAccess: agentAccess
            )
        }
        .windowResizability(.contentSize)

        Window("Manage Modes", id: "mode-manager") {
            ModeManagerView(modeStore: modeStore)
        }
        .defaultSize(width: 760, height: 580)
        .windowResizability(.contentSize)

        Window("Agent Access", id: "agent-access") {
            AgentAccessView(accessStore: agentAccess, connector: localConnector)
        }
        .defaultSize(width: 540, height: 620)
        .windowResizability(.contentSize)

        Window("Block Distractions", id: "distraction-blocker") {
            DistractionBlockerView(modeStore: modeStore)
        }
        .defaultSize(width: 620, height: 520)
        .windowResizability(.contentSize)

        Window("Time Tracking", id: "time-tracking") {
            TimeTrackingView(tracking: timeTracking)
        }
        .defaultSize(width: 620, height: 570)
        .windowResizability(.contentSize)

        Window("Focus Schedule", id: "focus-schedule") {
            FocusScheduleView(
                modeStore: modeStore,
                scheduleStore: scheduleStore,
                scheduleController: scheduleController
            )
        }
        .defaultSize(width: 760, height: 590)
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarView(session: session, modeStore: modeStore)
        }
        label: {
            Label(
                session.isActive
                    ? session.isPomodoro && session.isPaused
                        ? session.breakRemainingText
                        : session.timeRemainingText
                    : "Psycho",
                systemImage: session.isActive ? "heart.fill" : "heart"
            )
        }
        .menuBarExtraStyle(.window)
    }
}

private final class PsychoApplicationDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let window = sender.windows.first(where: { $0.identifier == PsychoWindowIdentifier.main }) else {
            return true
        }

        window.deminiaturize(nil)
        if let screen = NSScreen.main ?? window.screen {
            if window.styleMask.contains(.borderless) {
                window.setFrameOrigin(
                    FocusWindowPlacement.topRightOrigin(
                        windowFrameSize: window.frame.size,
                        in: screen.visibleFrame
                    )
                )
            } else {
                window.setFrameOrigin(
                    FocusWindowPlacement.visibleOrigin(
                        for: window.frame.origin,
                        windowFrameSize: window.frame.size,
                        in: screen.visibleFrame
                    )
                )
            }
        }
        window.makeKeyAndOrderFront(nil)
        sender.activate(ignoringOtherApps: true)
        return true
    }
}

extension PsychoApplicationDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

private enum PsychoWindowIdentifier {
    static let main = NSUserInterfaceItemIdentifier("PsychoMainWindow")
}

private final class PsychoMainWindowDelegate: NSObject, NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Keep the dashboard recoverable from the Dock and the menu bar while the
        // app remains running for schedules or an active focus session.
        sender.orderOut(nil)
        return false
    }
}

private final class WindowPresentationState: ObservableObject {
    var dashboardFrame: NSRect?
    var dashboardStyleMask: NSWindow.StyleMask?
    var wasMiniWindow = false
    let mainWindowDelegate = PsychoMainWindowDelegate()
}

struct ContentView: View {
    @ObservedObject var session: FocusSessionController
    @ObservedObject var modeStore: ModeStore
    @ObservedObject var timeTracking: TimeTrackingStore
    @ObservedObject var scheduleController: FocusScheduleController
    @ObservedObject var calendarReader: CalendarReader
    @ObservedObject var agentAccess: AgentAccessStore
    @Environment(\.openWindow) private var openWindow
    @State private var isShowingEndTimePicker = false
    @State private var endTimeText = ""
    @State private var isPomodoroModeEnabled = false
    @State private var isRequestingPomodoroNotifications = false
    @State private var isShowingPomodoroNotificationAlert = false
    @State private var isSessionDashboardRestored = false
    @State private var isShowingSessionCompletionMessage = false
    @State private var pendingScheduledPrompt: ScheduledFocusOccurrence?
    @State private var queuedScheduledPrompts: [ScheduledFocusOccurrence] = []
    @StateObject private var windowPresentation = WindowPresentationState()
    @FocusState private var isEndTimeFieldFocused: Bool

    private var displayedMode: StudyMode? {
        session.activeMode ?? modeStore.selectedMode
    }

    private var canStartSelectedMode: Bool {
        modeStore.selectedMode != nil && (isPomodoroModeEnabled || session.canStartSession)
    }

    var body: some View {
        Group {
            if session.isActive && !isSessionDashboardRestored {
                activeSessionView
            } else {
                dashboardView
            }
        }
        .frame(
            width: session.isActive && !isSessionDashboardRestored ? 248 : 420,
            height: session.isActive && !isSessionDashboardRestored ? 56 : 500
        )
        .background(
            FixedWindowConfiguration(
                isMiniWindow: session.isActive && !isSessionDashboardRestored,
                presentation: windowPresentation
            )
        )
        .onChange(of: session.isActive) { _, isActive in
            if !isActive {
                isSessionDashboardRestored = false
                isShowingSessionCompletionMessage = session.completedModeName != nil
            } else {
                isPomodoroModeEnabled = session.isPomodoro
                pendingScheduledPrompt = nil
                queuedScheduledPrompts = []
            }
        }
        .onAppear {
            // Start after SwiftUI has attached the schedule subscribers below so
            // a due prompt during app launch is not lost.
            DispatchQueue.main.async {
                scheduleController.startMonitoring()
            }
        }
        .onReceive(scheduleController.promptOccurrences) { occurrence in
            enqueueScheduledPrompt(occurrence)
        }
        .onReceive(scheduleController.automaticOccurrences) { occurrence in
            startScheduledOccurrence(occurrence)
        }
        .alert("Start scheduled focus session?", isPresented: scheduledPromptPresentation) {
            Button("Start") {
                if let occurrence = pendingScheduledPrompt {
                    startScheduledOccurrence(occurrence)
                }
                dismissScheduledPrompt()
            }
            Button("Not Now", role: .cancel) {
                dismissScheduledPrompt()
            }
        } message: {
            if let occurrence = pendingScheduledPrompt {
                Text("\(scheduleModeName(for: occurrence)) is scheduled for \(occurrence.durationMinutes) minutes.")
            }
        }
        .alert("Well done!", isPresented: $isShowingSessionCompletionMessage) {
            Button("Nice!") {
                session.clearCompletionMessage()
            }
        } message: {
            Text("You did it — your \(session.completedModeName ?? "focus") session is complete.")
        }
        .alert("Notifications Needed", isPresented: $isShowingPomodoroNotificationAlert) {
            Button("OK") {}
        } message: {
            Text("Allow notifications for Psycho in System Settings to use Pomodoro mode.")
        }
        .alert("Are you ready for the next session?", isPresented: pomodoroBreakPromptPresentation) {
            Button("Yes") {
                session.confirmPomodoroBreakFinished()
            }
            Button("Give me 1 min", role: .cancel) {
                session.deferPomodoroBreak()
            }
        }
    }

    private var pomodoroBreakPromptPresentation: Binding<Bool> {
        Binding(
            get: { session.isAwaitingPomodoroBreakConfirmation },
            set: { _ in }
        )
    }

    private var dashboardView: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    modeSection
                    calendarSection
                }
                .padding(20)
            }
            Divider()
            footer
        }
    }

    private var activeSessionView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(.regularMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .stroke(activityColor.opacity(0.28), lineWidth: 1)
                }

            VStack(spacing: 5) {
                HStack(spacing: 8) {
                    if session.isPomodoro && session.isPaused {
                        Button {
                            isSessionDashboardRestored = true
                        } label: {
                            Text("🍅")
                                .accessibilityLabel("Pomodoro")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Restore normal window")
                        .help("Restore normal window")

                        Spacer(minLength: 6)

                        Text("Break \(session.breakRemainingText)")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(activityColor.opacity(0.14), in: Capsule())
                    } else {
                        Circle()
                            .fill(activityColor)
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)

                        Button {
                            isSessionDashboardRestored = true
                        } label: {
                            HStack(spacing: 5) {
                                if session.isPomodoro {
                                    Text("🍅")
                                        .accessibilityLabel("Pomodoro")
                                }
                                Text(session.activeMode?.name ?? "Focus Session")
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Restore normal window")
                        .help("Restore normal window")

                        Spacer(minLength: 6)

                        Text(session.minutesRemainingText)
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(activityColor.opacity(0.14), in: Capsule())
                    }
                }

                GeometryReader { geometry in
                    Capsule()
                        .fill(.primary.opacity(0.10))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [activityColor, activityColor.opacity(0.65)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: geometry.size.width * session.remainingProgress)
                                .animation(.easeOut(duration: 0.25), value: session.remainingProgress)
                        }
                }
                .frame(height: 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var activityColor: Color {
        session.remainingSeconds <= 5 * 60 ? .orange : .accentColor
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "heart.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 38, height: 38)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text("Psycho")
                    .font(.title3.bold())
            }
            Spacer()
            Button {
                session.prepareEndTime()
                endTimeText = Self.endTimeInputFormatter.string(from: session.editableEndDate)
                isShowingEndTimePicker = true
            } label: {
                HStack(spacing: 5) {
                    if isPomodoroModeEnabled || session.isPomodoro {
                        Text("🍅")
                            .accessibilityLabel("Pomodoro")
                    }
                    Text(isPomodoroModeEnabled && !session.isActive
                         ? "25:00"
                         : session.isPomodoro && session.isPaused
                            ? session.breakRemainingText
                            : session.isPomodoro
                                ? session.timeRemainingText
                                : session.selectedEndTimeText)
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                .padding(.horizontal, !session.isActive && !isPomodoroModeEnabled ? 8 : 0)
                .padding(.vertical, !session.isActive && !isPomodoroModeEnabled ? 4 : 0)
                .overlay {
                    if !session.isActive && !isPomodoroModeEnabled {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.3), lineWidth: 1)
                    }
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("Set session end time")
            .help("Click to edit session time")
            .popover(isPresented: $isShowingEndTimePicker, arrowEdge: .bottom) {
                endTimePicker
            }
            if session.isActive {
                Button {
                    isSessionDashboardRestored = false
                } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show mini window")
                .help("Show mini window")
            }
        }
        .padding(20)
    }

    @ViewBuilder
    private var modeSection: some View {
        if let mode = displayedMode {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    HStack(spacing: 5) {
                        Label("CURRENT MODE", systemImage: "square.grid.2x2")
                        if isPomodoroModeEnabled || session.isPomodoro {
                            Text("🍅")
                                .accessibilityLabel("Pomodoro")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        Button {
                            openWindow(id: "mode-manager")
                        } label: {
                            Label("Manage Modes", systemImage: "slider.horizontal.3")
                        }
                        Button {
                            openWindow(id: "agent-access")
                        } label: {
                            Label("Agent Access", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        if calendarReader.accessState == .notDetermined {
                            Button(action: calendarReader.requestAccess) {
                                Label("Connect Apple Calendar", systemImage: "calendar.badge.plus")
                            }
                        }
                        Divider()
                        Button {
                            openWindow(id: "distraction-blocker")
                        } label: {
                            Label("Block Distractions", systemImage: "hand.raised")
                        }
                        Button {
                            openWindow(id: "focus-schedule")
                        } label: {
                            Label("Focus Schedule", systemImage: "calendar.badge.clock")
                        }
                        Button {
                            openWindow(id: "time-tracking")
                        } label: {
                            Label("Time Tracking", systemImage: "chart.bar.xaxis")
                        }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .frame(width: 28, height: 28)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Focus settings")
                    .help(agentAccess.isEnabled ? "Focus settings; Agent Access is enabled" : "Focus settings")
                }
                .frame(maxWidth: .infinity)

                Menu {
                    ForEach(modeStore.modes) { candidate in
                        Button {
                            modeStore.selectedModeID = candidate.id
                        } label: {
                            if candidate.id == modeStore.selectedModeID {
                                Label(candidate.name, systemImage: "checkmark")
                            } else {
                                Text(candidate.name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(mode.name)
                            .font(.headline)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(session.isActive)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("ALLOWED APPLICATIONS")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(mode.allowedApplications.count) allowed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    ForEach(mode.allowedApplications) { app in
                        HStack(spacing: 9) {
                            ApplicationIcon(application: app)
                            Text(app.name)
                                .font(.body)
                            Spacer(minLength: 0)
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        .padding(.vertical, 2)
                    }

                    if mode.allowedApplications.isEmpty {
                        Label("No additional applications are allowed.", systemImage: "minus.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        } else {
            ContentUnavailableView("No Mode Selected", systemImage: "square.stack.3d.up", description: Text("Create a mode to configure your focus session."))
        }
    }

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 10) {
            if session.isActive {
                if session.isPaused {
                    Button("Resume Restrictions") {
                        session.resumeRestrictions()
                    }
                    .buttonStyle(.borderedProminent)
                    Text("Break: \(session.breakRemainingText)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button("Take a 5-Minute Break") {
                        session.pauseRestrictions()
                    }
                }
                Spacer()
                Button("Emergency Stop", role: .destructive) {
                    session.stop(reason: .emergency)
                }
                .keyboardShortcut(.cancelAction)
            } else {
                Spacer()
                Button("Start Session") {
                    if let mode = modeStore.selectedMode {
                        if isPomodoroModeEnabled {
                            session.startPomodoro(mode: mode)
                        } else {
                            session.start(mode: mode)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .font(.headline)
                .keyboardShortcut(.defaultAction)
                .disabled(!canStartSelectedMode)
            }
        }
        .padding(16)
    }

    private var endTimePicker: some View {
        VStack(spacing: 14) {
            Button(action: togglePomodoroMode) {
                HStack(spacing: 12) {
                    Text("🍅")
                        .font(.title2)
                        .frame(width: 40, height: 40)
                        .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Pomodoro")
                            .font(.headline)
                        Text("25 min focus · 5 min break")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    if isRequestingPomodoroNotifications {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: isPomodoroModeEnabled ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(isPomodoroModeEnabled ? Color.accentColor : Color.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isPomodoroModeEnabled ? Color.accentColor.opacity(0.09) : Color.secondary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 13)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 13)
                        .strokeBorder(
                            isPomodoroModeEnabled ? Color.accentColor.opacity(0.35) : Color.secondary.opacity(0.12),
                            lineWidth: 1
                        )
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("Pomodoro mode")
            .accessibilityValue(isPomodoroModeEnabled ? "On" : "Off")
            .disabled(session.isActive || isRequestingPomodoroNotifications)

            if isPomodoroModeEnabled {
                Text("Repeats automatically until you stop the session.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Session End Time")
                    .font(.headline)
                HStack(spacing: 18) {
                    Button {
                        adjustEndTime(by: -15)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 30))
                            .frame(width: 44, height: 54)
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isActive)

                    TextField("HH:mm", text: $endTimeText)
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .textFieldStyle(.plain)
                        .focused($isEndTimeFieldFocused)
                        .accessibilityLabel("Session end time")
                        .onSubmit(commitEndTimeInput)
                        .frame(width: 145, height: 58)
                        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                        .disabled(session.isActive)
                        .onChange(of: session.editableEndDate) { _, newDate in
                            if !isEndTimeFieldFocused {
                                endTimeText = Self.endTimeInputFormatter.string(from: newDate)
                            }
                        }

                    Button {
                        adjustEndTime(by: 15)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 30))
                            .frame(width: 44, height: 54)
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isActive)
                }
                Text("Choose a time or adjust in 15-minute steps.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .onAppear {
            endTimeText = Self.endTimeInputFormatter.string(from: session.editableEndDate)
        }
        .onDisappear(perform: commitEndTimeInput)
    }

    private func togglePomodoroMode() {
        guard !session.isActive, !isRequestingPomodoroNotifications else { return }
        guard !isPomodoroModeEnabled else {
            isPomodoroModeEnabled = false
            return
        }
        isRequestingPomodoroNotifications = true
        Task {
            let authorized = await FocusSessionController.requestPomodoroNotificationAuthorization()
            isRequestingPomodoroNotifications = false
            if authorized {
                isPomodoroModeEnabled = true
            } else {
                isShowingPomodoroNotificationAlert = true
            }
        }
    }

    private func adjustEndTime(by minutes: Int) {
        commitEndTimeInput()
        session.adjustEndTime(by: minutes)
        endTimeText = Self.endTimeInputFormatter.string(from: session.editableEndDate)
    }

    private func commitEndTimeInput() {
        let formatter = Self.endTimeInputFormatter
        guard let enteredTime = formatter.date(from: endTimeText),
              formatter.string(from: enteredTime) == endTimeText
        else {
            endTimeText = formatter.string(from: session.editableEndDate)
            return
        }

        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: enteredTime)
        let minute = calendar.component(.minute, from: enteredTime)
        guard let selectedDate = calendar.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: session.editableEndDate
        ) else {
            endTimeText = formatter.string(from: session.editableEndDate)
            return
        }
        session.setEndTime(selectedDate)
        endTimeText = formatter.string(from: session.editableEndDate)
    }

    private static let endTimeInputFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        formatter.isLenient = false
        return formatter
    }()

    private var scheduledPromptPresentation: Binding<Bool> {
        Binding(
            get: { pendingScheduledPrompt != nil },
            set: { isPresented in
                if !isPresented {
                    dismissScheduledPrompt()
                }
            }
        )
    }

    private func enqueueScheduledPrompt(_ occurrence: ScheduledFocusOccurrence) {
        guard !session.isActive,
              modeStore.modes.contains(where: { $0.id == occurrence.modeID })
        else { return }
        if pendingScheduledPrompt == nil {
            pendingScheduledPrompt = occurrence
        } else if !queuedScheduledPrompts.contains(where: { $0.id == occurrence.id }) {
            queuedScheduledPrompts.append(occurrence)
        }
    }

    private func dismissScheduledPrompt() {
        guard pendingScheduledPrompt != nil else { return }
        pendingScheduledPrompt = nil
        // SwiftUI writes `false` to the alert binding while it is dismissing.
        // Advancing on the next turn prevents a second binding write from
        // accidentally skipping another due schedule.
        DispatchQueue.main.async {
            guard self.pendingScheduledPrompt == nil else { return }
            guard !self.session.isActive else {
                self.queuedScheduledPrompts = []
                return
            }
            self.pendingScheduledPrompt = self.queuedScheduledPrompts.first
            if !self.queuedScheduledPrompts.isEmpty {
                self.queuedScheduledPrompts.removeFirst()
            }
        }
    }

    private func startScheduledOccurrence(_ occurrence: ScheduledFocusOccurrence) {
        guard !session.isActive,
              let mode = modeStore.modes.first(where: { $0.id == occurrence.modeID })
        else { return }
        let endDate = Date().addingTimeInterval(TimeInterval(occurrence.durationMinutes * 60))
        _ = session.start(mode: mode, endingAt: endDate)
    }

    private func scheduleModeName(for occurrence: ScheduledFocusOccurrence) -> String {
        modeStore.modes.first(where: { $0.id == occurrence.modeID })?.name ?? "This focus mode"
    }

    private var calendarSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("TODAY'S CALENDAR", systemImage: "calendar")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if calendarReader.accessState == .ready {
                    Button(action: calendarReader.refresh) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Refresh Calendar")
                }
            }

            switch calendarReader.accessState {
            case .notDetermined:
                Text("macOS requires Calendar Full Access to read events. Psycho only reads today’s schedule; events stay on this Mac and are never saved.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Connect Apple Calendar from Psycho settings to show today’s events here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .denied:
                Text("Calendar access is unavailable. To connect it, allow Psycho to access Calendars in System Settings, then reopen the app.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .ready:
                if calendarReader.events.isEmpty {
                    Text("No remaining events today.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(calendarReader.events) { event in
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: event.isAllDay ? "sun.max" : "clock")
                                .foregroundStyle(.tint)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.title)
                                    .font(.body)
                                    .lineLimit(1)
                                Text(event.timeText)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct MenuBarView: View {
    @ObservedObject var session: FocusSessionController
    @ObservedObject var modeStore: ModeStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(session.isActive
                 ? session.isPomodoro && session.isPaused ? "Pomodoro break" : "Study session active"
                 : "No active session")
                .font(.headline)
            Text(session.isPomodoro && session.isPaused
                 ? session.breakRemainingText
                 : session.timeRemainingText)
                .font(.title2.monospacedDigit())
            Divider()
            if session.isActive {
                Button(session.isPaused ? "Resume Restrictions" : "Take a 5-Minute Break") {
                    session.isPaused ? session.resumeRestrictions() : session.pauseRestrictions()
                }
                if session.isPaused {
                    Text("Break ends in \(session.breakRemainingText)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Button(session.isActive ? "Emergency Stop" : "Start Session") {
                if session.isActive {
                    session.stop(reason: .emergency)
                } else if let mode = modeStore.selectedMode {
                    session.start(mode: mode)
                }
            }
            .tint(session.isActive ? .red : .accentColor)
            Button("Quit Psycho") {
                session.stop(reason: .user)
                NSApplication.shared.terminate(nil)
            }
        }
        .padding()
        .frame(width: 230)
    }
}

enum FocusWindowPlacement {
    static let dashboardContentSize = NSSize(width: 420, height: 500)
    static let miniContentSize = NSSize(width: 248, height: 56)
    static let screenInset: CGFloat = 12

    static func topRightOrigin(windowFrameSize: NSSize, in visibleFrame: NSRect) -> NSPoint {
        NSPoint(
            x: max(visibleFrame.minX + screenInset, visibleFrame.maxX - windowFrameSize.width - screenInset),
            y: max(visibleFrame.minY + screenInset, visibleFrame.maxY - windowFrameSize.height - screenInset)
        )
    }

    static func visibleOrigin(for origin: NSPoint, windowFrameSize: NSSize, in visibleFrame: NSRect) -> NSPoint {
        let minimumX = visibleFrame.minX + screenInset
        let maximumX = max(minimumX, visibleFrame.maxX - windowFrameSize.width - screenInset)
        let minimumY = visibleFrame.minY + screenInset
        let maximumY = max(minimumY, visibleFrame.maxY - windowFrameSize.height - screenInset)
        return NSPoint(
            x: min(max(origin.x, minimumX), maximumX),
            y: min(max(origin.y, minimumY), maximumY)
        )
    }

    static func centeredOrigin(windowFrameSize: NSSize, in visibleFrame: NSRect) -> NSPoint {
        visibleOrigin(
            for: NSPoint(
                x: visibleFrame.midX - windowFrameSize.width / 2,
                y: visibleFrame.midY - windowFrameSize.height / 2
            ),
            windowFrameSize: windowFrameSize,
            in: visibleFrame
        )
    }
}

private struct FixedWindowConfiguration: NSViewRepresentable {
    let isMiniWindow: Bool
    let presentation: WindowPresentationState

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            configure(view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        configure(nsView.window)
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        let fixedSize = isMiniWindow ? FocusWindowPlacement.miniContentSize : FocusWindowPlacement.dashboardContentSize
        window.title = "Psycho"
        window.identifier = PsychoWindowIdentifier.main
        window.delegate = presentation.mainWindowDelegate

        if isMiniWindow, !presentation.wasMiniWindow {
            if presentation.dashboardFrame == nil {
                presentation.dashboardFrame = window.frame
            }
            presentation.dashboardStyleMask = window.styleMask
            configureMiniWindowAppearance(window)
        } else if !isMiniWindow {
            configureDashboardWindowAppearance(window)
        }
        window.setContentSize(fixedSize)
        window.minSize = fixedSize
        window.maxSize = fixedSize
        window.styleMask.remove(.resizable)
        window.collectionBehavior.remove(.fullScreenPrimary)
        if isMiniWindow {
            window.level = .floating
            window.collectionBehavior.insert(.canJoinAllSpaces)
            window.hidesOnDeactivate = false
            moveMiniWindowToTopRight(window)
        } else {
            window.level = .normal
            window.collectionBehavior.remove(.canJoinAllSpaces)
            window.hidesOnDeactivate = false
            restoreDashboardWindow(window)
        }
        window.standardWindowButton(.zoomButton)?.isHidden = true
        presentation.wasMiniWindow = isMiniWindow
    }

    private func configureMiniWindowAppearance(_ window: NSWindow) {
        window.styleMask = [.borderless]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
    }

    private func configureDashboardWindowAppearance(_ window: NSWindow) {
        if let dashboardStyleMask = presentation.dashboardStyleMask {
            window.styleMask = dashboardStyleMask
        }
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.hasShadow = true
        window.isMovableByWindowBackground = false
    }

    private func moveMiniWindowToTopRight(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        window.setFrameOrigin(
            FocusWindowPlacement.topRightOrigin(
                windowFrameSize: window.frame.size,
                in: screen.visibleFrame
            )
        )
    }

    private func restoreDashboardWindow(_ window: NSWindow) {
        guard presentation.wasMiniWindow else {
            presentation.dashboardFrame = window.frame
            return
        }

        if let previousFrame = presentation.dashboardFrame,
           let screen = NSScreen.screens.first(where: { $0.frame.intersects(previousFrame) }) ?? window.screen ?? NSScreen.main {
            window.setFrameOrigin(
                FocusWindowPlacement.visibleOrigin(
                    for: previousFrame.origin,
                    windowFrameSize: window.frame.size,
                    in: screen.visibleFrame
                )
            )
        } else if let screen = window.screen ?? NSScreen.main {
            window.setFrameOrigin(
                FocusWindowPlacement.centeredOrigin(
                    windowFrameSize: window.frame.size,
                    in: screen.visibleFrame
                )
            )
        }
        presentation.dashboardFrame = window.frame
    }
}
