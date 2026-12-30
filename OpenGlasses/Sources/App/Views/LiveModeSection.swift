import Combine
import SwiftUI

/// The live mode picker, in the model sheet and in Accessibility settings.
struct LiveModeSection: View {
    /// The key `Config.setActiveLiveAIModeId` writes, so the row follows a change made elsewhere.
    @AppStorage("activeLiveAIModeId") private var storedID = "standard"
    @StateObject private var live = LiveWatchEngineSource()

    private var selectedID: String { LiveModeChoice.selected(storedID: storedID, engine: live.engine).id }

    var body: some View {
        Section {
            Picker("Live Mode", selection: Binding(get: { selectedID }, set: { choose($0) })) {
                LiveModeOptions.rows(LiveModeChoice.listed(selectedID: selectedID,
                                                           from: LiveModeOffer.modes(engine: live.engine))) { mode in
                    Text(verbatim: mode.displayName)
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

/// The choices in a live mode picker. The modes that watch through the camera come last, under one
/// heading that carries "(Beta)", so no row repeats it.
enum LiveModeOptions {
    @ViewBuilder
    static func rows<Row: View>(_ modes: [LiveAIMode], @ViewBuilder row: @escaping (LiveAIMode) -> Row) -> some View {
        let watching = modes.filter { WatchMode(liveModeID: $0.id) != nil }
        ForEach(modes.filter { WatchMode(liveModeID: $0.id) == nil }) { mode in
            row(mode).tag(mode.id)
        }
        if !watching.isEmpty {
            Section {
                ForEach(watching) { mode in
                    row(mode).tag(mode.id)
                }
            } header: {
                Text(verbatim: watchHeading)
            }
        }
    }

    static var watchHeading: String {
        BetaMark.name(String(localized: "Live watch modes",
                             comment: "Heading over the live modes that watch through the camera: Observation, Audio Description, Find Something and Silent. Not Apple Watch."))
    }
}

/// What the live model in use can do for a watch mode, kept current as the model changes. An
/// object rather than view state, so the model is read when it changes and not on every draw.
@MainActor
private final class LiveWatchEngineSource: ObservableObject {
    @Published private(set) var engine = Config.liveWatchEngine
    private var changes: AnyCancellable?

    init() {
        // On the next turn of the run loop: a new model is made the active one just after it is saved.
        changes = NotificationCenter.default.publisher(for: .cloudServicesChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.engine = Config.liveWatchEngine } }
    }
}
