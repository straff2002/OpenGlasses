import SwiftUI

/// Which preset a live conversation starts with. The presets that watch are listed only while the
/// chosen live model takes video.
struct LivePresetPicker: View {
    @State private var selection = Config.activeLiveAIMode.id
    @State private var presets = LiveAIMode.builtIn

    var body: some View {
        Picker("Live preset", selection: $selection) {
            ForEach(presets) { preset in
                Label(ShippedNames.livePreset(preset), systemImage: preset.icon).tag(preset.id)
            }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: .cloudServicesChanged)) { _ in reload() }
        .onChange(of: selection) { _, id in
            // Showing Standard in place of a preset this model can't run must not forget the choice.
            guard id != Config.activeLiveAIMode.id else { return }
            Config.setActiveLiveAIModeId(id)
        }
    }

    private func reload() {
        presets = LiveWatchPolicy.offered(modelTakesVideo: Config.liveModelTakesVideo)
        selection = Config.activeLiveAIMode.id
    }
}
