import SwiftUI

struct FocusScheduleView: View {
    @ObservedObject var modeStore: ModeStore
    @ObservedObject var scheduleStore: FocusScheduleStore
    @ObservedObject var scheduleController: FocusScheduleController
    @Environment(\.dismiss) private var dismiss
    @State private var editableSchedules: [FocusSchedule] = []
    @State private var selectedScheduleID: UUID?

    private let calendar = Calendar.autoupdatingCurrent

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar
                Divider()
                editor
            }
            Divider()
            footer
        }
        .frame(width: 760, height: 590)
        .onAppear(perform: loadDraft)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock")
                .font(.title3)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Focus Schedule")
                    .font(.title3.bold())
                Text("Schedules run only while Psycho is open. Prompt is the default action.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Label(scheduleController.isMonitoring ? "Monitoring" : "Paused", systemImage: scheduleController.isMonitoring ? "dot.radiowaves.left.and.right" : "pause.circle")
                .font(.caption)
                .foregroundStyle(scheduleController.isMonitoring ? Color.secondary : Color.orange)
            Button(action: cancel) {
                Image(systemName: "xmark.circle.fill").font(.title3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close without saving")
        }
        .padding(20)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SCHEDULES")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 14)
            List(selection: $selectedScheduleID) {
                ForEach(editableSchedules) { schedule in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(modeName(for: schedule.modeID)).lineLimit(1)
                        Text("\(schedule.recurrence.title) · \(timeText(for: schedule))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .opacity(schedule.isEnabled ? 1 : 0.5)
                    .tag(schedule.id)
                }
            }
            .listStyle(.sidebar)
            HStack {
                Button(action: addSchedule) { Label("New", systemImage: "plus") }
                Button(role: .destructive, action: deleteSelectedSchedule) { Image(systemName: "trash") }
                    .disabled(selectedSchedule == nil)
                    .accessibilityLabel("Delete selected schedule")
                Spacer()
            }
            .padding(14)
        }
        .frame(width: 235)
    }

    @ViewBuilder
    private var editor: some View {
        if let schedule = selectedSchedule {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Schedule details").font(.headline)
                        Text(nextOccurrenceText(for: schedule))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Enabled", isOn: enabledBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityLabel("Schedule enabled")
                }

                Picker("Focus mode", selection: modeBinding) {
                    ForEach(modeStore.modes) { mode in
                        Text(mode.name).tag(mode.id)
                    }
                }

                Picker("Repeats", selection: recurrenceBinding) {
                    ForEach(FocusScheduleRecurrence.allCases, id: \.self) { recurrence in
                        Text(recurrence.title).tag(recurrence)
                    }
                }
                .pickerStyle(.segmented)

                recurrenceEditor(for: schedule)

                HStack(spacing: 16) {
                    DatePicker("Starts", selection: startTimeBinding, displayedComponents: .hourAndMinute)
                    Stepper(value: durationBinding, in: FocusSchedule.minimumDurationMinutes...FocusSchedule.maximumDurationMinutes, step: 5) {
                        Text("\(schedule.durationMinutes) min").monospacedDigit()
                    }
                }

                Picker("When the time arrives", selection: actionBinding) {
                    Text("Ask me first").tag(FocusScheduleAction.prompt)
                    Text("Start automatically").tag(FocusScheduleAction.automatic)
                }
                .pickerStyle(.radioGroup)

                if schedule.action == .automatic {
                    Label("Psycho starts this session only when it is running and no other focus session is active.", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                } else {
                    Label("At the scheduled time, Psycho asks before it starts a session.", systemImage: "bell")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(24)
        } else {
            ContentUnavailableView("No Schedule Selected", systemImage: "calendar.badge.plus", description: Text("Create a schedule to set up a recurring focus session."))
        }
    }

    @ViewBuilder
    private func recurrenceEditor(for schedule: FocusSchedule) -> some View {
        switch schedule.recurrence {
        case .daily:
            Text("Every day").font(.footnote).foregroundStyle(.secondary)
        case .weekdays:
            Text("Monday through Friday").font(.footnote).foregroundStyle(.secondary)
        case .weekends:
            Text("Saturday and Sunday").font(.footnote).foregroundStyle(.secondary)
        case .weekly:
            Picker("Day", selection: weeklyDayBinding) {
                ForEach(Weekday.all) { weekday in
                    Text(weekday.name).tag(weekday.number)
                }
            }
        case .custom:
            VStack(alignment: .leading, spacing: 8) {
                Text("Days").font(.subheadline.weight(.medium))
                HStack(spacing: 7) {
                    ForEach(Weekday.all) { weekday in
                        Toggle(weekday.shortName, isOn: customDayBinding(for: weekday.number))
                            .toggleStyle(.button)
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            if isDirty {
                Text("Unsaved changes").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", action: cancel)
            Button("Save Changes", action: save)
                .buttonStyle(.borderedProminent)
                .disabled(!isDirty || editableSchedules.contains(where: { !$0.isValid }))
        }
        .padding(16)
    }

    private var selectedSchedule: FocusSchedule? {
        guard let selectedScheduleID else { return nil }
        return editableSchedules.first(where: { $0.id == selectedScheduleID })
    }

    private var selectedScheduleIndex: Int? {
        guard let selectedScheduleID else { return nil }
        return editableSchedules.firstIndex(where: { $0.id == selectedScheduleID })
    }

    private var isDirty: Bool { editableSchedules != scheduleStore.schedules }

    private var modeBinding: Binding<UUID> {
        Binding(
            get: { selectedSchedule?.modeID ?? modeStore.selectedModeID },
            set: { modeID in updateSelectedSchedule { $0.modeID = modeID } }
        )
    }

    private var recurrenceBinding: Binding<FocusScheduleRecurrence> {
        Binding(
            get: { selectedSchedule?.recurrence ?? .daily },
            set: { recurrence in
                updateSelectedSchedule { schedule in
                    schedule.recurrence = recurrence
                    if recurrence == .weekly {
                        schedule.daysOfWeek = [schedule.daysOfWeek.first ?? 2]
                    } else if recurrence == .custom, schedule.daysOfWeek.isEmpty {
                        schedule.daysOfWeek = FocusSchedule.workWeekdays
                    }
                }
            }
        )
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { selectedSchedule?.isEnabled ?? false }, set: { enabled in
            updateSelectedSchedule { $0.isEnabled = enabled }
        })
    }

    private var actionBinding: Binding<FocusScheduleAction> {
        Binding(get: { selectedSchedule?.action ?? .prompt }, set: { action in
            updateSelectedSchedule { $0.action = action }
        })
    }

    private var durationBinding: Binding<Int> {
        Binding(get: { selectedSchedule?.durationMinutes ?? 60 }, set: { duration in
            updateSelectedSchedule { $0.durationMinutes = duration }
        })
    }

    private var startTimeBinding: Binding<Date> {
        Binding(
            get: {
                let startMinute = selectedSchedule?.startMinute ?? 9 * 60
                return calendar.date(bySettingHour: startMinute / 60, minute: startMinute % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let values = calendar.dateComponents([.hour, .minute], from: date)
                updateSelectedSchedule { schedule in
                    schedule.startMinute = (values.hour ?? 0) * 60 + (values.minute ?? 0)
                }
            }
        )
    }

    private var weeklyDayBinding: Binding<Int> {
        Binding(get: { selectedSchedule?.daysOfWeek.first ?? 2 }, set: { day in
            updateSelectedSchedule { $0.daysOfWeek = [day] }
        })
    }

    private func customDayBinding(for day: Int) -> Binding<Bool> {
        Binding(get: { selectedSchedule?.daysOfWeek.contains(day) ?? false }, set: { enabled in
            updateSelectedSchedule { schedule in
                if enabled {
                    schedule.daysOfWeek.insert(day)
                } else if schedule.daysOfWeek.count > 1 {
                    schedule.daysOfWeek.remove(day)
                }
            }
        })
    }

    private func loadDraft() {
        editableSchedules = scheduleStore.schedules
        selectedScheduleID = editableSchedules.first?.id
    }

    private func addSchedule() {
        guard let mode = modeStore.selectedMode ?? modeStore.modes.first else { return }
        let schedule = FocusSchedule(modeID: mode.id, recurrence: .weekdays, startMinute: 9 * 60, durationMinutes: 60)
        editableSchedules.append(schedule)
        selectedScheduleID = schedule.id
    }

    private func deleteSelectedSchedule() {
        guard let selectedScheduleIndex else { return }
        editableSchedules.remove(at: selectedScheduleIndex)
        selectedScheduleID = editableSchedules.first?.id
    }

    private func updateSelectedSchedule(_ update: (inout FocusSchedule) -> Void) {
        guard let selectedScheduleIndex else { return }
        update(&editableSchedules[selectedScheduleIndex])
    }

    private func save() { scheduleStore.replace(schedules: editableSchedules) }
    private func cancel() { dismiss() }

    private func modeName(for id: UUID) -> String {
        modeStore.modes.first(where: { $0.id == id })?.name ?? "Unavailable mode"
    }

    private func timeText(for schedule: FocusSchedule) -> String {
        let date = calendar.date(bySettingHour: schedule.startMinute / 60, minute: schedule.startMinute % 60, second: 0, of: Date()) ?? Date()
        return Self.timeFormatter.string(from: date)
    }

    private func nextOccurrenceText(for schedule: FocusSchedule) -> String {
        guard let next = schedule.nextOccurrence(after: Date(), calendar: calendar) else {
            return "This schedule needs a valid day and time."
        }
        return "Next: \(Self.nextOccurrenceFormatter.string(from: next))"
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()

    private static let nextOccurrenceFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

private struct Weekday: Identifiable {
    let number: Int
    let name: String
    let shortName: String
    var id: Int { number }

    static let all = [
        Weekday(number: 1, name: "Sunday", shortName: "Sun"),
        Weekday(number: 2, name: "Monday", shortName: "Mon"),
        Weekday(number: 3, name: "Tuesday", shortName: "Tue"),
        Weekday(number: 4, name: "Wednesday", shortName: "Wed"),
        Weekday(number: 5, name: "Thursday", shortName: "Thu"),
        Weekday(number: 6, name: "Friday", shortName: "Fri"),
        Weekday(number: 7, name: "Saturday", shortName: "Sat")
    ]
}

private extension FocusScheduleRecurrence {
    var title: String {
        switch self {
        case .daily: "Daily"
        case .weekdays: "Weekdays"
        case .weekends: "Weekends"
        case .weekly: "Weekly"
        case .custom: "Custom"
        }
    }
}
