import SwiftUI

/// Everything the wearer has said "always" to, and where to take it back.
struct AlwaysAllowedView: View {
    @ObservedObject var store = StandingApprovalStore.shared
    @State private var confirmsClear = false

    var body: some View {
        List {
            Section {
                if store.rules.isEmpty {
                    Text("Nothing yet. When you're asked to approve something, choose Always allow, or say “always”.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.rules) { rule in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: rule.title)
                            Text(rule.createdAt, format: .dateTime.day().month().year())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            store.remove(rule.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Ask again about \(rule.title)", comment: "Removes a permission. The value is what was allowed, such as: messages to Mom."))
                    }
                }
            } footer: {
                Text("These run without asking you. Locks, doors, garages and alarms always ask. So does anything that can't be undone, when the assistant has just read a web page, a message or something the camera saw.")
            }

            if !store.rules.isEmpty {
                Section {
                    Button("Ask About Everything Again", role: .destructive) { confirmsClear = true }
                }
            }
        }
        .navigationTitle("Always Allowed")
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .confirmationDialog("Ask about everything again?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Ask Again", role: .destructive) { store.deleteAll() }
        }
    }
}
