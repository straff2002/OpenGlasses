import XCTest
@testable import OpenGlasses

/// Plan MV P1: a local turn with facts in use, through the real `sendLocal` over a fake runtime, on
/// both the MLX and the GGUF path.
@MainActor
final class LocalManualWiringTests: XCTestCase {

    private struct Pass {
        var text = ""
        var calls: [LocalToolCallEvent] = []
        var error: Error?
    }

    private final class Backend: LocalInferenceBackend, @unchecked Sendable {
        let runtime: LocalModelRuntime
        private let lock = NSLock()
        private var passes: [Pass]
        private var seen: [LocalGenerationRequest] = []
        private var loaded: LocalLoadedModel?
        private var loadCount = 0

        init(runtime: LocalModelRuntime, passes: [Pass]) {
            self.runtime = runtime
            self.passes = passes
        }

        private func locked<T>(_ work: () -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return work()
        }

        var requests: [LocalGenerationRequest] { locked { seen } }
        var loads: Int { locked { loadCount } }
        var loadedModel: LocalLoadedModel? { locked { loaded } }

        func load(_ installation: InstalledLocalModel,
                  configuration: LocalLoadConfiguration) async throws -> LocalLoadedModel {
            let model = LocalLoadedModel(id: installation.id, runtime: runtime,
                                         contextLength: configuration.contextLength, capabilities: [.text])
            locked {
                loaded = model
                loadCount += 1
            }
            return model
        }

        private func next(_ request: LocalGenerationRequest) -> Pass {
            locked {
                seen.append(request)
                return passes.isEmpty ? Pass(text: "no more passes") : passes.removeFirst()
            }
        }

        func generate(_ request: LocalGenerationRequest) -> AsyncThrowingStream<String, Error> {
            let pass = next(request)
            return AsyncThrowingStream { continuation in
                if let error = pass.error { return continuation.finish(throwing: error) }
                request.previewSink?(pass.text)
                continuation.yield(pass.text)
                continuation.finish()
            }
        }

        func generateEvents(_ request: LocalGenerationRequest) -> AsyncThrowingStream<LocalGenerationEvent, Error> {
            let pass = next(request)
            return AsyncThrowingStream { continuation in
                if let error = pass.error { return continuation.finish(throwing: error) }
                request.previewSink?(pass.text)
                continuation.yield(.text(pass.text))
                for call in pass.calls { continuation.yield(.toolCall(call)) }
                continuation.finish()
            }
        }

        func cancelGeneration() async {}
        func unload() async { locked { loaded = nil } }
    }

    /// Stands in for `table_lookup`: it gives its reply the way the real one does.
    private final class Lookup: NativeTool {
        let name = "table_lookup"
        let description = "Reads a value."
        let parametersSchema: [String: Any] = ["type": "object", "properties": [String: Any]()]
        var executionSemantics: ToolExecutionSemantics { .read() }
        var exact: String?
        /// The same with safety notes in it.
        var manual: ManualReply?
        private(set) var runs = 0

        func execute(args: [String: Any]) async throws -> String {
            runs += 1
            if let reply = manual ?? exact.map({ ManualReply($0) }) { ExactToolReply.record(reply, isRequired: true) }
            return "the model's copy"
        }
    }

    /// What the technician said, or nil for a turn of the app's own.
    private final class Words {
        var said: String?
        var number = 0
    }

    private struct Harness {
        let service: LLMService
        let words: Words
        let backend: Backend
        let lookup: Lookup
        let config: ModelConfig
        let state: ManualFactSupport.TurnState
    }

    private var wasOn: [String: Any?] = [:]
    private static let keys = ["manualFactsEnabled", "fieldAssistEnabled"]
    private var coordinatorWasOn = false
    private var webWasOn = true
    private var nativeWasOn = false

    override func setUp() {
        super.setUp()
        for key in Self.keys { wasOn[key] = UserDefaults.standard.object(forKey: key) }
        coordinatorWasOn = Config.localRuntimeCoordinatorEnabled
        webWasOn = Config.localWebSearchFallbackEnabled
        nativeWasOn = Config.localNativeToolCallsEnabled
        Config.localRuntimeCoordinatorEnabled = true
        Config.localWebSearchFallbackEnabled = false
        Config.localNativeToolCallsEnabled = false
        Config.manualFactsEnabled = true
    }

    override func tearDown() {
        for key in Self.keys {
            if let value = wasOn[key] ?? nil {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        Config.localRuntimeCoordinatorEnabled = coordinatorWasOn
        Config.localWebSearchFallbackEnabled = webWasOn
        Config.localNativeToolCallsEnabled = nativeWasOn
        super.tearDown()
    }

    private let turn = "What should the manifold be on low fire, natural gas?"
    private let cardTurn = "where is the flame sensor on the burner support?"

    private func makeHarness(_ passes: [Pass], runtime: LocalModelRuntime = .mlx, on unit: String = "090XV60C",
                             hasJob: Bool = true) throws -> Harness {
        let model = LocalModelID("mlx-community/gemma-4-e2b-it-4bit")
        let backend = Backend(runtime: runtime, passes: passes)
        let descriptor = LocalModelDescriptor(
            id: model, displayName: "Fixture", runtime: runtime, repositoryID: model.rawValue,
            revision: "fixture000", capabilities: [.text], contextLength: 4096,
            estimatedWeightsBytes: 1_000, estimatedWorkingBytes: 1_000, minimumHeadroomBytes: 2_000)
        let installation = InstalledLocalModel(descriptor: descriptor,
                                               storage: .managed(directoryName: model.storageComponent),
                                               installedAt: Date(timeIntervalSince1970: 0))
        let service = LLMService()
        service.localLLMService = LocalLLMService()
        let state = ManualFactSupport.TurnState()
        let source = hasJob ? ManualFactSupport.source(try ManualFactSupport.lennoxBook(),
                                                       equipment: try ManualFactSupport.lennoxUnit(unit), state: state) : nil
        let words = Words()
        var overrides = LLMService.LocalTurnOverrides(selectedID: model, installation: installation,
                                                      coordinator: LocalInferenceCoordinator(backends: [backend]))
        overrides.manualTurn = { source }
        overrides.technicianWords = { words.said.map { (said: $0, turn: words.number) } }
        service.localTurnOverridesForTesting = overrides
        service.resetConversationHistoryForTesting()

        let registry = NativeToolRegistry(locationService: LocationService())
        let lookup = Lookup()
        registry.register(lookup)
        service.nativeToolRouter = NativeToolRouter(registry: registry)
        let config = ModelConfig(id: "fixture-local", name: "Fixture", provider: LLMProvider.local.rawValue,
                                 apiKey: "", model: model.rawValue, baseURL: "")
        return Harness(service: service, words: words, backend: backend, lookup: lookup, config: config, state: state)
    }

    /// One turn of the technician's, or of the app's own with `said` nil. `heard` collects what
    /// streams to speech.
    private func ask(_ harness: Harness, _ text: String, said: String? = nil, isTheirs: Bool = true,
                     heard: ((String) -> Void)? = nil) async throws -> String {
        harness.words.said = isTheirs ? (said ?? text) : nil
        harness.words.number += 1
        return try await harness.service.sendLocalForTesting(text, config: harness.config, onToken: heard)
    }

    private final class Heard { var text = "" }

    private let lookupCall = LocalToolCallEvent(name: "table_lookup", arguments: ["what": "manifold pressure"])

    // MARK: - Said by the app

    func testAFactIsSaidWithNoModelLoadedOrRun() async throws {
        for (unit, value) in [("090XV60C", "0.30 to 0.85"), ("070XV36B", "0.40 to 0.95")] {
            let harness = try makeHarness([Pass(text: "It's 3.5.")], on: unit)
            let heard = Heard()
            let answer = try await ask(harness, turn, heard: { heard.text += $0 })
            XCTAssertTrue(answer.contains("manifold pressure \(value) inches of water column"), answer)
            XCTAssertTrue(answer.contains("Safety notes."), answer)
            XCTAssertTrue(answer.contains("Valid 0\u{2013}7,500"), answer)
            XCTAssertEqual(harness.backend.requests.count, 0)
            XCTAssertEqual(harness.backend.loads, 0)
            XCTAssertEqual(heard.text, "")
            let history = harness.service.conversationHistorySnapshotForTesting()
            XCTAssertEqual(history.map(\.role), ["user", "assistant"])
            XCTAssertEqual(history.last?.content, answer)
        }
    }

    func testAQuestionIsAnsweredByTheNextTurnAndNotTheOneAfter() async throws {
        let harness = try makeHarness([Pass(text: "It sure is.")])
        let first = try await ask(harness, "low fire manifold")
        XCTAssertEqual(first, "Natural gas or LP?")
        let second = try await ask(harness, "natural gas")
        XCTAssertTrue(second.contains("0.30 to 0.85"), second)
        let third = try await ask(harness, "natural gas")
        XCTAssertEqual(third, "It sure is.", "nothing is waiting, so it's the model's turn")
        XCTAssertEqual(harness.backend.requests.count, 1)
    }

    /// A persona's name is taken off the front of a turn. Any other text isn't the technician's.
    func testOnlyTheTechniciansOwnWordsAreAnsweredThisWay() async throws {
        let persona = try makeHarness([])
        let answer = try await ask(persona, turn, said: "Hey Robin, " + turn)
        XCTAssertTrue(answer.contains("0.30 to 0.85"), answer)
        XCTAssertEqual(persona.backend.requests.count, 0)

        let scheduled = try makeHarness([Pass(text: "One."), Pass(text: "Two.")])
        let own = try await ask(scheduled, turn, isTheirs: false)
        XCTAssertEqual(own, "One.")
        let during = try await ask(scheduled, turn, said: "thanks")
        XCTAssertEqual(during, "Two.", "a prompt of the app's own, beside something the technician said")
    }

    // MARK: - Read from a card

    private func reading(_ answer: String, quote: String) -> Pass {
        Pass(text: ManualFactSupport.reading(answer, quote: quote))
    }

    func testAManualQuestionIsOneGenerationWithNoToolsHistoryOrPreview() async throws {
        for runtime in [LocalModelRuntime.mlx, .llamaCpp] {
            let quote = "The flame sensor is on the left of the burner support"
            let harness = try makeHarness([reading("The flame sensor is on the left of the burner support", quote: quote)],
                                          runtime: runtime)
            _ = try await ask(harness, turn)
            let heard = Heard()
            let answer = try await ask(harness, cardTurn, heard: { heard.text += $0 })
            XCTAssertEqual(harness.backend.requests.count, 1)
            let request = try XCTUnwrap(harness.backend.requests.first)
            XCTAssertNil(request.toolTurn)
            XCTAssertNil(request.previewSink)
            XCTAssertEqual(request.messages.count, 2, "its instructions and the question")
            let prompt = request.messages.map(\.content).joined(separator: "\n")
            XCTAssertTrue(prompt.contains(LocalManualReader.instructions))
            XCTAssertFalse(prompt.contains("0.30 to 0.85"), "the last turn isn't in it")
            XCTAssertEqual(heard.text, "")
            XCTAssertFalse(answer.contains("{"), answer)
        }
    }

    /// The manual's own sentence, with its limit: said with its place, and noted for "show me".
    func testAnAnswerThatPassesIsSaidWithItsPlace() async throws {
        let book = try ManualFactSupport.lennoxBook()
        let unit = try ManualFactSupport.lennoxUnit("090XV60C")
        let source = ManualFactSupport.source(book, equipment: unit, state: ManualFactSupport.TurnState())
        guard case .read(let read) = LocalManualPlan.make(for: cardTurn, turn: 1, source: source, contextWindow: 4096) else {
            return XCTFail("not read")
        }
        let index = try XCTUnwrap(read.sources.firstIndex { $0.body.contains("The flame sensor is on the left") })
        let sentence = try XCTUnwrap(CardBuilder.sentences(read.sources[index].body.replacingOccurrences(of: "\n", with: " "))
            .first { $0.contains("The flame sensor is on the left") })
        let harness = try makeHarness([Pass(text: ManualFactSupport.reading(sentence, quote: sentence,
                                                                            passage: "p\(index + 1)"))])
        let answer = try await ask(harness, cardTurn)
        XCTAssertTrue(answer.hasPrefix(sentence + " Table 39, installation instructions page 64."), answer)
        XCTAssertTrue(answer.contains("Safety notes."), "the burner is gas: \(answer)")
        XCTAssertEqual(harness.state.noted, read.sources[index])
    }

    func testAnAnswerThatFailsItsChecksIsDeclinedWithTheNearestPlace() async throws {
        for reply in ["It's on the right.", "", ManualFactSupport.reading("On the right.", quote: "on the right"),
                      ManualFactSupport.reading("", quote: "", found: false)] {
            let harness = try makeHarness([Pass(text: reply)])
            let heard = Heard()
            let answer = try await ask(harness, cardTurn, heard: { heard.text += $0 })
            XCTAssertTrue(answer.hasPrefix("I can't find that in this job's manuals. The nearest place is "), answer)
            XCTAssertFalse(answer.contains("right"), answer)
            XCTAssertEqual(heard.text, "")
            XCTAssertNil(harness.state.noted)
            XCTAssertEqual(harness.backend.requests.count, 1, "it isn't asked again")
        }
    }

    /// The runtime counts the prompt itself, and refuses one it can't hold.
    func testAPromptTheRuntimeRefusesIsToldPlainly() async throws {
        let errors: [(LocalModelRuntime, Error)] = [
            (.mlx, LocalLLMError.promptTooLong(tokens: 5_000, limit: 3_456)),
            (.llamaCpp, LlamaBackendError.promptTooLong(promptTokens: 5_000, reserveTokens: 512, contextTokens: 4_096)),
        ]
        for (runtime, error) in errors {
            let harness = try makeHarness([Pass(error: error)], runtime: runtime)
            let answer = try await ask(harness, cardTurn)
            XCTAssertEqual(answer, LocalManualReader.doesNotFit)
        }
    }

    func testAJobThatChangesWhileItReadsIsNotAnswered() async throws {
        let harness = try makeHarness([reading("On the left.", quote: "on the left")])
        harness.state.isOpen = false
        let answer = try await ask(harness, cardTurn)
        XCTAssertEqual(answer, "The job changed while I was looking that up. Ask me again.")
        XCTAssertNil(harness.state.noted)
    }

    /// Talking over it stops it, and nothing from it is kept for the next turn.
    func testABargeInDuringTheReadingIsACancellation() async throws {
        let harness = try makeHarness([Pass(error: CancellationError()), Pass(text: "You're welcome.")])
        do {
            _ = try await ask(harness, cardTurn)
            XCTFail("not cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertFalse(harness.service.conversationHistorySnapshotForTesting().contains { $0.role == "assistant" })
        XCTAssertNil(harness.state.noted)
        let next = try await ask(harness, "thanks")
        XCTAssertEqual(next, "You're welcome.")
    }

    // MARK: - A lookup the model makes

    /// A turn the app leaves to the model. "Spec" is what offers the native loop `table_lookup`.
    private let modelTurn = "look that spec up for me"

    func testBothPathsSayALookupsReplyWithNothingAfterItOrStreamed() async throws {
        for runtime in [LocalModelRuntime.mlx, .llamaCpp] {
            let harness = try makeHarness([Pass(text: "It's 3.5 and I've logged it.", calls: [lookupCall]),
                                           Pass(text: "It's 9."), Pass(text: "You're welcome.")], runtime: runtime)
            harness.lookup.exact = "Which model is it?"
            let heard = Heard()
            let answer = try await ask(harness, modelTurn, heard: { heard.text += $0 })
            XCTAssertEqual(answer, "Which model is it?")
            XCTAssertEqual(harness.lookup.runs, 1)
            XCTAssertEqual(harness.backend.requests.count, 1)
            XCTAssertEqual(heard.text, "")
            // Never said again, whatever the next turn is.
            harness.lookup.exact = nil
            let next = try await ask(harness, "okay great")
            XCTAssertEqual(next, "It's 9.")
            XCTAssertEqual(harness.lookup.runs, 1)
        }
    }

    func testTheNativeLoopSaysItToo() async throws {
        Config.localNativeToolCallsEnabled = true
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        let entitlement = EntitlementTestScope.grant()
        defer { EntitlementTestScope.restore(entitlement) }
        let harness = try makeHarness([Pass(text: "It's 3.5.", calls: [lookupCall]), Pass(text: "It's 9.")])
        harness.lookup.exact = "Natural gas or LP?"
        let heard = Heard()
        let answer = try await ask(harness, modelTurn, heard: { heard.text += $0 })
        XCTAssertNotNil(harness.backend.requests.first?.toolTurn, "the native loop")
        XCTAssertEqual(harness.lookup.runs, 1)
        XCTAssertEqual(answer, "Natural gas or LP?")
        XCTAssertEqual(harness.backend.requests.count, 1)
        XCTAssertEqual(heard.text, "")
    }

    // MARK: - Safety notes, in pieces (owner, 2026-12-01)

    private let place = ManualSafetyNotes.Place(job: "job", scope: "unit", unit: "unit", book: "book", round: 1)

    /// One turn inside its own box, as the app runs one.
    private func askInABox(_ harness: Harness, _ text: String) async throws -> (answer: String, box: ManualReplyScope.Box) {
        let box = ManualReplyScope.Box()
        let answer = try await ManualReplyScope.$current.withValue(box) { try await ask(harness, text) }
        return (answer, box)
    }

    func testEveryPathHandsOverItsPiecesAndTheyAreTheTextItSaved() async throws {
        let said = try makeHarness([])
        said.state.place = place
        let value = try await askInABox(said, turn)
        XCTAssertEqual(value.box.reply?.text, value.answer)
        XCTAssertEqual(value.box.reply?.notes.first?.place, place)
        XCTAssertEqual(said.state.given.count, 1)

        let card = ManualCard(file: "safety.md", path: ["Gas"], body: "Never use a flame.",
                              citation: FactCitation(references: [], source: "safety.md", heading: "Gas"))
        let manual = ManualReply.joined([ManualReply("The value."),
                                         ManualReply(notes: .init(cards: [card], hazards: ["gas"], place: place))],
                                        separator: " ")
        for runtime in [LocalModelRuntime.mlx, .llamaCpp] {
            let single = try makeHarness([Pass(text: "", calls: [lookupCall])], runtime: runtime)
            single.lookup.manual = manual
            let found = try await askInABox(single, modelTurn)
            XCTAssertEqual(found.answer, manual.text)
            XCTAssertEqual(found.box.reply, manual)
            XCTAssertEqual(single.state.given, [manual])
            XCTAssertEqual(single.service.conversationHistorySnapshotForTesting().last?.content, manual.text)
        }

        Config.localNativeToolCallsEnabled = true
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        let entitlement = EntitlementTestScope.grant()
        defer { EntitlementTestScope.restore(entitlement) }
        let native = try makeHarness([Pass(text: "", calls: [lookupCall])])
        native.lookup.manual = manual
        let found = try await askInABox(native, modelTurn)
        XCTAssertEqual(found.answer, manual.text)
        XCTAssertEqual(found.box.reply, manual)
    }

    /// The model's own reply, and one after a value, has none.
    func testATurnThatEndsInTheModelsWordsHasNoPieces() async throws {
        let harness = try makeHarness([Pass(text: "You're welcome.")])
        _ = try await askInABox(harness, turn)
        let next = try await askInABox(harness, "thanks")
        XCTAssertEqual(next.answer, "You're welcome.")
        XCTAssertNil(next.box.reply)
    }

    /// "Read the…" can bring a picture with it, and no model is asked either way.
    func testAskingForTheNotesRunsNoModelEvenWithAPicture() async throws {
        for image in [nil, Data([1, 2, 3])] as [Data?] {
            let harness = try makeHarness([Pass(text: "It says stop.")])
            harness.state.asked = "read the safety notes"
            harness.state.notes = ManualReply("Safety notes. Never use a flame.")
            harness.words.said = "read the safety notes"
            let answer = try await harness.service.sendLocalForTesting("read the safety notes", config: harness.config,
                                                                       imageData: image)
            XCTAssertEqual(answer, "Safety notes. Never use a flame.")
            XCTAssertEqual(harness.backend.requests.count, 0)
        }
        // With nothing to read it's the model's turn.
        let harness = try makeHarness([Pass(text: "Which notes?")])
        let answer = try await ask(harness, "read the safety notes")
        XCTAssertEqual(answer, "Which notes?")
    }

    // MARK: - The switch off

    /// Off, or with no job, the turn is the model's, its history and its stream as they were.
    func testWithTheSwitchOffOrNoJobNothingChanges() async throws {
        for (isOn, hasJob) in [(false, true), (true, false)] {
            Config.manualFactsEnabled = isOn
            for text in [turn, "low fire manifold", cardTurn] {
                let harness = try makeHarness([Pass(text: "The model's own answer.")], hasJob: hasJob)
                let heard = Heard()
                let answer = try await ask(harness, text, heard: { heard.text += $0 })
                XCTAssertEqual(answer, "The model's own answer.")
                XCTAssertEqual(heard.text, "The model's own answer.")
                XCTAssertEqual(harness.backend.requests.count, 1)
                let system = harness.backend.requests.first?.messages.first?.content ?? ""
                XCTAssertTrue(system.hasPrefix("You are a test."))
                XCTAssertFalse(system.contains(LocalManualReader.instructions))
                XCTAssertFalse(harness.state.conversation.isWaiting)
            }
        }
    }
}
