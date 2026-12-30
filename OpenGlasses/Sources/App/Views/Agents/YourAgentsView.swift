import SwiftUI
import UIKit
import UserNotifications

// Plan OB P2, P2b — the agents the wearer connected: the rows in Agentic Features, the list, and
// adding one. The decisions are in `AgentRelayCoordinator` and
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
    let wiring: AgentRelayWiring
    @State private var isOn: Bool

    init(feature: ExperimentalFeature, relay: AgentRelayCoordinator, wiring: AgentRelayWiring) {
        self.feature = feature
        self.relay = relay
        self.wiring = wiring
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
                    Text(verbatim: YourAgentsView.screenTitle)
                }
            }
            NavigationLink {
                AgentActivityView(log: relay.activity)
            } label: {
                Text("Agent activity")
            }
            NavigationLink {
                YourComputerView(store: wiring.computers, client: wiring.computerClient, push: wiring.computerPush)
            } label: {
                Text(verbatim: YourComputerView.screenTitle)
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
    static var screenTitle: String { BetaMark.name(String(localized: "Your agents")) }

    @ObservedObject var relay: AgentRelayCoordinator
    @State private var name = ""
    @State private var isMaking = false
    @State private var problem: String?
    /// The agent being signed in here: just added, or given a new code. Never the code itself.
    @State private var signingInID: UUID?
    @State private var checkInOutcome: String?
    @State private var notifications: UNAuthorizationStatus?

    var body: some View {
        List {
            requests
            agents
            if let signingIn { signIn(signingIn) }
            add
            if relay.availability.isAvailable {
                if !relay.records.isEmpty { notificationsSection }
                whatTheRelayGets
            }
        }
        .navigationTitle(Text(verbatim: Self.screenTitle))
        .ogFormStyle()
        .watchesSignIn(of: signingInID, on: relay)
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
                        AgentRow(record: record)
                    }
                    if record.standing != .gone, record.signInState(at: Date()) == .codeRanOut, record.id != signingInID {
                        NewAgentCodeButton(relay: relay, id: record.id, agentName: record.name) { signingInID = record.id }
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
                Text("Agents")
            }
        }
    }

    private func checkIn() async {
        checkInOutcome = nil
        let outcome = AgentRelayWording.outcome(of: await relay.checkInNow())
        checkInOutcome = outcome
        if let outcome { AccessibilityNotification.Announcement(outcome).post() }
    }

    // MARK: - Signing one in

    private var signingIn: AgentRelayRecord? {
        signingInID.flatMap { id in relay.records.first { $0.id == id } }
    }

    @ViewBuilder
    private func signIn(_ record: AgentRelayRecord) -> some View {
        Section {
            AgentSignInStatus(record: record)
            Button("Done") { signingInID = nil }
        } header: {
            Text(verbatim: record.name)
        }
        if !record.signedIn, record.standing != .gone { AgentSignInSections(relay: relay, record: record) }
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
                    if isMaking { Text("Adding the agent…") } else { Text("Add agent") }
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
                let added = try await relay.add(name: name).record
                name = ""
                signingInID = added.id
                AccessibilityNotification.Announcement(String(localized: "\(added.name) added. Sign it in with the one-time code.")).post()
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
            Text("This phone sends the relay an id, a key and a token made for each agent, proof of your subscription or team licence, the names of the tools the agent may use, one fixed word for why you can't be reached, and which messages were finished with and how each went.")
            Text("The relay sees an agent's message for the length of one request, then stores it sealed so that only this phone can open it. Your name for an agent is never sent.")
            Text("When you add an agent or sign one in again, this phone also sends the one-time code and a secret made for that agent. The relay sends back whether the agent has signed in and the name it calls itself.")
            Text("A picture you send an agent has its faces blurred and goes sealed, with what you said about it. The relay keeps the last one for up to a day, and opens it only while that agent is asking to see it. The agent's own service then has it.")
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

private struct AgentRow: View {
    let record: AgentRelayRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: record.name)
            if let standing = AgentRelayWording.standing(record.standing) {
                OGStatusLabel(standing, kind: .warn)
            }
            if record.standing != .gone { AgentSignInStatus(record: record) }
            Text(verbatim: AgentRelayWording.lastMessageLine(record.lastMessageAt))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Where an agent's sign-in stands, and what a signed-in agent calls itself.
struct AgentSignInStatus: View {
    let record: AgentRelayRecord

    var body: some View {
        let state = record.signInState(at: Date())
        VStack(alignment: .leading, spacing: 2) {
            switch state {
            case .connected: OGStatusLabel(AgentRelayWording.signIn(state), kind: .ok)
            case .waiting: OGStatusLabel(AgentRelayWording.signIn(state), kind: .warn, systemImage: "clock")
            case .codeRanOut, .signedOut: OGStatusLabel(AgentRelayWording.signIn(state), kind: .warn)
            }
            if let claim = AgentRelayWording.claim(record.claimedName) {
                Text(verbatim: claim)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
