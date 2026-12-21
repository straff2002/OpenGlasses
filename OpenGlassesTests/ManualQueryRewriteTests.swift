import XCTest
@testable import OpenGlasses

/// Plan NY P2: the model-written rewrite that stands in for a spoken question in the turn's manual
/// search. The pure core (reading the reply, the guard, which turns are worth a call) and the
/// switch. Every question, rewrite and manual line here is invented for these tests.
final class ManualQueryRewriteTests: XCTestCase {

    // MARK: - Reading the reply

    func testAPlainReplyIsTheQuery() {
        XCTAssertEqual(ManualQueryRewrite.parse("inducer motor noise"), "inducer motor noise")
    }

    func testQuotesLabelsBulletsAndNumbersAreStripped() {
        XCTAssertEqual(ManualQueryRewrite.parse("Query: \"inducer motor noise\""), "inducer motor noise")
        XCTAssertEqual(ManualQueryRewrite.parse("Search query - inducer motor noise"), "inducer motor noise")
        XCTAssertEqual(ManualQueryRewrite.parse("- inducer motor noise."), "inducer motor noise")
        XCTAssertEqual(ManualQueryRewrite.parse("• `inducer motor noise`"), "inducer motor noise")
        XCTAssertEqual(ManualQueryRewrite.parse("“condensate trap cleaning”"), "condensate trap cleaning")
        XCTAssertEqual(ManualQueryRewrite.parse("- Query: 'condensate trap cleaning'"), "condensate trap cleaning")
    }

    func testOnlyTheFirstNonEmptyLineIsRead() {
        XCTAssertEqual(ManualQueryRewrite.parse("\n\n  1. inducer   motor\tnoise  \n2. blower wheel"), "inducer motor noise")
        XCTAssertEqual(ManualQueryRewrite.parse("```\ncondensate trap cleaning\n```"), "condensate trap cleaning")
        XCTAssertEqual(ManualQueryRewrite.parse("```text\ncondensate trap cleaning\n```"), "condensate trap cleaning")
    }

    func testADecimalAndANumberAtTheStartSurvive() {
        XCTAssertEqual(ManualQueryRewrite.parse("flame sensor gap 0.5"), "flame sensor gap 0.5")
        XCTAssertEqual(ManualQueryRewrite.parse("3 way valve position"), "3 way valve position")
    }

    func testNothingUsableIsNil() {
        XCTAssertNil(ManualQueryRewrite.parse(""))
        XCTAssertNil(ManualQueryRewrite.parse("   \n \n"))
        XCTAssertNil(ManualQueryRewrite.parse("\"\""))
        XCTAssertNil(ManualQueryRewrite.parse("Query:"))
    }

    func testALongReplyIsCutAtAWordBoundary() throws {
        let long = Array(repeating: "blower", count: 40).joined(separator: " ")
        let parsed = try XCTUnwrap(ManualQueryRewrite.parse(long))
        XCTAssertLessThanOrEqual(parsed.count, ManualQueryRewrite.maximumCharacters)
        XCTAssertTrue(parsed.split(separator: " ").allSatisfy { $0 == "blower" }, parsed)
    }

    // MARK: - Which turns are worth a call

    func testAnOrdinarySpokenQuestionIsEligible() {
        XCTAssertTrue(ManualQueryRewrite.eligible(turn: "the little fan on top keeps rattling"))
        XCTAssertTrue(ManualQueryRewrite.eligible(turn: "what's the clearance around the vent"))
    }

    func testAShortTurnIsNot() {
        XCTAssertFalse(ManualQueryRewrite.eligible(turn: "fan rattling"))
        XCTAssertFalse(ManualQueryRewrite.eligible(turn: "where's the filter"))
    }

    func testATurnNamingAnExactThingIsNot() {
        XCTAssertFalse(ManualQueryRewrite.eligible(turn: "what does E5 mean on the display"), "a code")
        XCTAssertFalse(ManualQueryRewrite.eligible(turn: "it says it needs 24 volts there"), "a number of two digits is code-like")
        XCTAssertFalse(ManualQueryRewrite.eligible(turn: "what does clause 7.4.2.1 say about this"), "a clause")
        XCTAssertFalse(ManualQueryRewrite.eligible(turn: "read me what table nine says for this"), "a table")
        XCTAssertFalse(ManualQueryRewrite.eligible(turn: "go to page four of the install guide"), "a page")
        XCTAssertFalse(ManualQueryRewrite.eligible(turn: "which factor applies in the 7-9 row"), "a row range")
        XCTAssertFalse(ManualQueryRewrite.eligible(turn: "is the ZQ500X fan the same one"), "a model number")
    }

    // MARK: - Whether a rewrite stands in

    private let turn = "the little fan on top keeps rattling"

    func testAManualWordedRewriteStandsIn() {
        XCTAssertEqual(ManualQueryRewrite.standIn(turn: turn, rewrite: "condenser fan motor noise"),
                       "condenser fan motor noise")
    }

    func testNoRewriteOrAnEmptyOneSearchesTheTurn() {
        XCTAssertNil(ManualQueryRewrite.standIn(turn: turn, rewrite: nil))
        XCTAssertNil(ManualQueryRewrite.standIn(turn: turn, rewrite: ""))
        XCTAssertNil(ManualQueryRewrite.standIn(turn: turn, rewrite: "  ?! "))
    }

    func testTheTurnAgainIsNotARewrite() {
        XCTAssertNil(ManualQueryRewrite.standIn(turn: turn, rewrite: "The little fan, on top, keeps rattling!"))
    }

    func testALongRewriteIsRefused() {
        let eleven = "condenser fan motor bearing noise rattle vibration top cover loose blade"
        XCTAssertEqual(ManualQueryRewrite.words(in: eleven).count, 11)
        XCTAssertNil(ManualQueryRewrite.standIn(turn: turn, rewrite: eleven))
        let ten = "condenser fan motor bearing noise rattle vibration top cover loose"
        XCTAssertEqual(ManualQueryRewrite.standIn(turn: turn, rewrite: ten), ten)
    }

    func testATurnNamingAnExactThingIsNeverReworded() {
        XCTAssertNil(ManualQueryRewrite.standIn(turn: "what does E5 mean when the fan stops",
                                                rewrite: "E5 fault code fan stop"))
        XCTAssertNil(ManualQueryRewrite.standIn(turn: "what does clause 7.4.2.1 say about the vent",
                                                rewrite: "clause 7.4.2.1 vent"))
        XCTAssertNil(ManualQueryRewrite.standIn(turn: "what's on page four about the drain",
                                                rewrite: "drain"))
    }

    func testAnInventedNumberOrCodeIsRefused() {
        let asked = "how far should the flame sensor sit from the burner"
        XCTAssertNil(ManualQueryRewrite.standIn(turn: asked, rewrite: "flame sensor gap 0.5 inch"), "an invented value")
        XCTAssertNil(ManualQueryRewrite.standIn(turn: asked, rewrite: "FS200 flame sensor position"), "an invented model")
        XCTAssertNil(ManualQueryRewrite.standIn(turn: asked, rewrite: "Table 5 flame sensor position"), "an invented table")
        XCTAssertEqual(ManualQueryRewrite.standIn(turn: asked, rewrite: "flame sensor position"), "flame sensor position")
    }

    func testANumberTheTurnGivesMustBeKept() {
        let asked = "what do I do at step 3 of the cleaning"
        XCTAssertTrue(ManualQueryRewrite.eligible(turn: asked), "a single digit is not code-like")
        XCTAssertEqual(ManualQueryRewrite.standIn(turn: asked, rewrite: "cleaning procedure step 3"), "cleaning procedure step 3")
        XCTAssertNil(ManualQueryRewrite.standIn(turn: asked, rewrite: "cleaning procedure"), "dropped the 3")
        XCTAssertNil(ManualQueryRewrite.standIn(turn: asked, rewrite: "cleaning procedure step 4"), "changed the 3")
    }

    func testADesignationInCapitalsMustBeKept() {
        let asked = "how do I strip the QXRT cord jacket back"
        XCTAssertEqual(ManualQueryRewrite.standIn(turn: asked, rewrite: "QXRT cord jacket stripping"),
                       "QXRT cord jacket stripping")
        XCTAssertEqual(ManualQueryRewrite.standIn(turn: asked, rewrite: "qxrt cord jacket stripping"),
                       "qxrt cord jacket stripping", "compared without case")
        XCTAssertNil(ManualQueryRewrite.standIn(turn: asked, rewrite: "cord jacket stripping"))
    }

    func testTheSystemPromptAsksForOneShortQueryAndNoAnswer() {
        let prompt = ManualQueryRewrite.systemPrompt
        for phrase in ["ONE short search query", "3 to 6 words", "Do not answer the question",
                       "Do not invent", "exactly as given", "its own key words"] {
            XCTAssertTrue(prompt.contains(phrase), phrase)
        }
    }

    // MARK: - The switch

    func testTheSwitchIsOffByDefaultAndReadsItsKey() {
        ExperimentalFeaturePolicy.includedForTesting = true
        defer { ExperimentalFeaturePolicy.includedForTesting = nil }
        let key = "manualQueryRewriteEnabled"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(Config.manualQueryRewriteEnabled)
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertTrue(Config.manualQueryRewriteEnabled)
    }

    // MARK: - The merge with the words

    private func passage(_ index: Int) -> VaultRetriever.Passage {
        VaultRetriever.Passage(documentId: "d", documentName: "M", chunkIndex: index, text: "p\(index)", page: nil,
                               section: nil, similarity: 0.5, score: 0.5, matchedTokens: [])
    }

    @MainActor
    func testARefusedRewriteStaysRefusedWhateverTheWordsFound() {
        let refused = RetrievalOutcome.insufficient(reason: RetrievalEvidencePolicy.insufficientSentence)
        let words = RetrievalOutcome.sufficient([passage(1), passage(2)])
        XCTAssertEqual(FieldSessionService.mergedRewriteAndWords(rewrite: refused, words: words), refused)
    }

    @MainActor
    func testAnAnsweredRewriteIsMergedWithTheWordsRewriteFirst() {
        let rewrite = RetrievalOutcome.sufficient([passage(1), passage(3)])
        let words = RetrievalOutcome.sufficient([passage(2), passage(1)])
        let merged = FieldSessionService.mergedRewriteAndWords(rewrite: rewrite, words: words)
        XCTAssertTrue(merged.isSufficient)
        // Passage 1, found by both, rises; then by rank the words' first before the rewrite's
        // second; and as many are kept as the larger of the two (two), so the rewrite's second goes.
        XCTAssertEqual(merged.passages.map(\.chunkIndex), [1, 2])
        // At equal rank the rewrite's passage leads.
        let even = FieldSessionService.mergedRewriteAndWords(rewrite: .sufficient([passage(4)]), words: .sufficient([passage(5)]))
        XCTAssertEqual(even.passages.map(\.chunkIndex), [4])
        let refusedWords = RetrievalOutcome.insufficient(reason: RetrievalEvidencePolicy.insufficientSentence)
        XCTAssertEqual(FieldSessionService.mergedRewriteAndWords(rewrite: rewrite, words: refusedWords).passages.map(\.chunkIndex),
                       [1, 3], "words the gate refused add nothing")
    }

    @MainActor
    func testSixProsePassagesAreOffByDefaultAndNeverWithoutACloudModel() {
        let key = "manualSixProsePassages"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(Config.manualSixProsePassages)
        let service = FieldSessionService(sessionsRoot: FileManager.default.temporaryDirectory
            .appendingPathComponent("six-\(UUID().uuidString)", isDirectory: true))
        XCTAssertEqual(service.turnPassageLimit, service.passageLimit, "off: the limit as it was")
        UserDefaults.standard.set(true, forKey: key)
        if let model = Config.activeModel, !LLMService.isOnDeviceProvider(model.llmProvider), !model.smallContextEnabled {
            XCTAssertEqual(service.turnPassageLimit.prose, 6)
        } else {
            XCTAssertEqual(service.turnPassageLimit.prose, 4, "no cloud model with a full context: four")
        }
        XCTAssertEqual(service.turnPassageLimit.clauseNumbered, service.passageLimit.clauseNumbered)
    }

    func testTheMergeSwitchIsOffByDefaultAndReadsItsKey() {
        let key = "manualQueryRewriteMerge"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(Config.manualQueryRewriteMerge)
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertTrue(Config.manualQueryRewriteMerge)
    }
}

/// Plan NY P2: the step that asks the turn's model and holds the rewrite for that turn, and the
/// per-turn search that reads it. The vault and its manual are invented for these tests.
@MainActor
final class ManualQueryRewriteSessionTests: XCTestCase {

    private static let vaultId = "rewrite_session_test"
    private var tempRoot: URL!
    private var previousEntitlement: FieldAssistEntitlementProvider!
    private var previousSwitch: Any?

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ManualQueryRewriteSessionTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousSwitch = UserDefaults.standard.object(forKey: "manualQueryRewriteEnabled")
        UserDefaults.standard.set(true, forKey: "manualQueryRewriteEnabled")
        ExperimentalFeaturePolicy.includedForTesting = true
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
    }

    override func tearDown() {
        VaultImporter.uninstall(id: Self.vaultId)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        try? FileManager.default.removeItem(at: tempRoot)
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        UserDefaults.standard.set(previousSwitch, forKey: "manualQueryRewriteEnabled")
        ExperimentalFeaturePolicy.includedForTesting = nil
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    private static let manualText = """
    QMX90 PUMP GUIDE

    1 STATUS LIGHTS
    A blocked impeller stops the pump. Switch the pump off, clear the intake basket and run it again.

    2 PRIMING
    Fill the priming chamber with water before the first run. Close the priming cap hand-tight.
    """

    private static let coreText = """
    # Models

    ## QMX90 (QMX-90)

    The QMX90 garden pump.
    """

    private let turn = "the spinning part keeps jamming up solid"
    private let rewrite = "impeller blocked intake basket"

    private func startSession() async throws -> (FieldSessionService, VaultStore) {
        let dir = tempRoot.appendingPathComponent("vault", isDirectory: true)
        let docs = dir.appendingPathComponent("documents", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let manifest = VaultManifest(id: Self.vaultId, name: "Garden pumps", version: "1.0.0",
                                     files: ["models.md"], proceduresDir: nil, documentsDir: "documents",
                                     documents: [VaultDocument(file: "pump.txt", title: "QMX90 Pump Guide",
                                                               kind: "service_manual")],
                                     gating: .init(iap: "enterprise"),
                                     promptRules: ["Never fabricate.", "Cite the source."])
        try JSONEncoder().encode(manifest).write(to: dir.appendingPathComponent("manifest.json"))
        try Self.coreText.write(to: dir.appendingPathComponent("models.md"), atomically: true, encoding: .utf8)
        try Self.manualText.write(to: docs.appendingPathComponent("pump.txt"), atomically: true, encoding: .utf8)
        let installed = try VaultImporter.install(from: dir)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        let storeDir = tempRoot.appendingPathComponent("store", isDirectory: true)
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        let store = DocumentStore(directory: storeDir)
        _ = try await VaultImporter.syncDocuments(manifest: installed, into: store)
        let service = FieldSessionService(sessionsRoot: tempRoot.appendingPathComponent("sessions", isDirectory: true))
        service.documentStore = store
        _ = try service.startSession(vaultId: Self.vaultId, assetId: nil)
        service.retrievalPolicy = RetrievalEvidencePolicy(similarityFloor: 0)
        return (service, VaultRegistry.shared.store(for: installed))
    }

    /// Runs the step for `turn` with a stub model that answers `reply` and counts its calls.
    private func prepare(_ service: FieldSessionService, turn: String, reply: String, calls: inout Int,
                         enabled: Bool = true, asksTurnModel: Bool = true) async {
        var count = 0
        await ManualQueryRewriteStep.prepare(turn: turn, fieldSessions: service, enabled: enabled,
                                             asksTurnModel: asksTurnModel) { text, system in
            count += 1
            XCTAssertEqual(text, turn, "only the technician's words go")
            XCTAssertEqual(system, ManualQueryRewrite.systemPrompt)
            return reply
        }
        calls += count
    }

    func testTheHeldRewriteIsSearchedForItsOwnTurnOnly() async throws {
        let (service, vault) = try await startSession()
        service.turnSourceID = "turn-a"
        var calls = 0
        await prepare(service, turn: turn, reply: "Query: \(rewrite)", calls: &calls)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(service.heldManualQueryRewrite(forTurn: turn), rewrite)

        // The per-turn search reads it, and only as the query: the words stay the technician's.
        guard case .searched(let search) = service.searchManuals(
            turn: turn, store: vault, procedureStep: nil, rewrite: service.heldManualQueryRewrite(forTurn: turn)) else {
            return XCTFail("searched")
        }
        XCTAssertEqual(search.request.turn, rewrite)
        XCTAssertEqual(search.searchTurn, turn)
        XCTAssertNotNil(service.manualPassagesContext(turn: turn, store: vault))

        // A live hint searches the words as heard, while the rewrite is held.
        guard case .searched(let hint)? = service.hintManualSearch(for: turn) else { return XCTFail("hint searched") }
        XCTAssertEqual(hint.request.turn, turn)

        // A tool round's rebuild of the same turn reads what is held: no second call.
        await prepare(service, turn: turn, reply: "something else entirely", calls: &calls)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(service.heldManualQueryRewrite(forTurn: turn), rewrite)

        // Other words in the same turn, another turn, or a live mode's minute never read it.
        XCTAssertNil(service.heldManualQueryRewrite(forTurn: "the hose keeps coming off the tap"))
        service.turnSourceID = "turn-b"
        XCTAssertNil(service.heldManualQueryRewrite(forTurn: turn))
        service.turnSourceID = nil
        XCTAssertNil(service.heldManualQueryRewrite(forTurn: turn))
    }

    func testARewriteTheGuardRefusesIsNotHeld() async throws {
        let (service, _) = try await startSession()
        service.turnSourceID = "turn-a"
        var calls = 0
        await prepare(service, turn: turn, reply: "impeller blocked QMX90 model", calls: &calls)
        XCTAssertEqual(calls, 1)
        XCTAssertNil(service.heldManualQueryRewrite(forTurn: turn), "an invented model number")
        // …and the turn does not ask again.
        await prepare(service, turn: turn, reply: rewrite, calls: &calls)
        XCTAssertEqual(calls, 1)
    }

    func testNoCallWhenOffForAnotherModelOrForAnExactTurn() async throws {
        let (service, _) = try await startSession()
        service.turnSourceID = "turn-a"
        var calls = 0
        await prepare(service, turn: turn, reply: rewrite, calls: &calls, enabled: false)
        await prepare(service, turn: turn, reply: rewrite, calls: &calls, asksTurnModel: false)
        await prepare(service, turn: "what does status E5 mean on the pump", reply: rewrite, calls: &calls)
        await prepare(service, turn: "jammed solid", reply: rewrite, calls: &calls)
        XCTAssertEqual(calls, 0)
        service.turnSourceID = nil
        await prepare(service, turn: turn, reply: rewrite, calls: &calls)
        XCTAssertEqual(calls, 0, "no Direct turn in flight")
    }

    func testADecisionNotToAskDropsAnEarlierAttemptsRewrite() async throws {
        let (service, _) = try await startSession()
        service.turnSourceID = "turn-a"
        var calls = 0
        await prepare(service, turn: turn, reply: rewrite, calls: &calls)
        XCTAssertEqual(service.heldManualQueryRewrite(forTurn: turn), rewrite)
        await prepare(service, turn: turn, reply: rewrite, calls: &calls, asksTurnModel: false)
        XCTAssertNil(service.heldManualQueryRewrite(forTurn: turn))
    }

    func testAPausedJobIsNotAsked() async throws {
        let (service, _) = try await startSession()
        service.turnSourceID = "turn-a"
        _ = try service.pauseSession()
        var calls = 0
        await prepare(service, turn: turn, reply: rewrite, calls: &calls)
        XCTAssertEqual(calls, 0)
    }

    func testALateReplyTimesOutWithoutHoldingTheTurn() async throws {
        let (service, _) = try await startSession()
        service.turnSourceID = "turn-a"
        let started = ContinuousClock.now
        await ManualQueryRewriteStep.prepare(turn: turn, fieldSessions: service, enabled: true, asksTurnModel: true,
                                             timeout: .milliseconds(50)) { _, _ in
            try await Task.sleep(for: .seconds(5))
            return "impeller blocked"
        }
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
        XCTAssertNil(service.heldManualQueryRewrite(forTurn: turn))
    }

    func testAFailedCallIsNoRewrite() async {
        struct Failure: Error {}
        let reply = await ManualQueryRewriteStep.firstOf(timeout: .seconds(1)) { throw Failure() }
        XCTAssertEqual(reply, .failed)
        let answered = await ManualQueryRewriteStep.firstOf(timeout: .seconds(1)) { "impeller blocked" }
        XCTAssertEqual(answered, .reply("impeller blocked"))
    }

    func testTheModelAskedMustBeTheTurnsCloudModel() {
        let cloud = ModelConfig(id: "a", name: "A", provider: LLMProvider.anthropic.rawValue, apiKey: "k",
                                model: "m1", baseURL: "https://api.test")
        XCTAssertTrue(ManualQueryRewriteStep.asksTurnModel(turnModel: cloud, statelessModel: cloud))
        XCTAssertFalse(ManualQueryRewriteStep.asksTurnModel(turnModel: cloud, statelessModel: nil), "refused")
        var other = cloud
        other.model = "m2"
        XCTAssertFalse(ManualQueryRewriteStep.asksTurnModel(turnModel: cloud, statelessModel: other), "substituted")
        let local = ModelConfig(id: "l", name: "L", provider: LLMProvider.local.rawValue, apiKey: "",
                                model: "tiny", baseURL: "")
        XCTAssertFalse(ManualQueryRewriteStep.asksTurnModel(turnModel: local, statelessModel: local))
        XCTAssertFalse(ManualQueryRewriteStep.asksTurnModel(turnModel: cloud, statelessModel: local), "rerouted")
        let apple = ModelConfig(id: "o", name: "O", provider: LLMProvider.appleOnDevice.rawValue, apiKey: "",
                                model: "system", baseURL: "")
        XCTAssertFalse(ManualQueryRewriteStep.asksTurnModel(turnModel: apple, statelessModel: apple))
    }
}
