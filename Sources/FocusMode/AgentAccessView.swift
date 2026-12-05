import AppKit
import SwiftUI

struct AgentAccessView: View {
    @ObservedObject var accessStore: AgentAccessStore
    @ObservedObject var connector: LocalConnectorServer
    @State private var revealedToken: String?
    @State private var copiedMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                accessToggle

                if accessStore.isEnabled {
                    connectorDetails
                    tokenControls
                    safetyNotes
                } else {
                    disabledExplanation
                }

                if let errorMessage = accessStore.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            .padding(24)
        }
        .frame(width: 540, height: 620)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 40, height: 40)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 3) {
                Text("Agent Access")
                    .font(.title2.bold())
                Text("Connect trusted MCP clients or a Muse relay to Psycho.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var accessToggle: some View {
        Toggle(
            "Allow trusted agent control",
            isOn: Binding(
                get: { accessStore.isEnabled },
                set: { enabled in
                    revealedToken = nil
                    accessStore.setEnabled(enabled)
                }
            )
        )
        .toggleStyle(.switch)
        .font(.headline)
    }

    private var disabledExplanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Off by default")
                .font(.headline)
            Text("When enabled, Psycho accepts only three agent actions: list modes, check session status, and start a configured focus session. Turning this off immediately stops the local connector and revokes its access token.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var connectorDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("LOCAL CONNECTOR")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Label(connector.statusMessage, systemImage: connector.endpointURL == nil ? "circle.dashed" : "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(connector.endpointURL == nil ? Color.secondary : Color.green)
            }

            if let endpointURL = connector.endpointURL {
                endpointRow(label: "OpenAPI", value: endpointURL.appendingPathComponent("openapi.json").absoluteString)
                endpointRow(label: "MCP", value: endpointURL.appendingPathComponent("mcp").absoluteString)
                Text("This listener is bound only to 127.0.0.1. Do not expose it directly to the internet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Button("Retry Connector", action: connector.start)
                    .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var tokenControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CONNECTOR TOKEN")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("The bearer token is stored in your macOS Keychain, never in config.json. Give it only to a connector or local MCP client you trust.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if let revealedToken {
                Text(revealedToken)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Button(revealedToken == nil ? "Reveal Token" : "Hide Token") {
                    if revealedToken == nil {
                        revealedToken = accessStore.revealToken()
                    } else {
                        revealedToken = nil
                    }
                }
                Button("Copy Token") {
                    guard let token = accessStore.revealToken() else { return }
                    copy(token, description: "Token copied.")
                }
                Button("Regenerate Token", role: .destructive) {
                    revealedToken = accessStore.regenerateToken()
                    copiedMessage = revealedToken == nil ? nil : "A new token was generated. Update every connector before using it."
                }
            }
            .buttonStyle(.bordered)

            if let copiedMessage {
                Text(copiedMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var safetyNotes: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Muse setup")
                .font(.headline)
            Text("Muse for Mac can use Psycho’s visible interface with macOS Automation permission. For a structured remote Muse connector, point a trusted authenticated HTTPS relay or tunnel at the local OpenAPI or MCP URL above, then configure that public HTTPS endpoint in Muse. Muse must treat starting a session as a sensitive write and ask you every time.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Psycho never gives agents access to Calendar events, app allowlists, mode editing, breaks, or Emergency Stop.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func endpointRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button("Copy") {
                copy(value, description: "\(label) URL copied.")
            }
            .controlSize(.small)
        }
    }

    private func copy(_ value: String, description: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copiedMessage = description
    }
}
