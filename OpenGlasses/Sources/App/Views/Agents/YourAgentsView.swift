import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

// Plan OB P2 — the agents the wearer connected with a private address each: the rows in Agentic
// Features, the list, and one agent's own screen. The decisions are in `AgentRelayCoordinator` and
// the words that depend on something in `AgentRelayWording`.

extension AgentRelayPlacement {
    static var current: AgentRelayPlacement {
        AgentRelayPlacement(
            agentModeOn: Config.agentModeEnabled,
            hasRelay: AgentRelayAvailability.relay(host: Config.agentRelayHost,
                                                   testRelayOn: Config.agentRelayUsesOnPhoneTest) != nil,
            switchedOn: Config.agentAddressesEnabled)
    }
}

/// The switch, and while it is on, the two screens. Drawn by `ExperimentalRows`.
struct OwnAgentsRows: View {
    let feature: ExperimentalFeature
    @ObservedObject var relay: AgentRelayCoordinator
    @State private var isOn: Bool

    init(feature: ExperimentalFeature, relay: AgentRelayCoordinator) {
        self.feature = feature
        self.relay = relay
        _isOn = State(initialValue: ExperimentalFeaturePolicy.isOn(feature))
    }

    var body: some View {
        InfoToggle(title: feature.title, isOn: Binding(get: { isOn }, set: set), info: feature.info)
            .onAppear { isOn = ExperimentalFeaturePolicy.isOn(feature) }
        if isOn {
            NavigationLink {
                YourAgentsView(relay: relay)
            } label: {
                LabeledContent {
                    if !relay.pendingAsks.isEmpty {
                        Text("Requests: \(relay.pendingAsks.count)", comment: "How many agents' requests are waiting for the wearer's answer.")
                    }
                } label: {
                    Text("Your agents")
                }
            }
            NavigationLink {
                AgentActivityView(log: relay.activity)
            } label: {
                Text("Agent activity")
            }
        }
    }

    /// `AgentRelayWiring` hears the change and starts or stops the check-ins.
    private func set(_ on: Bool) {
        isOn = on
        ExperimentalFeaturePolicy.setOn(feature, on)
    }
}

/// Settings › Agentic Features › Your agents.
struct YourAgentsView: View {
    @ObservedObject var relay: AgentRelayCoordinator
    @State private var name = ""
    @State private var isMaking = false
    @State private var problem: String?
    /// The address made just now, by its record. Never the address itself.
    @State private var madeID: UUID?
    @State private var checkInOutcome: String?
    @State private var notifications: UNAuthorizationStatus?

    var body: some View {
        List {
            requests
            agents
            if let madeID, let made = relay.records.first(where: { $0.id == madeID }) {
                NewAgentAddressSection(relay: relay, record: made) { self.madeID = nil }
            }
            add
            if relay.availability.isAvailable {
                if !relay.records.isEmpty { notificationsSection }
                whatTheRelayGets
            }
        }
        .navigationTitle("Your agents")
        .ogFormStyle()
        .refreshable { await checkIn() }
        .task {
            await readNotificationSetting()
            await relay.refreshSubscription()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await readNotificationSetting() }
        }
    }

    // MARK: - Requests

    @ViewBuilder
    private var requests: some View {
        if !relay.pendingAsks.isEmpty {
            Section {
                ForEach(relay.pendingAsks) { ask in
                    AgentRequestRow(ask: ask) { allow in answer(ask, allow: allow) }
                }
            } header: {
                Text("Waiting for your answer")
            } footer: {
                Text("A request you don't answer within an hour is dropped, and the agent hears that there was no answer.")
            }
        }
    }

    private func answer(_ ask: AgentRelayAsk, allow: Bool) {
        AccessibilityNotification.Announcement(allow
            ? String(localized: "Request allowed")
            : String(localized: "Request not allowed")).post()
        Task { await relay.answer(ask.id, allow: allow) }
    }

    // MARK: - The agents

    @ViewBuilder
    private var agents: some View {
        if !relay.records.isEmpty {
            Section {
                ForEach(relay.records) { record in
                    NavigationLink {
                        AgentAddressView(relay: relay, id: record.id)
                    } label: {
                        AgentAddressRow(record: record)
                    }
                }
                if relay.availability.isAvailable {
                    Button {
                        Task { await checkIn() }
                    } label: {
                        HStack {
                            if relay.isCheckingIn {
                                Text("Checking for messages…")
                                Spacer()
                                ProgressView().accessibilityHidden(true)
                            } else {
                                Text("Check for messages now")
                            }
                        }
                    }
                    .disabled(relay.isCheckingIn)
                    if let checkInOutcome {
                        Text(verbatim: checkInOutcome)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Connected agents")
            }
        }
    }

    private func checkIn() async {
        checkInOutcome = nil
        let outcome = AgentRelayWording.outcome(of: await relay.checkInNow())
        checkInOutcome = outcome
        if let outcome { AccessibilityNotification.Announcement(outcome).post() }
    }

    // MARK: - Adding one

    private var add: some View {
        Section {
            if let block = relay.makeBlock {
                Text(verbatim: block.message)
                    .foregroundStyle(.secondary)
            } else {
                TextField("Agent's name", text: $name)
                    .submitLabel(.done)
                    .disabled(isMaking)
                Button {
                    make()
                } label: {
                    if isMaking { Text("Making an address…") } else { Text("Make an address") }
                }
                .disabled(isMaking || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let problem { OGStatusLabel(problem, kind: .error) }
        } header: {
            Text("Add an agent")
        } footer: {
            Text("Give the agent a name you'll recognise, such as Claude, ChatGPT or desk. You hear it before each message.")
        }
    }

    private func make() {
        isMaking = true
        problem = nil
        Task {
            defer { isMaking = false }
            do {
                let record = try await relay.make(name: name)
                name = ""
                madeID = record.id
                AccessibilityNotification.Announcement(String(localized: "Address made for \(record.name). Copy it and paste it into the agent.")).post()
            } catch {
                problem = error.localizedDescription
                AccessibilityNotification.Announcement(error.localizedDescription).post()
            }
        }
    }

    // MARK: - Notifications

    @ViewBuilder
    private var notificationsSection: some View {
        switch notifications {
        case .notDetermined:
            Section {
                Text("When an agent needs your permission and can't ask you by voice, a notification asks instead. Your iPhone will ask whether to allow them.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Allow notifications") {
                    Task {
                        _ = await AgentApprovalNotice.requestPermission()
                        await readNotificationSetting()
                    }
                }
            }
        case .denied:
            Section {
                OGStatusLabel("Notifications are off for Avenkin, so a request that can't be asked by voice waits on this screen.", kind: .warn)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        default:
            EmptyView()
        }
    }

    private func readNotificationSetting() async {
        notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    // MARK: - What the relay gets

    private var whatTheRelayGets: some View {
        Section {
            Text("An agent leaves its message at a relay on the internet, and this phone collects it from there.")
            Text("This phone sends the relay a key made for the address, proof of your subscription, the names of the tools the agent may use, one fixed word for why you can't be reached, and which messages were finished with and how each went.")
            Text("The relay sees an agent's message for the length of one request, then stores it sealed so that only this phone can open it. Your name for an agent is never sent.")
        } header: {
            Text("What goes to the relay")
        }
        .font(.footnote)
    }
}

/// One waiting request. The agent's words are text and nothing else.
private struct AgentRequestRow: View {
    let ask: AgentRelayAsk
    let respond: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(ask.addressName) wants:")
                    .font(.headline)
                Text(verbatim: ask.summary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Button { respond(true) } label: { Text("Allow") }
                .buttonStyle(.ogProminent)
                .accessibilityLabel(Text("Allow this request from \(ask.addressName)"))
            Button { respond(false) } label: { Text("Don't allow") }
                .buttonStyle(.ogQuiet)
                .accessibilityLabel(Text("Don't allow this request from \(ask.addressName)"))
        }
        .padding(.vertical, 4)
    }
}

private struct AgentAddressRow: View {
    let record: AgentRelayRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: record.name)
            if let standing = AgentRelayWording.standing(record.standing) {
                OGStatusLabel(standing, kind: .warn)
            }
            Text(verbatim: AgentRelayWording.lastMessageLine(record.lastMessageAt))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The address just made, shown until Done or until the screen is left.
private struct NewAgentAddressSection: View {
    let relay: AgentRelayCoordinator
    let record: AgentRelayRecord
    let done: () -> Void

    var body: some View {
        Section {
            // Read for this draw and kept nowhere.
            if let address = try? relay.addressToCopy(record.id) {
                Text(verbatim: address)
                    .font(.footnote.monospaced())
                    .privacySensitive()
                    .accessibilityLabel(Text("The address, ready to copy"))
            }
            CopyAgentAddressButton(relay: relay, id: record.id)
            Button("Done", action: done)
        } header: {
            Text("New address for \(record.name)")
        } footer: {
            Text("Paste it into the agent as a connector. Treat it like a password: anyone who has it can do what you let this agent do.")
        }
    }
}

/// Puts an address on the clipboard of this phone only, for two minutes.
struct CopyAgentAddressButton: View {
    let relay: AgentRelayCoordinator
    let id: UUID
    @State private var outcome: String?
    @State private var failed = false

    var body: some View {
        Button("Copy address", action: copy)
        if let outcome { OGStatusLabel(outcome, kind: failed ? .error : .ok) }
    }

    private func copy() {
        do {
            AgentAddressClipboard.put(try relay.addressToCopy(id))
            failed = false
            outcome = String(localized: "Copied. It stays on this phone's clipboard for two minutes.")
        } catch {
            failed = true
            outcome = error.localizedDescription
        }
        if let outcome { AccessibilityNotification.Announcement(outcome).post() }
    }
}

enum AgentAddressClipboard {
    static let lifetime: TimeInterval = 2 * AgentRelayLimits.minute

    /// Not shared to the wearer's other devices, and gone after `lifetime`.
    @MainActor
    static func put(_ address: String, on pasteboard: UIPasteboard = .general, now: Date = Date()) {
        pasteboard.setItems([[UTType.utf8PlainText.identifier: address]],
                            options: [.localOnly: true, .expirationDate: now.addingTimeInterval(lifetime)])
    }
}
