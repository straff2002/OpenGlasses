import SwiftUI

/// Developer › Agent Relay (Plan OB P2, P2b): the relay inside this app, the relay's host, and a call
/// from an agent on the first of them.
struct AgentRelayDeveloperSection: View {
    @ObservedObject var relay: AgentRelayCoordinator
    /// `Config.agentRelayUsesOnPhoneTest`, the same key and default (off).
    @AppStorage("agentRelayUsesOnPhoneTest") private var usesOnPhoneTest = false
    @State private var host = Config.agentRelayHost
    @State private var hostOutcome: String?

    private var hasTestAgent: Bool { usesOnPhoneTest && relay.records.contains(where: \.isOnTestRelay) }

    var body: some View {
        OGSection(
            header: "Agent Relay",
            footer: "Nothing outside this phone can reach the test relay, and agents added on it stop working when the app is relaunched. With a relay, Automation & Agents shows Connect your own agents."
        ) {
            OGRow("On-phone test relay", isOn: $usesOnPhoneTest, icon: "point.3.connected.trianglepath.dotted")
            OGDivider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Relay host")
                    .accessibilityHidden(true)
                TextField("Relay host", text: $host, prompt: Text(verbatim: "relay.example.com"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.done)
                    .onSubmit(saveHost)
                Button("Save relay host", action: saveHost)
                    .buttonStyle(.ogProminentCompact)
                if let hostOutcome { Text(verbatim: hostOutcome).font(.footnote).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            if hasTestAgent {
                OGDivider()
                NavigationLink {
                    AgentTestCallView(relay: relay)
                } label: {
                    OGRow("Send a test call", icon: "paperplane",
                          subtitle: "Signs in on the test relay and calls, as an agent would")
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func saveHost() {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Config.agentRelayHost = ""
            hostOutcome = String(localized: "No relay host is set.")
        } else if case .hosted(let valid)? = AgentRelayAvailability.relay(host: trimmed, testRelayOn: false) {
            Config.agentRelayHost = valid
            host = valid
            hostOutcome = String(localized: "Relay host saved.")
        } else {
            hostOutcome = String(localized: "Not saved. Type a host name only, such as relay.example.com.")
        }
        if let hostOutcome { AccessibilityNotification.Announcement(hostOutcome).post() }
    }
}

/// One tool call to the on-phone test relay, and what the agent was told back.
struct AgentTestCallView: View {
    @ObservedObject var relay: AgentRelayCoordinator
    @State private var agent: UUID?
    @State private var tool = AgentTool.tellWearer
    @State private var text = ""
    @State private var urgency = AgentRelayMessage.Urgency.now
    @State private var when = Date().addingTimeInterval(AgentRelayLimits.hour)
    @State private var isSending = false
    @State private var reply: String?
    @State private var signedInFirst = false

    private var agents: [AgentRelayRecord] { relay.records.filter(\.isOnTestRelay) }
    private var chosen: UUID? { agent ?? agents.first?.id }

    var body: some View {
        Form {
            Section {
                Picker("Agent", selection: Binding(get: { chosen }, set: { agent = $0 })) {
                    ForEach(agents) { Text(verbatim: $0.name).tag(Optional($0.id)) }
                }
                Picker("Tool", selection: $tool) {
                    // The names on the wire, as an agent sees them.
                    ForEach(AgentRelayWording.settableTools.map(TestTool.init)) { choice in
                        Text(verbatim: choice.tool.wireName).tag(choice.tool)
                    }
                }
                if tool != .mailboxStatus {
                    TextField("What the agent sends", text: $text, axis: .vertical)
                }
                if tool == .tellWearer {
                    Picker("Urgency", selection: $urgency) {
                        ForEach(AgentRelayMessage.Urgency.allCases, id: \.rawValue) { choice in
                            Text(verbatim: choice.rawValue).tag(choice)
                        }
                    }
                }
                if tool == .addReminder {
                    DatePicker("Reminder time", selection: $when)
                }
            }
            Section {
                Button("Send a test call", action: send)
                    .disabled(isSending || chosen == nil)
                if signedInFirst { OGStatusLabel("Signed in with the current code first", kind: .ok) }
                if let reply {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Result")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(verbatim: reply)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                Text("An agent that hasn't signed in does that first, with the code Your agents shows for it.")
            }
        }
        .navigationTitle("Test Call")
        .ogFormStyle()
    }

    private func send() {
        guard let chosen else { return }
        isSending = true
        reply = nil
        signedInFirst = false
        Task {
            defer { isSending = false }
            let outcome = await relay.sendTestCall(to: chosen, tool: tool, text: text, urgency: urgency,
                                                   when: tool == .addReminder ? when : nil)
            let line: String
            switch outcome {
            case .told(let words, let signedIn):
                signedInFirst = signedIn
                line = String(localized: "The agent was told: \(words)")
            case .needsCode:
                line = String(localized: "The agent has no code to sign in with. Open it in Your agents and make a new one.")
            case .notOnTestRelay:
                line = String(localized: "The agent isn't on the test relay any more.")
            }
            reply = line
            AccessibilityNotification.Announcement(line).post()
        }
    }
}

private struct TestTool: Identifiable {
    let tool: AgentTool
    var id: String { tool.wireName }
}
