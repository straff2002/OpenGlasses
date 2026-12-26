import Combine
import SwiftUI

/// Which preset a live conversation starts with. It draws nothing unless the live model in use can
/// run the presets that watch, so no other setup has the row.
struct LivePresetPicker: View {
    @StateObject private var choices = LivePresetChoices()

    var body: some View {
        if choices.takesVideo {
            Picker("Live preset", selection: Binding(get: { choices.selection }, set: { choices.choose($0) })) {
                ForEach(choices.offered) { preset in
                    Label(preset.displayName, systemImage: preset.icon).tag(preset.id)
                }
            }
        }
    }
}

/// What the row shows. An object rather than view state: a row that draws nothing never appears, so
/// it could not hear that it should.
@MainActor
private final class LivePresetChoices: ObservableObject {
    @Published private(set) var takesVideo = Config.liveModelTakesVideo
    @Published private(set) var offered = LiveModeOffer.modes(engine: Config.liveWatchEngine)
    @Published private(set) var selection = Config.activeLiveAIMode.id
    private var changes: AnyCancellable?

    init() {
        // On the next turn of the run loop: a new model is made the active one just after it is saved.
        changes = NotificationCenter.default.publisher(for: .cloudServicesChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.reload() } }
    }

    func choose(_ id: String) {
        Config.setActiveLiveAIModeId(id)
        reload()
    }

    private func reload() {
        takesVideo = Config.liveModelTakesVideo
        offered = LiveModeOffer.modes(engine: Config.liveWatchEngine)
        selection = Config.activeLiveAIMode.id
    }
}
