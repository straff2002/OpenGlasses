import XCTest
@testable import OpenGlasses

/// Plan MQ P2 — a GGUF tool turn through the backend and the shipped `LocalToolLoop`, and the KV
/// cache's prefix reuse (H3).
///
/// The fake engine scripts loading, tokenizing, decoding and sampling, and hands every chat call
/// to the real `common/chat` bridge with Gemma 4's template, so a turn is rendered and its calls
/// parsed exactly as on a phone while its "model" says what the test wrote.
final class LlamaCppToolTurnTests: XCTestCase {

    // MARK: - Fake engine

    private final class ChatFakeEngine: LlamaEngine, @unchecked Sendable {
        private let real = LlamaCppEngine()
        private let lock = NSLock()
        private let templateSource: String

        /// What each generation says, piece by piece; one list per generation, in order.
        var replies: [[String]] = []
        /// What `keepPrefix` answers; nil keeps whatever is asked.
        var keepPrefixOverride: Int?
        /// The legacy fixed-list template renders (as for a model that has both); false refuses it,
        /// as llama.cpp's fixed list refuses Gemma 4's.
        var legacyTemplateWorks = true
        var chatTemplatesAvailable = true
        /// False plays a recurrent or hybrid model (Qwen 3.5): the snapshot path (Plan MQ).
        var canTrim = true
        /// Whether a restore works.
        var restoreWorks = true
        /// A decode at or after this many decode calls throws (an engine fault mid-turn).
        var failDecodeAfter: Int?
        /// Each decode sleeps this long, so a cancel can land mid-prefill.
        var decodeDelay: TimeInterval = 0

        private var _generation = -1
        private var _sampleIndex = 0
        private var _requests: [String] = []
        private var _keepAsked: [Int] = []
        private var _decodes: [(count: Int, position: Int)] = []
        private var _grammarSet = 0
        private var _grammarCleared = 0
        private var _position = 0
        private var _nextSnapshot: UInt = 100
        private var _saved: [(handle: UInt, position: Int)] = []
        private var _restored: [UInt] = []
        private var _freed: [UInt] = []
        private var _cleared = 0
        private var _tokenized: [String] = []

        init(templateSource: String) { self.templateSource = templateSource }

        var requests: [String] { lock.lock(); defer { lock.unlock() }; return _requests }
        var keepAsked: [Int] { lock.lock(); defer { lock.unlock() }; return _keepAsked }
        var decodes: [(count: Int, position: Int)] { lock.lock(); defer { lock.unlock() }; return _decodes }
        var grammarSet: Int { lock.lock(); defer { lock.unlock() }; return _grammarSet }
        var grammarCleared: Int { lock.lock(); defer { lock.unlock() }; return _grammarCleared }
        /// Each snapshot saved, with the position the sequence had reached.
        var saved: [(handle: UInt, position: Int)] { lock.lock(); defer { lock.unlock() }; return _saved }
        var restored: [UInt] { lock.lock(); defer { lock.unlock() }; return _restored }
        var freed: [UInt] { lock.lock(); defer { lock.unlock() }; return _freed }
        var cleared: Int { lock.lock(); defer { lock.unlock() }; return _cleared }
        /// Every text tokenized, in order: what the fixed-list path rendered.
        var tokenized: [String] { lock.lock(); defer { lock.unlock() }; return _tokenized }

        private static let endOfGeneration: LlamaToken = 9_999

        func loadModel(atPath path: String, options: LlamaModelOptions) throws -> LlamaModelHandle {
            LlamaModelHandle(bits: 1)
        }
        func freeModel(_ model: LlamaModelHandle) {}
        func metadataValue(_ model: LlamaModelHandle, key: String) -> String? {
            ["general.architecture": "gemma4", "gemma4.context_length": "8192", "gemma4.block_count": "16",
             "gemma4.embedding_length": "1024", "gemma4.attention.head_count": "16",
             "gemma4.attention.head_count_kv": "4"][key]
        }
        func chatTemplate(_ model: LlamaModelHandle, named name: String?) -> String? { templateSource }
        func trainingContextTokens(_ model: LlamaModelHandle) -> Int { 8192 }
        func vocabularyAddsBOS(_ model: LlamaModelHandle) -> Bool { true }
        func beginningOfSequencePiece(_ model: LlamaModelHandle) -> String? { "<bos>" }
        func isEndOfGeneration(_ model: LlamaModelHandle, token: LlamaToken) -> Bool { token == Self.endOfGeneration }

        func applyChatTemplate(_ template: String, turns: [LlamaChatTurn], addAssistantHeader: Bool) throws -> String {
            guard legacyTemplateWorks else { throw LlamaEngineError.templateFailed }
            var out = ""
            for turn in turns { out += "<|start|>\(turn.role)\n\(turn.content)<|end|>\n" }
            if addAssistantHeader { out += "<|start|>assistant\n" }
            return out
        }

        /// One token per four bytes, numbered from the text's own bytes so that two prompts that
        /// start alike tokenize alike — what prefix reuse needs to see.
        func tokenize(_ model: LlamaModelHandle, text: String, addSpecial: Bool, parseSpecial: Bool) throws -> [LlamaToken] {
            lock.lock(); _tokenized.append(text); lock.unlock()
            let bytes = Array(text.utf8)
            return stride(from: 0, to: bytes.count, by: 4).map { start in
                let chunk = bytes[start..<min(start + 4, bytes.count)]
                return LlamaToken(chunk.reduce(7) { ($0 &* 31 &+ Int($1)) & 0x3FFF_FFFF })
            }
        }

        func tokenBytes(_ model: LlamaModelHandle, token: LlamaToken) -> [UInt8] {
            lock.lock(); defer { lock.unlock() }
            guard _generation >= 0, _generation < replies.count else { return [] }
            let index = Int(token)
            guard index >= 0, index < replies[_generation].count else { return [] }
            return Array(replies[_generation][index].utf8)
        }

        func createContext(_ model: LlamaModelHandle, options: LlamaContextOptions) throws -> LlamaContextHandle {
            LlamaContextHandle(bits: 2)
        }
        func freeContext(_ context: LlamaContextHandle) {}
        func contextTokens(_ context: LlamaContextHandle) -> Int { 4096 }
        func batchTokens(_ context: LlamaContextHandle) -> Int { 512 }
        func clearMemory(_ context: LlamaContextHandle) {
            lock.lock(); _cleared += 1; _position = 0; lock.unlock()
        }
        func setCancelled(_ context: LlamaContextHandle, _ cancelled: Bool) {}
        func synchronize(_ context: LlamaContextHandle) {}

        func decode(_ context: LlamaContextHandle, tokens: [LlamaToken], position: Int, wantsLogitsForLast: Bool) throws {
            if decodeDelay > 0 { Thread.sleep(forTimeInterval: decodeDelay) }
            lock.lock(); defer { lock.unlock() }
            if let failDecodeAfter, _decodes.count >= failDecodeAfter { throw LlamaEngineError.decodeFailed }
            _decodes.append((tokens.count, position))
            _position = position + tokens.count
        }

        func memoryCanTrim(_ model: LlamaModelHandle) -> Bool { canTrim }

        func saveState(_ context: LlamaContextHandle, maximumBytes: Int) throws -> LlamaStateSnapshot {
            lock.lock(); defer { lock.unlock() }
            _nextSnapshot += 1
            _saved.append((_nextSnapshot, _position))
            return LlamaStateSnapshot(handle: LlamaStateSnapshotHandle(bits: _nextSnapshot), bytes: _position * 1_000)
        }

        func restoreState(_ context: LlamaContextHandle, _ snapshot: LlamaStateSnapshotHandle) -> Bool {
            lock.lock(); defer { lock.unlock() }
            _restored.append(snapshot.bits)
            if !restoreWorks { _position = 0 }
            return restoreWorks
        }

        func freeState(_ snapshot: LlamaStateSnapshotHandle) {
            lock.lock(); _freed.append(snapshot.bits); lock.unlock()
        }

        func createSampler(_ model: LlamaModelHandle, options: LlamaSamplerOptions) throws -> LlamaSamplerHandle {
            LlamaSamplerHandle(bits: 3)
        }
        func freeSampler(_ sampler: LlamaSamplerHandle) {}

        /// Called once at the start of every generation: the next scripted reply begins.
        func resetSampler(_ sampler: LlamaSamplerHandle) {
            lock.lock(); _generation += 1; _sampleIndex = 0; lock.unlock()
        }

        func sample(_ sampler: LlamaSamplerHandle, context: LlamaContextHandle) throws -> LlamaToken {
            lock.lock(); defer { lock.unlock() }
            let index = _sampleIndex
            _sampleIndex += 1
            guard _generation < replies.count, index < replies[_generation].count else { return Self.endOfGeneration }
            return LlamaToken(index)
        }

        func keepPrefix(_ context: LlamaContextHandle, tokens: Int) -> Int {
            lock.lock(); _keepAsked.append(tokens); lock.unlock()
            return keepPrefixOverride ?? tokens
        }

        // The chat calls are the real bridge's.

        func chatTemplates(_ model: LlamaModelHandle) throws -> LlamaChatTemplatesHandle {
            guard chatTemplatesAvailable else { throw LlamaEngineError.noChatTemplate }
            return try real.chatTemplates(source: templateSource, bosToken: "<bos>", eosToken: "<eos>")
        }
        func chatTemplates(source: String, bosToken: String, eosToken: String) throws -> LlamaChatTemplatesHandle {
            try real.chatTemplates(source: source, bosToken: bosToken, eosToken: eosToken)
        }
        func freeChatTemplates(_ templates: LlamaChatTemplatesHandle) { real.freeChatTemplates(templates) }
        func renderChat(_ templates: LlamaChatTemplatesHandle, requestJSON: String) throws -> String {
            lock.lock(); _requests.append(requestJSON); lock.unlock()
            return try real.renderChat(templates, requestJSON: requestJSON)
        }
        func createChatParser(_ templates: LlamaChatTemplatesHandle, requestJSON: String) throws -> LlamaChatParserHandle {
            try real.createChatParser(templates, requestJSON: requestJSON)
        }
        func freeChatParser(_ parser: LlamaChatParserHandle) { real.freeChatParser(parser) }
        func parseChat(_ parser: LlamaChatParserHandle, text: String, partial: Bool) throws -> String {
            try real.parseChat(parser, text: text, partial: partial)
        }
        func setChatGrammar(_ sampler: LlamaSamplerHandle, model: LlamaModelHandle, renderJSON: String) throws {
            lock.lock(); _grammarSet += 1; lock.unlock()
        }
        func clearGrammar(_ sampler: LlamaSamplerHandle) {
            lock.lock(); _grammarCleared += 1; lock.unlock()
        }
    }

    // MARK: - Fixtures

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("gguf-tool-turn-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private static func gemmaTemplate() throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ChatTemplates/google-gemma-4-31B-it.jinja"), encoding: .utf8)
    }

    /// Qwen 3.5's template: it renders the tools first, ahead of the system prompt.
    private static func qwenTemplate() throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ChatTemplates/Qwen3.5-4B.jinja"), encoding: .utf8)
    }

    private func loadedBackend(_ engine: ChatFakeEngine) async throws -> LlamaCppLocalInferenceBackend {
        let weights = directory.appendingPathComponent("model.gguf")
        try Data(repeating: 0x47, count: 1024).write(to: weights)
        let file = LocalModelFile(relativePath: "model.gguf", byteCount: 1024,
                                  sha256: String(repeating: "a", count: 64), role: .weights)
        let id = "ggml-org/gemma-4-E2B-it-GGUF#gemma-4-E2B-it-Q4_0.gguf"
        let installation = InstalledLocalModel(
            descriptor: LocalModelDescriptor(id: LocalModelID(id), displayName: "Test", runtime: .llamaCpp,
                                             repositoryID: "ggml-org/gemma-4-E2B-it-GGUF", revision: "abc123",
                                             files: [file], capabilities: [.text], contextLength: 4096,
                                             estimatedWeightsBytes: 1_000, estimatedWorkingBytes: 1_000,
                                             minimumHeadroomBytes: 0),
            storage: .managed(directoryName: LocalModelID(id).storageComponent),
            installedAt: Date(timeIntervalSince1970: 0),
            validatedFiles: [file])
        let root = directory!
        let backend = LlamaCppLocalInferenceBackend(
            engine: engine, directoryForInstallation: { _ in root }, availableProcessBytes: { 0 },
            appFootprintBytes: { 0 }, thermalState: { .nominal }, monotonicNanoseconds: { 0 },
            isRuntimeEnabled: { true }, recordDiagnostics: { _ in })
        _ = try await backend.load(installation, configuration: LocalLoadConfiguration(contextLength: 4096))
        return backend
    }

    private static let readingSpec = OnDeviceToolSchema.localToolSpec(
        name: "reading", description: "Log a measured value on the open job.",
        parameters: ["type": "object",
                     "properties": ["value": ["type": "number", "description": "The value."],
                                    "unit": ["type": "string", "enum": ["psi", "kPa"]]],
                     "required": ["value"]])

    private static let fieldSessionSpec = OnDeviceToolSchema.localToolSpec(
        name: "field_session", description: "Open, pause or close the job.",
        parameters: ["type": "object",
                     "properties": ["action": ["type": "string", "enum": ["start", "pause", "end"]]],
                     "required": ["action"]])

    /// One pass of the loop, the way `LLMService.sendLocal` sends it through the coordinator.
    private func generate(_ backend: LlamaCppLocalInferenceBackend, history: [LocalToolLoop.Message],
                          request: LocalToolLoop.GenerationRequest,
                          specs: [[String: Any]] = [readingSpec],
                          system: String = "You are Avenkin.") async throws -> LocalToolLoop.Generation {
        let toolTurn = LocalToolTurn.forLoopPass(history: history, request: request,
                                                 toolSpecs: specs,
                                                 compactToolSpecs: specs,
                                                 fallbackInstructions: "\nUse <tool_call>.")
        let flat = LocalToolTranscript.flattened(request.messages)
        let seam = LocalGenerationRequest(
            messages: MLXPromptAdapter.compose(systemPrompt: system, history: Array(flat.dropLast()),
                                               userMessage: flat.last?.content ?? ""),
            maxOutputTokens: 128, toolTurn: toolTurn)
        var text = ""
        var calls: [LocalToolCallEvent] = []
        var fit: LocalToolFit.Report?
        var stats: LocalGenerationStats?
        for try await event in backend.generateEvents(seam) {
            switch event {
            case .text(let chunk): text += chunk
            case .toolCall(let call): calls.append(call)
            case .toolFit(let report): fit = report
            case .stats(let report): stats = report
            }
        }
        return LocalToolLoop.Generation(text: text, toolCalls: calls, stats: stats, toolFit: fit)
    }

    private func configuration() -> LocalToolLoop.Configuration {
        var configuration = LocalToolLoop.Configuration()
        configuration.assistantName = "Avenkin"
        return configuration
    }

    // MARK: - The tool turn reaches LocalToolLoop

    func testAGemmaCallParsedByCommonChatRunsThroughTheLoop() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.gemmaTemplate())
        engine.replies = [
            ["<|tool_call>", "call:reading{", "unit:<|\"|>psi<|\"|>,", "value:60}", "<tool_call|>"],
            ["Logged ", "60 psi on the low side."],
        ]
        let backend = try await loadedBackend(engine)
        var executed: [LocalToolLoop.Call] = []
        let outcome = try await LocalToolLoop.run(
            history: [], userMessage: "Log 60 psi on the low side", configuration: configuration(),
            generateTurn: { request in try await self.generate(backend, history: [], request: request) },
            execute: { call in
                executed.append(call)
                return LocalToolLoop.ExecutionResult(text: "Logged 60 psi, low side.")
            })

        XCTAssertEqual(executed.map(\.name), ["reading"])
        XCTAssertEqual(executed.first?.canonicalArguments, #"{"unit":"psi","value":60}"#)
        XCTAssertEqual(outcome.text, "Logged 60 psi on the low side.")
        XCTAssertEqual(outcome.endReason, .answered)

        // The second pass carried the call and its result back in the roles the template reads.
        let second = try XCTUnwrap(engine.requests.last)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(second.utf8)) as? [String: Any])
        let roles = (request["messages"] as? [[String: Any]])?.compactMap { $0["role"] as? String }
        XCTAssertEqual(roles, ["system", "user", "assistant", "tool"])
        XCTAssertGreaterThan(engine.grammarSet, 0, "the family's lazy grammar went on the sampler")
    }

    func testTheGenerationReportsItsFitAndItsStats() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.gemmaTemplate())
        engine.replies = [["All ", "good."]]
        let backend = try await loadedBackend(engine)
        let generation = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user("How's it going?")], toolsOffered: true, purpose: .initial, round: 0))
        XCTAssertEqual(generation.text, "All good.")
        XCTAssertEqual(generation.toolCalls, [])
        XCTAssertEqual(generation.toolFit?.keptNames, ["reading"], "the dispatcher learns what was declared")
        XCTAssertEqual(generation.stats?.generatedTokens, 2)
        XCTAssertEqual(generation.stats?.tokenCap, 128)
        XCTAssertFalse(generation.stats?.isCut ?? true)
    }

    func testAMalformedCallIsNeverRun() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.gemmaTemplate())
        // Cut off by the cap mid-arguments, then a plain answer on the correction.
        engine.replies = [["<|tool_call>", "call:reading{", "value:"], ["Sorry, say that again?"]]
        let backend = try await loadedBackend(engine)
        let generation = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user("Log 60 psi")], toolsOffered: true, purpose: .initial, round: 0))
        XCTAssertEqual(generation.toolCalls, [], "half a call never reaches the dispatcher")
    }

    func testWithToolsWithheldNoGrammarIsApplied() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.gemmaTemplate())
        engine.replies = [["Done."]]
        let backend = try await loadedBackend(engine)
        _ = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user("Log 60 psi")], toolsOffered: false, purpose: .final, round: 0))
        XCTAssertEqual(engine.grammarSet, 0)
        XCTAssertGreaterThan(engine.grammarCleared, 0)
        let request = try XCTUnwrap(engine.requests.last)
        XCTAssertFalse(request.contains("\"tools\""), "withheld tools are not rendered")
    }

    func testAModelOnlyCommonChatCanRenderStillLoadsAndAnswers() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.gemmaTemplate())
        engine.legacyTemplateWorks = false   // llama.cpp's fixed list does not know Gemma 4's template
        engine.replies = [["Hello", " there."]]
        let backend = try await loadedBackend(engine)
        var text = ""
        for try await chunk in backend.generate(LocalGenerationRequest(
            messages: [.system("Be brief."), .user("Hi?")], maxOutputTokens: 64)) { text += chunk }
        XCTAssertEqual(text, "Hello there.")
        XCTAssertFalse(engine.requests.isEmpty, "rendered by common/chat")
    }

    func testWithoutCommonChatAToolTurnFallsBackToTheHermesInstruction() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.gemmaTemplate())
        engine.chatTemplatesAvailable = false
        engine.replies = [["Okay."]]
        let backend = try await loadedBackend(engine)
        let generation = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user("Log 60 psi")], toolsOffered: true, purpose: .initial, round: 0))
        XCTAssertEqual(generation.text, "Okay.")
        XCTAssertEqual(generation.toolFit?.keptNames, ["reading"], "not fitted: the instruction is text")
        XCTAssertTrue(engine.requests.isEmpty)
    }

    // MARK: - Prefix reuse (Plan MQ H3)

    func testTheSecondRoundOfALoopPrefillsOnlyWhatIsNew() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.gemmaTemplate())
        engine.replies = [
            ["<|tool_call>", "call:reading{value:60}", "<tool_call|>"],
            ["Logged."],
        ]
        let backend = try await loadedBackend(engine)
        _ = try await LocalToolLoop.run(
            history: [], userMessage: "Log 60 psi", configuration: configuration(),
            generateTurn: { request in try await self.generate(backend, history: [], request: request) },
            execute: { _ in LocalToolLoop.ExecutionResult(text: "Logged 60 psi.") })

        XCTAssertEqual(engine.keepAsked.first, 0, "nothing cached before the first generation")
        let second = try XCTUnwrap(engine.keepAsked.dropFirst().first)
        XCTAssertGreaterThan(second, 0, "the round after the call keeps the shared start")
        // The second prompt's prefill starts where the cache left off, not at 0.
        XCTAssertTrue(engine.decodes.contains { $0.position == second && $0.count > 1 },
                      "prefill resumes at the kept prefix")
        XCTAssertEqual(engine.decodes.filter { $0.position == 0 }.count, 1, "only the first prompt read from 0")
        XCTAssertTrue(engine.saved.isEmpty && engine.restored.isEmpty,
                      "a cache that can be cut back keeps its trim path: no snapshot")
    }

    func testTheTrimPathReportsATrimmedPrefix() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.gemmaTemplate())
        engine.replies = [["One."], ["Two."]]
        let backend = try await loadedBackend(engine)
        let first = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user("First?")], toolsOffered: true, purpose: .initial, round: 0))
        let second = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user("Second?")], toolsOffered: true, purpose: .initial, round: 0))
        XCTAssertEqual(first.stats?.promptSource, .fromStart)
        XCTAssertEqual(second.stats?.promptSource, .trimmedPrefix)
        XCTAssertEqual(second.stats?.reusedPromptTokens, engine.keepAsked.last)
        XCTAssertNil(second.stats?.snapshotBytes)
    }

    func testACacheThatCannotBeCutBackIsReadFromTheStart() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.gemmaTemplate())
        engine.keepPrefixOverride = 0   // a recurrent model's state, say
        engine.replies = [["One."], ["Two."]]
        let backend = try await loadedBackend(engine)
        for turn in ["First?", "Second?"] {
            _ = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
                messages: [.user(turn)], toolsOffered: false, purpose: .initial, round: 0))
        }
        XCTAssertGreaterThan(engine.keepAsked.last ?? 0, 0, "the shared start was asked for")
        XCTAssertEqual(engine.decodes.filter { $0.position == 0 }.count, 2, "and both prompts prefilled from 0")
    }

    func testAnUnloadLeavesNothingToReuse() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.gemmaTemplate())
        engine.replies = [["One."], ["Two."]]
        let backend = try await loadedBackend(engine)
        _ = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user("First?")], toolsOffered: false, purpose: .initial, round: 0))
        await backend.unload()
        _ = try await loadedBackendReload(backend)
        _ = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user("First?")], toolsOffered: false, purpose: .initial, round: 0))
        XCTAssertEqual(engine.keepAsked.last, 0, "an unloaded cache is not trusted")
    }

    private func loadedBackendReload(_ backend: LlamaCppLocalInferenceBackend) async throws -> LocalLoadedModel {
        let file = LocalModelFile(relativePath: "model.gguf", byteCount: 1024,
                                  sha256: String(repeating: "a", count: 64), role: .weights)
        let id = "ggml-org/gemma-4-E2B-it-GGUF#gemma-4-E2B-it-Q4_0.gguf"
        return try await backend.load(InstalledLocalModel(
            descriptor: LocalModelDescriptor(id: LocalModelID(id), displayName: "Test", runtime: .llamaCpp,
                                             repositoryID: "ggml-org/gemma-4-E2B-it-GGUF", revision: "abc123",
                                             files: [file], capabilities: [.text], contextLength: 4096,
                                             estimatedWeightsBytes: 1_000, estimatedWorkingBytes: 1_000,
                                             minimumHeadroomBytes: 0),
            storage: .managed(directoryName: LocalModelID(id).storageComponent),
            installedAt: Date(timeIntervalSince1970: 0), validatedFiles: [file]),
                                      configuration: LocalLoadConfiguration(contextLength: 4096))
    }

    // MARK: - Prefix snapshot (Plan MQ), a cache that cannot be cut back

    /// A Qwen 3.5-style backend: its template puts the tools first and its cache cannot be cut back.
    private func snapshotBackend(_ engine: ChatFakeEngine) async throws -> LlamaCppLocalInferenceBackend {
        engine.canTrim = false
        return try await loadedBackend(engine)
    }

    private func turn(_ backend: LlamaCppLocalInferenceBackend, _ words: String,
                      system: String = "You are Avenkin.") async throws -> LocalToolLoop.Generation {
        try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user(words)], toolsOffered: true, purpose: .initial, round: 0), system: system)
    }

    func testASnapshotIsSavedAtTheStableStartAndRestoredOnThePromptThatBeginsWithIt() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.qwenTemplate())
        engine.replies = [["One."], ["Two."]]
        let backend = try await snapshotBackend(engine)

        let first = try await turn(backend, "First question?")
        let saved = try XCTUnwrap(engine.saved.first, "the first prompt saves its stable start")
        XCTAssertEqual(engine.saved.count, 1)
        XCTAssertGreaterThanOrEqual(saved.position, LlamaPromptCache.minimumSnapshotTokens)
        XCTAssertTrue(engine.keepAsked.isEmpty, "the trim is not asked of a cache that cannot be cut back")
        XCTAssertEqual(first.stats?.promptSource, .fromStart)
        XCTAssertEqual(first.stats?.snapshotBytes, saved.position * 1_000)
        XCTAssertLessThan(saved.position, first.stats?.promptTokens ?? 0, "the start, not the whole prompt")
        XCTAssertTrue(engine.decodes.contains { $0.position + $0.count == saved.position },
                      "a prefill chunk ends exactly at the stable start, where the state is copied")

        let decodesBefore = engine.decodes.count
        let second = try await turn(backend, "A different second question?")
        XCTAssertEqual(engine.restored, [saved.handle], "the second prompt begins with it: restored")
        let secondDecodes = engine.decodes.dropFirst(decodesBefore)
        XCTAssertEqual(secondDecodes.first?.position, saved.position, "prefill starts at the snapshot's length")
        XCTAssertFalse(secondDecodes.contains { $0.position == 0 }, "nothing re-read from 0")
        XCTAssertEqual(second.stats?.promptSource, .restoredSnapshot)
        XCTAssertEqual(second.stats?.reusedPromptTokens, saved.position)
        XCTAssertEqual(engine.saved.count, 1, "the same start: kept, not saved again")
        XCTAssertTrue(engine.freed.isEmpty)
    }

    /// The system prompt the app sends: the date line to the minute, then more after it.
    private static func systemAt(_ time: String) -> String {
        "You are Avenkin.\n\n\(LLMService.dateTimeLabel) Saturday, 12 December 2026, \(time) (Pacific/Auckland)"
            + "\n\nThe person speaking to you is the user."
    }

    func testTheDateLineMovesToTheTurnSoTheStartSurvivesTheMinute() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.qwenTemplate())
        engine.replies = [["One."], ["Two."]]
        let backend = try await snapshotBackend(engine)
        _ = try await turn(backend, "First question?", system: Self.systemAt("4:01 pm"))
        let saved = try XCTUnwrap(engine.saved.first)

        let second = try await turn(backend, "Second question?", system: Self.systemAt("4:02 pm"))
        XCTAssertEqual(engine.restored, [saved.handle], "a minute later the start is the same: restored")
        XCTAssertEqual(second.stats?.promptSource, .restoredSnapshot)

        // The last request can be the probe that finds the stable start; read the turn's own.
        let request = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(try XCTUnwrap(engine.requests.last { $0.contains("Second question?") }).utf8)) as? [String: Any])
        let messages = try XCTUnwrap(request["messages"] as? [[String: Any]])
        let system = try XCTUnwrap(messages.first { $0["role"] as? String == "system" }?["content"] as? String)
        let user = try XCTUnwrap(messages.last { $0["role"] as? String == "user" }?["content"] as? String)
        XCTAssertFalse(system.contains(LLMService.dateTimeLabel), "the date is out of the cached section")
        XCTAssertEqual(system, "You are Avenkin.\n\nThe person speaking to you is the user.")
        XCTAssertEqual(user, "\(LLMService.dateTimeLabel) Saturday, 12 December 2026, 4:02 pm (Pacific/Auckland)"
                       + "\n\nSecond question?", "the model still has the time, on the turn")
    }

    func testACacheThatCanBeCutBackKeepsTheDateLineWhereItWas() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.qwenTemplate())
        engine.replies = [["One."]]
        let backend = try await loadedBackend(engine)
        _ = try await turn(backend, "First question?", system: Self.systemAt("4:01 pm"))
        let request = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(try XCTUnwrap(engine.requests.last).utf8)) as? [String: Any])
        let messages = try XCTUnwrap(request["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["content"] as? String, Self.systemAt("4:01 pm"), "prefix trimming needs no move")
    }

    func testAnOrdinaryTurnOnTheFixedListClosesThinkingAsTheTemplateWould() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.qwenTemplate())
        engine.replies = [["Natural: 4.5 to 10.5 in. w.c."]]
        let backend = try await loadedBackend(engine)
        let request = LocalGenerationRequest(
            messages: MLXPromptAdapter.compose(systemPrompt: "Read the passage.", history: [],
                                               userMessage: "Gas supply: what should line pressure be?"),
            maxOutputTokens: 128)
        for try await _ in backend.generateEvents(request) {}
        let rendered = try XCTUnwrap(engine.tokenized.last { $0.contains("Gas supply") })
        XCTAssertTrue(rendered.hasSuffix("<|start|>assistant\n" + LlamaChatTemplateProfile.emptyThinkBlock),
                      "the fixed list ends with the template's own empty thinking block: \(rendered.suffix(60))")
    }

    func testOnlyATemplateWithTheSwitchGetsTheEmptyThinkingBlock() throws {
        func profile(_ source: String) -> LlamaChatTemplateProfile {
            LlamaChatTemplateProfile(template: source, rendersSystemRole: true)
        }
        XCTAssertEqual(profile(try Self.qwenTemplate()).thinkingOffOpener, "<think>\n\n</think>\n\n")
        XCTAssertNil(profile(try Self.gemmaTemplate()).thinkingOffOpener, "Gemma 4 has no such block")
        XCTAssertNil(profile("{{ messages }}").thinkingOffOpener)
    }

    func testMovingTheDateLineLeavesEverythingElse() {
        let messages: [LocalChatMessage] = [.system(Self.systemAt("9:15 am")), .user("Earlier?"),
                                            .assistant("Yes."), .user("Now?")]
        let (moved, line) = LlamaPromptCache.movingDateLine(messages)
        XCTAssertEqual(line, "\(LLMService.dateTimeLabel) Saturday, 12 December 2026, 9:15 am (Pacific/Auckland)")
        XCTAssertEqual(moved, [.system("You are Avenkin.\n\nThe person speaking to you is the user."),
                               .user("Earlier?"), .assistant("Yes."), .user(line! + "\n\nNow?")])

        let atTheEnd: [LocalChatMessage] = [.system("Rules.\n\n\(LLMService.dateTimeLabel) now"), .user("Hi")]
        XCTAssertEqual(LlamaPromptCache.movingDateLine(atTheEnd).messages,
                       [.system("Rules."), .user("\(LLMService.dateTimeLabel) now\n\nHi")])
        let none: [LocalChatMessage] = [.system("Rules."), .user("Hi")]
        XCTAssertEqual(LlamaPromptCache.movingDateLine(none).messages, none)
        XCTAssertNil(LlamaPromptCache.movingDateLine([.system(Self.systemAt("1:00 pm"))]).line,
                     "no user message to carry it: left where it was")
    }

    func testASnapshotIsNotRestoredWhenThePromptStartsDifferently() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.qwenTemplate())
        engine.replies = [["One."], ["Two."]]
        let backend = try await snapshotBackend(engine)
        _ = try await turn(backend, "First question?")
        let old = try XCTUnwrap(engine.saved.first)

        let decodesBefore = engine.decodes.count
        let second = try await turn(backend, "Second?", system: "You are Avenkin, on a different job today.")
        XCTAssertTrue(engine.restored.isEmpty, "a different start is never restored")
        XCTAssertEqual(engine.decodes.dropFirst(decodesBefore).first?.position, 0, "read from the start")
        XCTAssertEqual(second.stats?.promptSource, .fromStart)
        XCTAssertEqual(engine.saved.count, 2, "replaced by the new start")
        XCTAssertEqual(engine.freed, [old.handle], "the old one freed, before the new one was taken")
    }

    func testTheToolsInADifferentOrderStillShareTheStart() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.qwenTemplate())
        engine.replies = [["One."], ["Two."]]
        let backend = try await snapshotBackend(engine)
        _ = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user("Log 60 psi")], toolsOffered: true, purpose: .initial, round: 0),
                               specs: [Self.readingSpec, Self.fieldSessionSpec])
        let second = try await generate(backend, history: [], request: LocalToolLoop.GenerationRequest(
            messages: [.user("Open the job")], toolsOffered: true, purpose: .initial, round: 0),
                                        specs: [Self.fieldSessionSpec, Self.readingSpec])
        XCTAssertEqual(second.stats?.promptSource, .restoredSnapshot,
                       "the same tools offered in another order render the same section")
        let names = try engine.requests.map { request -> [String] in
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(request.utf8)) as? [String: Any])
            return ((object["tools"] as? [[String: Any]]) ?? []).compactMap(LocalToolFit.name(of:))
        }.filter { $0.count == 2 }
        XCTAssertFalse(names.isEmpty)
        XCTAssertTrue(names.allSatisfy { $0 == ["field_session", "reading"] }, "\(names)")
    }

    func testAnErrorForgetsTheSnapshot() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.qwenTemplate())
        engine.replies = [["One."], ["Two."], ["Three."]]
        let backend = try await snapshotBackend(engine)
        _ = try await turn(backend, "First question?")
        let saved = try XCTUnwrap(engine.saved.first)
        engine.failDecodeAfter = engine.decodes.count
        do {
            _ = try await turn(backend, "Second question?")
            XCTFail("the decode fault reaches the caller")
        } catch {}
        XCTAssertEqual(engine.freed, [saved.handle], "an error frees the snapshot")
        engine.failDecodeAfter = nil
        let restoredBefore = engine.restored.count
        let third = try await turn(backend, "Third question?")
        XCTAssertEqual(engine.restored.count, restoredBefore, "nothing left to restore after an error")
        XCTAssertEqual(third.stats?.promptSource, .fromStart)
    }

    func testACancelForgetsTheSnapshot() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.qwenTemplate())
        // The second reply is long, and each decode slow, so the cancel lands before it ends.
        engine.replies = [["One."], Array(repeating: " word", count: 40), ["Three."]]
        let backend = try await snapshotBackend(engine)
        _ = try await turn(backend, "First question?")
        let saved = try XCTUnwrap(engine.saved.first)

        engine.decodeDelay = 0.05
        let decodesBefore = engine.decodes.count
        let pending = Task { try await self.turn(backend, "Second question?") }
        while engine.decodes.count == decodesBefore { try await Task.sleep(nanoseconds: 5_000_000) }
        await backend.cancelGeneration()
        _ = try? await pending.value
        XCTAssertTrue(engine.freed.contains(saved.handle), "a cancel frees the snapshot")

        engine.decodeDelay = 0
        let restoredBefore = engine.restored.count
        let third = try await turn(backend, "Third question?")
        XCTAssertEqual(engine.restored.count, restoredBefore, "nothing left to restore after a cancel")
        XCTAssertEqual(third.stats?.promptSource, .fromStart)
    }

    func testAnUnloadFreesTheSnapshot() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.qwenTemplate())
        engine.replies = [["One."], ["Two."]]
        let backend = try await snapshotBackend(engine)
        _ = try await turn(backend, "First question?")
        let saved = try XCTUnwrap(engine.saved.first)
        await backend.unload()
        XCTAssertEqual(engine.freed, [saved.handle], "an unload frees the snapshot")
        _ = try await loadedBackendReload(backend)
        let again = try await turn(backend, "First question?")
        XCTAssertTrue(engine.restored.isEmpty, "a reloaded model starts with none")
        XCTAssertEqual(again.stats?.promptSource, .fromStart)
    }

    func testARestoreThatFailsReadsFromTheStartAndSavesAfresh() async throws {
        let engine = ChatFakeEngine(templateSource: try Self.qwenTemplate())
        engine.replies = [["One."], ["Two."]]
        let backend = try await snapshotBackend(engine)
        _ = try await turn(backend, "First question?")
        let old = try XCTUnwrap(engine.saved.first)
        engine.restoreWorks = false
        let decodesBefore = engine.decodes.count
        let second = try await turn(backend, "Second question?")
        XCTAssertEqual(engine.restored, [old.handle])
        XCTAssertEqual(engine.decodes.dropFirst(decodesBefore).first?.position, 0)
        XCTAssertEqual(second.stats?.promptSource, .fromStart)
        XCTAssertEqual(engine.freed, [old.handle])
        XCTAssertEqual(engine.saved.count, 2, "saved again at the same start")
        XCTAssertEqual(engine.saved.last?.position, old.position)
    }

    // MARK: - Prefix snapshot, pure (Plan MQ)

    func testTheStableStartIsWhereTheProbeRenderParts() {
        XCTAssertEqual(LlamaPromptCache.stableStart(prompt: [1, 2, 3, 4, 5], probe: [1, 2, 3, 9]), 3)
        XCTAssertEqual(LlamaPromptCache.stableStart(prompt: [1, 2, 3], probe: [1, 2, 3, 4]), 2,
                       "never the whole prompt: one token is decoded for the logits")
        XCTAssertEqual(LlamaPromptCache.stableStart(prompt: [7, 2], probe: [1, 2]), 0)
    }

    func testTheSnapshotStepRestoresOnlyAnExactStartAndSavesAtTheStableStart() {
        let prompt = Array(LlamaToken(0)..<LlamaToken(200))
        // Nothing held: read from the start, save at the stable start.
        XCTAssertEqual(LlamaPromptCache.snapshotStep(snapshot: nil, prompt: prompt, stableStart: 120),
                       .init(restore: false, resumeAt: 0, saveAt: 120))
        // Held and the prompt begins with it: restore, keep.
        let held = Array(prompt.prefix(120))
        XCTAssertEqual(LlamaPromptCache.snapshotStep(snapshot: held, prompt: prompt, stableStart: 120),
                       .init(restore: true, resumeAt: 120, saveAt: nil))
        // A longer stable start over a restored one: restore, then replace at the longer start.
        XCTAssertEqual(LlamaPromptCache.snapshotStep(snapshot: held, prompt: prompt, stableStart: 150),
                       .init(restore: true, resumeAt: 120, saveAt: 150))
        // A held start that differs anywhere is never restored.
        var other = held; other[60] = -1
        XCTAssertEqual(LlamaPromptCache.snapshotStep(snapshot: other, prompt: prompt, stableStart: 120),
                       .init(restore: false, resumeAt: 0, saveAt: 120))
        // A snapshot as long as the prompt leaves no token to decode: not restored.
        XCTAssertFalse(LlamaPromptCache.snapshotStep(snapshot: prompt, prompt: prompt, stableStart: 120).restore)
        // A stable start too short to be worth its copy is not saved.
        XCTAssertNil(LlamaPromptCache.snapshotStep(snapshot: nil, prompt: prompt, stableStart: 10).saveAt)
        XCTAssertNil(LlamaPromptCache.snapshotStep(snapshot: nil, prompt: prompt, stableStart: nil).saveAt)
    }

    // MARK: - Prefix reuse, pure (Plan MQ H3)

    func testTheReusablePrefixIsTheSharedStartLessTheTokenTheSamplerNeeds() {
        XCTAssertEqual(LlamaPromptCache.reusablePrefix(cached: [], prompt: [1, 2, 3]), 0)
        XCTAssertEqual(LlamaPromptCache.reusablePrefix(cached: [1, 2, 3, 9, 9], prompt: [1, 2, 3, 4, 5]), 3)
        XCTAssertEqual(LlamaPromptCache.reusablePrefix(cached: [1, 2, 3], prompt: [1, 2, 3, 4]), 3,
                       "a prompt that extends the cache keeps all of it")
        XCTAssertEqual(LlamaPromptCache.reusablePrefix(cached: [1, 2, 3], prompt: [1, 2, 3]), 2,
                       "an identical prompt still decodes its last token, for the logits")
        XCTAssertEqual(LlamaPromptCache.reusablePrefix(cached: [7, 2, 3], prompt: [1, 2, 3]), 0)
    }

    /// User and assistant messages, alternating, `exchanges` of each.
    private func conversation(exchanges: Int) -> [LocalToolLoop.Message] {
        (0..<exchanges).flatMap { [LocalToolLoop.Message.user("u\($0)"), .assistant("a\($0)")] }
    }

    func testTheBatchTrimDropsAQuarterOfTheRoomAtATime() throws {
        // 100 tokens of system and turn, 10 a message; budget 300, so the room is 200 and a batch 50.
        let count: ([LocalToolLoop.Message]) -> Int = { 100 + $0.count * 10 }
        let fits = conversation(exchanges: 10)   // 300 tokens: fits exactly
        XCTAssertEqual(LocalModelBudget.historyFittingBudgetInBatches(
            history: fits, budget: 300, startsExchange: { $0.role == .user }, tokenCount: count)?.count, 20)

        let over = conversation(exchanges: 11)   // 320: 20 over, so one batch of 50 goes
        let kept = try XCTUnwrap(LocalModelBudget.historyFittingBudgetInBatches(
            history: over, budget: 300, startsExchange: { $0.role == .user }, tokenCount: count))
        XCTAssertEqual(over.count - kept.count, 6, "50 tokens, rounded up to a whole exchange: three exchanges")
        XCTAssertEqual(kept.first?.role, .user, "the kept history starts an exchange")
        XCTAssertLessThanOrEqual(count(kept), 300)
    }

    func testTheTrimmedStartStaysPutUntilAnotherBatchHasGrown() throws {
        // The conversation grows by one exchange a turn; the first message kept must not move every turn.
        let count: ([LocalToolLoop.Message]) -> Int = { 100 + $0.count * 10 }
        var starts: [String] = []
        for exchanges in 11...16 {
            let history = conversation(exchanges: exchanges)
            let kept = try XCTUnwrap(LocalModelBudget.historyFittingBudgetInBatches(
                history: history, budget: 300, startsExchange: { $0.role == .user }, tokenCount: count))
            starts.append(kept.first?.content ?? "")
        }
        XCTAssertEqual(starts, ["u3", "u3", "u5", "u5", "u5", "u8"],
                       "the start moves a batch at a time, not an exchange at a time")

        // The one-at-a-time trim the MLX path uses moves it every turn.
        var singleStarts: [String] = []
        for exchanges in 11...13 {
            let history = conversation(exchanges: exchanges).map { (role: $0.role.rawValue, content: $0.content) }
            let kept = try LocalModelBudget.historyFittingBudget(history: history, budget: 300) { 100 + $0.count * 10 }
            singleStarts.append(kept.first?.content ?? "")
        }
        XCTAssertEqual(Set(singleStarts).count, 3)
    }

    func testNothingFitsWhenTheTurnAloneIsOverBudget() {
        XCTAssertNil(LocalModelBudget.historyFittingBudgetInBatches(
            history: conversation(exchanges: 2), budget: 50, startsExchange: { $0.role == .user },
            tokenCount: { 100 + $0.count }))
    }

}
