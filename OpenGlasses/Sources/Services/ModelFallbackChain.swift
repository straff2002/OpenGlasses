import Foundation

/// Pure model-cascade decision logic (BK P2b).
///
/// Today a turn is single-shot: `ModelRoutingPolicy` picks one model, `ConversationTurnRunner`
/// calls `send()` once, and any error — `promptTooLong`, a `429`/quota, an empty completion —
/// falls straight to the generic error line, throwing away the intent to fall over to another
/// model. This type supplies the two deterministic decisions a cascade needs:
///
///  1. **`classify(_:)`** — is a failure worth retrying on a *different* model, fatal to the whole
///     turn, or fatal only to *this* candidate (skip it, try the next)?
///  2. **`next(...)`** — given the ordered candidate list and what's already been tried, which
///     model to hop to, honouring capability filters (vision), the on-device background rule, and
///     the "bigger context window" requirement after an overflow.
///
/// No UIKit / no live services — deliberately headless-testable. The live driver
/// (`LLMService.sendMessageCascading`) wires these to real provider calls.
enum ModelFallbackChain {

    // MARK: - Candidate

    /// One model the cascade may hop to. Derived from a `ModelConfig` by `candidates(...)`.
    struct Candidate: Equatable {
        let id: String
        /// Provider is on-device MLX (`.local`) — must be skipped while the app is backgrounded
        /// (Metal work throws `.backgrounded`). ([[project_local_model_background]])
        let isLocalMLX: Bool
        /// Whether this model accepts image input (`ModelConfig.visionEnabled`).
        let supportsVision: Bool
        /// Effective prompt window in tokens. On-device models use their real (memory-safe)
        /// window; cloud models use a large sentinel so a local overflow always finds a bigger one.
        let contextTokens: Int
        /// Apple's own on-device model, which a photo turn tries after the cloud models.
        var isAppleOnDevice = false
    }

    /// Sentinel window for cloud models — far larger than any prompt we build, so `promptTooLong`
    /// on a local model always resolves to a cloud candidate.
    static let cloudContextTokens = 1_000_000

    // MARK: - Failure classification

    enum FailureClass: Equatable {
        /// Transient / model-specific — retry on the next eligible model (`429`, quota, timeout,
        /// empty completion, interrupted stream).
        case retryOtherModel
        /// The prompt overflowed this model — retry only on a model with a *bigger* window.
        case needsBiggerWindow
        /// Fatal for this candidate only (bad/expired key for this provider) — skip it, try next.
        case terminalForCandidate
        /// The selected model cannot analyze the attached image.
        case visionUnavailable
        /// Fatal for the whole turn — every model would fail identically (malformed request,
        /// invalid configuration) or the user cancelled. Don't cascade.
        case terminalForTurn
    }

    /// Classify a thrown error into a cascade decision.
    static func classify(_ error: Error) -> FailureClass {
        if error is CancellationError || error is CloudProcessingRefusal { return .terminalForTurn }
        // No rung of the fit came within this model's per-minute allowance (Plan KL P1). Nothing
        // was sent and nothing ran; another model, on another account, may take the turn whole.
        if error is PerMinuteFit.NothingFits { return .terminalForCandidate }
        // A tool that may have changed something had run when the attempt failed (Plan KL P2):
        // the hop that would have restarted the turn was refused, and the turn ends here.
        if error is HopAfterTools.TurnEnded { return .terminalForTurn }
        // The request would not fit this model's window. Before any tool has run nothing has
        // happened yet, so another model may take the turn from the start. After one has run the
        // turn ends — the rule every hop after a tool follows (`HopAfterTools`).
        if let capacity = error as? RequestContextBudget.CapacityError {
            return HopAfterTools.overflowClass(toolsRan: capacity.toolsRanThisTurn)
        }
        // ChatGPT already attempted bounded recovery below the tool dispatcher, and a provider
        // overflow may arrive after tools ran — the turn ends.
        if RequestContextBudget.isOverflow(error: error) {
            return .terminalForTurn
        }

        if let local = error as? LocalLLMError {
            switch local {
            case .promptTooLong: return .needsBiggerWindow
            case .backgrounded: return .retryOtherModel   // a cloud candidate can still run
            case .insufficientMemory: return .retryOtherModel   // cloud (or a smaller local model) still fits
            // The model is loaded and working; only this turn's photo is out of reach on it. A
            // cloud candidate has no such ceiling, so cascade rather than end the turn.
            case .insufficientMemoryForPhoto: return .retryOtherModel
            case .modelNotLoaded, .generationFailed, .alreadyGenerating, .alreadyDownloading:
                return .retryOtherModel
            }
        }

        if let llm = error as? LLMError {
            switch llm {
            case .missingAPIKey:
                // Per-candidate: a missing/expired credential (incl. refreshed-OAuth failure,
                // which surfaces here) kills only this provider — another may still work.
                return .terminalForCandidate
            case .noVisionModel:
                // Thrown only when no saved model can take the turn's picture.
                return .visionUnavailable
            case .onDeviceUnavailable:
                // This phone cannot run that model now; a cloud model still may.
                return .terminalForCandidate
            case .invalidConfiguration:
                return .terminalForTurn
            case .invalidResponse, .streamInterrupted:
                // Empty completion (P3) / mid-stream death — transient, try another model.
                return .retryOtherModel
            case .modelDeclined:
                // This model will not answer this (Plan IE P3). Asking it again changes nothing,
                // so the candidate is finished — but the turn is not: another model may answer.
                return .terminalForCandidate
            case .slowResponse:
                // The provider did not finish within its deadline.
                return .retryOtherModel
            case .outputTruncated:
                // The allowance went on thinking. A model that thinks less, or not at all, may
                // well fit the same answer.
                return .retryOtherModel
            case .contextOverflow(_, let toolsRan):
                // As `outputTruncated`: a model with a bigger window may well fit the turn — but
                // only from the start while nothing has run, the rule `CapacityError` follows
                // (`HopAfterTools`). Restarting a turn whose tool already ran elsewhere could repeat it.
                return HopAfterTools.overflowClass(toolsRan: toolsRan)
            case .apiError(_, let status, _, let rejection):
                // "Malformed — fails everywhere" stopped being true of every 400 once a request
                // one model accepts is one its successor refuses (Plan IE P0). A refusal that
                // names this model's contract or this credential ends the candidate; the next
                // one is sent a request built for it. A refusal of the request itself — its
                // messages, its tools, its length — is the same on every candidate and still
                // ends the turn, as does a 400 that could not be classified.
                if let rejection, rejection.reason.endsOnlyThisCandidate,
                   classifyStatus(status) == .terminalForTurn {
                    return .terminalForCandidate
                }
                return classifyStatus(status)
            }
        }

        // URLError timeouts / connectivity — transient, worth another model.
        if let url = error as? URLError {
            switch url.code {
            case .cancelled:
                return .terminalForTurn
            case .timedOut, .networkConnectionLost, .cannotConnectToHost,
                 .notConnectedToInternet, .dnsLookupFailed:
                return .retryOtherModel
            default:
                return .retryOtherModel
            }
        }

        // Unknown error — one more model is cheap; the attempt cap bounds it.
        return .retryOtherModel
    }

    private static func classifyStatus(_ status: Int) -> FailureClass {
        switch status {
        case 429, 402, 408:            return .retryOtherModel        // rate-limit / quota / timeout
        case 401, 403:                 return .terminalForCandidate   // auth — this provider only
        case 400, 422:                 return .terminalForTurn        // malformed — fails everywhere
        case 500...599:                return .retryOtherModel        // provider blip
        default:                       return .retryOtherModel
        }
    }

    // MARK: - Next candidate

    /// What the turn requires of any candidate it hops to.
    struct TurnNeeds: Equatable {
        /// The turn carries an image — text-only models can't serve it.
        let requiresVision: Bool
        /// The app is backgrounded — on-device MLX models can't run.
        let isBackgrounded: Bool
    }

    /// The next model to try after the current one failed, or `nil` when the chain is exhausted.
    /// - `failure` gates whether we cascade at all (`.terminalForTurn` ⇒ `nil`) and, for
    ///   `.needsBiggerWindow`, restricts to candidates with a larger window than `currentWindow`.
    /// - `tried` are ids already attempted this turn (never retried).
    static func next(
        candidates: [Candidate],
        tried: Set<String>,
        needs: TurnNeeds,
        failure: FailureClass,
        currentWindow: Int
    ) -> Candidate? {
        guard failure != .terminalForTurn else { return nil }
        return candidates.first { candidate in
            guard !tried.contains(candidate.id) else { return false }
            if needs.requiresVision && !candidate.supportsVision { return false }
            if needs.isBackgrounded && candidate.isLocalMLX { return false }
            if failure == .needsBiggerWindow && candidate.contextTokens <= currentWindow { return false }
            return true
        }
    }

    // MARK: - Fallbacks that cannot take the turn

    /// Why a saved fallback is left out of a turn's chain before it starts.
    enum Unusable: String, Equatable {
        /// Its address would be refused without anyone being asked: withdrawn, answered Not now,
        /// or nobody there to answer (`CloudProcessingConsent.refusesWithoutAsking`).
        case sharingNotAllowed
        /// An on-device model this phone cannot run now (Apple Intelligence not supported, off,
        /// or still downloading).
        case unavailableOnDevice
        /// A saved local model with no downloaded model to answer for it
        /// (`LocalModelSelection.modelForTurn`). Hopped to, it was announced, failed at once, and
        /// its failure was said in place of the lead's own (support report, build 858).
        case notDownloaded
    }

    /// The chain without the fallbacks that cannot take this turn. The lead stays whatever is
    /// said about it, so a lead that is refused or unavailable still says why itself.
    ///
    /// A refusal is terminal for the turn (`classify`), and the switch notice is said before the
    /// attempt; so a fallback the wearer declined used to be announced, then end the turn on the
    /// permission line, with no answer from anything (support report, build 737).
    static func droppingUnusableFallbacks(_ candidates: [Candidate], lead: String,
                                          unusable: (Candidate) -> Unusable?) -> (kept: [Candidate], skipped: [(Candidate, Unusable)]) {
        var kept: [Candidate] = []
        var skipped: [(Candidate, Unusable)] = []
        for candidate in candidates {
            if candidate.id != lead, let reason = unusable(candidate) {
                skipped.append((candidate, reason))
            } else {
                kept.append(candidate)
            }
        }
        return (kept, skipped)
    }

    // MARK: - Candidate list from Config

    /// Build the ordered cascade from the active model + a user-defined fallback order, de-duped.
    /// The active model leads (it's already been chosen for the turn); `fallbackOrder` ids follow
    /// in the user's cost/preference order; any remaining saved models trail so a cascade never
    /// dead-ends while an untried model exists. Unknown ids in `fallbackOrder` are ignored.
    ///
    /// No foreground-hop / app-Shortcut providers exist in the current provider set, so every saved
    /// model is a valid automatic candidate; if one is ever added it must be excluded here (it
    /// would break hands-free operation — see the plan's guardrails).
    ///
    /// A photo turn with a Vision model chosen (Plan KA P1, `Config.visionRoleModelId`) tries that
    /// model first and then today's order; it answers the photo turn itself. Without one, or with
    /// one that no longer sees photos, the order is exactly today's.
    static func candidates(
        activeId: String,
        saved: [ModelConfig],
        fallbackOrder: [String],
        requiresVision: Bool = false,
        visionModelId: String? = nil
    ) -> [Candidate] {
        let byId = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var orderedIds: [String] = []
        var seen = Set<String>()
        func push(_ id: String) {
            guard byId[id] != nil, !seen.contains(id) else { return }
            seen.insert(id); orderedIds.append(id)
        }
        push(activeId)
        fallbackOrder.forEach(push)
        saved.forEach { push($0.id) }
        let candidates = orderedIds.compactMap { byId[$0] }.map(candidate(from:))
        guard requiresVision else { return candidates }
        // Honor a capable selection first, then prefer cloud vision over automatic local
        // inference: Apple's model first, which is already on the phone, then a downloaded one.
        // Preserve the user's fallback order within each group.
        let selected = candidates.filter { $0.id == activeId }
        let fallbacks = candidates.filter { $0.id != activeId }
        let ordered = selected + fallbacks.filter { !$0.isLocalMLX && !$0.isAppleOnDevice }
            + fallbacks.filter(\.isAppleOnDevice) + fallbacks.filter(\.isLocalMLX)
        guard let visionModelId,
              let chosen = ordered.first(where: { $0.id == visionModelId && $0.supportsVision }) else {
            return ordered
        }
        return [chosen] + ordered.filter { $0.id != chosen.id }
    }

    /// Map a saved model to a cascade candidate.
    static func candidate(from config: ModelConfig) -> Candidate {
        let provider = config.llmProvider
        let isLocalMLX = provider == .local
        let window = isLocalMLX
            ? LocalModelBudget.contextWindow(for: config.model)
            : cloudContextTokens
        return Candidate(
            id: config.id,
            isLocalMLX: isLocalMLX,
            // A ChatGPT model sees only when its account's catalog says so, whatever the saved
            // override: the backend refuses images to a model that doesn't take them.
            supportsVision: config.visionEnabled
                && (provider != .chatgpt || ChatGPTImageInput.accepts(config.model)),
            contextTokens: window,
            isAppleOnDevice: provider == .appleOnDevice
        )
    }
}

extension ModelCascade {
    /// Why no candidate could even start the turn — a spoken reason, not a generic "no model".
    static func noEligibleCandidateMessage(candidates: [ModelFallbackChain.Candidate],
                                           needs: ModelFallbackChain.TurnNeeds) -> String {
        if candidates.isEmpty { return "No model configured" }
        if needs.isBackgrounded { return "On-device models can't run in the background — add a cloud model" }
        return "No model configured"
    }
}

/// Pure cascade driver (BK P2b): run one turn over an ordered candidate chain, hopping on a
/// retry-worthy failure until a model succeeds or the chain is exhausted. The `attempt` closure
/// runs the real provider call for a candidate; the driver owns only the retry/next/cap decisions,
/// so it's unit-tested headlessly with fakes.
enum ModelCascade {
    /// - Parameters:
    ///   - maxAttempts: hard cap on provider calls (bounds latency + token spend even on a long chain).
    ///   - isCancelled: re-checked between hops so a barge-in during one hop doesn't launch the next.
    ///   - beforeHop: asked once a hop has been decided on, before `onSwitch`, with the error the
    ///     attempt threw (Plan KL P2). Throwing ends the turn with what it throws instead of
    ///     hopping: the caller's ledger knows whether a tool that may have changed something has
    ///     run, which the error alone does not say (`HopAfterTools`).
    ///   - onSwitch: invoked once per hop, *before* the retry (the P2c narration seam), with the
    ///     error `from` threw — nil for the pre-attempt switch away from a lead that cannot see
    ///     the photo, which threw nothing (Plan KL: the notice reads it, the log records it).
    ///   - attempt: run the turn on this candidate; throws to trigger a hop.
    /// - Returns: the first successful response.
    /// - Throws: `CancellationError` on barge-in; otherwise the *last real* error when the chain is
    ///   exhausted, the attempt cap is hit, or the failure is terminal for the turn.
    static func run(
        candidates: [ModelFallbackChain.Candidate],
        needs: ModelFallbackChain.TurnNeeds,
        maxAttempts: Int,
        isCancelled: () -> Bool = { false },
        beforeHop: (_ error: Error) async throws -> Void = { _ in },
        onSwitch: (_ from: ModelFallbackChain.Candidate,
                   _ to: ModelFallbackChain.Candidate,
                   _ failure: ModelFallbackChain.FailureClass,
                   _ error: Error?) async -> Void = { _, _, _, _ in },
        attempt: (ModelFallbackChain.Candidate) async throws -> String
    ) async throws -> String {
        // The lead candidate has to meet the turn's needs like every hop after it. Taken as it
        // comes, a text-only active model on a photo turn "succeeds" by answering without the
        // picture, so the cascade never reaches the vision-capable model next in the chain.
        guard var current = ModelFallbackChain.next(
            candidates: candidates, tried: [], needs: needs,
            failure: .retryOtherModel, currentWindow: 0
        ) else {
            // Not a key: a phone with only a text model was told its credentials didn't work.
            if needs.requiresVision, !candidates.isEmpty { throw LLMError.noVisionModel }
            throw LLMError.missingAPIKey(noEligibleCandidateMessage(candidates: candidates, needs: needs))
        }
        // Initial capability filtering used to silently skip the selected model. Report
        // this switch too, so a ChatGPT photo routed to Claude names the model that sees it.
        if needs.requiresVision, let selected = candidates.first, selected.id != current.id {
            await onSwitch(selected, current, selected.supportsVision ? .retryOtherModel : .visionUnavailable, nil)
        }
        var tried = Set<String>()
        var attempts = 0
        while true {
            attempts += 1
            tried.insert(current.id)
            do {
                return try await attempt(current)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A barge-in between hops maps to cancellation (→ onCancelled), never a spoken error.
                if isCancelled() { throw CancellationError() }
                let failure = ModelFallbackChain.classify(error)
                guard failure != .terminalForTurn, attempts < maxAttempts else { throw error }
                guard let next = ModelFallbackChain.next(
                    candidates: candidates, tried: tried, needs: needs,
                    failure: failure, currentWindow: current.contextTokens
                ) else { throw error }
                try await beforeHop(error)
                await onSwitch(current, next, failure, error)
                current = next
            }
        }
    }
}
