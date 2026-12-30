import SwiftUI

/// Settings for turn-by-turn walking navigation (Plan CA). The footers name only the surfaces a
/// turn really reaches (`WalkingTurnSurfaces`), so glasses-free use never reads as a lens promise.
struct NavigationSettingsView: View {
    @ObservedObject var glassesDisplay: GlassesDisplayService
    @State private var units = Config.navigationUnits
    @State private var voiceCues = Config.navigationVoiceCues
    @State private var directionSounds = Config.navigationDirectionSounds

    private var turnSurfaces: WalkingTurnSurfaces {
        #if AVENKIN_PHONE_ONLY
        let inLens = false
        #else
        let inLens = Config.glassesDisplayEnabled && glassesDisplay.hasDisplayCapability
        #endif
        return WalkingTurnSurfaces(voiceCues: voiceCues, inLens: inLens)
    }

    var body: some View {
        Form {
            Section {
                Picker("Units", selection: $units) {
                    ForEach(NavigationUnits.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .onChange(of: units) { _, newValue in
                    Config.navigationUnits = newValue
                }
                Toggle("Voice Cues", isOn: $voiceCues)
                    .onChange(of: voiceCues) { _, newValue in
                        Config.navigationVoiceCues = newValue
                    }
            } footer: {
                Text(turnSurfaces.footer)
            }

            Section {
                Toggle(BetaMark.name(String(localized: "Direction Sounds")), isOn: $directionSounds)
                    .onChange(of: directionSounds) { _, newValue in
                        Config.navigationDirectionSounds = newValue
                    }
            } footer: {
                Text("As you walk a route, a short sound shows which way it goes. One note: straight on. Two falling notes: left. Two rising notes: right. Three low notes: behind you. It follows the way you\u{2019}re walking, not the way you\u{2019}re facing. No sound means it can\u{2019}t tell, for example when you stand still. It doesn\u{2019}t know about traffic, crossings or anything in your way.")
            }

            Section {
                if Config.recentDestinations.isEmpty {
                    Text("No recent destinations yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Config.recentDestinations, id: \.self) { name in
                        Text(name)
                    }
                    Button("Clear Recents", role: .destructive) {
                        Config.recentDestinations = []
                    }
                }
            } header: {
                Text("Recent Destinations")
            } footer: {
                if let recentsFooter = turnSurfaces.recentsFooter {
                    Text(recentsFooter)
                }
            }
        }
        .navigationTitle("Navigation")
        .onAppear { glassesDisplay.deviceSupportsDisplay() }
        .ogFormStyle()
    }
}
