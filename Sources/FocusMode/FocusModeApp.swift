import AppKit
import SwiftUI

@main
struct PsychoApp: App {
    @StateObject private var modeStore: ModeStore
    @StateObject private var session: FocusSessionController
    @StateObject private var calendarReader: CalendarReader
    @StateObject private var agentAccess: AgentAccessStore
    @StateObject private var localConnector: LocalConnectorServer

    init() {
        let modeStore = ModeStore()
        let session = FocusSessionController()
        let agentAccess = AgentAccessStore()
        let agentControl = AgentControlService(modeStore: modeStore, session: session, accessStore: agentAccess)
        _modeStore = StateObject(wrappedValue: modeStore)
        _session = StateObject(wrappedValue: session)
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

        MenuBarExtra {
            MenuBarView(session: session, modeStore: modeStore)
        }
        label: {
            Label(session.isActive ? session.timeRemainingText : "Psycho", systemImage: session.isActive ? "heart.fill" : "heart")
        }
        .menuBarExtraStyle(.window)
    }
}

private final class WindowPresentationState: ObservableObject {
    var dashboardFrame: NSRect?
    var wasMiniWindow = false
}

struct ContentView: View {
    @ObservedObject var session: FocusSessionController
    @ObservedObject var modeStore: ModeStore
    @ObservedObject var calendarReader: CalendarReader
    @ObservedObject var agentAccess: AgentAccessStore
    @Environment(\.openWindow) private var openWindow
    @State private var isShowingEndTimePicker = false
    @State private var isSessionDashboardRestored = false
    @StateObject private var windowPresentation = WindowPresentationState()

    private var displayedMode: StudyMode? {
        session.activeMode ?? modeStore.selectedMode
    }

    private var canStartSelectedMode: Bool {
        modeStore.selectedMode != nil && session.canStartSession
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
            }
        }
    }

    private var dashboardView: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    modeSection
                    calendarSection

                    if let lastRestricted = session.lastRestrictedApplication {
                        Label("Restricted: \(lastRestricted)", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(20)
            }
            Divider()
            footer
        }
    }

    private var activeSessionView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    isSessionDashboardRestored = true
                } label: {
                    Text(session.activeMode?.name ?? "Focus Session")
                        .font(.headline)
                        .lineLimit(1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Restore normal window")
                .help("Restore normal window")
                Spacer(minLength: 8)
                Text(session.minutesRemainingText)
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 46)

            GeometryReader { geometry in
                Capsule()
                    .fill(.quaternary)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(.tint)
                            .frame(width: geometry.size.width * session.remainingProgress)
                    }
            }
            .frame(height: 6)
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                isShowingEndTimePicker = true
            } label: {
                Text(session.selectedEndTimeText)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Set session end time")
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
                    Label("CURRENT MODE", systemImage: "square.grid.2x2")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        openWindow(id: "mode-manager")
                    } label: {
                        Label("Manage", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.borderless)
                    Button {
                        openWindow(id: "agent-access")
                    } label: {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Open Agent Access")
                    .help(agentAccess.isEnabled ? "Agent Access is enabled" : "Open Agent Access")
                }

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
                        session.start(mode: mode)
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
            Text("Session End Time")
                .font(.headline)
            HStack(spacing: 16) {
                Button {
                    session.adjustEndTime(by: -30)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.plain)

                Text(session.selectedEndTimeText)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .frame(minWidth: 84)

                Button {
                    session.adjustEndTime(by: 30)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.plain)
            }
            Text("Adjust in 30-minute steps.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(20)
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
                Button("Connect Apple Calendar", action: calendarReader.requestAccess)
                    .buttonStyle(.bordered)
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
            Text(session.isActive ? "Study session active" : "No active session")
                .font(.headline)
            Text(session.timeRemainingText)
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

enum PsychoWindowPlacement {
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
        let fixedSize = isMiniWindow ? PsychoWindowPlacement.miniContentSize : PsychoWindowPlacement.dashboardContentSize
        window.title = "Psycho"

        if isMiniWindow, !presentation.wasMiniWindow, presentation.dashboardFrame == nil {
            presentation.dashboardFrame = window.frame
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

    private func moveMiniWindowToTopRight(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        window.setFrameOrigin(
            PsychoWindowPlacement.topRightOrigin(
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
                PsychoWindowPlacement.visibleOrigin(
                    for: previousFrame.origin,
                    windowFrameSize: window.frame.size,
                    in: screen.visibleFrame
                )
            )
        } else if let screen = window.screen ?? NSScreen.main {
            window.setFrameOrigin(
                PsychoWindowPlacement.centeredOrigin(
                    windowFrameSize: window.frame.size,
                    in: screen.visibleFrame
                )
            )
        }
        presentation.dashboardFrame = window.frame
    }
}
