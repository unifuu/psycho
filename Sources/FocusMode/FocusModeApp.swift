import AppKit
import SwiftUI

@main
struct PsychoApp: App {
    @StateObject private var modeStore: ModeStore
    @StateObject private var session: FocusSessionController
    @StateObject private var calendarReader: CalendarReader

    init() {
        _modeStore = StateObject(wrappedValue: ModeStore())
        _session = StateObject(wrappedValue: FocusSessionController())
        _calendarReader = StateObject(wrappedValue: CalendarReader())
        // A regular activation policy is required for the app to remain visible in Dock.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Psycho") {
            ContentView(session: session, modeStore: modeStore, calendarReader: calendarReader)
                .background(FixedWindowConfiguration())
        }
        .windowResizability(.contentSize)

        Window("Manage Modes", id: "mode-manager") {
            ModeManagerView(modeStore: modeStore)
        }
        .defaultSize(width: 760, height: 580)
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

struct ContentView: View {
    @ObservedObject var session: FocusSessionController
    @ObservedObject var modeStore: ModeStore
    @ObservedObject var calendarReader: CalendarReader
    @Environment(\.openWindow) private var openWindow

    private var displayedMode: StudyMode? {
        session.activeMode ?? modeStore.selectedMode
    }

    var body: some View {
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
        .frame(width: 420, height: 500)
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
                Text(session.statusText)
                    .font(.footnote)
                    .foregroundStyle(session.isActive ? .green : .secondary)
            }
            Spacer()
            Text(session.timeRemainingText)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .padding(20)
    }

    @ViewBuilder
    private var modeSection: some View {
        if let mode = displayedMode {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("CURRENT MODE")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(mode.name)
                            .font(.title3.bold())
                        Label("\(mode.durationMinutes)-minute session", systemImage: "timer")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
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
                        Label("Switch", systemImage: "arrow.left.arrow.right")
                    }
                    .disabled(session.isActive)
                }

                ProgressView(value: session.progress)
                    .tint(.accentColor)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("ALLOWED APPLICATIONS")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Every allowed app for this mode is listed below.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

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
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            }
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
                Button("Start Session") {
                    if let mode = modeStore.selectedMode {
                        session.start(mode: mode)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(modeStore.selectedMode == nil)
                Spacer()
                Button("Manage Modes") {
                    openWindow(id: "mode-manager")
                }
            }
        }
        .padding(16)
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

private struct FixedWindowConfiguration: NSViewRepresentable {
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
        let fixedSize = NSSize(width: 420, height: 500)
        window.title = "Psycho"
        window.setContentSize(fixedSize)
        window.minSize = fixedSize
        window.maxSize = fixedSize
        window.styleMask.remove(.resizable)
        window.collectionBehavior.remove(.fullScreenPrimary)
        window.standardWindowButton(.zoomButton)?.isHidden = true
    }
}
