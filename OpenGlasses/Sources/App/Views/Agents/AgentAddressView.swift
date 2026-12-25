import SwiftUI

/// Settings › Agentic Features › Your agents › one agent (Plan OB P2).
struct AgentAddressView: View {
    @ObservedObject var relay: AgentRelayCoordinator
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var confirmsReplacing = false
    @State private var confirmsDeleting = false
    @State private var isReplacing = false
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
                address(record)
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
        .alert("Rename agent", isPresented: $isRenaming) {
            TextField("Agent's name", text: $newName)
            Button("Save", action: rename)
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Replace this address?", isPresented: $confirmsReplacing, titleVisibility: .visible) {
            Button("Replace address", role: .destructive, action: replace)
        } message: {
            Text("The old address stops working, and the agent needs the new one. Messages still waiting at the old address are lost. What the agent may do stays the same.")
        }
        .confirmationDialog("Delete this agent?", isPresented: $confirmsDeleting, titleVisibility: .visible) {
            Button("Delete agent", role: .destructive, action: delete)
        } message: {
            Text("Its address stops working, and messages still waiting there are lost. Agent activity keeps what it already sent.")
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

    private func address(_ record: AgentRelayRecord) -> some View {
        Section {
            Button("Rename agent") {
                newName = record.name
                isRenaming = true
            }
            CopyAgentAddressButton(relay: relay, id: id)
            Button {
                confirmsReplacing = true
            } label: {
                if isReplacing { Text("Replacing the address…") } else { Text("Replace address") }
            }
            .disabled(isReplacing)
        } footer: {
            Text("Treat the address like a password: anyone who has it can do what you let this agent do. Replace it if someone else may have seen it.")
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

    private func replace() {
        isReplacing = true
        problem = nil
        Task {
            defer { isReplacing = false }
            do {
                try await relay.rotate(id)
                AccessibilityNotification.Announcement(String(localized: "Address replaced. Copy the new one and paste it into the agent.")).post()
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
