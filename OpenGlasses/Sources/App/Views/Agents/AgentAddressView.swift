import SwiftUI

/// Settings › Automation & Agents › Your agents › one agent (Plan OB P2, P2b).
struct AgentAddressView: View {
    @ObservedObject var relay: AgentRelayCoordinator
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var confirmsNewSignIn = false
    @State private var confirmsDeleting = false
    @State private var isSigningInAgain = false
    /// The name of the agent being deleted, to say it once it is gone.
    @State private var deletedName: String?

    private var record: AgentRelayRecord? { relay.records.first { $0.id == id } }

    var body: some View {
        List {
            if let record {
                if let problem {
                    Section { OGStatusLabel(problem, kind: .error) }
                }
                state(record)
                if !record.signedIn, record.standing != .gone { AgentSignInSections(relay: relay, record: record) }
                manage(record)
                tools(record)
                reasons(record)
                remove
            } else {
                Text("That agent is no longer connected.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(Text(verbatim: record?.name ?? ""))
        .ogFormStyle()
        .watchesSignIn(of: id, on: relay)
        .alert("Rename agent", isPresented: $isRenaming) {
            TextField("Agent's name", text: $newName)
            Button("Save", action: rename)
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Sign this agent in again?", isPresented: $confirmsNewSignIn, titleVisibility: .visible) {
            Button("Sign in again", role: .destructive, action: signInAgain)
        } message: {
            Text("The agent stops until it signs in again with a new code. What it may do, its activity and messages waiting for you stay.")
        }
        .confirmationDialog("Delete this agent?", isPresented: $confirmsDeleting, titleVisibility: .visible) {
            Button("Delete agent", role: .destructive, action: delete)
        } message: {
            Text("It can't reach you any more, and messages still waiting for you are lost. Agent activity keeps what it already sent.")
        }
        .onChange(of: record == nil) { _, isGone in
            guard isGone, let deletedName else { return }
            AccessibilityNotification.Announcement(String(localized: "\(deletedName) deleted", comment: "An agent was deleted. The value is its name.")).post()
            dismiss()
        }
    }

    // MARK: - Sections

    private func state(_ record: AgentRelayRecord) -> some View {
        Section {
            if let detail = AgentRelayWording.standingDetail(record.standing) {
                OGStatusLabel(detail, kind: .warn)
            }
            if record.standing != .gone { AgentSignInStatus(record: record) }
            LabeledContent("Last message", value: AgentRelayWording.lastMessage(record.lastMessageAt))
            LabeledContent("Last check-in", value: AgentRelayWording.lastCheckIn(record.lastCheckIn))
            if record.droppedCount > 0 {
                LabeledContent("Messages dropped", value: record.droppedCount.formatted())
            }
        } footer: {
            if record.droppedCount > 0 {
                Text("The relay keeps \(AgentRelayLimits.maxWaitingMessages) waiting messages and drops the oldest beyond that.")
            }
        }
    }

    private func manage(_ record: AgentRelayRecord) -> some View {
        Section {
            Button("Rename agent") {
                newName = record.name
                isRenaming = true
            }
            if record.signedIn, record.standing != .gone {
                Button {
                    confirmsNewSignIn = true
                } label: {
                    if isSigningInAgain { Text("Making a new code…") } else { Text("Sign in again") }
                }
                .disabled(isSigningInAgain)
            }
        } footer: {
            if record.signedIn, record.standing != .gone {
                Text("Sign in again if the agent lost its connection, or if you didn't sign it in yourself.")
            }
        }
    }

    private func tools(_ record: AgentRelayRecord) -> some View {
        Section {
            ForEach(AgentRelayWording.settableTools.map(AgentToolChoice.init)) { choice in
                AgentToolPicker(tool: choice.tool, grant: record.grant) { level in
                    attempt { try relay.setLevel(level, for: choice.tool, on: id) }
                }
            }
        } header: {
            Text("What it may do")
        } footer: {
            Text("Ask first: you say yes or no every time. Always: it goes ahead without asking. Never: the agent can't do it.")
            if record.grant.level(for: .seePicture) != .never {
                Text("To send a picture, say \"send this to \(record.name)\". You're asked before each one. An agent that was already connected may have to reconnect before it can look.")
            }
        }
    }

    private func reasons(_ record: AgentRelayRecord) -> some View {
        Section {
            Toggle("Tell the agent why you can't be reached", isOn: Binding(
                get: { record.tellsReasons },
                set: { on in attempt { try relay.setTellsReasons(on, for: id) } }))
        } footer: {
            Text("It can hear that it's your quiet hours, your glasses are off, your phone is locked, something needs a first run from you, or when your phone last checked in. Off, it only hears \"not now\".")
        }
    }

    private var remove: some View {
        Section {
            Button("Delete agent", role: .destructive) { confirmsDeleting = true }
        }
    }

    // MARK: - Doing it

    private func attempt(_ change: () throws -> Void) {
        do {
            try change()
            problem = nil
        } catch { show(error) }
    }

    private func show(_ error: Error) {
        problem = error.localizedDescription
        AccessibilityNotification.Announcement(error.localizedDescription).post()
    }

    private func rename() {
        attempt { try relay.rename(id, to: newName) }
    }

    private func signInAgain() {
        isSigningInAgain = true
        problem = nil
        Task {
            defer { isSigningInAgain = false }
            do {
                try await relay.signInAgain(id)
                AccessibilityNotification.Announcement(String(localized: "New code ready. The agent has to sign in again.")).post()
            } catch { show(error) }
        }
    }

    private func delete() {
        deletedName = record?.name
        Task {
            do { try await relay.delete(id) }
            catch {
                deletedName = nil
                show(error)
            }
        }
    }
}

private struct AgentToolChoice: Identifiable {
    let tool: AgentTool
    var id: String { tool.wireName }
}

private struct AgentToolPicker: View {
    let tool: AgentTool
    let grant: AgentGrant
    let choose: (AgentGrant.Level) -> Void

    private var note: String? { AgentRelayWording.firstRunNote(grant, for: tool) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Picker(selection: Binding(get: { AgentRelayWording.shownLevel(grant, for: tool) }, set: choose)) {
                ForEach(AgentRelayWording.levels(for: tool), id: \.rawValue) { level in
                    Text(verbatim: AgentRelayWording.label(for: level)).tag(level)
                }
            } label: {
                Text(verbatim: AgentRelayWording.words(for: tool) ?? "")
            }
            .accessibilityHint(Text(verbatim: note ?? ""))
            if let note {
                Text(verbatim: note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    // The picker's hint says it.
                    .accessibilityHidden(true)
            }
        }
    }
}
