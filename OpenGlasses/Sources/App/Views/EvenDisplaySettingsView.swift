#if !AVENKIN_PHONE_ONLY
import SwiftUI

/// Which glasses show the HUD (Plan AH). The choice governs the display only: camera and audio keep
/// running on their own services, so Meta glasses for the camera and Even G2 glasses for the lens work
/// together, with Meta still the chosen family.
struct EvenDisplaySettingsView: View {
    @ObservedObject var appState: AppState
    @State private var choice = Config.glassesDisplayChoice

    var body: some View {
        Form {
            Section {
                Picker("HUD renders on", selection: $choice) {
                    ForEach(GlassesDisplayChoice.allCases, id: \.self) { choice in
                        Text(choice.displayName).tag(choice)
                    }
                }
                // Every choice in view: behind a menu, the one showing read as the only one.
                .pickerStyle(.inline)
                .labelsHidden()
                .onChange(of: choice) { oldValue, newValue in
                    if oldValue == .rokidRV101 {
                        if GlassesFamily.chosen == .rokid { Task { try? await RokidSession.shared.clear() } }
                        else { RokidSession.shared.disconnect() }
                    }
                    if oldValue == .evenG2 {
                        if GlassesFamily.chosen == .even { EvenSession.shared.takePageDown() }
                        else { EvenSession.shared.disconnect() }
                    }
                    Config.chooseGlassesDisplay(newValue)
                    if newValue == .none { Task { await appState.glassesDisplay.shutdown() } }
                }
            } footer: {
                Text("Which glasses show text in the lens. The camera and voice stay as they are, so Meta glasses can take the photos while Even G2 glasses show the text. The change applies from the next thing shown.")
            }

            if choice == .evenG2 {
                Section {
                    EvenConnectionRows()
                    EvenTextBrightnessRow()
                    NavigationLink {
                        EvenDiagnosticsView()
                    } label: {
                        Label("Glasses check", systemImage: "stethoscope")
                    }
                } header: {
                    Text("Even G2 glasses")
                }
            }

            if choice == .rokidRV101 {
                RokidGlassesSection(forCamera: GlassesFamily.chosen == .rokid)
            }
        }
        .navigationTitle("Display Backend")
        .ogFormStyle()
    }
}

#endif
