import SwiftUI

struct ModeManagerView: View {
    @ObservedObject var modeStore: ModeStore
    @Environment(\.dismiss) private var dismiss
    @State private var editableModes: [StudyMode] = []
    @State private var selectedModeID: UUID?
    @State private var applicationCatalog: [FocusApplication] = []
    @State private var customApplicationName = ""
    @State private var customBundleIdentifier = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                modeSidebar
                Divider()
                modeEditor
            }
            Divider()
            footer
        }
        .frame(width: 760, height: 580)
        .onAppear(perform: loadDraft)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "slider.horizontal.3")
                .font(.title3)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Manage Modes")
                    .font(.title3.bold())
                Text("Changes are saved only when you choose Save Changes.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: cancel) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close without saving")
        }
        .padding(20)
    }

    private var modeSidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MODES")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 14)
            List(selection: $selectedModeID) {
                ForEach(editableModes) { mode in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mode.name)
                        Text("\(mode.durationMinutes) min · \(mode.allowedApplications.count) apps")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .tag(mode.id)
                }
            }
            .listStyle(.sidebar)
            HStack {
                Button(action: createMode) {
                    Label("New", systemImage: "plus")
                }
                Button(role: .destructive, action: deleteSelectedMode) {
                    Image(systemName: "trash")
                }
                .disabled(editableModes.count == 1)
                Spacer()
            }
            .padding(14)
        }
        .frame(width: 220)
    }

    @ViewBuilder
    private var modeEditor: some View {
        if let mode = selectedMode {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Mode details")
                            .font(.headline)
                        Text("Choose the time and apps that support this activity.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "shield.heart")
                        .font(.title2)
                        .foregroundStyle(.tint)
                }

                TextField("Mode name", text: modeNameBinding)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Label("Session length", systemImage: "timer")
                    Spacer()
                    Stepper("\(mode.durationMinutes) min", value: durationBinding, in: 5...240, step: 5)
                        .fixedSize()
                }
                .padding(12)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 8) {
                    Text("Allowed applications")
                        .font(.headline)
                    Text("System apps and background processes remain available.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    List(applicationCatalog) { application in
                        Toggle(isOn: allowedBinding(for: application)) {
                            HStack(spacing: 9) {
                                ApplicationIcon(application: application, size: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(application.name)
                                    Text(application.bundleIdentifier)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }

                HStack(spacing: 8) {
                    TextField("App name", text: $customApplicationName)
                    TextField("Bundle identifier", text: $customBundleIdentifier)
                    Button("Add", action: addCustomApplication)
                        .disabled(customApplicationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || customBundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(24)
        } else {
            ContentUnavailableView("No Mode Selected", systemImage: "square.stack.3d.up")
        }
    }

    private var footer: some View {
        HStack {
            Text("\(editableModes.count) mode\(editableModes.count == 1 ? "" : "s")")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", action: cancel)
            Button("Save Changes", action: save)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }

    private var selectedMode: StudyMode? {
        guard let selectedModeID else { return nil }
        return editableModes.first(where: { $0.id == selectedModeID })
    }

    private var modeNameBinding: Binding<String> {
        Binding(
            get: { selectedMode?.name ?? "" },
            set: { newName in updateSelectedMode { $0.name = newName } }
        )
    }

    private var durationBinding: Binding<Int> {
        Binding(
            get: { selectedMode?.durationMinutes ?? 60 },
            set: { newDuration in updateSelectedMode { $0.durationMinutes = newDuration } }
        )
    }

    private func allowedBinding(for application: FocusApplication) -> Binding<Bool> {
        Binding(
            get: { selectedMode?.allowedApplications.contains(where: { $0.bundleIdentifier == application.bundleIdentifier }) ?? false },
            set: { isAllowed in
                updateSelectedMode { mode in
                    if isAllowed {
                        guard !mode.allowedApplications.contains(where: { $0.bundleIdentifier == application.bundleIdentifier }) else { return }
                        mode.allowedApplications.append(application)
                        mode.allowedApplications.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                    } else {
                        mode.allowedApplications.removeAll { $0.bundleIdentifier == application.bundleIdentifier }
                    }
                }
            }
        )
    }

    private func loadDraft() {
        editableModes = modeStore.modes
        selectedModeID = modeStore.selectedModeID
        refreshCatalog()
    }

    private func createMode() {
        let source = selectedMode ?? editableModes[0]
        let mode = StudyMode(id: UUID(), name: "New Mode", durationMinutes: source.durationMinutes, allowedApplications: source.allowedApplications)
        editableModes.append(mode)
        selectedModeID = mode.id
    }

    private func deleteSelectedMode() {
        guard editableModes.count > 1,
              let selectedModeID,
              let index = editableModes.firstIndex(where: { $0.id == selectedModeID })
        else { return }
        editableModes.remove(at: index)
        self.selectedModeID = editableModes[max(0, index - 1)].id
    }

    private func updateSelectedMode(_ update: (inout StudyMode) -> Void) {
        guard let selectedModeID,
              let index = editableModes.firstIndex(where: { $0.id == selectedModeID })
        else { return }
        update(&editableModes[index])
    }

    private func addCustomApplication() {
        let name = customApplicationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = customBundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !identifier.isEmpty else { return }
        let application = FocusApplication(name: name, bundleIdentifier: identifier)
        updateSelectedMode { mode in
            guard !mode.allowedApplications.contains(where: { $0.bundleIdentifier == identifier }) else { return }
            mode.allowedApplications.append(application)
            mode.allowedApplications.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        customApplicationName = ""
        customBundleIdentifier = ""
        refreshCatalog()
    }

    private func refreshCatalog() {
        var applications = Dictionary(uniqueKeysWithValues: modeStore.applicationCatalog().map { ($0.bundleIdentifier, $0) })
        for application in editableModes.flatMap(\.allowedApplications) {
            applications[application.bundleIdentifier] = application
        }
        applicationCatalog = applications.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func save() {
        guard let selectedModeID else { return }
        modeStore.replace(modes: editableModes, selectedModeID: selectedModeID)
        dismiss()
    }

    private func cancel() {
        dismiss()
    }
}
