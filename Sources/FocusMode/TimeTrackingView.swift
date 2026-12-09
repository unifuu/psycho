import SwiftUI

struct TimeTrackingView: View {
    @ObservedObject var tracking: TimeTrackingStore
    @State private var selectedPeriod: TimeTrackingPeriod = .week
    @State private var selectedDate = Date()
    @State private var isShowingClearConfirmation = false

    private var summary: TimeTrackingSummary {
        tracking.summary(for: selectedPeriod, containing: selectedDate)
    }

    private var recentRecords: [FocusSessionRecord] {
        tracking.records
            .filter { $0.focusedSeconds(overlapping: summary.dateInterval) > 0 }
            .prefix(8)
            .map { $0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    periodControls
                    overview
                    modeBreakdown
                    recentSessions
                }
                .padding(20)
            }
        }
        .frame(width: 620, height: 570)
        .confirmationDialog(
            "Clear all focus history?",
            isPresented: $isShowingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear History", role: .destructive) {
                tracking.clearHistory()
            }
        } message: {
            Text("This removes the local focus history and its backup from Psycho. It cannot be undone.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis")
                .font(.title3)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Time Tracking")
                    .font(.title3.bold())
                Text("Focused time is calculated on this Mac. Breaks are not counted.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("Clear Local History", role: .destructive) {
                    isShowingClearConfirmation = true
                }
                .disabled(tracking.records.isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("Time tracking options")
        }
        .padding(20)
    }

    private var periodControls: some View {
        HStack(spacing: 12) {
            Picker("Period", selection: $selectedPeriod) {
                ForEach(TimeTrackingPeriod.allCases) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented)

            DatePicker("Date", selection: $selectedDate, displayedComponents: .date)
                .labelsHidden()
                .frame(width: 130)
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(summary.period.rangeTitle(for: summary.dateInterval))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Self.durationText(summary.focusedSeconds))
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("focused")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                overviewChip(
                    title: "Sessions",
                    value: "\(summary.sessionCount)",
                    symbol: "timer"
                )
                overviewChip(
                    title: "Completed",
                    value: "\(summary.completedSessionCount)",
                    symbol: "checkmark.circle"
                )
                overviewChip(
                    title: "Stopped early",
                    value: "\(max(summary.sessionCount - summary.completedSessionCount, 0))",
                    symbol: "pause.circle"
                )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func overviewChip(title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.headline.monospacedDigit())
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var modeBreakdown: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("BY MODE")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if summary.modeTotals.isEmpty {
                Text("No focused time in this period yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                let maximum = max(summary.modeTotals.map(\.focusedSeconds).max() ?? 1, 1)
                ForEach(summary.modeTotals) { total in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(total.modeName)
                                .lineLimit(1)
                            Spacer()
                            Text(Self.durationText(total.focusedSeconds))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                        ProgressView(value: total.focusedSeconds, total: maximum)
                            .tint(.accentColor)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var recentSessions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("RECENT SESSIONS")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if recentRecords.isEmpty {
                Text("Completed and early-stopped sessions will appear here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(recentRecords) { record in
                    HStack(spacing: 10) {
                        Image(systemName: record.endReason == .completed ? "checkmark.circle.fill" : "pause.circle.fill")
                            .foregroundStyle(record.endReason == .completed ? .green : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.modeName)
                                .lineLimit(1)
                            Text("\(Self.dateFormatter.string(from: record.startedAt)) · \(record.endReason.label)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Self.durationText(record.focusedSeconds(overlapping: summary.dateInterval)))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private static func durationText(_ seconds: TimeInterval) -> String {
        let totalMinutes = max(Int((seconds / 60).rounded()), 0)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(minutes)m"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

private extension TimeTrackingPeriod {
    var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    func rangeTitle(for interval: DateInterval) -> String {
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: interval.start, to: interval.end.addingTimeInterval(-1))
    }
}

private extension FocusSessionEndReason {
    var label: String {
        switch self {
        case .completed: "Completed"
        case .emergency: "Emergency stop"
        case .user: "Stopped early"
        case .interrupted: "Interrupted"
        }
    }
}
