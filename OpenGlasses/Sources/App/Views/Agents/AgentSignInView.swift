import SwiftUI
import UIKit

// Plan OB P2b — signing an agent in: the code, the address and how to add them to the agent. Drawn
// where the agent was just added and on its own screen, for as long as it has not signed in.

/// The sections for one agent that has not signed in.
struct AgentSignInSections: View {
    @ObservedObject var relay: AgentRelayCoordinator
    let record: AgentRelayRecord
    @State private var guide = AgentSetupGuide.claude

    var body: some View {
        codeSection
        if record.isOnTestRelay {
            Section {
                Text("This agent is on the test relay inside this phone, so no real agent can sign in. Send a test call from the Developer panel: it signs in with this code first.")
            }
        } else {
            addressSection
            guideSection
        }
    }

    // MARK: - The code

    private var codeSection: some View {
        // The code is read for this draw and kept nowhere.
        let section = AgentCodeSection(code: relay.pairingCode(for: record.id), signIn: record.signInState(at: Date()))
        return Section {
            if let code = section.code {
                AgentCodeView(code: code)
                    // A new code is a new view, so its countdown ticks from its own start.
                    .id(code.validFrom)
                Text("Type it yourself, on the sign-in page your agent opens. Never give this code to anyone who asks for it, whoever they say they are.")
                    .font(.callout)
            }
            Text(verbatim: AgentRelayWording.newCodeAdvice(section))
                .font(section.code == nil ? nil : .callout)
            // One button for every case, a showing code included, so it keeps its place, its progress
            // and VoiceOver's focus when a code comes or goes. Nothing is asked first: this agent is
            // not signed in, so a new code stops no tokens (and `newCode` checks in before it makes one).
            NewAgentCodeButton(relay: relay, id: record.id)
        } header: {
            Text("One-time code")
        }
    }

    // MARK: - The address

    private var addressSection: some View {
        Section {
            Text(verbatim: record.publicAddress)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .accessibilityLabel(Text("Avenkin's address for agents: \(record.publicAddress)"))
            CopyAgentAddressButton(address: record.publicAddress)
        } header: {
            Text("Address")
        } footer: {
            Text("The same for every agent. On its own it opens nothing: an agent also needs a code.")
        }
    }

    // MARK: - The guide

    private var guideSection: some View {
        Section {
            Picker("Agent to set up", selection: $guide) {
                ForEach(AgentSetupGuide.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            ForEach(Array(guide.steps(address: record.publicAddress).enumerated()), id: \.offset) { index, step in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "\((index + 1).formatted()). \(step.text)")
                    if let command = step.command {
                        Text(verbatim: command)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            if let commands = guide.commands(address: record.publicAddress) {
                ShareLink(item: commands) { Text("Send to your computer") }
                    .accessibilityHint(Text("Shares the commands above. The code isn't in them."))
            }
        } header: {
            Text("Set up the agent")
        } footer: {
            Text("An agent that has Avenkin added in two places, such as ChatGPT and Codex, sees two connectors. Each one is an agent of its own here.")
        }
    }
}

/// The code, large, with the time it has left.
private struct AgentCodeView: View {
    let code: AgentPairingCode

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // One line where it fits, and two halves at the largest text sizes.
            ViewThatFits(in: .horizontal) {
                Text(verbatim: code.displayText).fixedSize()
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(code.halves.indices, id: \.self) { Text(verbatim: code.halves[$0]).fixedSize() }
                }
            }
            .font(.system(.largeTitle, design: .monospaced, weight: .semibold))
            .privacySensitive()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("One-time code: \(code.spokenText)"))
            TimelineView(.periodic(from: code.validFrom, by: 1)) { context in
                let left = code.timeLeft(at: context.date)
                Text(verbatim: AgentRelayWording.timeLeft(left))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text(verbatim: AgentRelayWording.spokenTimeLeft(left)))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

/// Asks for another code, whether or not one is showing. An agent that turned out to have signed in
/// stays signed in. A code that was showing stops working at the relay once the new one is taken.
struct NewAgentCodeButton: View {
    @ObservedObject var relay: AgentRelayCoordinator
    let id: UUID
    /// Names the agent, where the button is not on that agent's own screen.
    var agentName: String?
    var done: () -> Void = {}
    @State private var isWorking = false
    @State private var problem: String?

    var body: some View {
        Button(action: make) {
            if isWorking {
                Text("Making a new code…")
            } else if let agentName {
                Text("New code for \(agentName)")
            } else {
                Text("New code")
            }
        }
        .disabled(isWorking)
        if let problem { OGStatusLabel(problem, kind: .error) }
    }

    private func make() {
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                if try await relay.newCode(for: id) != nil {
                    AccessibilityNotification.Announcement(String(localized: "New code ready.")).post()
                }
                done()
            } catch {
                problem = error.localizedDescription
                AccessibilityNotification.Announcement(error.localizedDescription).post()
            }
        }
    }
}

/// Puts the public address on the clipboard. It holds no secret, so it may reach the wearer's computer.
struct CopyAgentAddressButton: View {
    let address: String
    @State private var isCopied = false

    var body: some View {
        Button("Copy address") {
            AgentAddressClipboard.put(address)
            isCopied = true
            AccessibilityNotification.Announcement(String(localized: "Address copied")).post()
        }
        if isCopied { OGStatusLabel("Address copied", kind: .ok) }
    }
}

/// The one thing about an agent that is ever copied. A one-time code is typed, never copied.
enum AgentAddressClipboard {
    @MainActor
    static func put(_ publicAddress: String, on pasteboard: UIPasteboard = .general) {
        pasteboard.string = publicAddress
    }
}

// MARK: - Watching for the sign-in

private struct AgentSignInWatch: ViewModifier {
    @ObservedObject var relay: AgentRelayCoordinator
    let id: UUID?

    private var record: AgentRelayRecord? { relay.records.first { $0.id == id } }
    private var codeStart: Date? { id.flatMap { relay.codes[$0]?.validFrom } }

    func body(content: Content) -> some View {
        content
            // Again for each new code, and once more when one has run out.
            .task(id: codeStart) { await watch() }
            .onChange(of: record?.signedIn) { was, isNow in
                guard was == false, isNow == true, let record else { return }
                AccessibilityNotification.Announcement(String(localized: "\(record.name) is connected", comment: "An agent signed in. The value is the wearer's name for it.")).post()
            }
            .onChange(of: codeStart) { was, isNow in
                guard was != nil, isNow == nil, let record, !record.signedIn else { return }
                AccessibilityNotification.Announcement(AgentRelayWording.signIn(record.signInState(at: Date()))).post()
            }
    }

    private func watch() async {
        guard let record, !record.signedIn, record.standing != .gone, relay.availability.isAvailable else { return }
        guard codeStart != nil else {
            await relay.checkInNow()
            return
        }
        while !Task.isCancelled {
            guard (try? await Task.sleep(for: .seconds(AgentRelayCoordinator.signInCheckInterval))) != nil else { return }
            await relay.checkInNow()
        }
    }
}

extension View {
    /// Checks in every few seconds while this agent's code is out, so its sign-in is seen here.
    func watchesSignIn(of id: UUID?, on relay: AgentRelayCoordinator) -> some View {
        modifier(AgentSignInWatch(relay: relay, id: id))
    }
}
