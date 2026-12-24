import Foundation

/// OpenAI has two live connections at two addresses, and the model id says which one it needs. A
/// saved model is always made to agree with itself, so a GPT-Live id can never be sent to the
/// realtime socket or the other way round.
extension RealtimeModelConfig {
    /// The lookup model to use, with the app's default where none was entered.
    var gptLiveBackendModel: String {
        let chosen = (backendModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return chosen.isEmpty ? GPTLiveSessionRequest.defaultBackendModel : chosen
    }

    /// The same model on the connection its id needs. Any other provider's is returned unchanged.
    func matchingOpenAIConnection() -> RealtimeModelConfig {
        guard providerID == "openai" else { return self }
        var matched = self
        if GPTLiveModel.isLiveSessionModel(model) {
            matched.profileID = RealtimeProtocolProfile.openAILiveV1.rawValue
            matched.endpoint = GPTLiveSessionRequest.endpoint
        } else if profile == .openAILiveV1 || endpoint == GPTLiveSessionRequest.endpoint {
            matched.profileID = RealtimeProtocolProfile.openAIRealtimeV1.rawValue
            matched.endpoint = RealtimeConnectionConfiguration.openAIEndpoint
        }
        return matched
    }

    /// What picking a protocol in the form does. For OpenAI the address and the model follow it.
    func choosingProtocol(_ profileID: String) -> RealtimeModelConfig {
        var changed = self
        changed.profileID = profileID
        guard providerID == "openai" else { return changed }
        let isLiveModel = GPTLiveModel.isLiveSessionModel(model)
        if changed.profile == .openAILiveV1 {
            if !isLiveModel { changed.model = GPTLiveModel.preferred }
        } else if isLiveModel {
            changed.model = OpenAIRealtimeModelRetirement.full
        }
        return changed.matchingOpenAIConnection()
    }

    /// The model as it should be saved, or why it can't be.
    func validatedForSaving(isOffered: Bool = GPTLiveConnection.isOffered) throws -> RealtimeModelConfig {
        let matched = matchingOpenAIConnection()
        try GPTLiveConnection.check(matched, isOffered: isOffered)
        _ = try matched.request()
        return matched
    }
}

extension Config {
    /// Whether the live model in use can run the presets that watch. Direct mode has no live model of
    /// its own, so there it is the one its next live conversation would use.
    static var liveModelTakesVideo: Bool {
        // The model is a Keychain read, and with the switch off it can't matter.
        guard GPTLiveConnection.isOffered else { return false }
        let mode: AppMode = appMode == .direct ? .openaiCompatibleRealtime : appMode
        return LiveWatchPolicy.takesVideo(realtimeModel(for: mode))
    }
}
