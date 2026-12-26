import Foundation

extension LiveModeOffer.Engine {
    /// What a saved live model can do for a watch mode.
    init(model: RealtimeModelConfig?, gptLiveOffered: Bool = GPTLiveConnection.isOffered) {
        guard let model, let profile = model.profile else {
            self = .none
            return
        }
        if profile == .openAILiveV1 {
            // GPT-Live speaks by itself under its own watch block, and only a model that takes video.
            self = LiveWatchPolicy.takesVideo(model, isOffered: gptLiveOffered) ? Self(sees: true, drive: .engine) : .none
            return
        }
        self.init(capabilities: model.capabilities, speaksByItself: false,
                  canAskSilently: LiveModeOffer.asksSilently(profile))
    }
}

extension Config {
    /// The live model in use. Direct mode has no live model of its own, so there it is the one its
    /// next live conversation would use.
    static var liveModelInUse: RealtimeModelConfig? {
        let mode: AppMode = appMode == .direct ? .openaiCompatibleRealtime : appMode
        return realtimeModel(for: mode)
    }

    /// What the live model in use can do for a watch mode. Reads the model, which is a Keychain
    /// read, so callers ask only when a watch mode is in question.
    static var liveWatchEngine: LiveModeOffer.Engine { LiveModeOffer.Engine(model: liveModelInUse) }
}
