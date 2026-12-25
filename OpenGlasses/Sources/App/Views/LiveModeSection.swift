import SwiftUI

/// The live mode picker, in the model sheet and in Accessibility settings.
struct LiveModeSection: View {
    /// The key `Config.setActiveLiveAIModeId` writes, so the row follows a change made elsewhere.
    @AppStorage("activeLiveAIModeId") private var storedID = "standard"

    private var selectedID: String { LiveModeChoice.selected(storedID: storedID).id }

    var body: some View {
        Section {
            Picker("Live Mode", selection: Binding(get: { selectedID }, set: { choose($0) })) {
                ForEach(LiveModeChoice.listed(selectedID: selectedID)) { mode in
                    Text(verbatim: mode.displayName).tag(mode.id)
                }
            }
            .pickerStyle(.menu)
        } footer: {
            Text("Sets what the assistant does in a live conversation.")
        }
    }

    private func choose(_ id: String) {
        AppStateProvider.shared?.chooseLiveMode(id)
    }
}
