import Foundation

/// How hard a reasoning model thinks before it answers — the value a saved model carries in
/// `ModelConfig.reasoningEffort` (Plan GB P0). `nil` there is **Automatic**.
///
/// The raw values are OpenAI's `reasoning_effort` vocabulary (verified 2026-09-30 against the
/// provider's reasoning guide: "none, minimal, low, medium, high, xhigh", model-dependent). `max`
/// exists on a few models but is deliberately not offered: it is the one setting that can run a
/// voice turn for minutes.
enum ReasoningEffort: String, CaseIterable, Codable, Comparable {
    case none, minimal, low, medium, high, xhigh

    private var rank: Int {
        switch self {
        case .none: return 0
        case .minimal: return 1
        case .low: return 2
        case .medium: return 3
        case .high: return 4
        case .xhigh: return 5
        }
    }

    static func < (lhs: ReasoningEffort, rhs: ReasoningEffort) -> Bool { lhs.rank < rhs.rank }

    /// The editor's label for this level.
    var label: String {
        switch self {
        case .none: return String(localized: "None")
        case .minimal: return String(localized: "Minimal")
        case .low: return String(localized: "Low")
        case .medium: return String(localized: "Medium")
        case .high: return String(localized: "High")
        case .xhigh: return String(localized: "Extra high")
        }
    }
}

/// Which request shape a turn goes out in. The same model can take reasoning on one route and not
/// on another — that asymmetry is the whole reason this is a parameter and not a lookup.
enum ReasoningRoute: String, Equatable {
    /// OpenAI-style `/chat/completions`: OpenAI and every OpenAI-compatible provider.
    case chatCompletions
    /// The Responses API: the ChatGPT subscription backend, and (Plan GC) the OpenAI API tool turns
    /// `OpenAIRouteSelector` moves there — chosen per request by it, not by `route(for:)`.
    case responses
    case anthropicMessages
    case geminiREST
    case geminiLive
    case onDevice

    static func route(for provider: LLMProvider) -> ReasoningRoute {
        switch provider {
        case .anthropic: return .anthropicMessages
        case .chatgpt: return .responses
        case .gemini, .geminiVertex: return .geminiREST
        case .local, .appleOnDevice: return .onDevice
        case .openai, .groq, .deepseek, .mistral, .zai, .qwen, .minimax, .xai, .openrouter, .custom:
            return .chatCompletions
        }
    }
}

/// Plan GB P0 — the reasoning setting a turn actually sends, and why.
///
/// # The failure this prevents
///
/// Nothing ever sent `reasoning_effort` to OpenAI, so each model's server default applied — and on
/// `gpt-6-sol` that default is rejected over `/v1/chat/completions` whenever function tools are
/// attached ("Function tools with reasoning_effort are not supported … set reasoning_effort to
/// 'none'"). Tools are attached to every Direct-mode turn, and a 400 is terminal in the fallback
/// cascade, so the model could not answer at all.
///
/// # The rule
///
/// Reasoning is set per saved model (decided 2026-09-30). **Automatic** is the default:
/// - Chat Completions with tools → the model's lowest setting (`none` on the GPT-5.1+ and GPT-6
///   families). Reasoning tokens bill as output, and a voice tool turn wants speed.
/// - Chat Completions without tools, and the Responses route without tools → nothing sent: the
///   provider decides.
/// - Responses with tools on the API route (Plan GC) → the model's lowest setting, as on Chat
///   Completions; the ChatGPT subscription route still sends nothing.
/// - Gemini REST, a model that takes a thinking budget (2.x) → the existing bounded tool-turn
///   budget (`GeminiBudgetPolicy`, CO Item 2); nothing on a plain turn.
/// - Gemini REST, a model that takes a thinking level (3 and later, `GeminiThinkingStyle`) → `low`
///   on a tool turn and the model's lowest level on a plain one. These models think before every
///   answer and cannot switch it off, so each turn names its level and gets room for the answer.
/// An explicit level is honoured, except that a family which rejects reasoning with tools on Chat
/// Completions is clamped to `none` there, and a level the model does not take moves to the nearest
/// one it does. Plan GC: which *route* an OpenAI API turn takes — so whether the clamp applies at
/// all — is `OpenAIRouteSelector`'s decision; this type resolves the level for the route it is given.
/// Anthropic (Plan IE P3) takes `output_config.effort`, resolved against the model's request
/// contract: at Automatic a model that thinks before every answer is sent `low`, a model that does
/// not is sent nothing; an explicit level is sent as the nearest one the model takes; a model that
/// takes no effort setting is never sent one. Gemini Live stays at 0.
/// Groq's `openai/gpt-oss` models reason before every answer inside the same output cap, so they
/// follow the Anthropic rule: `low` at Automatic, the nearest accepted level when one is set
/// (`groqFamily`). Mistral 5 and Mistral Large 4 also reason before every answer and follow it too
/// (`mistralFamily`).
///
/// Pure and table-tested. `LLMService` resolves once per request and applies the result; the model
/// editor shows the same resolution with and without tools, so what the tester reads is what goes
/// over the wire.
enum ReasoningPolicy {

    /// What a known OpenAI reasoning family accepts.
    struct Family: Equatable {
        /// Settings the model takes, lowest first.
        let accepted: [ReasoningEffort]
        /// The server's default when nothing is sent.
        let providerDefault: ReasoningEffort
        /// Chat Completions takes function tools only at effort `none` (GPT-5.4 onwards, per the
        /// provider's migration guide: no tool calling there unless `reasoning_effort` is `none`).
        let chatToolsRequireNone: Bool
        /// Chat Completions takes no function tools at all for this model, at any effort
        /// (`gpt-6-astra`, `gpt-6.1-sol`). Tool turns can only go to the Responses API (Plan GC).
        let chatToolsUnavailable: Bool
        /// On Chat Completions this model can say one answer twice in different words, so Automatic
        /// takes tool turns to Responses instead (Plan KJ P1: a replay doubled 5 replies of 68 there
        /// and none of 57 on Responses, which points to the route without proving it). Set only for
        /// a family the replay was run on; an unmeasured family stays on Chat Completions.
        let chatDoublesReplies: Bool

        init(accepted: [ReasoningEffort], providerDefault: ReasoningEffort,
             chatToolsRequireNone: Bool = false, chatToolsUnavailable: Bool = false,
             chatDoublesReplies: Bool = false) {
            self.accepted = accepted
            self.providerDefault = providerDefault
            self.chatToolsRequireNone = chatToolsRequireNone
            self.chatToolsUnavailable = chatToolsUnavailable
            self.chatDoublesReplies = chatDoublesReplies
        }

        /// Chat Completions refuses function tools alongside any reasoning above `none` — either
        /// because tools need `none` there, or because the model takes no tools there at all.
        /// Kept for GB's call sites; Plan GC's route selector reads the two facts separately.
        var rejectsReasoningWithToolsOnChat: Bool { chatToolsRequireNone || chatToolsUnavailable }

        var lowest: ReasoningEffort { accepted.first ?? ReasoningEffort.none }

        /// `requested`, or the nearest accepted level to it (ties go down — cheaper).
        func nearestAccepted(_ requested: ReasoningEffort) -> ReasoningEffort {
            if accepted.contains(requested) { return requested }
            let lower = accepted.last { $0 < requested }
            let higher = accepted.first { $0 > requested }
            return lower ?? higher ?? requested
        }
    }

    /// The OpenAI reasoning family a model id belongs to, or nil for a model that does not reason
    /// (`gpt-4o`, `gpt-4.1`, `gpt-5-chat-latest`).
    ///
    /// Verified 2026-09-30 against the provider's reasoning guide, migration guide and per-model
    /// pages (Plan GC corrected GB's table, which marked only `gpt-6*` as refusing reasoning with
    /// tools on Chat Completions):
    /// - `gpt-6.1*`, `gpt-6-astra*`: `low`…`xhigh` only (`none` is a 400); no tools on Chat
    ///   Completions at all. `gpt-6.1-sol` defaults to `medium`; `gpt-6-astra`'s default is not
    ///   stated by the docs — `medium` is assumed, matching its siblings.
    /// - A later Astra (`gpt-6.3-astra`) is the same model line and keeps both rules. It was read
    ///   as an unknown 6.x and sent `none`, which it refused on Responses and again on the Chat
    ///   Completions retry, so it could not answer a tool turn at all (support report, build 858).
    ///   Astra is therefore matched by its name at any 6.x point release.
    /// - `gpt-6-sol`, `gpt-6-luna`, `gpt-5.6*`, `gpt-5.5*`: `none`…`xhigh`, default `medium`;
    ///   tools on Chat Completions only at `none`.
    /// - `gpt-5.4*`: the same, but defaults to `none`.
    /// - `gpt-5.1*`, `gpt-5.2*`: `none`…`xhigh`, default `none`; tools with reasoning are fine on
    ///   Chat Completions.
    /// - `gpt-5`, `gpt-5-mini`, `gpt-5-nano`: `minimal`…`high`, default `medium`.
    /// - `o1`, `o3`, `o4`: `low`…`high`, default `medium` (not stated for o3/o4-mini).
    /// The docs also list `max` on several models; it is deliberately not offered (see
    /// `ReasoningEffort`). Matching is by prefix, most specific first, so a dated snapshot
    /// (`gpt-5.5-2026-06-01`) resolves to its family.
    ///
    /// `refusesNone`: the provider refused `none` for this model earlier in the run
    /// (`ReasoningRejectionClassifier.isNoneRefusal`), whatever the table says. The model is then
    /// read as the table's two such families are: `none` is not offered, and Chat Completions,
    /// which takes tools only at `none`, takes no tools. This is what lets a model the table has
    /// not met yet answer on its second request instead of failing every tool turn.
    static func openAIFamily(model: String, refusesNone: Bool = false) -> Family? {
        let family = tabledOpenAIFamily(model: model)
        guard refusesNone else { return family }
        guard let family else {
            return Family(accepted: [.low, .medium, .high, .xhigh], providerDefault: .medium,
                          chatToolsUnavailable: true)
        }
        guard family.accepted.contains(ReasoningEffort.none) else { return family }
        return Family(accepted: family.accepted.filter { $0 != ReasoningEffort.none },
                      // A default of `none` cannot be this model's; send its lowest by name.
                      providerDefault: family.providerDefault == ReasoningEffort.none ? .medium : family.providerDefault,
                      chatToolsUnavailable: family.chatToolsUnavailable || family.chatToolsRequireNone,
                      chatDoublesReplies: family.chatDoublesReplies)
    }

    private static func tabledOpenAIFamily(model: String) -> Family? {
        let id = model.lowercased().trimmingCharacters(in: .whitespaces)
        let fullRange: [ReasoningEffort] = [.none, .low, .medium, .high, .xhigh]
        let noNone: [ReasoningEffort] = [.low, .medium, .high, .xhigh]
        // `gpt-6-astra`, `gpt-6.3-astra`, and a dated snapshot of either.
        let isAstra = id.hasPrefix("gpt-6") && id.contains("-astra")
        if id.hasPrefix("gpt-6.1") || isAstra {
            return Family(accepted: noNone, providerDefault: .medium, chatToolsUnavailable: true)
        }
        if id.hasPrefix("gpt-6") {
            // gpt-6-sol, gpt-6-luna (there is no bare `gpt-6` id; an unknown 6.x variant is
            // treated like sol, the conservative side: tools on Chat Completions only at `none`).
            // Only luna has been seen doubling its replies (Plan KJ); sol stays as it is.
            return Family(accepted: fullRange, providerDefault: .medium, chatToolsRequireNone: true,
                          chatDoublesReplies: id.hasPrefix("gpt-6-luna"))
        }
        if id.hasPrefix("gpt-5.4") {
            return Family(accepted: fullRange, providerDefault: .none, chatToolsRequireNone: true)
        }
        if id.hasPrefix("gpt-5.5") || id.hasPrefix("gpt-5.6") {
            return Family(accepted: fullRange, providerDefault: .medium, chatToolsRequireNone: true)
        }
        if id.hasPrefix("gpt-5.") {
            // gpt-5.1*, gpt-5.2* (and any other 5.x point release the table does not name).
            return Family(accepted: fullRange, providerDefault: .none)
        }
        if id.hasPrefix("gpt-5-chat") { return nil }
        if id.hasPrefix("gpt-5") {
            return Family(accepted: [.minimal, .low, .medium, .high], providerDefault: .medium)
        }
        if id.hasPrefix("o1") || id.hasPrefix("o3") || id.hasPrefix("o4") {
            return Family(accepted: [.low, .medium, .high], providerDefault: .medium)
        }
        return nil
    }

    struct Resolution: Equatable {

        /// What goes on the wire.
        enum Wire: Equatable {
            case omit
            /// Chat Completions: `reasoning_effort`.
            case reasoningEffort(ReasoningEffort)
            /// Responses: `reasoning.effort`.
            case responsesEffort(ReasoningEffort)
            /// Gemini REST: `thinkingConfig.thinkingBudget`, always paired with a raised output cap.
            case geminiThinkingBudget(Int)
            /// Gemini REST, Gemini 3 and later: `thinkingConfig.thinkingLevel`, always paired with
            /// headroom for the thinking on top of the answer's allowance. Only `minimal`…`high`.
            case geminiThinkingLevel(ReasoningEffort)
            /// Anthropic Messages: `output_config.effort`. Only ever `low`…`xhigh`.
            case anthropicEffort(ReasoningEffort)
        }

        /// What the model will actually do.
        enum Effective: Equatable {
            case level(ReasoningEffort)
            /// Nothing sent; the provider's default applies (nil when we don't know it).
            case providerDefault(ReasoningEffort?)
            /// The model has no reasoning setting at all.
            case notApplicable
        }

        enum Reason: String, Equatable {
            case asSet
            case adjustedToAccepted
            case chatToolsClamp
            case automaticToolTurn
            case automaticProviderDefault
            case automaticGeminiToolBudget
            case learnedRejection
            case notReasoningModel
            case automaticThinkingModel
            case noEffortSetting
            case unrecognisedModel
            case liveSessionOff
            case onDevice

            /// One plain line for the model editor.
            var explanation: String {
                switch self {
                case .asSet: return String(localized: "As set for this model.")
                case .adjustedToAccepted: return String(localized: "The nearest setting this model accepts.")
                case .chatToolsClamp: return String(localized: "Chat Completions doesn't allow reasoning with tools for this model.")
                case .automaticToolTurn: return String(localized: "Automatic uses this model's lowest setting when tools are attached, to keep answers quick.")
                case .automaticProviderDefault: return String(localized: "Automatic sends nothing, so the provider's default applies.")
                case .automaticGeminiToolBudget: return String(localized: "Automatic gives tool turns a small amount of thinking.")
                case .learnedRejection: return String(localized: "The provider refused reasoning with tools for this model earlier.")
                case .notReasoningModel: return String(localized: "This model has no reasoning setting.")
                case .automaticThinkingModel: return String(localized: "Automatic keeps a model that thinks before every answer at its lowest effort, to keep answers quick.")
                case .noEffortSetting: return String(localized: "This model doesn't take an effort setting, so nothing is sent.")
                case .unrecognisedModel: return String(localized: "The app doesn't know this model yet, so it sends no effort setting and the provider's default applies.")
                case .liveSessionOff: return String(localized: "Live voice sessions don't use reasoning.")
                case .onDevice: return String(localized: "On-device models don't have this setting.")
                }
            }
        }

        let wire: Wire
        let effective: Effective
        let reason: Reason
        /// The least a reasoning turn's output cap is raised to (`outputCap(base:)`).
        let outputFloor: Int

        init(wire: Wire, effective: Effective, reason: Reason,
             outputFloor: Int = ReasoningPolicy.reasoningOutputFloor) {
            self.wire = wire
            self.effective = effective
            self.reason = reason
            self.outputFloor = outputFloor
        }

        /// The level an OpenAI-shaped request names (`reasoning_effort`, `reasoning.effort`), or
        /// nil when it names none.
        var sentEffort: ReasoningEffort? {
            switch wire {
            case .reasoningEffort(let level), .responsesEffort(let level): return level
            case .omit, .geminiThinkingBudget, .geminiThinkingLevel, .anthropicEffort: return nil
            }
        }

        /// Content-free token for the trace and the privacy log: `none`, `medium`, `default`,
        /// `default-medium`, `na`.
        var token: String {
            switch effective {
            case .level(let level): return level.rawValue
            case .providerDefault(let level?): return "default-\(level.rawValue)"
            case .providerDefault(nil): return "default"
            case .notApplicable: return "na"
            }
        }

        /// The editor's readout: "None", "Medium (provider default)", "Not applicable".
        var displayValue: String {
            switch effective {
            case .level(let level): return level.label
            case .providerDefault(let level?): return String(localized: "\(level.label) (provider default)")
            case .providerDefault(nil): return String(localized: "Provider default")
            case .notApplicable: return String(localized: "Not applicable")
            }
        }

        /// Whether reasoning tokens will be drawn from the output allowance.
        var reasonsAboveNone: Bool {
            switch effective {
            case .level(let level): return level > .none
            case .providerDefault(let level?): return level > .none
            case .providerDefault(nil), .notApplicable: return false
            }
        }

        /// CO Item 2 — a reasoning budget always comes with room for the answer. When the model
        /// will reason, the output cap is raised to at least `outputFloor`; otherwise reasoning
        /// spends the 1024-token tool-turn cap and the completion comes back empty.
        func outputCap(base: Int) -> Int {
            reasonsAboveNone ? max(base, outputFloor) : base
        }

        /// Merge this resolution into a Chat Completions, Responses or Anthropic Messages body.
        /// Gemini's budget is applied through `geminiGenerationConfig`, not here.
        func apply(to body: inout [String: Any]) {
            switch wire {
            case .omit, .geminiThinkingBudget, .geminiThinkingLevel: return
            case .reasoningEffort(let level): body["reasoning_effort"] = level.rawValue
            case .responsesEffort(let level): body["reasoning"] = ["effort": level.rawValue]
            case .anthropicEffort(let level): body["output_config"] = ["effort": level.rawValue]
            }
        }

        /// The Gemini REST allowance: a thinking level or an explicit budget, each with the
        /// answer's allowance on top of it, or `GeminiBudgetPolicy`'s shipped behaviour for
        /// Automatic on a model that takes a budget.
        func geminiBudget(includesTools: Bool, configuredMaxTokens: Int) -> GeminiBudgetPolicy.Budget {
            // A model that takes no thinking control is sent none — not even the tool turn's
            // shipped budget, which such a model refuses like a level.
            if effective == .notApplicable, case .omit = wire {
                return GeminiBudgetPolicy.budget(includesTools: false, configuredMaxTokens: configuredMaxTokens)
            }
            switch wire {
            case .geminiThinkingLevel(let level):
                return GeminiBudgetPolicy.budget(thinkingLevel: level, includesTools: includesTools,
                                                 configuredMaxTokens: configuredMaxTokens)
            case .geminiThinkingBudget(let budget):
                return GeminiBudgetPolicy.budget(thinkingBudget: budget, includesTools: includesTools,
                                                 configuredMaxTokens: configuredMaxTokens)
            case .omit, .reasoningEffort, .responsesEffort, .anthropicEffort:
                return GeminiBudgetPolicy.budget(includesTools: includesTools,
                                                 configuredMaxTokens: configuredMaxTokens)
            }
        }

        /// The Gemini REST `generationConfig` for `geminiBudget(includesTools:configuredMaxTokens:)`.
        func geminiGenerationConfig(includesTools: Bool, configuredMaxTokens: Int) -> [String: Any] {
            geminiBudget(includesTools: includesTools, configuredMaxTokens: configuredMaxTokens).generationConfig
        }

        /// The `generationConfig` for a one-shot Gemini request (a summary, a frame analysis,
        /// structured output), whose caller sized `maxTokens` for the answer alone. A model that
        /// takes a thinking level thinks before that answer inside the same cap, so it is sent
        /// its level with headroom on top. A model that takes a budget is left as it was: the cap
        /// and nothing else. Resolve with `ModelConfig.oneShotReasoningResolution`, so the level
        /// is the model's lowest whatever is saved.
        func geminiOneShotGenerationConfig(maxTokens: Int) -> [String: Any] {
            guard case .geminiThinkingLevel(let level) = wire else { return ["maxOutputTokens": maxTokens] }
            return GeminiBudgetPolicy.budget(thinkingLevel: level, includesTools: false,
                                             configuredMaxTokens: maxTokens).generationConfig
        }
    }

    /// Output-token floor for a turn that reasons (plan: "at least 4096").
    static let reasoningOutputFloor = 4_096

    /// The least a Groq `gpt-oss` turn at `low` is raised to. Smaller than the general floor on
    /// purpose: Groq's free tier allows 8K tokens a minute on these models (rate-limit page,
    /// 2026-10-10), and `low` is described as using "a small number of reasoning tokens".
    static let groqLowEffortOutputFloor = 2_048

    /// Gemini thinking budgets per level, for a model that takes a budget (2.x and ids
    /// `GeminiThinkingStyle` cannot place). Bounded at every level (CO Item 2): the largest is far
    /// under any Gemini model's output ceiling. A model that takes a level gets 0 here and is
    /// never sent a budget.
    static func geminiThinkingBudget(_ level: ReasoningEffort, model: String) -> Int {
        guard case .budget(let floor, let canDisable) = GeminiThinkingStyle.style(for: model) else { return 0 }
        let wanted: Int
        switch level {
        case .none: wanted = 0
        case .minimal: wanted = 128
        case .low: wanted = 512
        case .medium: wanted = 2_048
        case .high: wanted = 8_192
        case .xhigh: wanted = 16_384
        }
        // Pro models cannot switch thinking off (128 is their floor), and Flash-Lite takes nothing
        // between 0 and 512.
        if wanted == 0 { return canDisable ? 0 : floor }
        return max(wanted, floor)
    }

    /// The level a thinking budget amounts to, for the editor's readout.
    private static func geminiLevel(forBudget budget: Int) -> ReasoningEffort {
        switch budget {
        case ..<1: return .none
        case ..<512: return .minimal
        case ..<2_048: return .low
        case ..<8_192: return .medium
        case ..<16_384: return .high
        default: return .xhigh
        }
    }

    /// What a Groq-hosted reasoning model accepts, or nil for a model the app sends no effort to.
    ///
    /// Groq's reasoning guide, 2026-10-10: `reasoning_effort` on `openai/gpt-oss-20b` and
    /// `openai/gpt-oss-120b` takes `low`, `medium` and `high` only (`none` and `default` belong to
    /// its Qwen model, which `applyQwenReasoning` handles). The guide gives no default, so `medium`
    /// (the model's own) is assumed. The safeguard variant is a classifier and takes no effort.
    /// Whether `reasoning_effort: none` is a value this Chat Completions model can be sent: the
    /// answer `ReasoningRejectionClassifier`'s one retry depends on. Only the families known to
    /// refuse it say no.
    static func chatModelAcceptsNone(provider: LLMProvider, model: String) -> Bool {
        guard let family = alwaysReasoningFamily(provider: provider, model: model) else { return true }
        return family.accepted.contains(ReasoningEffort.none)
    }

    /// A Chat Completions model that reasons before every answer, inside the same output cap, and
    /// cannot have it switched off. Nil for every other model.
    static func alwaysReasoningFamily(provider: LLMProvider, model: String) -> Family? {
        switch provider {
        case .groq: return groqFamily(model: model)
        case .mistral: return mistralFamily(model: model)
        default: return nil
        }
    }

    /// What a Mistral model that always reasons accepts, or nil for the rest, which are sent only a
    /// level the wearer chose.
    ///
    /// Read 2027-01-01, not run against a live key. Large 4 takes `low`, `medium` and `high`,
    /// answers 400 to `none`, and uses `high` when nothing is sent (Mistral's reasoning guide).
    /// Mistral 5's levels are only on its model cards: low, high and max, `high` when nothing is
    /// sent. `max` is not a level this app offers. Exact IDs, as the model pages list them.
    static func mistralFamily(model: String) -> Family? {
        switch model.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "mistral-5-flash", "mistral-5-0-flash", "mistral-5-nano", "mistral-5-0-nano":
            return Family(accepted: [.low, .high], providerDefault: .high)
        case "mistral-large-4", "mistral-large-4-0":
            return Family(accepted: [.low, .medium, .high], providerDefault: .high)
        default:
            return nil
        }
    }

    static func groqFamily(model: String) -> Family? {
        let id = model.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard id == "openai/gpt-oss-120b" || id == "openai/gpt-oss-20b" else { return nil }
        return Family(accepted: [.low, .medium, .high], providerDefault: .medium)
    }

    /// Resolve the setting for one request.
    ///
    /// - Parameters:
    ///   - requested: the saved `ModelConfig.reasoningEffort` raw value; nil or unrecognised is
    ///     Automatic.
    ///   - learnedToolRejection: the provider already refused reasoning with tools for this model in
    ///     this app run (`ReasoningRejectionClassifier`), so it is treated as a rejecting family.
    ///   - learnedNoneRefusal: the provider already refused `none` for this model in this app
    ///     run, so `none` is never resolved for it (`openAIFamily(model:refusesNone:)`).
    static func resolve(provider: LLMProvider, model: String, route: ReasoningRoute,
                        toolsAttached: Bool, requested: String?,
                        learnedToolRejection: Bool = false,
                        learnedNoneRefusal: Bool = false) -> Resolution {
        let explicit = requested.flatMap(ReasoningEffort.init(rawValue:))
        switch route {
        case .onDevice:
            return Resolution(wire: .omit, effective: .notApplicable, reason: .onDevice)
        case .geminiLive:
            return Resolution(wire: .omit, effective: .level(.none), reason: .liveSessionOff)
        case .anthropicMessages:
            return resolveAnthropic(model: model, explicit: explicit)
        case .geminiREST:
            return resolveGemini(model: model, toolsAttached: toolsAttached, explicit: explicit)
        case .responses:
            let family = openAIFamily(model: model, refusesNone: learnedNoneRefusal)
            guard let explicit else {
                // Plan GC: on the API route a tool turn at Automatic reasons as little as the
                // model allows. Two kinds of model reach here at Automatic (`OpenAIRouteSelector`):
                // one that takes no tools on Chat Completions, where `low` is the cheapest it
                // answers at, and a family moved off Chat Completions for doubling its replies
                // (`chatDoublesReplies`), which stays at the `none` it had there.
                // The ChatGPT subscription route keeps its shipped behaviour (nothing sent).
                if toolsAttached, provider != .chatgpt, let family {
                    let lowest = family.lowest
                    let wire: Resolution.Wire = lowest == family.providerDefault ? .omit : .responsesEffort(lowest)
                    return Resolution(wire: wire, effective: .level(lowest), reason: .automaticToolTurn)
                }
                return Resolution(wire: .omit, effective: .providerDefault(family?.providerDefault),
                                  reason: .automaticProviderDefault)
            }
            let level = family?.nearestAccepted(explicit) ?? explicit
            return Resolution(wire: .responsesEffort(level), effective: .level(level),
                              reason: level == explicit ? .asSet : .adjustedToAccepted)
        case .chatCompletions:
            return resolveChat(provider: provider, model: model, toolsAttached: toolsAttached,
                               explicit: explicit, learnedToolRejection: learnedToolRejection,
                               learnedNoneRefusal: learnedNoneRefusal)
        }
    }

    /// The thinking a Gemini REST request carries, in the shape its model takes
    /// (`GeminiThinkingStyle`).
    ///
    /// A model that takes a budget keeps the shipped behaviour: at Automatic nothing is resolved
    /// here and `GeminiBudgetPolicy` bounds the tool turn; an explicit level becomes a token budget
    /// inside the model's range.
    ///
    /// A model that takes a level is always sent one, because it thinks before every answer and
    /// cannot switch that off:
    /// - Automatic with tools → `low`: the turn that picks among the tools and fills in their
    ///   arguments is the one a moment's deliberation helps.
    /// - Automatic without tools → the model's lowest level. A spoken reply wants the answer.
    /// - An explicit level → that level, or the nearest the model takes. `none` becomes the lowest
    ///   level, `xhigh` becomes `high`, and `minimal` becomes `low` on a model that refuses it.
    ///
    /// A model that takes no thinking control (a speech or embedding id) is sent nothing.
    private static func resolveGemini(model: String, toolsAttached: Bool, explicit: ReasoningEffort?) -> Resolution {
        switch GeminiThinkingStyle.style(for: model) {
        case .none:
            return Resolution(wire: .omit, effective: .notApplicable, reason: .noEffortSetting)
        case .budget:
            guard let explicit else {
                return toolsAttached
                    ? Resolution(wire: .omit, effective: .level(.low), reason: .automaticGeminiToolBudget)
                    : Resolution(wire: .omit, effective: .providerDefault(nil), reason: .automaticProviderDefault)
            }
            let budget = geminiThinkingBudget(explicit, model: model)
            let effective = geminiLevel(forBudget: budget)
            return Resolution(wire: .geminiThinkingBudget(budget), effective: .level(effective),
                              reason: effective == explicit ? .asSet : .adjustedToAccepted)
        case .level(let accepted, _):
            guard let explicit else {
                let level = toolsAttached
                    ? GeminiThinkingStyle.nearestLevel(.low, accepted: accepted)
                    : accepted.first ?? .low
                return Resolution(wire: .geminiThinkingLevel(level), effective: .level(level),
                                  reason: toolsAttached ? .automaticGeminiToolBudget : .automaticThinkingModel)
            }
            let level = GeminiThinkingStyle.nearestLevel(explicit, accepted: accepted)
            return Resolution(wire: .geminiThinkingLevel(level), effective: .level(level),
                              reason: level == explicit ? .asSet : .adjustedToAccepted)
        }
    }

    /// The effort an Anthropic request carries (Plan IE P3), from the model's request contract.
    ///
    /// Effort is the only control sent. `thinking: disabled`, a thinking budget and the
    /// between-tools switch are each refused by some current model, and none of them is needed:
    /// lowering effort is what every model that thinks by default accepts.
    ///
    /// - Automatic on a model that thinks by default → `low`. Left alone, such a model thinks at
    ///   its own default before almost every spoken reply; a voice turn wants the answer.
    /// - Automatic on a model that does not think unless asked → nothing sent.
    /// - An explicit level → that level, or the nearest the model takes. The app's `none` and
    ///   `minimal` have no Anthropic equivalent and become `low`; `max` is never chosen.
    /// - A model that takes no effort setting, or one the table does not know → nothing sent.
    private static func resolveAnthropic(model: String, explicit: ReasoningEffort?) -> Resolution {
        let contract = AnthropicModelContract.contract(for: model)
        // The levels this model takes, in the app's vocabulary. `max` has no case there on purpose.
        let accepted = contract.effortLevels.compactMap { ReasoningEffort(rawValue: $0.rawValue) }
        guard !accepted.isEmpty else {
            return Resolution(wire: .omit,
                              effective: contract.thinksByDefault ? .providerDefault(nil) : .notApplicable,
                              reason: contract.isKnownModel ? .noEffortSetting : .unrecognisedModel)
        }
        guard let explicit else {
            guard contract.thinksByDefault else {
                return Resolution(wire: .omit, effective: .providerDefault(nil), reason: .automaticProviderDefault)
            }
            let lowest = accepted[0]
            return Resolution(wire: .anthropicEffort(lowest), effective: .level(lowest),
                              reason: .automaticThinkingModel)
        }
        let level = Family(accepted: accepted, providerDefault: accepted[0]).nearestAccepted(explicit)
        return Resolution(wire: .anthropicEffort(level), effective: .level(level),
                          reason: level == explicit ? .asSet : .adjustedToAccepted)
    }

    private static func resolveChat(provider: LLMProvider, model: String, toolsAttached: Bool,
                                    explicit: ReasoningEffort?, learnedToolRejection: Bool,
                                    learnedNoneRefusal: Bool = false) -> Resolution {
        if let family = alwaysReasoningFamily(provider: provider, model: model) {
            // Reasoning counts toward `max_tokens` on these models and cannot be switched off, so
            // a turn that sends nothing reasons at the provider's default inside the tool turn's
            // 1024-token cap. Automatic sends the lowest effort; either way the cap is raised.
            let level = explicit.map(family.nearestAccepted) ?? family.lowest
            let reason: Resolution.Reason = explicit == nil ? .automaticThinkingModel
                : (level == explicit ? .asSet : .adjustedToAccepted)
            return Resolution(wire: .reasoningEffort(level), effective: .level(level), reason: reason,
                              outputFloor: provider == .groq && level == .low
                                  ? groqLowEffortOutputFloor : reasoningOutputFloor)
        }
        guard provider == .openai else {
            // Custom, OpenRouter, Mistral's other models, xAI and the rest: we cannot know what each
            // accepts, so only an explicit value is sent. A refusal is caught by the classifier's
            // one retry.
            guard let explicit else {
                return Resolution(wire: .omit, effective: .providerDefault(nil), reason: .automaticProviderDefault)
            }
            if toolsAttached && learnedToolRejection {
                return Resolution(wire: .reasoningEffort(.none), effective: .level(.none), reason: .learnedRejection)
            }
            return Resolution(wire: .reasoningEffort(explicit), effective: .level(explicit), reason: .asSet)
        }
        guard let family = openAIFamily(model: model, refusesNone: learnedNoneRefusal) else {
            // Sending `reasoning_effort` to a non-reasoning model is itself a 400.
            return Resolution(wire: .omit, effective: .notApplicable, reason: .notReasoningModel)
        }
        if toolsAttached {
            if family.rejectsReasoningWithToolsOnChat || learnedToolRejection {
                let reason: Resolution.Reason = family.rejectsReasoningWithToolsOnChat ? .chatToolsClamp : .learnedRejection
                return Resolution(wire: .reasoningEffort(.none), effective: .level(.none),
                                  reason: explicit == ReasoningEffort.none ? .asSet : reason)
            }
            guard let explicit else {
                let lowest = family.lowest
                // A model whose default already is its lowest gets nothing sent (open question 4).
                let wire: Resolution.Wire = lowest == family.providerDefault ? .omit : .reasoningEffort(lowest)
                return Resolution(wire: wire, effective: .level(lowest), reason: .automaticToolTurn)
            }
            let level = family.nearestAccepted(explicit)
            return Resolution(wire: .reasoningEffort(level), effective: .level(level),
                              reason: level == explicit ? .asSet : .adjustedToAccepted)
        }
        guard let explicit else {
            return Resolution(wire: .omit, effective: .providerDefault(family.providerDefault),
                              reason: .automaticProviderDefault)
        }
        let level = family.nearestAccepted(explicit)
        return Resolution(wire: .reasoningEffort(level), effective: .level(level),
                          reason: level == explicit ? .asSet : .adjustedToAccepted)
    }
}

/// Recognises the provider's "reasoning with function tools is not supported" 400, so a model
/// missing from `ReasoningPolicy`'s table gets one retry at `none` instead of dead-ending in the
/// fallback cascade (where a 400 is terminal). Pure: status and message in, verdict out.
enum ReasoningRejectionClassifier {
    static func isReasoningWithToolsRejection(status: Int, message: String?) -> Bool {
        guard status == 400, let text = message?.lowercased() else { return false }
        guard text.contains("reasoning_effort") || text.contains("reasoning effort") else { return false }
        return text.contains("tool") || text.contains("not supported")
    }

    /// The provider refused the value `none` itself: "Unsupported value: 'reasoning.effort' does
    /// not support 'none' with this model. Supported values are: 'low', …". The opposite of the
    /// refusal above, which asks for `none`, so it counts only when `none` is what was sent.
    /// Retrying it at `none`, on either endpoint, repeats the refusal; the model wants a level.
    /// `message` may be the whole error body, where the parameter's name is in `param`.
    static func isNoneRefusal(status: Int, message: String?, sentEffort: ReasoningEffort?) -> Bool {
        guard status == 400, sentEffort == ReasoningEffort.none, let text = message?.lowercased() else { return false }
        guard text.contains("reasoning.effort") || text.contains("reasoning_effort")
                || text.contains("reasoning effort") else { return false }
        return text.contains("none") && (text.contains("unsupported") || text.contains("not support"))
    }

    /// Whether a retry at `none` could change anything: it would not if `none` was already sent,
    /// or if the model does not take `none` at all (`acceptsNone`), where the retry would only
    /// replace the provider's real refusal with a second one about the retry's own value.
    static func shouldRetry(status: Int, message: String?, sentEffort: String?, acceptsNone: Bool = true) -> Bool {
        acceptsNone && isReasoningWithToolsRejection(status: status, message: message)
            && sentEffort != ReasoningEffort.none.rawValue
    }
}
