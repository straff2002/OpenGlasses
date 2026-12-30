import SwiftUI

#if DEBUG
/// Settings for the developer-only MCP Glasses server (Plan E). Lets a Claude Code session on the
/// same network see through the glasses and push text/TTS. Requires Agent Mode to be on.
///
/// Not in a Release build, and no row or search entry opens it in a Debug one (owner, 2026-12-31).
/// The server refuses to listen in a Release build whatever is saved (`LocalServiceExposurePolicy`).
@MainActor
struct MCPServerSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var server = MCPGlassesServer.shared
    @AppStorage("mcpServerEnabled") private var enabled: Bool = false
    /// Plan HA C4: the switch, pinned off by the organisation, is not shown to the technician.
    @ObservedObject private var adminGate = AdminGate.shared

    private var agentModeOn: Bool { Config.agentModeEnabled }
    private var legacyTransportAvailable: Bool {
        LocalServiceExposurePolicy.current.permitsListener(for: .mcpGlasses)
    }

    var body: some View {
        Form {
            if adminGate.presentation(.key(.mcpServerEnabled)).isShown {
                Section {
                    // `@AppStorage` reads the stored preference, which an organisation ceiling does not
                    // overwrite (Plan CT) — so while it is locked the switch shows `Config`'s answer.
                    Toggle("Enable MCP Glasses Server",
                           isOn: PolicyEnvelope.isLocked(.mcpServerEnabled) ? .constant(Config.mcpServerEnabled) : $enabled)
                        .tint(AppAccent.color)
                        .disabled(!agentModeOn || !legacyTransportAvailable || PolicyEnvelope.isLocked(.mcpServerEnabled))
                    ManagedSettingNote(key: .mcpServerEnabled)
                        .onChange(of: enabled) { _, newValue in
                            if newValue && agentModeOn {
                                appState.startMCPServer()
                            } else {
                                MCPGlassesServer.shared.disable()
                            }
                        }
                } footer: {
                    if !legacyTransportAvailable {
                        Text("Unavailable in production builds. Secure LAN pairing is not implemented yet; this cleartext server is limited to Debug development builds.")
                    } else if agentModeOn {
                        Text("Exposes the glasses camera and TTS to a Claude Code session on your network. Developer-only.")
                    } else {
                        Text("Avenkin has to be allowed to work on its own first. Turn that on in Settings, Automation & Agents, then turn this on.")
                    }
                }
            }

            if server.isRunning {
                Section("Connection") {
                    LabeledContent("Status", value: String(localized: "Running"))
                    if let ip = MCPGlassesServer.lanIPAddress() {
                        LabeledContent("LAN URL", value: "http://\(ip):\(server.port)")
                    }
                    LabeledContent("Endpoints", value: "/see_glasses, /glasses_status, /send_to_glasses")
                }
                Section("Access token") {
                    Text(server.accessToken)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button {
                        UIPasteboard.general.string = server.accessToken
                    } label: {
                        Label("Copy token", systemImage: "doc.on.doc")
                    }
                    Button(role: .destructive) {
                        server.regenerateToken()
                    } label: {
                        Label("Regenerate token", systemImage: "arrow.clockwise")
                    }
                }
                Section {
                    Text("Every request must send `Authorization: Bearer <token>`. Configure your Claude Code MCP bridge with the LAN URL and this token. Keep it on your trusted local network — these endpoints expose the live camera, so don't put them behind a public tunnel.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Let other apps use this phone")
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .onAppear {
            // Clear a persisted opt-in when a Debug install is replaced by a production build.
            // The server policy refuses it independently; this keeps the UI honest as well.
            if !legacyTransportAvailable { enabled = false }
        }
    }
}
#endif
