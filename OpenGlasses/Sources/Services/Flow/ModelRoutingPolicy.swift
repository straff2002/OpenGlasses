import Foundation

/// How a classified turn should be routed to a model (Plan BG P2).
enum ModelTurnRoute: Equatable {
    /// Use the on-device agent model (fast path).
    case localAgent
    /// A cloud model is set as the agent: an ordinary turn on that model, with the same prompt,
    /// tool exposure, spend caps and fall-over as any other cloud turn.
    case cloudAgent(toId: String)
    /// Temporarily switch the active model to this tier-recommended model for the turn.
    case switchModel(toId: String)
    /// Keep the currently active model.
    case keepCurrent
    /// Plan GE: the conversation is on the phone without signal — this on-device model serves the
    /// turn, with no cloud attempt first.
    case phoneHandoff(toId: String)
}

/// Pure decision for how to route a classified turn to a model. Extracted from
/// `AppState.handleTranscription` so the branching — fast-tier agent model vs. auto-routing to a
/// tier-recommended model vs. keeping the current one — is unit-tested rather than buried in the
/// live voice path.
enum ModelRoutingPolicy {
    /// - Parameters:
    ///   - cloudAgentId: the configured agent model when it is a cloud model, nil when it is on-device.
    ///   - activeIsOnDevice: the selected model runs on this phone. A cloud agent then never takes the
    ///     turn: it would move the wearer's words off the phone with nothing said, whatever they
    ///     picked. Auto-routing still may; it is its own switch and names the model it moves to.
    ///   - localAgentEnabled: user opt-in for the on-device agent (off by default; that path can crash).
    ///   - tierModelId: id of the model recommended for this tier (`Config.modelForTier(...)?.id`), if any.
    ///   - activeModelId: the currently active model id.
    ///   - phoneModelId: Plan GE — the on-device model the offline handoff chose for this turn, or nil
    ///     when the conversation is on the cloud. Read first: without signal nothing else can run.
    static func decide(
        isFastTier: Bool,
        agentModeEnabled: Bool,
        agentModelDownloaded: Bool,
        cloudAgentId: String?,
        activeIsOnDevice: Bool,
        localAgentEnabled: Bool,
        isPhoto: Bool,
        autoRoutingEnabled: Bool,
        tierModelId: String?,
        activeModelId: String?,
        phoneModelId: String? = nil
    ) -> ModelTurnRoute {
        // Photos stay with the user's selection, including when auto-routing or offline
        // handoff would otherwise choose an agent or a different model.
        if isPhoto { return .keepCurrent }
        if let phoneModelId { return .phoneHandoff(toId: phoneModelId) }
        // Fast-tier queries go to the agent model when agentic mode is on and the model is ready.
        // The on-device MLX agent only runs when the user opted in (it can fatally crash); a cloud
        // agent model routes normally, unless the selected model runs on the phone. Photo turns
        // never use the agent (they need vision).
        if isFastTier, agentModeEnabled, agentModelDownloaded, !isPhoto {
            if let cloudAgentId {
                if !activeIsOnDevice { return .cloudAgent(toId: cloudAgentId) }
            } else if localAgentEnabled {
                return .localAgent
            }
        }
        // Otherwise temporarily switch to the tier-recommended model when auto-routing is on and it
        // differs from the active one.
        if autoRoutingEnabled, let tierModelId, tierModelId != activeModelId {
            return .switchModel(toId: tierModelId)
        }
        return .keepCurrent
    }
}
