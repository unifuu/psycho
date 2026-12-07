import AppKit
import Combine
import Foundation

struct FocusApplication: Codable, Hashable, Identifiable {
    var name: String
    var bundleIdentifier: String

    var id: String { bundleIdentifier }
}

struct StudyMode: Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var allowedApplications: [FocusApplication]
}

struct PsychoConfiguration: Codable {
    var version: Int
    var selectedModeID: UUID
    var modes: [StudyMode]
}

@MainActor
final class ModeStore: ObservableObject {
    @Published private(set) var configuration: PsychoConfiguration
    @Published var selectedModeID: UUID {
        didSet { save() }
    }

    private let storageURL: URL
    private let backupURL: URL

    var modes: [StudyMode] { configuration.modes }

    var selectedMode: StudyMode? {
        configuration.modes.first(where: { $0.id == selectedModeID })
    }

    init() {
        storageURL = Self.applicationSupportConfigurationURL()
        backupURL = Self.applicationSupportBackupURL()
        let loadedConfiguration = Self.loadConfiguration(from: storageURL)
            ?? Self.loadConfiguration(from: Self.documentsConfigurationURL())
            ?? Self.seedConfiguration()
            ?? Self.defaultConfiguration()
        let configuration = Self.normalized(loadedConfiguration)
        self.configuration = configuration
        selectedModeID = configuration.selectedModeID
        save()
    }

    func replace(modes: [StudyMode], selectedModeID: UUID) {
        guard !modes.isEmpty, modes.contains(where: { $0.id == selectedModeID }) else { return }
        configuration.modes = modes.map { mode in
            var mode = mode
            let name = mode.name.trimmingCharacters(in: .whitespacesAndNewlines)
            mode.name = name.isEmpty ? "Untitled Mode" : name
            return mode
        }
        self.selectedModeID = selectedModeID
    }

    func applicationCatalog() -> [FocusApplication] {
        var applications = Dictionary(uniqueKeysWithValues: Self.defaultApplications.map { ($0.bundleIdentifier, $0) })
        for directory in ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"] {
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: directory),
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in urls where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url),
                      let identifier = bundle.bundleIdentifier,
                      ApplicationRestrictionPolicy.isEligibleForFocusMode(bundleIdentifier: identifier)
                else { continue }
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                applications[identifier] = FocusApplication(name: name, bundleIdentifier: identifier)
            }
        }
        return applications.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func save() {
        configuration.selectedModeID = selectedModeID
        guard let data = try? JSONEncoder.pretty.encode(configuration) else { return }
        try? FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: storageURL, options: .atomic)
        try? data.write(to: backupURL, options: .atomic)
    }

    private static func applicationSupportDirectoryURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Psycho", isDirectory: true)
    }

    private static func applicationSupportConfigurationURL() -> URL {
        applicationSupportDirectoryURL().appendingPathComponent("config.json")
    }

    private static func applicationSupportBackupURL() -> URL {
        applicationSupportDirectoryURL().appendingPathComponent("config.backup.json")
    }

    private static func documentsConfigurationURL() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Psycho", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    private static func seedConfiguration() -> PsychoConfiguration? {
        let candidates = [
            Bundle.main.url(forResource: "config", withExtension: "json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("config.json")
        ].compactMap { $0 }
        return candidates.lazy.compactMap(loadConfiguration).first
    }

    private static func loadConfiguration(from url: URL) -> PsychoConfiguration? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PsychoConfiguration.self, from: data)
    }

    private static func normalized(_ loadedConfiguration: PsychoConfiguration) -> PsychoConfiguration {
        var configuration = loadedConfiguration
        configuration.version = 3
        guard !configuration.modes.isEmpty else { return defaultConfiguration() }
        guard configuration.modes.contains(where: { $0.id == configuration.selectedModeID }) else {
            configuration.selectedModeID = configuration.modes[0].id
            return configuration
        }
        return configuration
    }

    private static let defaultApplications = [
        FocusApplication(name: "ChatGPT", bundleIdentifier: "com.openai.chat"),
        FocusApplication(name: "Codex", bundleIdentifier: "com.openai.codex"),
        FocusApplication(name: "Anki", bundleIdentifier: "net.ankiweb.anki"),
        FocusApplication(name: "Obsidian", bundleIdentifier: "md.obsidian")
    ]

    private static func defaultConfiguration() -> PsychoConfiguration {
        let mode = StudyMode(
            id: UUID(uuidString: "4D92E89A-817A-4D5D-8B10-6757A2CB74A8")!,
            name: "Japanese Study",
            allowedApplications: defaultApplications
        )
        return PsychoConfiguration(version: 3, selectedModeID: mode.id, modes: [mode])
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
