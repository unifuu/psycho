import AppKit
import SwiftUI

struct DistractionBlockerView: View {
    @ObservedObject var modeStore: ModeStore
    @Environment(\.dismiss) private var dismiss
    @State private var editableModes: [StudyMode] = []
    @State private var selectedModeID: UUID?
    @State private var newDomain = ""
    @State private var exportMessage: String?
    @State private var isShowingExportConfirmation = false
    @State private var isShowingExportError = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 620, height: 520)
        .onAppear(perform: loadDraft)
        .alert("Browser Rules Exported", isPresented: $isShowingExportConfirmation) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportMessage ?? "Import the file in the browser companion’s settings.")
        }
        .alert("Could Not Export Rules", isPresented: $isShowingExportError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportMessage ?? "Psycho could not write the browser rules file.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill")
                .font(.title3)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Block Distractions")
                    .font(.title3.bold())
                Text("Create private, domain-only rules for the optional browser companion.")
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

    @ViewBuilder
    private var content: some View {
        if let selectedMode {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Focus mode", selection: $selectedModeID) {
                    ForEach(editableModes) { mode in
                        Text(mode.name).tag(Optional(mode.id))
                    }
                }
                .pickerStyle(.menu)

                VStack(alignment: .leading, spacing: 7) {
                    Text("Blocked websites")
                        .font(.headline)
                    Text("Add a domain such as youtube.com. Its subdomains are included. Psycho stores only domain rules, never browser history or full URLs.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    TextField("example.com", text: $newDomain)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addDomain)
                    Button("Add", action: addDomain)
                        .disabled(WebsiteRule.normalizedDomain(newDomain) == nil)
                }

                if selectedMode.blockedDomains.isEmpty {
                    ContentUnavailableView(
                        "No websites blocked",
                        systemImage: "checkmark.shield",
                        description: Text("Add domains you want the optional browser companion to block for \(selectedMode.name).")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(selectedMode.blockedDomains, id: \.self) { domain in
                            HStack(spacing: 9) {
                                Image(systemName: "nosign")
                                    .foregroundStyle(.red)
                                Text(domain)
                                Spacer()
                                Text("and subdomains")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button {
                                    remove(domain)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(domain)")
                            }
                        }
                    }
                    .listStyle(.inset)
                }

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text("Browser blocking is opt-in. Export these rules, then import them in the bundled browser companion. Rules are enforced by the browser extension, not by macOS, and remain private on this Mac.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
            }
            .padding(20)
        } else {
            ContentUnavailableView("No Mode Available", systemImage: "square.stack.3d.up", description: Text("Create a focus mode before adding website rules."))
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if isDirty {
                Text("Unsaved changes")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", action: cancel)
            Button("Save Changes", action: save)
                .buttonStyle(.borderedProminent)
                .disabled(!isDirty)
            Button("Export Rules…", action: exportRules)
                .disabled(selectedMode == nil || isDirty)
        }
        .padding(16)
    }

    private var selectedMode: StudyMode? {
        guard let selectedModeID else { return nil }
        return editableModes.first(where: { $0.id == selectedModeID })
    }

    private var isDirty: Bool {
        editableModes != modeStore.modes || selectedModeID != modeStore.selectedModeID
    }

    private func loadDraft() {
        editableModes = modeStore.modes
        selectedModeID = modeStore.selectedModeID
    }

    private func addDomain() {
        guard let domain = WebsiteRule.normalizedDomain(newDomain),
              let index = editableModes.firstIndex(where: { $0.id == selectedModeID })
        else { return }
        editableModes[index].blockedDomains = WebsiteRule.normalizedDomains(editableModes[index].blockedDomains + [domain])
        newDomain = ""
    }

    private func remove(_ domain: String) {
        guard let index = editableModes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        editableModes[index].blockedDomains.removeAll { $0 == domain }
    }

    private func save() {
        guard let selectedModeID else { return }
        modeStore.replace(modes: editableModes, selectedModeID: selectedModeID)
    }

    private func cancel() {
        dismiss()
    }

    private func exportRules() {
        guard let selectedMode else { return }

        let panel = NSSavePanel()
        panel.title = "Export Psycho Browser Rules"
        panel.nameFieldStringValue = BrowserRuleExport.suggestedFilename(for: selectedMode)
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try BrowserRuleExport.write(mode: selectedMode, to: url)
            exportMessage = "Rules exported to \(url.lastPathComponent). Import that file in the browser companion’s settings."
            isShowingExportConfirmation = true
        } catch {
            exportMessage = error.localizedDescription
            isShowingExportError = true
        }
    }
}

enum BrowserRuleExport {
    private struct Document: Codable {
        let version: Int
        let modeName: String
        let domains: [String]
    }

    static func suggestedFilename(for mode: StudyMode) -> String {
        let stem = mode.name
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return "\(stem.isEmpty ? "psycho" : stem)-psycho-rules.json"
    }

    static func data(for mode: StudyMode) throws -> Data {
        let document = Document(
            version: 1,
            modeName: mode.name,
            domains: WebsiteRule.normalizedDomains(mode.blockedDomains)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(document)
    }

    static func write(mode: StudyMode, to url: URL) throws {
        try data(for: mode).write(to: url, options: .atomic)
    }
}
