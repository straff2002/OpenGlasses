import SwiftUI

/// Settings › Automation & Agents › Agent activity (Plan OB P2): what each agent sent, and what came of
/// it. The agents' words are text to read, never a link or a button.
struct AgentActivityView: View {
    @ObservedObject var log: AgentActivityLog
    @State private var confirmsClearing = false

    var body: some View {
        List {
            if log.entries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nothing from your agents yet")
                        .font(.headline)
                    Text("Everything an agent sends you will be listed here: what it wanted to do, what it sent, and whether it was allowed.")
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else {
                ForEach(log.days()) { day in
                    Section {
                        ForEach(day.entries) { AgentActivityRow(entry: $0) }
                    } header: {
                        Text(verbatim: AgentRelayWording.dayName(day))
                    }
                }
                Section {
                    Button("Clear agent activity", role: .destructive) { confirmsClearing = true }
                } footer: {
                    Text("Kept on this phone only, for 14 days and up to 100 entries for each agent.")
                }
            }
        }
        .navigationTitle("Agent activity")
        .ogFormStyle()
        .confirmationDialog("Clear agent activity?", isPresented: $confirmsClearing, titleVisibility: .visible) {
            Button("Clear agent activity", role: .destructive) {
                log.deleteAll()
                AccessibilityNotification.Announcement(String(localized: "Agent activity cleared")).post()
            }
        } message: {
            Text("This removes the list. Notes and reminders the agents added are kept.")
        }
    }
}

private struct AgentActivityRow: View {
    let entry: AgentActivityEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.addressName)
                    .font(.headline)
                if let tool = AgentRelayWording.tool(of: entry) {
                    Text(verbatim: tool)
                        .font(.subheadline)
                }
                Text(verbatim: AgentRelayWording.decisionLine(of: entry))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if let input = entry.input, !input.isEmpty {
                Text(verbatim: input)
                    .textSelection(.enabled)
            }
            if let result = entry.result {
                Text(verbatim: result.label)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 2)
    }
}
