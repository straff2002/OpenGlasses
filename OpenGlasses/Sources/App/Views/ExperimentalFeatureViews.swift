import SwiftUI

// Plan OI P1 — the Experimental section each settings area ends with, and the page that lists every
// one. Both draw `ExperimentalRows`, so a switch is the same switch in both places.

/// Draws `content` only where unfinished features may be seen: in a build that has them, and only
/// for someone who can reach Advanced (`ExperimentalFeaturePolicy.sectionsShown`).
struct ExperimentalOnly<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @ObservedObject private var adminGate = AdminGate.shared
    @AppStorage("simpleModeEnabled") private var simpleModeEnabled = false

    var body: some View {
        if ExperimentalFeaturePolicy.sectionsShown(included: ExperimentalFeaturePolicy.isIncluded,
                                                   simpleMode: simpleModeEnabled,
                                                   in: adminGate.settingsContext, on: .current) {
            content()
        }
    }
}

/// The last section of an area's screen: its unfinished features, under the one header that says so.
struct ExperimentalSection: View {
    @ObservedObject var appState: AppState
    let area: ExperimentalArea

    var body: some View {
        ExperimentalOnly {
            ExperimentalAreaOffered(area: area, relay: appState.agentRelay) {
                Section {
                    ExperimentalRows(appState: appState, area: area)
                } header: {
                    Text("Experimental")
                }
            }
        }
    }
}

extension ExperimentalFeature {
    /// `drawn(in:agentModeOn:ownAgentsShown:)` for this phone, now.
    @MainActor static func drawnNow(in area: ExperimentalArea) -> [ExperimentalFeature] {
        drawn(in: area, agentModeOn: Config.agentModeEnabled, ownAgentsShown: AgentRelayPlacement.current.showsSwitch)
    }
}

/// Draws an area's section only where it has something to show (`ExperimentalFeature.drawn`), so an
/// area with nothing has no header either.
struct ExperimentalAreaOffered<Content: View>: View {
    let area: ExperimentalArea
    /// Observed so the section comes and goes with a relay, without leaving the screen.
    @ObservedObject var relay: AgentRelayCoordinator
    @ViewBuilder let content: () -> Content

    var body: some View {
        if !ExperimentalFeature.drawnNow(in: area).isEmpty {
            content()
        }
    }
}

/// Advanced & Support › Advanced › Experimental Features: all of them, grouped by area.
struct ExperimentalFeaturesView: View {
    @ObservedObject var appState: AppState

    private var areas: [ExperimentalArea] {
        ExperimentalArea.allCases.filter { $0 != .glasses || GlassesSupportPolicy.isSupported }
    }

    var body: some View {
        Form {
            Section {
                Text("Each one is also at the end of the settings screen it belongs to.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(areas) { area in
                ExperimentalAreaOffered(area: area, relay: appState.agentRelay) {
                    Section {
                        ExperimentalRows(appState: appState, area: area)
                    } header: {
                        Text(verbatim: area.title)
                    }
                }
            }
        }
        .navigationTitle("Experimental Features")
        .ogFormStyle()
    }
}

/// One area's features. Ours come from the list; Meta's draw themselves, in their own build.
struct ExperimentalRows: View {
    @ObservedObject var appState: AppState
    let area: ExperimentalArea

    var body: some View {
        ForEach(ExperimentalFeature.drawnNow(in: area).filter { $0.metaFeature == nil }) { feature in
            switch feature {
            case .templeTaps:
                #if !AVENKIN_PHONE_ONLY
                templeTapsLink
                #else
                EmptyView()
                #endif
            case .ownCharacter:
                CharacterSettingsLink()
            case .localNetworkScan:
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: feature.title)
                    Text("On the form where you add or change a local model.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            case .ownAgents:
                OwnAgentsRows(feature: feature, relay: appState.agentRelay)
            case .readyMadeShortcuts:
                ShortcutCatalogueLink()
            default:
                ExperimentalFeatureToggle(appState: appState, feature: feature)
            }
        }
        #if DAT_EXPERIMENTAL
        if area == .glasses { DATExperimentalSettingsRows() }
        #endif
    }

    #if !AVENKIN_PHONE_ONLY
    private var templeTapsLink: some View {
        NavigationLink {
            TempleTapSettingsView(appState: appState)
        } label: {
            HStack {
                Text("Temple Taps")
                Spacer()
                Text(Config.mediaTriggerEnabled ? "On" : "Off")
                    .foregroundStyle(.secondary)
            }
        }
    }
    #endif
}

struct CharacterSettingsLink: View {
    @ObservedObject private var store = CharacterStore.shared

    var body: some View {
        NavigationLink {
            CharacterSettingsView()
        } label: {
            HStack {
                Text("Character")
                Spacer()
                Text(store.isOn ? "On" : "Off")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ExperimentalFeatureToggle: View {
    let appState: AppState
    let feature: ExperimentalFeature
    @State private var isOn: Bool

    init(appState: AppState, feature: ExperimentalFeature) {
        self.appState = appState
        self.feature = feature
        _isOn = State(initialValue: ExperimentalFeaturePolicy.isOn(feature))
    }

    var body: some View {
        InfoToggle(title: feature.title, isOn: Binding(get: { isOn }, set: set), info: feature.info)
            // The same switch is on the area's screen and on the page: read it again when shown.
            .onAppear { isOn = ExperimentalFeaturePolicy.isOn(feature) }
    }

    private func set(_ on: Bool) {
        isOn = on
        ExperimentalFeaturePolicy.setOn(feature, on)
        switch feature {
        // Read when listening starts, and at each claim, so do both again now.
        case .wakeSpeechGate: appState.restartWakeWordIfDirect()
        case .templePauseAfterTap: appState.mediaTrigger.refresh()
        // The live preset row and the Live Mode list follow these switches.
        case .openAIGPTLive, .unaskedOnOpenAIRealtime, .unaskedOnGeminiLive:
            NotificationCenter.default.post(name: .cloudServicesChanged, object: nil)
        default: break
        }
    }
}
