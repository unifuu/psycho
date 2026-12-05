import Foundation

struct AgentModeSummary: Codable, Identifiable {
    let id: UUID
    let name: String
}

struct AgentSessionStatus: Codable {
    let isActive: Bool
    let activeModeID: UUID?
    let activeModeName: String?
    let remainingSeconds: Int
    let restrictionsPaused: Bool
}

struct AgentControlError: Codable {
    let code: String
    let message: String
}

struct AgentControlResult: Codable {
    let success: Bool
    let message: String?
    let modes: [AgentModeSummary]?
    let session: AgentSessionStatus?
    let error: AgentControlError?

    static func modes(_ modes: [AgentModeSummary]) -> AgentControlResult {
        AgentControlResult(success: true, message: nil, modes: modes, session: nil, error: nil)
    }

    static func session(_ session: AgentSessionStatus, message: String? = nil) -> AgentControlResult {
        AgentControlResult(success: true, message: message, modes: nil, session: session, error: nil)
    }

    static func failure(_ code: String, _ message: String) -> AgentControlResult {
        AgentControlResult(
            success: false,
            message: nil,
            modes: nil,
            session: nil,
            error: AgentControlError(code: code, message: message)
        )
    }
}

@MainActor
final class AgentControlService {
    static let minimumDurationMinutes = 5
    static let maximumDurationMinutes = 12 * 60

    private let modeStore: ModeStore
    private let session: FocusSessionController
    private let accessStore: AgentAccessStore

    init(modeStore: ModeStore, session: FocusSessionController, accessStore: AgentAccessStore) {
        self.modeStore = modeStore
        self.session = session
        self.accessStore = accessStore
    }

    func listModes() -> AgentControlResult {
        guard accessStore.isEnabled else {
            return .failure("agent_control_disabled", "Agent control is disabled in Psycho.")
        }
        let modes = modeStore.modes.map { AgentModeSummary(id: $0.id, name: $0.name) }
        return .modes(modes)
    }

    func sessionStatus() -> AgentControlResult {
        guard accessStore.isEnabled else {
            return .failure("agent_control_disabled", "Agent control is disabled in Psycho.")
        }
        return .session(makeSessionStatus())
    }

    func startSession(modeID: UUID, durationMinutes: Int) -> AgentControlResult {
        guard accessStore.isEnabled else {
            return .failure("agent_control_disabled", "Agent control is disabled in Psycho.")
        }
        guard (Self.minimumDurationMinutes...Self.maximumDurationMinutes).contains(durationMinutes) else {
            return .failure(
                "invalid_duration",
                "Duration must be between \(Self.minimumDurationMinutes) and \(Self.maximumDurationMinutes) minutes."
            )
        }
        guard let mode = modeStore.modes.first(where: { $0.id == modeID }) else {
            return .failure("mode_not_found", "The requested focus mode does not exist.")
        }
        guard !session.isActive else {
            return .failure("session_active", "Psycho already has an active focus session.")
        }

        let endDate = Date().addingTimeInterval(TimeInterval(durationMinutes * 60))
        guard session.start(mode: mode, endingAt: endDate) else {
            return .failure("session_not_started", "Psycho could not start the requested focus session.")
        }
        return .session(makeSessionStatus(), message: "Focus session started.")
    }

    private func makeSessionStatus() -> AgentSessionStatus {
        AgentSessionStatus(
            isActive: session.isActive,
            activeModeID: session.activeMode?.id,
            activeModeName: session.activeMode?.name,
            remainingSeconds: session.remainingSeconds,
            restrictionsPaused: session.isPaused
        )
    }
}
