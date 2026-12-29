import Foundation

/// Typed faults from the GGUF runtime, in the same spirit as `LocalLLMError` for MLX: every case is
/// something the wearer or the caller can act on, and none of them carries prompt text.
enum LlamaBackendError: LocalizedError, Equatable {
    /// `Config.ggufModelsEnabled` is off. MLX is unaffected.
    case runtimeDisabled
    /// The manifest no longer describes what is on disk.
    case installationIncomplete(LocalModelID)
    /// The manifest names no weights file, or names one that is not there.
    case weightsMissing(LocalModelID)
    /// The file does not describe its own architecture, so nothing can be configured from it.
    case unsupportedArchitecture
    /// The embedded chat template cannot carry a conversation.
    case unsupportedChatTemplate(LlamaChatTemplateFault)
    /// Every ceiling together left a context too small to hold an exchange.
    case contextTooSmall(tokens: Int)
    case insufficientMemory(neededBytes: Int64, availableBytes: Int64)
    case notLoaded
    case alreadyGenerating
    /// Refused *before* decode. Counts only — never the prompt.
    case promptTooLong(promptTokens: Int, reserveTokens: Int, contextTokens: Int)
    case tokenizationFailed
    /// The picture handed over is not one that can be opened (Plan PG P3).
    case photoUnreadable
    /// The model's vision file is missing, damaged, or not for this model.
    case visionFileUnusable
    /// No room to load the vision file beside the model.
    case insufficientMemoryForPhoto(neededBytes: Int64, availableBytes: Int64)
    /// The picture could not be encoded.
    case photoFailed
    case engine(LlamaEngineError)

    var errorDescription: String? {
        switch self {
        case .runtimeDisabled:
            return String(localized: "GGUF models are turned off. In Settings → Assistant → AI Models, edit or add a Local (On-Device MLX) model and open Download & Manage Models to pick a different on-device model.")
        case .installationIncomplete(let id):
            return String(localized: "The installed files for \(id.rawValue) are incomplete. Download the model again.")
        case .weightsMissing(let id):
            return String(localized: "The model file for \(id.rawValue) is missing. Download the model again.")
        case .unsupportedArchitecture:
            return String(localized: "This model file doesn't say what architecture it is, so it can't be loaded.")
        case .unsupportedChatTemplate:
            return String(localized: "This model doesn't carry a usable chat template, so it can't be used for conversation. It stays installed, but it can't be selected for chat.")
        case .contextTooSmall(let tokens):
            return String(localized: "There isn't enough memory to give this model a usable context window (\(tokens) tokens). Close other apps, or switch to a cloud model.")
        case .insufficientMemory(let needed, let available):
            let gb = { (bytes: Int64) in String(format: "%.1f", Double(bytes) / 1_073_741_824) }
            return String(localized: "Not enough memory to load the on-device model — it needs about \(gb(needed)) GB but only \(gb(available)) GB is available. Free up memory by closing other apps, or switch to a cloud model.")
        case .notLoaded:
            return String(localized: "No local model is loaded. In Settings → Assistant → AI Models, edit or add a Local (On-Device MLX) model, then open Download & Manage Models.")
        case .alreadyGenerating:
            return String(localized: "The on-device model is already generating a response. Wait for it to finish.")
        case .promptTooLong(let prompt, let reserve, let context):
            return String(localized: "This conversation is too long for the on-device model (\(prompt) tokens plus \(reserve) for the reply; the limit is \(context)). Start a new conversation, or switch to a cloud model.")
        case .tokenizationFailed:
            return String(localized: "The on-device model couldn't read that prompt.")
        case .photoUnreadable:
            return String(localized: "Couldn't decode the photo.")
        case .visionFileUnusable:
            return String(localized: "The on-device model's file for photos can't be opened. Delete the model and download it again, or switch to a cloud model.")
        case .insufficientMemoryForPhoto(let needed, let available):
            let gb = { (bytes: Int64) in String(format: "%.1f", Double(bytes) / 1_073_741_824) }
            return String(localized: "Not enough memory for the on-device model to look at a photo. It needs about \(gb(needed)) GB more and \(gb(available)) GB is available. Close other apps, or switch to a cloud model.")
        case .photoFailed:
            return String(localized: "The on-device model couldn't look at that photo. Try again, or switch to a cloud model.")
        case .engine:
            return String(localized: "The on-device model failed while generating. Try again, or switch to a cloud model.")
        }
    }
}

/// The GGUF runtime behind the backend-neutral seam (Plan DZ P1/PR3).
///
/// ### Why an actor, and why the decode loop leaves it
/// The wrapper's own rule is "nothing here is thread-safe; the owning actor is the synchronization",
/// so model, context and sampler handles are actor state and every call that touches them is
/// serialized here. The one deliberate exception is the decode/sample loop: a generation runs for
/// tens of seconds, and if it held the actor for its whole duration, `cancelGeneration()` — which
/// is an actor method — could not run until the generation it is trying to stop had finished. So
/// the loop runs on its own task with a snapshot of the handles, and the actor holds only the task.
/// That is safe for exactly one reason, and it is a property of the wrapper rather than a hope:
/// cancellation is an atomic flag on the context (`og_llama_context_set_cancelled`), which is the
/// only call made concurrently with the loop. Nothing frees a handle until `cancelGeneration()` has
/// awaited the loop's completion and synchronized the accelerator.
///
/// ### What is not here
/// Downloading, catalog policy, conversation storage and the tool loop — all seam invariants from
/// PR1, unchanged. The coordinator, not this actor, decides who is resident.
actor LlamaCppLocalInferenceBackend: LocalInferenceBackend {

    let runtime: LocalModelRuntime = .llamaCpp

    /// Prompt tokens per decode call when the caller states no preference. The context reports its
    /// own batch size after creation and that is what the loop partitions against.
    static let defaultBatchTokens = 512
    /// Output allowance when the request names none.
    static let defaultOutputTokens = 512
    /// The largest prefix snapshot kept (Plan MQ): past this the prompt is read from the start, as
    /// before. A snapshot is the sequence's KV cells plus a hybrid model's recurrent state, so it
    /// grows with the stable start; Qwen 3.5 4B's is estimated at about 100–150 MB for ~3,000 tokens.
    static let maximumSnapshotBytes = 512 * 1024 * 1024
    /// The most tokens one photo may take (Plan PG P3), about 830 × 620 pixels on Qwen. The models'
    /// own limits run to 4,096, a phone's whole context window here, and the encoder's time and
    /// memory grow with it.
    static let maximumPhotoTokens = 512
    /// Kept free beyond what the vision file itself needs when a photo turn is let through.
    static let photoReserveBytes: Int64 = 256 * 1024 * 1024
    /// The encoder's working memory, when the engine cannot measure it.
    static let assumedVisionWorkingBytes: Int64 = 384 * 1024 * 1024

    // MARK: - Injected environment

    private let engine: any LlamaEngine
    /// Where an installation's files live. Injected so the actor never needs a repository.
    private let directoryForInstallation: @Sendable (InstalledLocalModel) -> URL
    private let fileManager: FileManager
    private let availableProcessBytes: @Sendable () -> Int64
    private let appFootprintBytes: @Sendable () -> Int64
    private let thermalState: @Sendable () -> ProcessInfo.ThermalState
    private let monotonicNanoseconds: @Sendable () -> UInt64
    /// Whether GGUF is switched on. Injected so a test does not mutate a global default.
    private let isRuntimeEnabled: @Sendable () -> Bool
    /// Where the diagnostics card's numbers go. It is a *second sink on the existing measurement*,
    /// not a second measurement: the two call sites below hand it the same values they hand
    /// `PrivacyLog`, so the card and the log can never disagree about a run.
    private let recordDiagnostics: @Sendable (LocalRuntimeDiagnosticsSample) -> Void

    // MARK: - Resident state

    /// Everything a loaded model owns. Created model → context → sampler; destroyed in reverse.
    private struct Resources {
        var installation: InstalledLocalModel
        /// The model's vision file (Plan PG P3), or nil: no photo turns. Opened only when a photo comes.
        var visionURL: URL?
        let model: LlamaModelHandle
        let context: LlamaContextHandle
        /// Rebuilt when a request asks for sampling the resident chain was not built for — a
        /// sampler chain is small, and rebuilding it is the only way `LocalGenerationRequest`'s
        /// seed and temperature can reach the runtime.
        var sampler: LlamaSamplerHandle
        var samplerOptions: LlamaSamplerOptions
        /// The fixed-list template path (`llama_chat_apply_template`), or nil when only llama.cpp's
        /// Jinja engine can render this model's template (Gemma 4's), Plan MQ P2.
        let templateProfile: LlamaChatTemplateProfile?
        /// The model's templates in `common/chat` (Plan MQ P2): what renders a tool turn in the
        /// family's own format and parses its calls. Nil when it cannot read them; a tool turn then
        /// takes the Hermes instruction over the fixed-list path, as MLX does with no format.
        let chatTemplates: LlamaChatTemplatesHandle?
        let contextTokens: Int
        let batchTokens: Int
        let vocabularyAddsBOS: Bool
        let bosPiece: String?
        /// False for a recurrent or hybrid model (Qwen 3.5): the cache cannot be cut back to a shared
        /// prefix, so the prompt's stable start is carried by a state snapshot instead (Plan MQ).
        let memoryCanTrim: Bool
        var loaded: LocalLoadedModel
        /// Headroom at the moment the load finished, so a generation can report the delta.
        let headroomAfterLoadBytes: Int64
    }

    /// Handles created so far during a load. The failure path frees exactly what exists, in reverse.
    private struct PartialLoad {
        var model: LlamaModelHandle?
        var context: LlamaContextHandle?
        var sampler: LlamaSamplerHandle?
        var chatTemplates: LlamaChatTemplatesHandle?
    }

    private var resources: Resources?
    private var activeGeneration: Task<Void, Never>?
    /// Which generation `activeGeneration` is, so a cancelled one finishing late cannot clear the
    /// slot (or the cache) of the one started after it.
    private var generationID = 0
    /// The tokens the KV cache holds after the last generation, in order (Plan MQ H3): its prompt
    /// and every generated token it decoded. Empty after a cancel, an error or an unload, when
    /// nothing is known about the cache, so the next prompt is read from the start.
    private var cachedTokens: [LlamaToken] = []
    /// The one prefix snapshot (Plan MQ), on a model whose cache cannot be cut back: the state after
    /// the stable start of an earlier prompt, keyed by its exact tokens. Forgotten, like
    /// `cachedTokens`, on a cancel, an error, an unload or another model. Handed to the decode loop
    /// for the length of a generation, which hands back what to keep.
    private var prefixSnapshot: PrefixSnapshot?
    /// The `common/chat` format last logged, so it is logged once per model.
    private var chatFormatLogged: String?

    init(engine: any LlamaEngine = LlamaCppEngine(),
         directoryForInstallation: (@Sendable (InstalledLocalModel) -> URL)? = nil,
         fileManager: FileManager = .default,
         availableProcessBytes: @escaping @Sendable () -> Int64 = { MemoryHeadroom.availableBytes() },
         appFootprintBytes: @escaping @Sendable () -> Int64 = { MemoryHeadroom.appFootprintBytes() },
         thermalState: @escaping @Sendable () -> ProcessInfo.ThermalState
            = { ProcessInfo.processInfo.thermalState },
         monotonicNanoseconds: @escaping @Sendable () -> UInt64
            = { DispatchTime.now().uptimeNanoseconds },
         isRuntimeEnabled: @escaping @Sendable () -> Bool = { Config.ggufModelsEnabled },
         recordDiagnostics: @escaping @Sendable (LocalRuntimeDiagnosticsSample) -> Void
            = { LocalRuntimeDiagnostics.shared.record($0) }) {
        self.engine = engine
        self.directoryForInstallation = directoryForInstallation ?? { installation in
            LocalModelRepository.defaultDirectory(for: installation)
        }
        self.fileManager = fileManager
        self.availableProcessBytes = availableProcessBytes
        self.appFootprintBytes = appFootprintBytes
        self.thermalState = thermalState
        self.monotonicNanoseconds = monotonicNanoseconds
        self.isRuntimeEnabled = isRuntimeEnabled
        self.recordDiagnostics = recordDiagnostics
    }

    var loadedModel: LocalLoadedModel? { resources?.loaded }

    // MARK: - Load

    /// Plan DZ's seven-step load flow, in order.
    func load(_ installation: InstalledLocalModel,
              configuration: LocalLoadConfiguration) async throws -> LocalLoadedModel {
        guard isRuntimeEnabled() else { throw LlamaBackendError.runtimeDisabled }
        guard installation.runtime == .llamaCpp else {
            throw LocalInferenceError.noBackend(installation.runtime)
        }
        // Idempotent for the resident model: tearing down a working model to rebuild it identically
        // is a multi-gigabyte round trip for no change.
        if let resources, resources.installation.id == installation.id,
           resources.loaded.runsOnCPU == configuration.cpuOnly {
            // A vision file downloaded (or removed) since the load needs no second one: the file is
            // opened when a photo comes.
            let loaded = Self.loadedModel(installation, contextLength: resources.contextTokens,
                                          seesPhotos: visionFileURL(installation) != nil,
                                          cpuOnly: configuration.cpuOnly)
            self.resources?.installation = installation
            self.resources?.visionURL = visionFileURL(installation)
            self.resources?.loaded = loaded
            return loaded
        }
        // A *different* model resident here means the caller bypassed the coordinator, which
        // normally evicts first. Releasing it before allocating the next one is the same invariant
        // either way — two multi-gigabyte allocations must never be resident together.
        if resources != nil { await unload() }

        // 1. Resolve a completed installation and validate the manifest again. "Again" is the
        //    point: the repository validated it when it was written, and files can disappear.
        let weightsURL = try resolveWeights(installation)

        // 2. Residency is the coordinator's (it is what called us). What is left of step 2 is the
        //    memory-admission policy, run against live headroom rather than install-time numbers.
        let available = availableProcessBytes()
        let admission = LocalModelBudget.admit(.init(
            runtime: .llamaCpp,
            declaredWeightsBytes: installation.descriptor.estimatedWeightsBytes,
            configuredContextTokens: configuration.contextLength,
            policyContextTokens: installation.descriptor.contextLength,
            availableProcessBytes: available,
            safetyReserveBytes: installation.descriptor.minimumHeadroomBytes))
        if case .refuse(let refusal) = admission {
            switch refusal {
            case .insufficientHeadroom(let needed, let availableBytes):
                throw LlamaBackendError.insufficientMemory(neededBytes: needed,
                                                           availableBytes: availableBytes)
            }
        }

        let startedAt = monotonicNanoseconds()
        var partial = PartialLoad()
        do {
            // 3. Load the file and read what it says about itself. No filename is parsed anywhere
            //    on this path.
            let model = try engine.loadModel(atPath: weightsURL.path, options: LlamaModelOptions(cpuOnly: configuration.cpuOnly))
            partial.model = model

            let metadataResult = GGUFMetadataValidator.metadata { key in
                engine.metadataValue(model, key: key)
            }
            guard case .success(let metadata) = metadataResult else {
                throw LlamaBackendError.unsupportedArchitecture
            }

            // 4. The embedded template is authoritative, so it is proved usable here rather than
            //    discovered to be broken on the wearer's first question. Plan MQ P2: llama.cpp's
            //    `common/chat` reads it too, for tool turns; and a template the fixed list does not
            //    know (Gemma 4's) still loads when `common/chat` renders a conversation with it.
            let templateResult = LlamaCppChatTemplate.validate(engine.chatTemplate(model, named: nil)) {
                try engine.applyChatTemplate($0, turns: $1, addAssistantHeader: $2)
            }
            let chatTemplates = try? engine.chatTemplates(model)
            partial.chatTemplates = chatTemplates
            if chatTemplates != nil, !LlamaCppEngine.catchesStandardExceptions {
                // A template that needs `common/chat`'s automatic parser will not render in this
                // image (see `LlamaCppEngine.catchesStandardExceptions`); its tool turns fall back.
                PrivacyLog.localModel(.toolFormat, model: PrivacyToken(modelName: installation.id.rawValue),
                                      detail: PrivacyToken("gguf-exceptions-unreliable"))
            }
            let templateProfile: LlamaChatTemplateProfile?
            switch templateResult {
            case .success(let profile):
                templateProfile = profile
            case .failure(let fault):
                guard let chatTemplates, Self.chatRendersAConversation(engine, chatTemplates) else {
                    throw LlamaBackendError.unsupportedChatTemplate(fault)
                }
                templateProfile = nil
            }

            // 5. Clamp to the smallest known ceiling.
            //    The vision file takes nothing here: a photo turn checks for its own room, so having
            //    one never shortens the conversation.
            let memoryBudgetTokens = GGUFMetadataValidator.affordableContextTokens(
                bytes: contextBudgetBytes(available: available, installation: installation),
                metadata: metadata)
            let plan = GGUFMetadataValidator.contextPlan(
                requested: configuration.contextLength,
                modelCapability: engine.trainingContextTokens(model),
                descriptorPolicy: installation.descriptor.contextLength,
                memoryBudgetTokens: memoryBudgetTokens)
            let visionURL = visionFileURL(installation)
            guard plan.isViable else {
                throw LlamaBackendError.contextTooSmall(tokens: plan.contextTokens)
            }

            // 6. Context, then sampler. Nothing is published until both exist.
            let requestedBatch = configuration.batchSize > 0 ? configuration.batchSize
                                                             : Self.defaultBatchTokens
            let context = try engine.createContext(model, options: LlamaContextOptions(
                contextTokens: plan.contextTokens,
                batchTokens: min(requestedBatch, plan.contextTokens),
                physicalBatchTokens: configuration.physicalBatchSize.map { min($0, plan.contextTokens) },
                offloadKVCache: !configuration.cpuOnly))
            partial.context = context

            let samplerOptions = LlamaSamplerOptions(.conservative)
            let sampler = try engine.createSampler(model, options: samplerOptions)
            partial.sampler = sampler

            // The context is the authority on its own sizes: it may round a request down.
            let actualContext = max(1, engine.contextTokens(context))
            let actualBatch = max(1, engine.batchTokens(context))

            // Vision is what is on the phone, not what the descriptor claims.
            let loaded = Self.loadedModel(installation, contextLength: actualContext,
                                          seesPhotos: visionURL != nil, cpuOnly: configuration.cpuOnly)
            cachedTokens = []
            prefixSnapshot = nil
            chatFormatLogged = nil
            resources = Resources(installation: installation,
                                  visionURL: visionURL,
                                  model: model,
                                  context: context,
                                  sampler: sampler,
                                  samplerOptions: samplerOptions,
                                  templateProfile: templateProfile,
                                  chatTemplates: chatTemplates,
                                  contextTokens: actualContext,
                                  batchTokens: actualBatch,
                                  vocabularyAddsBOS: engine.vocabularyAddsBOS(model),
                                  bosPiece: engine.beginningOfSequencePiece(model),
                                  memoryCanTrim: engine.memoryCanTrim(model),
                                  loaded: loaded,
                                  headroomAfterLoadBytes: availableProcessBytes())

            let loadMilliseconds = milliseconds(since: startedAt)
            PrivacyLog.localModel(.loaded,
                                  model: PrivacyToken(modelName: installation.id.rawValue),
                                  vision: loaded.supportsVision,
                                  tokens: actualContext,
                                  footprintMegabytes: megabytes(appFootprintBytes()),
                                  headroomMegabytes: megabytes(availableProcessBytes()),
                                  detail: PrivacyToken("gguf-\(plan.binding.rawValue)\(configuration.cpuOnly ? "-cpu" : "")"),
                                  milliseconds: loadMilliseconds,
                                  state: thermalToken())
            // Same numbers, second sink: the card can say what the context came out at before the
            // wearer has asked the model anything.
            recordDiagnostics(LocalRuntimeDiagnosticsSample(
                kind: .load,
                modelID: installation.id,
                runtime: .llamaCpp,
                modelRevision: installation.descriptor.revision,
                contextTokens: actualContext,
                promptTokens: 0,
                generatedTokens: 0,
                firstTokenMilliseconds: nil,
                totalMilliseconds: loadMilliseconds,
                headroomDeltaBytes: 0,
                footprintBytes: appFootprintBytes(),
                thermalState: .init(thermalState()),
                recordedAt: Date()))
            return loaded
        } catch {
            // 7. Reverse-order teardown of whatever was created, then a typed error. A raw engine
            //    status is wrapped rather than propagated: callers act on this backend's
            //    vocabulary, and `OGLlamaStatus` is an implementation detail of the wrapper.
            tearDown(partial)
            let typed = (error as? LlamaEngineError).map(LlamaBackendError.engine) ?? error
            PrivacyLog.localModel(.loadFailed,
                                  model: PrivacyToken(modelName: installation.id.rawValue),
                                  detail: PrivacyToken("gguf"),
                                  milliseconds: milliseconds(since: startedAt),
                                  error: SafeErrorSummary(typed))
            throw typed
        }
    }

    func unload() async {
        await cancelGeneration()
        guard let resources else { return }
        self.resources = nil
        cachedTokens = []
        if let snapshot = prefixSnapshot { engine.freeState(snapshot.state.handle) }
        prefixSnapshot = nil
        chatFormatLogged = nil
        tearDown(PartialLoad(model: resources.model,
                             context: resources.context,
                             sampler: resources.sampler,
                             chatTemplates: resources.chatTemplates))
        PrivacyLog.localModel(.unloaded,
                              model: PrivacyToken(modelName: resources.installation.id.rawValue),
                              headroomMegabytes: megabytes(availableProcessBytes()),
                              detail: PrivacyToken("gguf"))
    }

    /// Free what exists, in the reverse of creation order, with the accelerator drained first.
    ///
    /// The order is not cosmetic: the sampler holds vocabulary-sized buffers derived from the
    /// model, the context holds graph state that points into it, and Metal work outlives the call
    /// that queued it. Freeing a model out from under either is a GPU-side use-after-free.
    private func tearDown(_ partial: PartialLoad) {
        if let context = partial.context { engine.synchronize(context) }
        if let templates = partial.chatTemplates { engine.freeChatTemplates(templates) }
        if let sampler = partial.sampler { engine.freeSampler(sampler) }
        if let context = partial.context { engine.freeContext(context) }
        if let model = partial.model { engine.freeModel(model) }
    }

    // MARK: - Generation

    /// Where one generation's output goes: text as the stream's elements, and — for
    /// `generateEvents` — the tool calls, the tool fit and the runtime's report beside it.
    private struct Output: Sendable {
        let text: @Sendable (String) -> Void
        let event: @Sendable (LocalGenerationEvent) -> Void
        let finish: @Sendable (Error?) -> Void
    }

    nonisolated func generate(_ request: LocalGenerationRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let output = Output(text: { continuation.yield($0) },
                                event: { _ in },
                                finish: { error in
                                    if let error { continuation.finish(throwing: error) } else { continuation.finish() }
                                })
            let starter = Task { await self.startGeneration(request, output: output) }
            continuation.onTermination = { termination in
                // A consumer that walks away must stop the GPU too — otherwise a barge-in leaves the
                // model decoding to completion, burning battery on an answer nobody will read.
                guard case .cancelled = termination else { return }
                starter.cancel()
                Task { await self.cancelGeneration() }
            }
        }
    }

    /// The same generation with the family's tool calls parsed out of it (Plan MQ P2): on a tool
    /// turn the text is the reply without its calls, then each call, as MLX's library yields them.
    nonisolated func generateEvents(_ request: LocalGenerationRequest) -> AsyncThrowingStream<LocalGenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let output = Output(text: { continuation.yield(.text($0)) },
                                event: { continuation.yield($0) },
                                finish: { error in
                                    if let error { continuation.finish(throwing: error) } else { continuation.finish() }
                                })
            let starter = Task { await self.startGeneration(request, output: output) }
            continuation.onTermination = { termination in
                guard case .cancelled = termination else { return }
                starter.cancel()
                Task { await self.cancelGeneration() }
            }
        }
    }

    /// A prompt ready to decode, and how its completion is read.
    private struct PreparedPrompt {
        let tokens: [LlamaToken]
        /// The rendered text the tokens came from, and whether the engine was to add the model's own
        /// start token: what a photo turn splits at its pictures (Plan PG P3).
        let text: String
        let addSpecial: Bool
        /// The tool turn's render (Plan MQ P2): its completion is parsed by `common/chat` and its
        /// lazy grammar goes on the sampler. Nil on the fixed-list path.
        let chat: PreparedChat?
        /// What the runtime sent of a tool turn's tools; nil on a turn with none.
        let fit: LocalToolFit.Report?
        /// Where the prompt's system/tools section ends (`LlamaPromptCache.stableStart`), measured
        /// only on a model whose cache cannot be cut back (Plan MQ); nil elsewhere.
        var stableStart: Int? = nil
    }

    private struct PreparedChat {
        /// The request that was rendered: the family's parser is built from it (llama.cpp v1.0.0).
        let requestJSON: String
        let renderJSON: String
        let render: LlamaToolChat.Render
        /// Control tokens the family's parser reads as text: its call markers.
        let preserved: Set<LlamaToken>
    }

    /// Thrown inside preparation; mapped to the backend's typed error at the boundary.
    private struct PromptOverflow: Error {
        let promptTokens: Int
    }

    /// The isolated half of a generation: everything that touches resident state, ending with the
    /// launch of the off-actor decode loop.
    private func startGeneration(_ request: LocalGenerationRequest, output: Output) {
        guard let resources else {
            output.finish(LlamaBackendError.notLoaded)
            return
        }
        guard activeGeneration == nil else {
            output.finish(LlamaBackendError.alreadyGenerating)
            return
        }
        let promptStartedAt = monotonicNanoseconds()
        // 1. A photo turn loads the vision file now, and only now (Plan PG P3). It is this
        //    generation's until the decode loop takes it, so any way out of here gives it back.
        var photo: PhotoTurn?
        defer { photo?.close() }
        var request = request
        if !request.images.isEmpty {
            // The photo goes with the words asked about it; a tool loop's later rounds are text only.
            guard let visionURL = resources.visionURL, request.toolTurn == nil else {
                output.finish(LocalInferenceError.visionNotAvailable)
                return
            }
            do {
                photo = try beginPhotoTurn(request.images, visionURL: visionURL, resources: resources)
            } catch {
                failPhoto(error, resources: resources, output: output)
                return
            }
            // The file took a moment to load, on this actor, where a cancel could not reach it.
            if Task.isCancelled {
                output.finish(CancellationError())
                return
            }
            request = Self.marked(request, with: photo?.marker ?? "")
        }

        let requested = request.maxOutputTokens > 0 ? request.maxOutputTokens : Self.defaultOutputTokens
        let reserveTokens = max(1, min(requested, resources.contextTokens - 1))
        let budget = max(1, resources.contextTokens - reserveTokens - (photo?.pictureTokens ?? 0))

        // 2–3. The prompt: rendered by `common/chat` for a tool turn (and for every turn of a model
        //      only it can render), by the fixed-list template otherwise; tokenized with the
        //      special-token handling the rendered text calls for; fitted to the context in
        //      batches so its start stays put (Plan MQ H3).
        let prepared: PreparedPrompt
        do {
            do {
                prepared = try preparePrompt(request, resources: resources, budget: budget)
            } catch is PromptOverflow where photo != nil {
                // As MLX does: the photo and the question over a short system prompt, before giving up.
                prepared = try preparePrompt(Self.compacted(request), resources: resources, budget: budget)
            }
            try photo?.split(prepared.text, addSpecial: prepared.addSpecial)
        } catch let overflow as PromptOverflow {
            // 4. Refuse before decode, with counts and never the prompt.
            let admission = LlamaPromptAdmission(promptTokens: overflow.promptTokens + (photo?.pictureTokens ?? 0),
                                                 reserveTokens: reserveTokens,
                                                 contextTokens: resources.contextTokens)
            PrivacyLog.localModel(.generationFailed,
                                  model: PrivacyToken(modelName: resources.installation.id.rawValue),
                                  count: admission.overflowTokens,
                                  total: resources.contextTokens,
                                  tokens: admission.promptTokens,
                                  detail: PrivacyToken("gguf-over-context"))
            output.finish(LlamaBackendError.promptTooLong(promptTokens: admission.promptTokens,
                                                          reserveTokens: admission.reserveTokens,
                                                          contextTokens: admission.contextTokens))
            return
        } catch let error as LlamaEngineError {
            if photo != nil {
                failPhoto(error, resources: resources, output: output)
            } else {
                output.finish(LlamaBackendError.engine(error))
            }
            return
        } catch {
            output.finish(LlamaBackendError.tokenizationFailed)
            return
        }

        // A photo turn's prompt is its text up to the first picture, then the rest in order: only the
        // text before a picture can be shared with another turn.
        let promptTokens = photo.map { $0.leading } ?? prepared.tokens
        guard !promptTokens.isEmpty else {
            output.finish(LlamaBackendError.tokenizationFailed)
            return
        }

        // 4. Refuse before decode, with counts and never the prompt.
        let admission = LlamaPromptAdmission(promptTokens: photo?.totalTokens ?? prepared.tokens.count,
                                             reserveTokens: reserveTokens,
                                             contextTokens: resources.contextTokens)
        guard admission.fits else {
            PrivacyLog.localModel(.generationFailed,
                                  model: PrivacyToken(modelName: resources.installation.id.rawValue),
                                  count: admission.overflowTokens,
                                  total: resources.contextTokens,
                                  tokens: admission.promptTokens,
                                  detail: PrivacyToken("gguf-over-context"))
            output.finish(LlamaBackendError.promptTooLong(
                promptTokens: admission.promptTokens,
                reserveTokens: admission.reserveTokens,
                contextTokens: admission.contextTokens))
            return
        }

        // Per-request sampling. The MLX adapter ignores `request.sampling` because MLX derives its
        // own; this runtime has no such existing policy, so the request's temperature and seed are
        // authoritative — and a pinned seed is what makes a generation reproducible in a test.
        // The replacement is built before the old chain is freed: a failed create must not leave a
        // resident model pointing at a freed sampler.
        let desiredSampling = LlamaSamplerOptions(request.sampling)
        var sampler = resources.sampler
        if desiredSampling != resources.samplerOptions {
            do {
                let replacement = try engine.createSampler(resources.model, options: desiredSampling)
                engine.freeSampler(resources.sampler)
                sampler = replacement
                self.resources?.sampler = replacement
                self.resources?.samplerOptions = desiredSampling
            } catch let error as LlamaEngineError {
                output.finish(LlamaBackendError.engine(error))
                return
            } catch {
                output.finish(error)
                return
            }
        }

        // Plan MQ P2: the family's lazy call grammar for this turn, or none. A grammar that cannot
        // be built leaves the turn unconstrained — its parser still reads the call — rather than
        // failing a turn the model may well answer in words.
        var parser: LlamaChatParserHandle?
        if let chat = prepared.chat {
            if chat.render.constrainsCalls, (prepared.fit?.kept ?? 0) > 0 {
                do {
                    try engine.setChatGrammar(sampler, model: resources.model, renderJSON: chat.renderJSON)
                } catch {
                    engine.clearGrammar(sampler)
                    PrivacyLog.localModel(.toolFormat, model: PrivacyToken(modelName: resources.installation.id.rawValue),
                                          detail: PrivacyToken("gguf-grammar-unavailable"))
                }
            } else {
                engine.clearGrammar(sampler)
            }
            if let templates = resources.chatTemplates {
                parser = try? engine.createChatParser(templates, requestJSON: chat.requestJSON)
            }
            noteChatFormat(chat.render.formatName, model: resources.installation.id)
        } else {
            engine.clearGrammar(sampler)
        }

        PrivacyLog.localModel(.generationStarted,
                              model: PrivacyToken(modelName: resources.installation.id.rawValue),
                              tokens: admission.promptTokens,
                              detail: PrivacyToken((prepared.chat == nil ? "gguf" : "gguf-chat")
                                                   + (photo == nil ? "" : "-photo")),
                              state: thermalToken())

        let plan = GenerationPlan(installationID: resources.installation.id,
                                  modelRevision: resources.installation.descriptor.revision,
                                  model: resources.model,
                                  context: resources.context,
                                  sampler: sampler,
                                  promptTokens: promptTokens,
                                  totalPromptTokens: admission.promptTokens,
                                  photo: photo,
                                  cachedTokens: cachedTokens,
                                  memoryCanTrim: resources.memoryCanTrim,
                                  snapshot: prefixSnapshot,
                                  stableStart: prepared.stableStart,
                                  batchTokens: resources.batchTokens,
                                  contextTokens: resources.contextTokens,
                                  maxOutputTokens: reserveTokens,
                                  stopSequences: request.stopSequences
                                      + (prepared.chat?.render.additionalStops ?? []),
                                  chat: prepared.chat.map { ChatPlan(parser: parser, preserved: $0.preserved) },
                                  fit: prepared.fit,
                                  headroomAfterLoadBytes: resources.headroomAfterLoadBytes,
                                  promptStartedAt: promptStartedAt)
        // The decode loop closes the photo from here on.
        photo = nil
        // What the cache holds is unknown until this generation reports back, and the snapshot is
        // the loop's until then.
        cachedTokens = []
        prefixSnapshot = nil

        // The assignment below happens before this method suspends or returns, so the loop's own
        // `finishGeneration()` — which needs this actor — cannot observe a nil slot and leave the
        // backend permanently "already generating". The caller's stream is finished only after it,
        // so a caller that starts the next generation the moment this one ends (the tool loop's
        // next round) never finds the slot still taken.
        generationID &+= 1
        let id = generationID
        // The loop runs off the main thread; the preview's callers expect the main thread
        // (`LocalPreviewDelivery`).
        let preview = request.previewSink.map(LocalPreviewDelivery.onMain)
        activeGeneration = Task { [weak self] in
            guard let self else { return }
            let (kept, failure) = await self.runLoop(plan, preview: preview, output: output)
            await self.finishGeneration(id, kept)
            output.finish(failure)
        }
    }

    private func finishGeneration(_ id: Int, _ kept: LoopResult) {
        guard id == generationID else {
            // Superseded: a newer generation owns the slot and the cache now.
            if let snapshot = kept.snapshot { engine.freeState(snapshot.state.handle) }
            return
        }
        activeGeneration = nil
        cachedTokens = kept.cached
        prefixSnapshot = kept.snapshot
    }

    /// Log the family `common/chat` recognised, as a token, once per model (Plan MQ P2).
    private func noteChatFormat(_ format: String, model: LocalModelID) {
        guard chatFormatLogged != format else { return }
        chatFormatLogged = format
        PrivacyLog.localModel(.toolFormat, model: PrivacyToken(modelName: model.rawValue),
                              detail: PrivacyToken("gguf-\(format)"))
    }

    // MARK: - Photos (Plan PG P3)

    /// One photo turn's vision file and split prompt. Closed exactly once, by whichever of
    /// `startGeneration` and the decode loop holds it when the turn ends; the two never overlap.
    private final class PhotoTurn: @unchecked Sendable {
        let engine: any LlamaEngine
        let vision: LlamaVisionHandle
        let pictures: [LlamaPicture]
        /// Stands for a picture in the prompt. Random, so nothing anyone writes can be taken for one.
        let marker: String
        /// What the pictures and the markers around them take of the context.
        let pictureTokens: Int
        private(set) var prompt: LlamaVisionPromptHandle?
        private(set) var chunks: [LlamaVisionChunk] = []
        private var isClosed = false

        init(engine: any LlamaEngine, vision: LlamaVisionHandle, pictures: [LlamaPicture], marker: String,
             pictureTokens: Int) {
            self.engine = engine
            self.vision = vision
            self.pictures = pictures
            self.marker = marker
            self.pictureTokens = pictureTokens
        }

        /// The prompt's text before its first picture.
        var leading: [LlamaToken] {
            if case .text(let tokens)? = chunks.first { return tokens }
            return []
        }

        /// Everything after `leading`.
        var rest: ArraySlice<LlamaVisionChunk> { chunks.dropFirst() }
        var totalTokens: Int { chunks.reduce(0) { $0 + $1.tokenCount } }

        /// Splits the rendered prompt. The last chunk has to be text: the first word of the reply is
        /// drawn from the token before it.
        func split(_ text: String, addSpecial: Bool) throws {
            let handle = try engine.createVisionPrompt(vision, text: text, addSpecial: addSpecial, pictures: pictures)
            prompt = handle
            chunks = engine.visionPromptChunks(handle)
            let seen = chunks.filter { if case .picture = $0 { return true } else { return false } }.count
            guard seen >= pictures.count, case .text(let last)? = chunks.last, !last.isEmpty else {
                throw LlamaEngineError.pictureFailed
            }
        }

        func close() {
            guard !isClosed else { return }
            isClosed = true
            if let prompt { engine.freeVisionPrompt(prompt) }
            engine.freeVision(vision)
        }
    }

    /// Opens the pictures, checks there is room, loads the vision file and measures what the pictures
    /// take. Everything it made is freed when it throws.
    private func beginPhotoTurn(_ images: [LocalImageInput], visionURL: URL, resources: Resources) throws -> PhotoTurn {
        let pictures = try images.map { image -> LlamaPicture in
            guard let picture = LlamaPicture.decode(image.data) else { throw LlamaBackendError.photoUnreadable }
            return picture
        }
        let marker = "<__photo_\(UUID().uuidString)__>"
        let options = LlamaVisionOptions(useGPU: !resources.loaded.runsOnCPU,
                                         maxPictureTokens: Self.maximumPhotoTokens, marker: marker)
        let available = availableProcessBytes()
        if available > 0 {
            let measured = engine.visionMemoryBytes(atPath: visionURL.path, options: options)
            let needed = Self.photoBytes(measured: measured,
                                         fileBytes: resources.installation.visionFile?.byteCount ?? 0)
            guard needed <= available else {
                throw LlamaBackendError.insufficientMemoryForPhoto(neededBytes: needed, availableBytes: available)
            }
        }
        let vision = try engine.loadVision(atPath: visionURL.path, context: resources.context, options: options)
        do {
            let alone = String(repeating: marker, count: pictures.count)
            let measure = try engine.createVisionPrompt(vision, text: alone, addSpecial: false, pictures: pictures)
            let tokens = engine.visionPromptChunks(measure).reduce(0) { $0 + $1.tokenCount }
            engine.freeVisionPrompt(measure)
            return PhotoTurn(engine: engine, vision: vision, pictures: pictures, marker: marker, pictureTokens: tokens)
        } catch {
            engine.freeVision(vision)
            throw error
        }
    }

    /// What a photo turn needs free: what the engine measured (or the file and an allowance for the
    /// encoder's work), and a reserve for the rest of the app.
    static func photoBytes(measured: Int64, fileBytes: Int64) -> Int64 {
        (measured > 0 ? measured : fileBytes + assumedVisionWorkingBytes) + photoReserveBytes
    }

    /// The request with a marker for each picture in front of the question, where these models were
    /// taught to expect the picture.
    static func marked(_ request: LocalGenerationRequest, with marker: String) -> LocalGenerationRequest {
        var messages = request.messages
        let markers = String(repeating: marker, count: request.images.count)
        if let last = messages.lastIndex(where: { $0.role == .user }) {
            messages[last] = .user(markers + messages[last].content)
        } else {
            messages.append(.user(markers))
        }
        return replacing(messages, in: request)
    }

    /// The question and its photo alone, over the short system prompt MLX's photo turns fall back to.
    static func compacted(_ request: LocalGenerationRequest) -> LocalGenerationRequest {
        let question = request.messages.last { $0.role == .user }
        return replacing([.system(Config.compactVisionTurnPrompt(from: systemText(request.messages)))]
                         + (question.map { [$0] } ?? []), in: request)
    }

    private static func replacing(_ messages: [LocalChatMessage],
                                  in request: LocalGenerationRequest) -> LocalGenerationRequest {
        LocalGenerationRequest(messages: messages, images: request.images,
                               maxOutputTokens: request.maxOutputTokens, sampling: request.sampling,
                               stopSequences: request.stopSequences, previewSink: request.previewSink,
                               toolTurn: request.toolTurn)
    }

    private func failPhoto(_ error: Error, resources: Resources, output: Output) {
        let typed = Self.photoError(error)
        PrivacyLog.localModel(.generationFailed,
                              model: PrivacyToken(modelName: resources.installation.id.rawValue),
                              detail: PrivacyToken("gguf-photo"),
                              error: SafeErrorSummary(typed))
        output.finish(typed)
    }

    /// An engine fault on a photo turn, in words the wearer can act on.
    static func photoError(_ error: Error) -> Error {
        guard let fault = error as? LlamaEngineError else { return error }
        switch fault {
        case .cancelled: return CancellationError()
        case .visionLoadFailed, .visionUnsupported: return LlamaBackendError.visionFileUnusable
        case .pictureFailed, .invalidArgument: return LlamaBackendError.photoFailed
        default: return LlamaBackendError.engine(fault)
        }
    }

    private static func loadedModel(_ installation: InstalledLocalModel, contextLength: Int,
                                    seesPhotos: Bool, cpuOnly: Bool) -> LocalLoadedModel {
        var capabilities: Set<LocalModelCapability> = [.text]
        if seesPhotos { capabilities.insert(.vision) }
        if installation.descriptor.supportsTools { capabilities.insert(.toolFriendly) }
        return LocalLoadedModel(id: installation.id, runtime: .llamaCpp, contextLength: contextLength,
                                capabilities: capabilities, runsOnCPU: cpuOnly)
    }

    /// The vision file on disk, whole, or nil. A damaged one leaves a model that answers over text.
    private func visionFileURL(_ installation: InstalledLocalModel) -> URL? {
        guard let file = installation.visionFile,
              let url = LocalModelPath.resolve(file.relativePath, under: directoryForInstallation(installation)),
              let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              (attributes[.size] as? NSNumber)?.int64Value == file.byteCount else { return nil }
        return url
    }

    // MARK: - Prompt

    /// The prompt for one request. Three routes:
    ///  - a tool turn, through `common/chat` (Plan MQ P2): the family's own rendering of the
    ///    system prompt, the earlier turns, this turn's calls and results and the tools, fitted by
    ///    `LocalToolFit` exactly as MLX fits them, the history then trimmed in batches;
    ///  - an ordinary turn on a model only `common/chat` can render (Gemma 4's template), the same
    ///    way with no tools;
    ///  - otherwise the fixed-list template, as Plan DZ shipped it, now trimmed in batches too. A
    ///    tool turn reaches this route only when `common/chat` could not read the model's
    ///    templates: its tools then go as the Hermes instruction, as MLX does with no format.
    private func preparePrompt(_ request: LocalGenerationRequest, resources: Resources,
                               budget: Int) throws -> PreparedPrompt {
        // The date line stays in the system prompt even for a cache that cannot be cut back.
        // Moved onto the turn (PR 1412), Qwen 3.5 read the time as something the technician said
        // and recorded it as a reading: restraint fell from 43/43 to 37/43 on the phone
        // (2026-12-13), for a handful of extra snapshot restores.
        let system = Self.systemText(request.messages)
        if let templates = resources.chatTemplates {
            if let toolTurn = request.toolTurn {
                do {
                    return try prepareChat(templates: templates, system: system, history: toolTurn.history,
                                           turn: toolTurn.turn, toolTurn: toolTurn, resources: resources,
                                           budget: budget)
                } catch let overflow as PromptOverflow {
                    throw overflow
                } catch where resources.templateProfile != nil {
                    // The template would not render this turn with its tools: the Hermes
                    // instruction over the fixed-list path, rather than no answer.
                    PrivacyLog.localModel(.toolFormat, model: PrivacyToken(modelName: resources.installation.id.rawValue),
                                          detail: PrivacyToken("gguf-render-failed"))
                }
            }
            if resources.templateProfile == nil {
                let messages = Self.loopMessages(request.messages)
                return try prepareChat(templates: templates, system: system,
                                       history: Array(messages.dropLast()), turn: Array(messages.suffix(1)),
                                       toolTurn: nil, resources: resources, budget: budget)
            }
        }
        guard let profile = resources.templateProfile else { throw LlamaEngineError.noChatTemplate }

        var messages = request.messages
        var fit: LocalToolFit.Report?
        if let toolTurn = request.toolTurn {
            // No `common/chat` for this model: the transcript in `messages` is already flattened by
            // the caller, and the tools go as text.
            if !toolTurn.tools.isEmpty, let first = messages.firstIndex(where: { $0.role == .system }) {
                messages[first] = .system(messages[first].content + toolTurn.fallbackInstructions)
            }
            fit = LocalToolFit.fit(toolTurn, rendersTools: false, budget: budget,
                                   window: resources.contextTokens) { _, _ in 0 }.report
        }
        let leadingSystem = messages.prefix { $0.role == .system }
        let rest = Array(messages.dropFirst(leadingSystem.count))
        let current = Array(rest.suffix(1))
        let history = Array(rest.dropLast())
        func rendered(_ kept: [LocalChatMessage]) throws -> (text: String, addSpecial: Bool, tokens: [LlamaToken]) {
            let turns = LlamaCppChatTemplate.turns(
                from: Array(leadingSystem) + kept + current,
                mergingSystemIntoFirstUser: profile.mergesSystemIntoFirstUser)
            // The fixed list never sets `enable_thinking`: write the template's own empty block,
            // as `common/chat` renders a tool turn, so a model that thinks by default does not.
            let rendered = try engine.applyChatTemplate(profile.template, turns: turns, addAssistantHeader: true)
                + (profile.thinkingOffOpener ?? "")
            let addSpecial = LlamaCppChatTemplate.shouldAddSpecialTokens(
                rendered: rendered, bosPiece: resources.bosPiece, vocabularyAddsBOS: resources.vocabularyAddsBOS)
            return (rendered, addSpecial,
                    try engine.tokenize(resources.model, text: rendered, addSpecial: addSpecial, parseSpecial: true))
        }
        guard let kept = try LocalModelBudget.historyFittingBudgetInBatches(
            history: history, budget: budget, startsExchange: { $0.role == .user },
            tokenCount: { try rendered($0).tokens.count }) else {
            throw PromptOverflow(promptTokens: try rendered([]).tokens.count)
        }
        if kept.count < history.count {
            PrivacyLog.localModel(.historyTrimmed, count: kept.count, total: history.count, tokens: budget)
        }
        let final = try rendered(kept)
        var prepared = PreparedPrompt(tokens: final.tokens, text: final.text, addSpecial: final.addSpecial,
                                      chat: nil, fit: fit)
        if !resources.memoryCanTrim {
            // The same system prompt over the probe alone: where the conversation's words begin.
            let probeTurns = LlamaCppChatTemplate.turns(
                from: Array(leadingSystem) + [.user(LlamaPromptCache.stableStartProbe)],
                mergingSystemIntoFirstUser: profile.mergesSystemIntoFirstUser)
            if let probe = try? engine.applyChatTemplate(profile.template, turns: probeTurns, addAssistantHeader: true),
               let probeTokens = try? engine.tokenize(resources.model, text: probe,
                                                      addSpecial: LlamaCppChatTemplate.shouldAddSpecialTokens(
                                                          rendered: probe, bosPiece: resources.bosPiece,
                                                          vocabularyAddsBOS: resources.vocabularyAddsBOS),
                                                      parseSpecial: true) {
                prepared.stableStart = LlamaPromptCache.stableStart(prompt: prepared.tokens, probe: probeTokens)
            }
        }
        return prepared
    }

    private func prepareChat(templates: LlamaChatTemplatesHandle, system: String,
                             history: [LocalToolLoop.Message], turn: [LocalToolLoop.Message],
                             toolTurn: LocalToolTurn?, resources: Resources,
                             budget: Int) throws -> PreparedPrompt {
        func rendered(_ messages: [LocalToolLoop.Message],
                      tools: [[String: Any]]) throws -> (request: String, json: String, render: LlamaToolChat.Render,
                                                        addSpecial: Bool, tokens: [LlamaToken]) {
            let request = LlamaToolChat.requestJSON(
                system: system, messages: messages, tools: tools, thinkingOff: toolTurn?.thinkingOff ?? true)
            let json = try engine.renderChat(templates, requestJSON: request)
            let render = try LlamaToolChat.render(json)
            let addSpecial = LlamaCppChatTemplate.shouldAddSpecialTokens(
                rendered: render.prompt, bosPiece: resources.bosPiece, vocabularyAddsBOS: resources.vocabularyAddsBOS)
            let tokens = try engine.tokenize(resources.model, text: render.prompt,
                                             addSpecial: addSpecial, parseSpecial: true)
            return (request, json, render, addSpecial, tokens)
        }

        // The definitions first, measured with no history (`LocalToolFit`, as MLX).
        var keptSpecs: [[String: Any]] = []
        var fit: LocalToolFit.Report?
        if let toolTurn {
            let fitted = try LocalToolFit.fit(toolTurn, rendersTools: true, budget: budget,
                                              window: resources.contextTokens) { kept, detail in
                try rendered(turn, tools: toolTurn.specs(kept: kept, detail: detail)).tokens.count
            }
            keptSpecs = fitted.turn.tools
            fit = fitted.report
        }

        // Then the history, into the room they leave, a batch at a time (Plan MQ H3).
        guard let kept = try LocalModelBudget.historyFittingBudgetInBatches(
            history: history, budget: budget, startsExchange: { $0.role == .user },
            tokenCount: { try rendered($0 + turn, tools: keptSpecs).tokens.count }) else {
            throw PromptOverflow(promptTokens: try rendered(turn, tools: []).tokens.count)
        }
        if kept.count < history.count {
            PrivacyLog.localModel(.historyTrimmed, count: kept.count, total: history.count, tokens: budget)
        }

        let final = try rendered(kept + turn, tools: keptSpecs)
        var preserved = Set<LlamaToken>()
        for piece in final.render.preservedTokens {
            let ids = (try? engine.tokenize(resources.model, text: piece, addSpecial: false, parseSpecial: true)) ?? []
            if ids.count == 1 { preserved.insert(ids[0]) }
        }
        var prepared = PreparedPrompt(tokens: final.tokens, text: final.render.prompt, addSpecial: final.addSpecial,
                                      chat: PreparedChat(requestJSON: final.request, renderJSON: final.json,
                                                         render: final.render, preserved: preserved),
                                      fit: fit)
        if !resources.memoryCanTrim,
           let probe = try? rendered([.user(LlamaPromptCache.stableStartProbe)], tools: keptSpecs) {
            // The same system prompt and tools over the probe alone: the system/tools section is
            // what the two share (Plan MQ). Rendered only for a cache that cannot be cut back.
            prepared.stableStart = LlamaPromptCache.stableStart(prompt: final.tokens, probe: probe.tokens)
        }
        return prepared
    }

    /// The leading system messages' text, joined as a template would join them.
    static func systemText(_ messages: [LocalChatMessage]) -> String {
        messages.prefix { $0.role == .system }
            .map(\.content)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    /// An ordinary turn's messages after the system prompt, as the loop's messages.
    static func loopMessages(_ messages: [LocalChatMessage]) -> [LocalToolLoop.Message] {
        messages.drop { $0.role == .system }.compactMap { message in
            switch message.role {
            case .user: return .user(message.content)
            case .assistant: return .assistant(message.content)
            case .system: return nil
            }
        }
    }

    /// A conversation rendered through `common/chat` keeps its user turn: the load-time proof for a
    /// template only `common/chat` can read.
    static func chatRendersAConversation(_ engine: any LlamaEngine, _ templates: LlamaChatTemplatesHandle) -> Bool {
        let probe = "OGPROBE-USER-7D2A"
        guard let json = try? engine.renderChat(templates, requestJSON: LlamaToolChat.requestJSON(
                  system: "OGPROBE-SYSTEM-7D2A", messages: [.user(probe)], tools: [], thinkingOff: true)),
              let render = try? LlamaToolChat.render(json) else { return false }
        return render.prompt.contains(probe)
    }

    // MARK: - Decode loop

    /// A tool turn's reading of its completion (Plan MQ P2).
    private struct ChatPlan: Sendable {
        /// Nil when the render's parser could not be built: the text is then returned unparsed, and
        /// the app's output policy reads it as it reads any other.
        let parser: LlamaChatParserHandle?
        let preserved: Set<LlamaToken>
    }

    /// A prefix snapshot (Plan MQ): a copy of the state after `tokens`, the exact start of an
    /// earlier prompt. Its bytes stay inside the wrapper; Swift holds the handle and the count.
    private struct PrefixSnapshot: Sendable {
        let state: LlamaStateSnapshot
        let tokens: [LlamaToken]
    }

    /// What a generation leaves for the next one: the tokens the cache holds, and the snapshot.
    private struct LoopResult: Sendable {
        let cached: [LlamaToken]
        let snapshot: PrefixSnapshot?

        static let forgotten = LoopResult(cached: [], snapshot: nil)
    }

    /// Everything the decode loop needs, captured so the loop can run off the actor.
    private struct GenerationPlan: Sendable {
        let installationID: LocalModelID
        /// Carried rather than looked up: the completion record runs off the actor, and reaching
        /// back for the installation there would be a hop for a value that cannot change mid-turn.
        let modelRevision: String
        let model: LlamaModelHandle
        let context: LlamaContextHandle
        let sampler: LlamaSamplerHandle
        /// The prompt; on a photo turn, its text before the first picture (Plan PG P3).
        let promptTokens: [LlamaToken]
        /// The whole prompt's length, pictures included.
        let totalPromptTokens: Int
        /// The photo turn's vision file and the rest of its prompt. The loop closes it.
        let photo: PhotoTurn?
        /// What the KV cache held when this generation was planned (Plan MQ H3).
        let cachedTokens: [LlamaToken]
        /// The cache can be cut back (the trim path, H3); false: the snapshot path (Plan MQ).
        let memoryCanTrim: Bool
        /// The snapshot the loop now owns, and where this prompt's stable start ends.
        let snapshot: PrefixSnapshot?
        let stableStart: Int?
        let batchTokens: Int
        let contextTokens: Int
        let maxOutputTokens: Int
        let stopSequences: [String]
        let chat: ChatPlan?
        let fit: LocalToolFit.Report?
        let headroomAfterLoadBytes: Int64
        let promptStartedAt: UInt64
    }

    /// Steps 5–10, off the actor so a cancel can reach it. Returns the tokens the KV cache holds
    /// afterwards and the snapshot to keep, or nothing when the generation did not finish (the
    /// cache is then unknown, and the snapshot is freed), with the error to finish the stream with.
    private nonisolated func runLoop(_ plan: GenerationPlan,
                                     preview: ((String) -> Void)?,
                                     output: Output) async -> (LoopResult, Error?) {
        defer {
            if let parser = plan.chat?.parser { engine.freeChatParser(parser) }
            plan.photo?.close()
        }
        let model = PrivacyToken(plan.installationID.rawValue)
        // 5. Where the prompt is read from. A cache that can be cut back keeps its shared prefix and
        //    drops the rest (Plan MQ H3): a turn that starts as the last one did prefills only from
        //    where they differ. One that cannot (a recurrent or hybrid model, Qwen 3.5) restores the
        //    snapshot of a stable start this prompt begins with, or reads from the start and saves
        //    one at its own stable start (Plan MQ). The sampler's penalty history is reset either
        //    way, or the previous turn's tokens would keep penalising this one.
        var kept = 0
        var source = LocalPromptSource.fromStart
        var snapshot = plan.snapshot
        var saveAt: Int?
        var savedBytes: Int?
        func forgetSnapshot() {
            if let held = snapshot { engine.freeState(held.state.handle) }
            snapshot = nil
        }
        if plan.memoryCanTrim {
            let keep = LlamaPromptCache.reusablePrefix(cached: plan.cachedTokens, prompt: plan.promptTokens)
            kept = min(max(0, engine.keepPrefix(plan.context, tokens: keep)), keep)
            if kept > 0 { source = .trimmedPrefix }
        } else {
            let step = LlamaPromptCache.snapshotStep(snapshot: snapshot?.tokens, prompt: plan.promptTokens,
                                                     stableStart: plan.stableStart)
            saveAt = step.saveAt
            if step.restore, let held = snapshot {
                if engine.restoreState(plan.context, held.state.handle) {
                    kept = step.resumeAt
                    source = .restoredSnapshot
                    PrivacyLog.localModel(.promptSnapshot, model: model, tokens: kept,
                                          detail: PrivacyToken("restored"))
                } else {
                    // The sequence is empty now: read from the start, and save afresh.
                    PrivacyLog.localModel(.promptSnapshot, model: model, tokens: held.tokens.count,
                                          detail: PrivacyToken("restoreFailed"))
                    forgetSnapshot()
                    saveAt = LlamaPromptCache.snapshotStep(snapshot: nil, prompt: plan.promptTokens,
                                                           stableStart: plan.stableStart).saveAt
                }
            } else {
                engine.clearMemory(plan.context)
            }
        }
        engine.resetSampler(plan.sampler)

        var accumulator = LlamaUTF8Accumulator()
        var matcher = LlamaStopSequenceMatcher(stopSequences: plan.stopSequences)
        var position = kept
        // What the context holds. The same as the position, except after a picture on a model that
        // places its parts by row and column: it takes more room than it moves the position on.
        var occupied = kept
        var photoSeconds = 0.0
        var generated = 0
        var firstTokenAt: UInt64?
        var decoded = plan.promptTokens
        // A tool turn's raw completion, call markers included, for `common/chat`'s parser.
        var raw = ""
        var previewShown = ""

        func emit(_ text: String) -> Bool {
            guard !text.isEmpty else { return false }
            let (safe, stop) = matcher.consume(text)
            if !safe.isEmpty {
                if let chat = plan.chat {
                    raw += safe
                    // The reply so far, without the call it may be starting, for the preview only.
                    if let preview, let parser = chat.parser,
                       let json = try? engine.parseChat(parser, text: raw, partial: true),
                       let parsed = try? LlamaToolChat.parsed(json) {
                        let delta = LlamaToolChat.previewDelta(shown: previewShown, current: parsed.content)
                        if !delta.isEmpty {
                            previewShown += delta
                            preview(delta)
                        }
                    }
                } else {
                    preview?(safe)
                    output.text(safe)
                }
            }
            return stop
        }

        do {
            // 6. Prompt decode from the first token the cache does not hold, partitioned to the
            //    context's own batch size, with a cancellation check between chunks.
            //    On the snapshot path a chunk ends at the stable start, where the state is copied.
            var offset = kept
            while offset < plan.promptTokens.count {
                if Task.isCancelled { throw CancellationError() }
                var end = min(offset + plan.batchTokens, plan.promptTokens.count)
                if let saveAt, offset < saveAt, end > saveAt { end = saveAt }
                let chunk = Array(plan.promptTokens[offset..<end])
                try engine.decode(plan.context,
                                  tokens: chunk,
                                  position: position,
                                  wantsLogitsForLast: end == plan.promptTokens.count && plan.photo == nil)
                position += chunk.count
                occupied += chunk.count
                offset = end
                if let target = saveAt, offset == target {
                    saveAt = nil
                    // The one it replaces goes first: two held at once would double the peak.
                    forgetSnapshot()
                    let copyStartedAt = monotonicNanoseconds()
                    do {
                        let state = try engine.saveState(plan.context, maximumBytes: Self.maximumSnapshotBytes)
                        snapshot = PrefixSnapshot(state: state, tokens: Array(plan.promptTokens[0..<target]))
                        savedBytes = state.bytes
                        PrivacyLog.localModel(.promptSnapshot, model: model, tokens: target,
                                              kilobytes: state.bytes / 1024, detail: PrivacyToken("saved"),
                                              milliseconds: Int((monotonicNanoseconds() &- copyStartedAt) / 1_000_000))
                    } catch {
                        PrivacyLog.localModel(.promptSnapshot, model: model, tokens: target,
                                              detail: PrivacyToken("saveFailed"), error: SafeErrorSummary(error))
                    }
                }
            }
            if let photo = plan.photo {
                (position, photoSeconds) = try decodeRest(of: photo, plan: plan, from: position)
                occupied += photo.totalTokens - plan.promptTokens.count
                // The vision file is as big as a small model: given back before the reply, not after it.
                engine.synchronize(plan.context)
                photo.close()
            }
            let promptDecodedAt = monotonicNanoseconds()
            let decodedPromptTokens = plan.totalPromptTokens - kept
            PrivacyLog.localModel(.promptDecoded,
                                  model: PrivacyToken(modelName: plan.installationID.rawValue),
                                  count: (decodedPromptTokens + plan.batchTokens - 1) / plan.batchTokens,
                                  total: kept,
                                  tokens: plan.totalPromptTokens,
                                  detail: PrivacyToken(plan.photo == nil ? "gguf" : "gguf-photo"),
                                  milliseconds: Int((promptDecodedAt &- plan.promptStartedAt)
                                                    / 1_000_000))

            // 7. One token at a time, stopping on end-of-generation, a stop sequence, cancellation,
            //    the output cap, or a full context.
            while generated < plan.maxOutputTokens {
                if Task.isCancelled { throw CancellationError() }
                let token = try engine.sample(plan.sampler, context: plan.context)
                if engine.isEndOfGeneration(plan.model, token: token) { break }

                generated += 1
                if firstTokenAt == nil { firstTokenAt = monotonicNanoseconds() }

                // 8. Bytes, not characters: the accumulator holds a split sequence until it is whole.
                //    A tool turn renders the family's call markers, which its parser reads.
                let special = plan.chat?.preserved.contains(token) ?? false
                if emit(accumulator.append(engine.tokenBytes(plan.model, token: token,
                                                             renderSpecial: special))) { break }

                guard occupied < plan.contextTokens else { break }
                try engine.decode(plan.context, tokens: [token], position: position,
                                  wantsLogitsForLast: true)
                // After a picture the cache is not a run of tokens, so only the text before it can be
                // shared with the next turn.
                if plan.photo == nil { decoded.append(token) }
                position += 1
                occupied += 1
            }

            if !matcher.hasStopped {
                _ = emit(accumulator.flush())
                let tail = matcher.flush()
                if !tail.isEmpty {
                    if plan.chat != nil {
                        raw += tail
                    } else {
                        preview?(tail)
                        output.text(tail)
                    }
                }
            }
            // 10. Drain the accelerator before anyone can free what it is still reading.
            engine.synchronize(plan.context)
            let finishedAt = monotonicNanoseconds()

            // What the runtime sent of a tool turn's tools, for the dispatcher — on the Hermes
            // fallback too, where every offered tool went as text.
            if let fit = plan.fit { output.event(.toolFit(fit)) }
            if let chat = plan.chat {
                // Plan MQ P2: the reply and its calls, read by the family's own parser. A completion
                // that is not the family's format is never a call: its text goes back as it came,
                // for the output policy to read.
                var content = raw
                var calls: [LocalToolCallEvent] = []
                if let parser = chat.parser {
                    if let json = try? engine.parseChat(parser, text: raw, partial: false),
                       let parsed = try? LlamaToolChat.parsed(json) {
                        content = parsed.content
                        calls = parsed.calls
                        if parsed.malformedCalls > 0 || !calls.isEmpty {
                            PrivacyLog.localModel(.toolCall, model: PrivacyToken(modelName: plan.installationID.rawValue),
                                                  count: calls.count, total: calls.count + parsed.malformedCalls,
                                                  detail: PrivacyToken("gguf-parsed"))
                        }
                    } else {
                        PrivacyLog.localModel(.toolCall, model: PrivacyToken(modelName: plan.installationID.rawValue),
                                              count: 0, detail: PrivacyToken("gguf-unparsed"))
                    }
                }
                if !content.isEmpty { output.text(content) }
                for call in calls { output.event(.toolCall(call)) }
            }
            var stats = Self.stats(plan, generated: generated, firstTokenAt: firstTokenAt, finishedAt: finishedAt)
            stats.promptSource = source
            stats.reusedPromptTokens = kept
            stats.snapshotBytes = savedBytes
            if let photo = plan.photo {
                stats.photoTokens = photo.pictureTokens
                stats.photoSeconds = photoSeconds
            }
            output.event(.stats(stats))
            recordCompletion(plan, generated: generated, firstTokenAt: firstTokenAt,
                             occupied: occupied)
            return (LoopResult(cached: decoded, snapshot: snapshot), nil)
        } catch is CancellationError {
            engine.synchronize(plan.context)
            forgetSnapshot()
            PrivacyLog.localModel(.generationFailed,
                                  model: PrivacyToken(modelName: plan.installationID.rawValue),
                                  count: generated,
                                  detail: PrivacyToken("gguf-cancelled"))
            return (.forgotten, CancellationError())
        } catch let error as LlamaEngineError {
            engine.synchronize(plan.context)
            forgetSnapshot()
            let mapped: Error
            if plan.photo != nil {
                mapped = Self.photoError(error)
            } else if error == .cancelled {
                mapped = CancellationError()
            } else {
                mapped = LlamaBackendError.engine(error)
            }
            PrivacyLog.localModel(.generationFailed,
                                  model: PrivacyToken(modelName: plan.installationID.rawValue),
                                  count: generated,
                                  detail: PrivacyToken("gguf"),
                                  error: SafeErrorSummary(mapped))
            return (.forgotten, mapped)
        } catch {
            engine.synchronize(plan.context)
            forgetSnapshot()
            return (.forgotten, error)
        }
    }

    /// A photo turn's prompt after its opening text: each picture through the encoder and into the
    /// context, and the text between and after them. Returns the position reached and the seconds the
    /// encoder took.
    private nonisolated func decodeRest(of photo: PhotoTurn, plan: GenerationPlan,
                                        from start: Int) throws -> (position: Int, encodeSeconds: Double) {
        guard let prompt = photo.prompt else { throw LlamaEngineError.pictureFailed }
        var position = start
        var encodeSeconds = 0.0
        for (offset, chunk) in photo.rest.enumerated() {
            let isLast = offset == photo.rest.count - 1
            switch chunk {
            case .picture(let index, _, let positions):
                if Task.isCancelled { throw CancellationError() }
                let startedAt = monotonicNanoseconds()
                try engine.encodePicture(photo.vision, prompt: prompt, index: index)
                encodeSeconds += Double(monotonicNanoseconds() &- startedAt) / 1_000_000_000
                if Task.isCancelled { throw CancellationError() }
                try engine.decodePicture(photo.vision, prompt: prompt, index: index, position: position)
                position += positions
            case .text(let tokens):
                var read = 0
                while read < tokens.count {
                    if Task.isCancelled { throw CancellationError() }
                    let end = min(read + plan.batchTokens, tokens.count)
                    try engine.decode(plan.context, tokens: Array(tokens[read..<end]), position: position,
                                      wantsLogitsForLast: isLast && end == tokens.count)
                    position += end - read
                    read = end
                }
            }
        }
        return (position, encodeSeconds)
    }

    /// The runtime's report for the qualification record (Plan MQ P3): time to first token as the
    /// prompt time (render, tokenize and the prefill the cache did not save), and the decode after it.
    private static func stats(_ plan: GenerationPlan, generated: Int, firstTokenAt: UInt64?,
                              finishedAt: UInt64) -> LocalGenerationStats {
        let first = firstTokenAt ?? finishedAt
        return LocalGenerationStats(promptTokens: plan.totalPromptTokens,
                                    generatedTokens: generated,
                                    promptSeconds: Double(first &- plan.promptStartedAt) / 1_000_000_000,
                                    generateSeconds: Double(finishedAt &- first) / 1_000_000_000,
                                    tokenCap: plan.maxOutputTokens,
                                    stoppedAtCap: generated >= plan.maxOutputTokens)
    }

    /// 9. Load and decode timings, token counts, context usage, headroom delta and thermal state —
    /// counts and enums only. Tokens per second is deliberately not a field: it is `count` over
    /// `duration`, and a derived number is one more thing that can disagree with its inputs.
    private nonisolated func recordCompletion(_ plan: GenerationPlan,
                                              generated: Int,
                                              firstTokenAt: UInt64?,
                                              occupied: Int) {
        let headroomNow = availableProcessBytes()
        let usage = plan.contextTokens > 0 ? (occupied * 100) / plan.contextTokens : 0
        let totalMilliseconds = milliseconds(since: plan.promptStartedAt)
        let firstTokenMilliseconds = firstTokenAt.map {
            Int(($0 &- plan.promptStartedAt) / 1_000_000)
        }
        PrivacyLog.localModel(.generationCompleted,
                              model: PrivacyToken(modelName: plan.installationID.rawValue),
                              count: generated,
                              total: plan.contextTokens,
                              tokens: plan.totalPromptTokens,
                              footprintMegabytes: megabytes(appFootprintBytes()),
                              headroomMegabytes: megabytes(headroomNow - plan.headroomAfterLoadBytes),
                              detail: PrivacyToken("gguf"),
                              milliseconds: totalMilliseconds,
                              firstTokenMilliseconds: firstTokenMilliseconds,
                              percent: usage,
                              state: thermalToken())
        // The diagnostics card reads exactly what the line above recorded — same counts, same
        // clock, same headroom reading — so there is one measurement with two readers.
        recordDiagnostics(LocalRuntimeDiagnosticsSample(
            kind: .generation,
            modelID: plan.installationID,
            runtime: .llamaCpp,
            modelRevision: plan.modelRevision,
            contextTokens: plan.contextTokens,
            promptTokens: plan.totalPromptTokens,
            generatedTokens: generated,
            firstTokenMilliseconds: firstTokenMilliseconds,
            totalMilliseconds: totalMilliseconds,
            headroomDeltaBytes: headroomNow - plan.headroomAfterLoadBytes,
            footprintBytes: appFootprintBytes(),
            thermalState: .init(thermalState()),
            recordedAt: Date()))
    }

    // MARK: - Cancellation

    /// Stop the in-flight generation and wait until it has actually stopped — the coordinator
    /// unloads immediately after this returns.
    func cancelGeneration() async {
        guard let task = activeGeneration else { return }
        activeGeneration = nil
        if let resources { engine.setCancelled(resources.context, true) }
        task.cancel()
        // Awaiting the task suspends this actor, which is what lets the loop's own
        // `finishGeneration()` hop back in. The alternative — spinning — would deadlock.
        await task.value
        if let resources {
            // 10. The flag stops new work; synchronize is what makes the *outstanding* work safe
            //     to free. Clearing the flag afterwards leaves the context usable for the next turn.
            engine.synchronize(resources.context)
            engine.setCancelled(resources.context, false)
        }
    }

    // MARK: - Installation

    /// Re-validate the manifest and return the weights file's URL.
    ///
    /// The digest is *not* recomputed here: rehashing several gigabytes on every load would add
    /// seconds to a cold start for a check the installer already made against the same bytes. What
    /// is checked is what can change after installation — presence, containment, and size.
    private func resolveWeights(_ installation: InstalledLocalModel) throws -> URL {
        let files = installation.validatedFiles.isEmpty ? installation.descriptor.files
                                                        : installation.validatedFiles
        // Sorted so a sharded model resolves to its first shard deterministically; the engine
        // follows the split from there.
        let weights = files.filter { $0.role == .weights }
            .sorted { $0.relativePath < $1.relativePath }
        guard let first = weights.first else {
            throw LlamaBackendError.weightsMissing(installation.id)
        }
        let root = directoryForInstallation(installation)
        guard let url = LocalModelPath.resolve(first.relativePath, under: root) else {
            throw LlamaBackendError.installationIncomplete(installation.id)
        }
        guard fileManager.fileExists(atPath: url.path) else {
            throw LlamaBackendError.weightsMissing(installation.id)
        }
        if first.byteCount > 0 {
            let attributes = try? fileManager.attributesOfItem(atPath: url.path)
            let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            guard size == first.byteCount else {
                throw LlamaBackendError.installationIncomplete(installation.id)
            }
        }
        return url
    }

    /// Bytes the KV cache may claim: what the process can still allocate, less the weights it is
    /// about to resident and the runtime's own working set. `0` when there is no budget to speak of
    /// (simulator, Mac), which leaves the context unclamped by memory — the same "unknown is not
    /// zero" rule `MemoryHeadroom` already applies.
    private func contextBudgetBytes(available: Int64, installation: InstalledLocalModel) -> Int64 {
        guard available > 0 else { return 0 }
        let committed = installation.descriptor.estimatedWeightsBytes
            + LocalModelBudget.workingSetBytes(for: .llamaCpp)
            + max(0, installation.descriptor.minimumHeadroomBytes)
        return max(0, available - committed)
    }

    // MARK: - Diagnostics helpers

    private nonisolated func megabytes(_ bytes: Int64) -> Int { Int(bytes / (1024 * 1024)) }

    private nonisolated func milliseconds(since start: UInt64) -> Int {
        Int((monotonicNanoseconds() &- start) / 1_000_000)
    }

    private nonisolated func thermalToken() -> PrivacyToken {
        switch thermalState() {
        case .nominal: return PrivacyToken("nominal")
        case .fair: return PrivacyToken("fair")
        case .serious: return PrivacyToken("serious")
        case .critical: return PrivacyToken("critical")
        @unknown default: return PrivacyToken("unknown")
        }
    }
}
