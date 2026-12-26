import Foundation

extension LiveModeOffer.Engine {
    /// What a saved live model can do for a watch mode.
    init(model: RealtimeModelConfig?, gptLiveOffered: Bool = GPTLiveConnection.isOffered,
         switches: WatchEngineRoute.Switches = Config.watchRouteSwitches) {
        guard let model, let profile = model.profile else {
            self = .none
            return
        }
        if profile == .openAILiveV1 {
            // GPT-Live speaks by itself under its own watch block, and only a model that takes video.
            self = LiveWatchPolicy.takesVideo(model, isOffered: gptLiveOffered) ? Self(sees: true, drive: .engine) : .none
            return
        }
        let speaks = profile == .geminiLiveV1 && LiveModeOffer.geminiSpeaksByItself(
            model: model.model, chosenAtStart: model.id == RealtimeModelConfig.legacyGeminiID, switches: switches)
        self.init(capabilities: model.capabilities, speaksByItself: speaks,
                  canAskSilently: LiveModeOffer.asksSilently(profile, switches: switches))
    }
}

extension RealtimeModelConfig {
    /// The app's own Gemini Live entry, from before live models were saved one by one. Its model
    /// is picked from the account's list as each session starts.
    static let legacyGeminiID = "legacy-gemini"
}

extension Config {
    /// The live model in use. Direct mode has no live model of its own, so there it is the one its
    /// next live conversation would use.
    static var liveModelInUse: RealtimeModelConfig? {
        let mode: AppMode = appMode == .direct ? .openaiCompatibleRealtime : appMode
        return realtimeModel(for: mode)
    }

    /// The routes to an unasked line that are on for this phone (Plan OR P2).
    static var watchRouteSwitches: WatchEngineRoute.Switches {
        var on: Set<WatchEngineRoute> = []
        if ExperimentalFeaturePolicy.isOn(.unaskedOnOpenAIRealtime) { on.insert(.openAIRealtimeAsk) }
        if ExperimentalFeaturePolicy.isOn(.unaskedOnGeminiLive) { on.insert(.geminiProactiveVideo) }
        return WatchEngineRoute.Switches(on: on)
    }

    /// What the live model in use can do for a watch mode. Reads the model, which is a Keychain
    /// read, so callers ask only when a watch mode is in question.
    static var liveWatchEngine: LiveModeOffer.Engine { LiveModeOffer.Engine(model: liveModelInUse) }
}
