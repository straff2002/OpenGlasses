import XCTest
@testable import OpenGlasses

/// Pure-logic coverage for the Custom / self-hosted-local-server plumbing:
/// the models-endpoint URL derivation and the vision inference heuristic.
/// Network I/O is deliberately untested — the string logic is the bug surface.
final class ModelFetcherTests: XCTestCase {

    // MARK: - modelsEndpoint(from:)

    func testModelsEndpointFromChatCompletionsURL() {
        // …/v1/chat/completions → …/v1/models (the OpenAI-style base URL the app stores)
        XCTAssertEqual(
            ModelFetcher.modelsEndpoint(from: "https://api.openai.com/v1/chat/completions"),
            "https://api.openai.com/v1/models"
        )
    }

    func testModelsEndpointFromV1Suffix() {
        // …/v1 → …/v1/models (the typical Ollama / LM Studio base, e.g. http://host.local:11434/v1)
        XCTAssertEqual(
            ModelFetcher.modelsEndpoint(from: "http://my-mac.local:11434/v1"),
            "http://my-mac.local:11434/v1/models"
        )
    }

    func testModelsEndpointFromBareHost() {
        // Bare host → /models
        XCTAssertEqual(
            ModelFetcher.modelsEndpoint(from: "http://my-mac.local:11434"),
            "http://my-mac.local:11434/models"
        )
    }

    func testModelsEndpointTrimsTrailingSlashOnBareHost() {
        XCTAssertEqual(
            ModelFetcher.modelsEndpoint(from: "http://my-mac.local:11434/"),
            "http://my-mac.local:11434/models"
        )
    }

    func testModelsEndpointPrefersLastV1Segment() {
        // The `.backwards` search anchors on the final /v1/ occurrence.
        XCTAssertEqual(
            ModelFetcher.modelsEndpoint(from: "https://proxy.example.com/v1/openai/v1/chat/completions"),
            "https://proxy.example.com/v1/openai/v1/models"
        )
    }

    // MARK: - ChatGPT account catalog

    func testParsesDocumentedAppServerModelListShape() throws {
        let json = #"""
        {
          "data": [
            {
              "id": "gpt-5.6-sol",
              "displayName": "GPT-5.6-Sol",
              "hidden": false,
              "isDefault": true,
              "inputModalities": ["text", "image"]
            },
            { "id": "hidden-model", "displayName": "Hidden", "hidden": true }
          ]
        }
        """#
        let models = ModelFetcher.parseChatGPTModels(Data(json.utf8))

        XCTAssertEqual(models.map(\.id), ["gpt-5.6-sol"])
        XCTAssertEqual(models.first?.name, "GPT-5.6-Sol")
        XCTAssertEqual(models.first?.isDefault, true)
        XCTAssertEqual(models.first?.inputModalities, ["text", "image"])
    }

    func testParsesSnakeCaseAccountCatalogAndDeduplicates() {
        let json = #"""
        {
          "models": [
            {
              "slug": "gpt-5.6-terra",
              "display_name": "GPT-5.6-Terra",
              "is_default": true,
              "input_modalities": ["text", "image"]
            },
            { "model": "gpt-5.6-terra", "display_name": "Duplicate" },
            { "model": "gpt-5.6-luna" }
          ]
        }
        """#
        let models = ModelFetcher.parseChatGPTModels(Data(json.utf8))

        XCTAssertEqual(models.map(\.id), ["gpt-5.6-terra", "gpt-5.6-luna"])
        XCTAssertEqual(models.map(\.name), ["GPT-5.6-Terra", "gpt-5.6-luna"])
    }

    /// The account endpoint's own shape: no row is marked default, `priority` ranks them and
    /// `visibility` keeps the internal ones out.
    func testTheAccountCatalogIsRankedByPriorityWithoutItsHiddenModels() {
        let json = #"""
        {
          "models": [
            { "slug": "codex-auto-review", "display_name": "Codex Auto Review", "visibility": "hide", "priority": 1 },
            { "slug": "gpt-later", "visibility": "list", "priority": 11 },
            { "slug": "gpt-first", "visibility": "list", "priority": 9 },
            { "slug": "gpt-unranked", "visibility": "list" },
            { "slug": "gpt-internal", "visibility": "none", "priority": 2 }
          ]
        }
        """#
        let models = ModelFetcher.parseChatGPTModels(Data(json.utf8))

        XCTAssertEqual(models.map(\.id), ["gpt-first", "gpt-later", "gpt-unranked"])
        XCTAssertEqual(models.filter(\.isDefault).map(\.id), ["gpt-first"])
    }

    /// A real account's three models (2026-12-29), the reserve one ranked first.
    func testTheReserveModelIsOfferedAfterTheRegularOnesAndIsNotTheDefault() {
        func models(_ reserve: String) -> [ModelFetcher.RemoteModel] {
            ModelFetcher.parseChatGPTModels(Data("""
            {"models":[
              {"slug":"gpt-reserve","visibility":"list",\(reserve)},
              {"slug":"gpt-5.6-luna","visibility":"list","priority":11},
              {"slug":"codex-auto-review","visibility":"hide","priority":43}
            ]}
            """.utf8))
        }
        for reserve in [#""priority":1"#, #""priority":1,"is_default":true"#] {
            XCTAssertEqual(models(reserve).map(\.id), ["gpt-5.6-luna", "gpt-reserve"])
            XCTAssertEqual(models(reserve).filter(\.isDefault).map(\.id), ["gpt-5.6-luna"])
        }
    }

    func testTheReserveModelIsTheDefaultWhenItIsTheOnlyOne() {
        let models = ModelFetcher.parseChatGPTModels(
            Data(#"{"models":[{"slug":"gpt-reserve","visibility":"list","priority":1}]}"#.utf8))
        XCTAssertEqual(models.filter(\.isDefault).map(\.id), ["gpt-reserve"])
    }

    func testAnUnrankedCatalogKeepsItsOrderAndNamesNoDefault() {
        let models = ModelFetcher.parseChatGPTModels(Data(#"{"models":[{"slug":"gpt-b"},{"slug":"gpt-a"}]}"#.utf8))
        XCTAssertEqual(models.map(\.id), ["gpt-b", "gpt-a"])
        XCTAssertFalse(models.contains(where: \.isDefault))
    }

    func testChatGPTDefaultIsCurrentPreDiscoveryFallback() {
        XCTAssertEqual(ChatGPTOAuth.defaultModel, "gpt-5.6-sol")
    }

    // MARK: - DeepSeek provider defaults

    func testDeepSeekProviderDefaults() {
        let config = ModelConfig.defaultConfig(for: .deepseek)
        XCTAssertEqual(config.baseURL, "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(config.model, "deepseek-flash")
        XCTAssertTrue(LLMProvider.deepseek.isOpenAICompatible)
        XCTAssertTrue(LLMProvider.deepseek.requiresAPIKey)
        XCTAssertEqual(
            ModelFetcher.modelsEndpoint(from: LLMProvider.deepseek.defaultBaseURL),
            "https://api.deepseek.com/models"
        )
    }

    // MARK: - Mistral provider defaults

    func testMistralProviderDefaults() {
        let config = ModelConfig.defaultConfig(for: .mistral)
        XCTAssertEqual(config.baseURL, "https://api.mistral.ai/v1/chat/completions")
        XCTAssertEqual(config.model, "mistral-5-flash")
        XCTAssertEqual(LLMProvider.mistral.rawValue, "mistral")
        XCTAssertEqual(LLMProvider.mistral.displayName, "Mistral AI")
        XCTAssertTrue(LLMProvider.mistral.isOpenAICompatible)
        XCTAssertTrue(LLMProvider.mistral.requiresAPIKey)
        XCTAssertFalse(LLMProvider.mistral.showBaseURL)
        XCTAssertEqual(LLMProvider.mistral.consoleURL?.absoluteString, "https://admin.mistral.ai/plateforme/api-keys")
        XCTAssertEqual(
            ModelFetcher.modelsEndpoint(from: LLMProvider.mistral.defaultBaseURL),
            "https://api.mistral.ai/v1/models"
        )
        // The default alias must be one the vision gate recognises, or a fresh Mistral config
        // would silently drop every camera frame.
        XCTAssertTrue(config.visionEnabled)
    }

    func testModelsEndpointStripsChatCompletionsWithoutV1() {
        // Z.ai's default has no /v1 segment; the listing lives beside chat/completions.
        XCTAssertEqual(
            ModelFetcher.modelsEndpoint(from: LLMProvider.zai.defaultBaseURL),
            "https://api.z.ai/api/coding/paas/v4/models"
        )
        XCTAssertEqual(
            ModelFetcher.modelsEndpoint(from: "https://host.example.com/chat/completions/"),
            "https://host.example.com/models"
        )
    }

    // MARK: - xAI provider defaults

    func testXAIProviderDefaults() {
        let config = ModelConfig.defaultConfig(for: .xai)
        XCTAssertEqual(config.baseURL, "https://api.x.ai/v1/chat/completions")
        XCTAssertEqual(config.model, "grok-4.7")
        XCTAssertTrue(LLMProvider.xai.isOpenAICompatible)
        XCTAssertTrue(LLMProvider.xai.requiresAPIKey)
        XCTAssertEqual(
            ModelFetcher.modelsEndpoint(from: LLMProvider.xai.defaultBaseURL),
            "https://api.x.ai/v1/models"
        )
    }

    // MARK: - Default models

    /// Ids their providers have retired, or now answer with a different model, as read on
    /// 2026-10-10. A default that is one of these fails a new user's first turn, or quietly
    /// serves something else.
    func testNoDefaultModelIsARetiredId() {
        let retired: Set<String> = [
            "gemini-2.0-flash", "llama-3.3-70b-versatile", "grok-4", "grok-4-0709",
        ]
        for provider in LLMProvider.allCases {
            XCTAssertFalse(retired.contains(provider.defaultModel), provider.rawValue)
        }
    }

    /// The preselected model decides whether a new user is offered the camera. A default that
    /// takes images must be inferred as seeing, and Groq's text-only default must not be.
    func testDefaultModelsInferVisionAsTheirProvidersDocument() {
        for provider in [LLMProvider.gemini, .geminiVertex, .qwen, .xai, .openrouter] {
            XCTAssertTrue(inferredVision(provider, provider.defaultModel), provider.rawValue)
        }
        XCTAssertFalse(inferredVision(.groq, LLMProvider.groq.defaultModel))
        XCTAssertTrue(inferredVision(.groq, "qwen/qwen3.8-27b"), "Groq's preview image model")
        XCTAssertTrue(inferredVision(.custom, LLMProvider.custom.defaultModel),
                      "a custom model at an OpenAI-style address keeps the camera")
    }

    // MARK: - ModelConfig.inferredSupportsVision

    private func inferredVision(_ provider: LLMProvider, _ model: String, baseURL: String = "") -> Bool {
        ModelConfig.inferredSupportsVision(provider: provider, model: model, baseURL: baseURL)
    }

    func testInferredVisionCustomVisionModels() {
        // A keyless local server commonly runs a vision model — these should default Vision on.
        XCTAssertTrue(inferredVision(.custom, "llava"))
        XCTAssertTrue(inferredVision(.custom, "pixtral-12b"))
        XCTAssertTrue(inferredVision(.custom, "minicpm-v"))
        XCTAssertTrue(inferredVision(.custom, "qwen2.5-vl-7b"))
        // Grok 4 through an OpenAI-compatible proxy is still Grok 4.
        XCTAssertTrue(inferredVision(.custom, "grok-4"))
        XCTAssertTrue(inferredVision(.custom, "grok-4-fast"))
    }

    func testInferredVisionCustomTextOnlyModel() {
        // A bare text model on the Custom provider should default Vision off.
        XCTAssertFalse(inferredVision(.custom, "llama3.1:8b"))
        XCTAssertFalse(inferredVision(.custom, "mistral-7b"))
    }

    func testInferredVisionAlwaysOnProviders() {
        XCTAssertTrue(inferredVision(.anthropic, "claude-anything"))
        XCTAssertTrue(inferredVision(.gemini, "gemini-2.0-flash"))
        XCTAssertTrue(inferredVision(.openai, "gpt-4o-mini"))
    }

    func testInferredVisionAlwaysOffProviders() {
        XCTAssertFalse(inferredVision(.groq, "llama-3.1-70b"))
        XCTAssertFalse(inferredVision(.local, "gemma-2b"))
        ApplePictureSupport.setForTesting(false)
        defer { ApplePictureSupport.setForTesting(nil) }
        XCTAssertFalse(inferredVision(.appleOnDevice, "apple"), "until its model says it takes pictures")
    }

    func testInferredVisionDeepSeekHeuristic() {
        // V4.1-Flash accepts images and the legacy flash IDs route to it; V4-Pro is text-only.
        XCTAssertTrue(inferredVision(.deepseek, "deepseek-flash"))
        XCTAssertTrue(inferredVision(.deepseek, "deepseek-v4-flash"))
        XCTAssertTrue(inferredVision(.deepseek, "deepseek-v4-flash-vision-exp"))
        XCTAssertFalse(inferredVision(.deepseek, "deepseek-v4-pro"))
        XCTAssertFalse(inferredVision(.deepseek, "deepseek-chat"))
        XCTAssertFalse(inferredVision(.deepseek, "deepseek-reasoner"))
    }

    func testInferredVisionMistralHeuristic() {
        // Documented image-input models and their aliases.
        for model in ["mistral-5-flash", "mistral-5-0-flash", "mistral-5-nano", "mistral-5-0-nano",
                      "mistral-medium-latest", "mistral-medium-3-5", "mistral-medium-2508",
                      "mistral-large-latest", "mistral-large-2512",
                      "mistral-small-latest", "mistral-small-2603", "mistral-small-2506",
                      "ministral-3b-2512", "ministral-8b-latest", "ministral-14b-2512",
                      " Mistral-Medium-Latest "] {
            XCTAssertTrue(inferredVision(.mistral, model), model)
        }
        // Specialised models, and older text-only snapshots that share a family name.
        for model in ["codestral-latest", "codestral-2508", "devstral-2512", "devstral-small-latest",
                      "mistral-ocr-latest", "voxtral-mini-latest", "mistral-moderation-latest",
                      "mistral-embed", "codestral-embed", "magistral-medium-latest",
                      "ministral-8b-2410", "ministral-3b-2410", "mistral-large-2411",
                      "mistral-medium-2505", "mistral-small-2501", "open-mistral-nemo"] {
            XCTAssertFalse(inferredVision(.mistral, model), model)
        }
    }

    /// The three cases that matter most: the default alias must see, and a coding model or an
    /// older text-only snapshot of a vision family must never get a camera button.
    func testMistralVisionPinsDefaultAliasAndExcludesTextOnlyModels() {
        XCTAssertTrue(inferredVision(.mistral, LLMProvider.mistral.defaultModel))
        XCTAssertTrue(inferredVision(.mistral, "mistral-medium-latest"))
        XCTAssertFalse(inferredVision(.mistral, "codestral-latest"))
        XCTAssertFalse(inferredVision(.mistral, "devstral-2512"))
        XCTAssertFalse(inferredVision(.mistral, "mistral-large-2411"))
    }

    /// The gate lowercases and trims the model ID before an exact match, so every entry must
    /// already be in that form or it can never match.
    func testMistralVisionListEntriesAreNormalised() {
        for id in ModelConfig.mistralVisionModels {
            XCTAssertEqual(id, id.lowercased().trimmingCharacters(in: .whitespaces), id)
        }
    }

    func testInferredVisionQwenHeuristic() {
        XCTAssertTrue(inferredVision(.qwen, "qwen-vl-max"))
        XCTAssertTrue(inferredVision(.qwen, "qwen-omni"))
        XCTAssertFalse(inferredVision(.qwen, "qwen-turbo"))
    }

    /// The Coding Plan's vision models are an exact list, not a "plus"/"max" substring: the plan
    /// also serves text-only `qwen3-coder-plus` and `qwen3-max-2026-01-23`.
    func testInferredVisionQwenCodingPlanTable() {
        let table: [(id: String, vision: Bool)] = [
            ("qwen3.7-plus", true), ("qwen3.6-plus", true), ("qwen3.5-plus", true), ("kimi-k2.5", true),
            ("qwen3.7-plus-2026-08-01", true),
            ("Qwen3.7-Plus", true), ("  qwen3.6-plus  ", true), ("KIMI-K2.5", true),
            ("qwen-vl-max", true),
            ("qwen3-coder-plus", false), ("qwen3-coder-next", false), ("qwen3-max-2026-01-23", false),
            ("glm-5", false), ("glm-4.7", false), ("MiniMax-M2.5", false),
            ("qwen-plus", false), ("qwen-max", false), ("qwen3.5-max", false),
        ]
        for row in table {
            XCTAssertEqual(inferredVision(.qwen, row.id), row.vision, "'\(row.id)'")
        }
    }

    func testQwenCodingPlanVisionListEntriesAreNormalised() {
        for id in ModelConfig.qwenCodingPlanVisionModels {
            XCTAssertEqual(id, id.lowercased().trimmingCharacters(in: .whitespaces), id)
        }
    }

    func testQwenCodingPlanModelListIsExactlyWhatThePlanServes() {
        let ids = ModelFetcher.qwenCodingPlanModels.map(\.id)
        XCTAssertEqual(ids, [
            "qwen3.7-plus", "qwen3.6-plus", "kimi-k2.5", "glm-5", "MiniMax-M2.5",
            "qwen3.5-plus", "qwen3-max-2026-01-23", "qwen3-coder-next", "qwen3-coder-plus", "glm-4.7",
        ])
        for removed in ["qwen3.5-max", "qwen-plus", "qwen-max", "qwen-turbo", "qwen-long"] {
            XCTAssertFalse(ids.contains(removed), removed)
        }
    }

    /// A "(vision)" label and the inferred capability come from two lists; this keeps them from
    /// drifting apart.
    func testQwenCodingPlanVisionLabelsMatchInference() {
        for model in ModelFetcher.qwenCodingPlanModels {
            XCTAssertEqual(inferredVision(.qwen, model.id), model.name.hasSuffix("(vision)"), model.id)
        }
    }

    func testInferredVisionOpenRouterHeuristic() {
        XCTAssertTrue(inferredVision(.openrouter, "anthropic/claude-3.5-sonnet"))
        // xAI: Grok 4 family is multimodal, earlier text models are not
        XCTAssertTrue(inferredVision(.xai, "grok-4"))
        XCTAssertTrue(inferredVision(.xai, "grok-4-fast"))
        XCTAssertFalse(inferredVision(.xai, "grok-3-mini"))
        XCTAssertTrue(inferredVision(.openrouter, "x-ai/grok-4"))
        XCTAssertFalse(inferredVision(.openrouter, "x-ai/grok-3"))
        XCTAssertTrue(inferredVision(.openrouter, "meta-llama/llava-13b"))
        XCTAssertFalse(inferredVision(.openrouter, "mistralai/mistral-7b"))
    }

    // MARK: - uniqueByID(_:)

    /// The model pickers are lists keyed by id; a provider listing an id twice must not reach them.
    func testUniqueByIDKeepsTheFirstOfEachIdInOrder() {
        let listed = [
            ModelFetcher.RemoteModel(id: "qwen-plus", name: "first"),
            ModelFetcher.RemoteModel(id: "qwen-max", name: "Qwen Max"),
            ModelFetcher.RemoteModel(id: "qwen-plus", name: "second"),
            ModelFetcher.RemoteModel(id: "qwen-turbo", name: "Qwen Turbo"),
            ModelFetcher.RemoteModel(id: "qwen-max", name: "again"),
        ]
        let unique = ModelFetcher.uniqueByID(listed)
        XCTAssertEqual(unique.map(\.id), ["qwen-plus", "qwen-max", "qwen-turbo"])
        XCTAssertEqual(unique.first?.name, "first")
        XCTAssertEqual(ModelFetcher.uniqueByID([]), [])
    }

    /// Speech, image and embedding models answer `generateContent` too; only chat models are
    /// offered as the assistant, the rest are labelled (support report, 2026-10-29:
    /// `gemini-3.8-flash-tts` was chosen as the assistant). The rule is `ModelKindClassifier`'s.
    func testTheGeminiPickerOffersOnlyModelsThatCanConverse() {
        for id in ["gemini-3.8-flash-tts", "gemini-2.5-pro-preview-tts", "gemini-2.5-flash-image",
                   "imagen-4.0-generate-001", "gemini-embedding-001", "gemini-2.5-flash-native-audio-latest",
                   "aqa", "veo-3.0-generate-001", "gemini-2.5-computer-use-preview", "gemini-robotics-er-1.5-preview"] {
            XCTAssertFalse(ModelFetcher.isGeminiChatModel(id), id)
        }
        for id in ["gemini-3.5-flash-lite", "gemini-3.8-flash", "gemini-2.5-pro", "gemma-3-27b-it",
                   "gemini-flash-latest"] {
            XCTAssertTrue(ModelFetcher.isGeminiChatModel(id), id)
        }
    }
}
