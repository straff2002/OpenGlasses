import Foundation

/// A saved LLM model configuration.
struct ModelConfig: Codable, Identifiable, Equatable {
    var id: String  // UUID string
    var name: String  // User-facing label, e.g. "Claude Sonnet" or "GPT-4o"
    var provider: String  // LLMProvider rawValue
    var apiKey: String
    var model: String
    var baseURL: String
    /// Optional user override for whether this model accepts image input.
    /// When nil, the app falls back to provider/model-name heuristics.
    var supportsVision: Bool? = nil
    /// Per-model "small context": send a short spoken-style prompt and recent lines only — no
    /// tool list or full system prompt. A per-model choice because it exists for tight providers
    /// (Groq's 8k cap) and would cripple roomier ones. Optional so configs saved before the field
    /// existed decode as false. On-device providers ignore it — they always run the lean prompt.
    var smallContext: Bool? = nil
    /// Per-model reasoning effort (Plan GB P0): a `ReasoningEffort` raw value, or nil for
    /// **Automatic**. Saved with the model and reused on every job. Optional so configs saved before
    /// the field existed decode as Automatic. `ReasoningPolicy` decides what is actually sent.
    var reasoningEffort: String? = nil
    /// Catalog identity for an OpenAI-compatible chat template; old saved models decode as nil.
    var providerTemplateID: String? = nil

    /// Convenience to get the LLMProvider enum
    var llmProvider: LLMProvider {
        LLMProvider(rawValue: provider) ?? .custom
    }
    var providerDisplayName: String {
        guard let template = RealtimeProviderCatalog.chatTemplates.first(where: { $0.id == providerTemplateID }) else {
            return llmProvider.displayName
        }
        return String(localized: String.LocalizationValue(template.name))
    }

    /// Whether this model should receive image input when the app has an image available.
    var visionEnabled: Bool {
        // Apple's model answers for itself: a saved "off" was the editor's default from before it
        // could take pictures, and a saved "on" can't make an iOS 26 one see.
        if llmProvider == .appleOnDevice { return ApplePictureSupport.seesPictures }
        return supportsVision ?? Self.inferredSupportsVision(provider: llmProvider, model: model, baseURL: baseURL)
    }

    /// Whether turns to this model use the lean prompt. False for configs from before the field.
    var smallContextEnabled: Bool { smallContext ?? false }

    /// The saved reasoning level, or nil for Automatic (including an unrecognised saved value).
    var reasoningLevel: ReasoningEffort? { reasoningEffort.flatMap(ReasoningEffort.init(rawValue:)) }

    /// What `ReasoningPolicy` resolves for this model on its own route.
    func reasoningResolution(toolsAttached: Bool, learnedToolRejection: Bool = false) -> ReasoningPolicy.Resolution {
        ReasoningPolicy.resolve(provider: llmProvider, model: model,
                                route: ReasoningRoute.route(for: llmProvider),
                                toolsAttached: toolsAttached, requested: reasoningEffort,
                                learnedToolRejection: learnedToolRejection)
    }

    /// What a one-shot request carries (a summary, a frame analysis, structured output, the intent
    /// classifier): the Automatic resolution without tools, whatever level is saved. Those callers
    /// size their cap and their timeout, as short as five seconds, for a quick answer; a model
    /// saved at High for conversation would think its way past both.
    func oneShotReasoningResolution() -> ReasoningPolicy.Resolution {
        ReasoningPolicy.resolve(provider: llmProvider, model: model,
                                route: ReasoningRoute.route(for: llmProvider),
                                toolsAttached: false, requested: nil)
    }

    /// Plan GC: the OpenAI endpoint this model's requests go to and the reasoning they carry
    /// there. The model editor and the request builder read the same selection.
    func routeSelection(toolsAttached: Bool, learnedToolRejection: Bool = false,
                        learnedResponsesRejection: Bool = false,
                        learnedNoneRefusal: Bool = false,
                        providerSearch: Bool = false) -> OpenAIRouteSelector.Selection {
        OpenAIRouteSelector.select(provider: llmProvider, model: model, baseURL: baseURL,
                                   toolsAttached: toolsAttached, requested: reasoningEffort,
                                   learnedToolRejection: learnedToolRejection,
                                   learnedResponsesRejection: learnedResponsesRejection,
                                   learnedNoneRefusal: learnedNoneRefusal,
                                   providerSearch: providerSearch)
    }

    static func inferredSupportsVision(provider: LLMProvider, model: String, baseURL: String) -> Bool {
        switch provider {
        case .anthropic, .gemini, .geminiVertex, .openai:
            return true
        case .chatgpt:
            // Per model, from the signed-in account's own catalog (`ChatGPTImageInput`): yes only
            // when the catalog says the model takes images. No catalog yet is no, so a camera
            // button never sits in front of a model that can't use it. `ChatGPTVisionGate` is the
            // backstop at send time.
            return ChatGPTImageInput.accepts(model)
        case .groq:
            return groqVisionModels.contains(model.lowercased().trimmingCharacters(in: .whitespaces))
        case .local:
            return false
        case .appleOnDevice:
            return ApplePictureSupport.seesPictures
        case .deepseek:
            // V4.1-Flash (`deepseek-flash`) accepts images, and the legacy `deepseek-v4-flash` /
            // `deepseek-v4-flash-vision-exp` IDs route to it. `deepseek-v4-pro` is its own
            // text-only model, so it must not match.
            let lowerModel = model.lowercased()
            return lowerModel.contains("flash") || lowerModel.contains("vision")
        case .mistral:
            return mistralVisionModels.contains(model.lowercased().trimmingCharacters(in: .whitespaces))
        case .qwen:
            // The Coding Plan's four vision models, plus a dated snapshot of one of the three
            // `qwenN-plus` ones. "plus" and "max" are no signal: `qwen3-coder-plus` and
            // `qwen3-max-2026-01-23` are on the plan and take no images. The substrings keep
            // Alibaba's dedicated vision families working when this provider is pointed at the
            // general Model Studio endpoint instead of the Coding Plan.
            let lowerModel = model.lowercased().trimmingCharacters(in: .whitespaces)
            if qwenCodingPlanVisionModels.contains(lowerModel) { return true }
            if qwenCodingPlanVisionModels.contains(where: { $0.hasSuffix("-plus") && lowerModel.hasPrefix($0 + "-") }) {
                return true
            }
            return lowerModel.contains("vl") || lowerModel.contains("omni") || lowerModel.contains("qvq")
        case .xai:
            // Grok 4 family is multimodal; earlier Grok text models are not
            let lowerModel = model.lowercased()
            return lowerModel.contains("grok-4") || lowerModel.contains("vision")
        case .openrouter:
            // OpenRouter supports vision for many models
            let lowerModel = model.lowercased()
            return lowerModel.contains("claude") || lowerModel.contains("gpt-4") || lowerModel.contains("gemini") || lowerModel.contains("vision") || lowerModel.contains("llava") || lowerModel.contains("grok-4")
        case .zai, .minimax, .custom:
            let lowerModel = model.lowercased()
            let lowerBaseURL = baseURL.lowercased()

            // Z.ai's GLM-5.3 Flash models take images natively (vision guide, read 2026-10-30), and
            // MiniMax's M3 models accept `image_url` (models page and OpenAI-compatible API page,
            // read 2026-10-30). Exact names: the same families' other models are text-only.
            if provider == .zai, zaiVisionModels.contains(lowerModel.trimmingCharacters(in: .whitespaces)) {
                return true
            }
            if provider == .minimax, miniMaxVisionModels.contains(lowerModel.trimmingCharacters(in: .whitespaces)) {
                return true
            }

            let knownVisionHints = [
                "vision", "gpt-4", "gpt-4.1", "gpt-4o", "gpt-5", "o1", "o3",
                "claude-3", "claude-4", "sonnet", "opus",
                "gemini", "vl", "qwen-vl", "qwen2.5-vl", "qvq",
                "pixtral", "llava", "minicpm-v", "glm-4.1v",
                // The Grok 4 family is multimodal, on xAI itself and through OpenAI-compatible proxies.
                "grok-4"
            ]

            if knownVisionHints.contains(where: { lowerModel.contains($0) }) {
                return true
            }

            if lowerBaseURL.contains("openrouter.ai") {
                return knownVisionHints.contains(where: { lowerModel.contains($0) })
            }

            return false
        }
    }

    /// Mistral model IDs its docs mark as taking image input: the vision guide's list (Large 3,
    /// Medium 3.1, Small 3.2, Ministral 3 3B/8B/14B), plus Medium 3.5 and Small 4, which their
    /// model cards and announcements describe as multimodal, and Mistral 5 Nano and Flash (model
    /// pages, read 2027-01-01). Each ID is spelled exactly as a model
    /// card lists it, `-latest` aliases included. The dated names in the docs' page addresses
    /// (`mistral-medium-3-5-26-04`) are not API model IDs, so they are left out. An exact-match
    /// list, not a family substring: the same family names cover older text-only snapshots
    /// (`ministral-8b-2410`, `mistral-large-2411`), and Codestral, Devstral, OCR, Voxtral,
    /// moderation and embedding models don't take chat images at all. A model missing here can
    /// still be switched on per config.
    static let mistralVisionModels: Set<String> = [
        "mistral-5-flash", "mistral-5-0-flash", "mistral-5-nano", "mistral-5-0-nano",
        "mistral-large-2512", "mistral-large-latest",
        "mistral-medium-3-5", "mistral-medium-3", "mistral-medium-latest", "mistral-medium-2508",
        "mistral-small-2603", "mistral-small-latest", "mistral-small-2506",
        "ministral-3b-2512", "ministral-3b-latest",
        "ministral-8b-2512", "ministral-8b-latest",
        "ministral-14b-2512", "ministral-14b-latest",
    ]

    /// Z.ai model IDs its docs mark as taking image input (`glm-5.3-flashx` is not yet on the
    /// Coding Plan, the app's default endpoint, but takes images where it is served).
    static let zaiVisionModels: Set<String> = ["glm-5.3-flash", "glm-5.3-flashx"]

    /// Groq model IDs its vision guide lists for image input (read 2026-10-30): `qwen/qwen3.8-27b`,
    /// up to three images a request. It is a preview model; the owner chose it as Groq's Vision
    /// default anyway (2026-10-30). The guide's other entry is a limited preview not open to every
    /// key, so it is left out.
    static let groqVisionModels: Set<String> = ["qwen/qwen3.8-27b"]

    /// MiniMax model IDs its docs mark as taking image input.
    static let miniMaxVisionModels: Set<String> = ["minimax-m3", "minimax-m3.1-flash"]

    /// The Qwen Coding Plan models that take image input: the four its help page marks as vision
    /// (Alibaba Cloud Model Studio, last updated 2026-09-28, read 2026-10-10). The page says
    /// "Models not listed above are not supported", and nothing else on the plan accepts images,
    /// so `qwen3-coder-plus` and `qwen3-max-2026-01-23` stay text-only whatever "plus" or "max"
    /// suggests. An exact-match list; the gate also accepts a dated snapshot of a `qwenN-plus`
    /// entry. A model missing here can still be switched on per config (`supportsVision`).
    static let qwenCodingPlanVisionModels: Set<String> = [
        "qwen3.7-plus", "qwen3.6-plus", "qwen3.5-plus", "kimi-k2.5",
    ]

    /// Create a new config with defaults for a provider
    static func defaultConfig(for provider: LLMProvider) -> ModelConfig {
        ModelConfig(
            id: UUID().uuidString,
            name: provider.displayName,
            provider: provider.rawValue,
            apiKey: "",
            model: provider.defaultModel,
            baseURL: provider.defaultBaseURL
        )
    }
}
