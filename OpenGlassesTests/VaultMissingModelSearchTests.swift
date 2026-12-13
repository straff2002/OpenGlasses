import XCTest
@testable import OpenGlasses

/// Searching a vault whose index was made by a model that isn't here now (Plan IV P4): a question
/// is compared only with passages from its own model's version, and a Latin passage it can't be
/// compared with is judged by its words, so the manual still answers and an unrelated question is
/// still refused. Invented manuals and models, through the real store, retriever and gate.
@MainActor
final class VaultMissingModelSearchTests: XCTestCase {

    private typealias Model = VaultReindexSchedulingTests.Model

    private var tempRoot: URL!
    private let vault = DocumentStore.vaultNamespace("missing_model")
    private let standard = Model("nl-sentence.fake", offset: 0)
    private let contextual = Model("nl-contextual.fake", offset: 7)

    private let manual = """
        Page 1

        Turn the dial left until the green lamp lights. Wait ten seconds before you close the door.
        Page 2

        Wipe the filter rack with a dry cloth. Never use water on the rack or near the fan motor.
        """

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("VaultMissingModelSearchTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    private func embedder(_ model: Model) -> Embedder { Embedder(backend: model) }

    /// A store holding the manual on the contextual model, which has since gone: the store knows
    /// only the standard one.
    private func storeWithoutItsModel(provider: @escaping (EmbeddingVersion) -> Embedder? = { _ in nil }) async -> DocumentStore {
        let store = DocumentStore(directory: tempRoot,
                                  chunker: DocumentChunker(targetChars: 120, maxChars: 200, overlapChars: 20),
                                  embedder: embedder(standard))
        store.otherLatinEmbedderProvider = provider
        store.fieldAssistEmbedder = embedder(contextual)
        _ = await store.ingest(name: "Fixture Manual", text: manual, sourceType: "vault_document", namespace: vault)
        store.fieldAssistEmbedder = embedder(standard)
        return store
    }

    /// The retriever as a Field Assist turn builds it for one vault, on that vault's own gate.
    private func retrieve(_ question: String, in store: DocumentStore) -> RetrievalOutcome {
        let vault = vault
        let retriever = VaultRetriever(query: { query, limit in
            store.query(query, limit: limit, namespace: vault)
        }, tokenSearch: { token, limit in
            store.passages(containingToken: token, namespace: vault, limit: limit)
        }, clauseSearch: { clause, limit in
            store.passages(clause: clause, namespace: vault, limit: limit)
        }, termSearch: { query, limit in
            store.passages(sharingTermsWith: query, limit: limit, namespace: vault)
        }, policy: .default(for: store.servingModelId(namespace: vault)))
        return retriever.retrieve(.init(turn: question))
    }

    private func passages(_ outcome: RetrievalOutcome) -> [VaultRetriever.Passage] {
        if case .sufficient(let found) = outcome { return found }
        return []
    }

    // MARK: - The gate

    func testTheManualStillAnswersAQuestionThatSharesItsWords() async {
        let store = await storeWithoutItsModel()
        XCTAssertEqual(store.servingModelId(namespace: vault), contextual.modelId)
        let found = passages(retrieve("when does the green lamp light on the dial", in: store))
        XCTAssertEqual(found.first?.text.contains("green lamp"), true, "\(found)")
        XCTAssertEqual(found.first?.vectorPending, true)
        XCTAssertEqual(found.first?.similarity, 0, "it was compared with nothing")
    }

    func testAnUnrelatedQuestionIsStillRefused() async {
        let store = await storeWithoutItsModel()
        for question in ["how do I bleed the brake calipers on a trailer",
                         // Two of its five words are in the manual, below the count asked for.
                         "which water pressure suits the garden rack sprinkler"] {
            let outcome = retrieve(question, in: store)
            XCTAssertTrue(passages(outcome).isEmpty, "\(question): \(outcome)")
        }
    }

    func testAPassageOnItsWordsIsAskedForMoreOfThemThanOneWithAVector() {
        // Three terms, two of them shared: enough beside a similarity, not instead of one.
        let policy = RetrievalEvidencePolicy.default(for: contextual.modelId)
        func passage(pending: Bool) -> VaultRetriever.Passage {
            VaultRetriever.Passage(documentId: "d", documentName: "Fixture Manual", chunkIndex: 0,
                                   text: "Turn the dial until the lamp lights.", page: nil, section: nil,
                                   similarity: 0.9, score: 0.9, matchedTokens: [], vectorPending: pending)
        }
        let question = LexicalSupport.QueryTerms("dial lamp buzzer")
        XCTAssertTrue(policy.isEvidence(passage(pending: false), question: question))
        XCTAssertFalse(policy.isEvidence(passage(pending: true), question: question))
    }

    // MARK: - Which chunks

    func testOnlyAVaultChunkWhoseOwnModelIsGoneIsMarked() async {
        let store = await storeWithoutItsModel()
        func pending(_ namespace: String) -> [Bool] {
            store.passages(sharingTermsWith: "green lamp dial filter rack cloth", limit: 20, namespace: namespace)
                .map(\.vectorPending)
        }
        XCTAssertFalse(pending(vault).isEmpty)
        XCTAssertTrue(pending(vault).allSatisfy { $0 })
        XCTAssertTrue(store.passages(containingToken: "lamp", namespace: vault).allSatisfy(\.vectorPending))

        // Its model back: nothing is.
        store.fieldAssistEmbedder = embedder(contextual)
        XCTAssertFalse(pending(vault).contains(true))

        // No vector at all: as before, whatever models are here.
        let bare = DocumentStore.vaultNamespace("bare")
        store.fieldAssistEmbedder = Embedder(backend: nil)
        _ = await store.ingest(name: "Bare Manual", text: manual, sourceType: "vault_document", namespace: bare)
        XCTAssertNil(store.servingVersionTag(namespace: bare))
        XCTAssertFalse(pending(bare).isEmpty)
        XCTAssertFalse(pending(bare).contains(true))
    }

    func testOtherNamespacesHealAsBeforeAndAreNeverMarked() async {
        let first = DocumentStore(directory: tempRoot, embedder: embedder(contextual))
        _ = await first.ingest(name: "Notes", text: "The red kettle is in the second cupboard.", namespace: "global")
        let store = DocumentStore(directory: tempRoot, embedder: embedder(standard))
        store.otherLatinEmbedderProvider = { _ in XCTFail("only a vault asks for another model"); return nil }
        XCTAssertEqual(store.passages(sharingTermsWith: "red kettle", namespace: "global").first?.vectorPending, false)
        XCTAssertEqual(store.outdatedChunkCount, 1)
        XCTAssertEqual(store.query("red kettle", namespace: "global").count, 1)
        XCTAssertEqual(store.outdatedChunkCount, 0, "re-embedded by the search, as before")
    }

    func testTheCountsOfWhatToReindexLeaveAMarkedVaultAlone() async {
        let store = await storeWithoutItsModel()
        let before = (standard.calls, contextual.calls)
        XCTAssertEqual(store.outdatedChunkCount, 0)
        let done = await store.reindexOutdated()
        XCTAssertEqual(done, 0)
        XCTAssertEqual(standard.calls, before.0)
        XCTAssertEqual(contextual.calls, before.1)
    }

    func testTheReportSaysNoModelAnswersButMyManualsPromisesNoDownload() async throws {
        let store = await storeWithoutItsModel()
        let id = try XCTUnwrap(store.documents.first?.id)
        let gone = try XCTUnwrap(store.languageDiagnostic(documentId: id))
        XCTAssertEqual(gone.modelClass, "none")
        XCTAssertEqual(gone.chunksWithVectors, 0)
        XCTAssertFalse(gone.searchesByWords, "that line is about another script's model")
        store.fieldAssistEmbedder = embedder(contextual)
        let back = try XCTUnwrap(store.languageDiagnostic(documentId: id))
        XCTAssertEqual(back.modelClass, "contextual")
        XCTAssertEqual(back.chunksWithVectors, back.chunks)
    }

    // MARK: - Only like with like

    func testAQuestionIsComparedOnlyWithItsOwnModelsPassages() async {
        let store = await storeWithoutItsModel()
        // A manual added now joins on the standard model, beside the contextual one's passages.
        _ = await store.ingest(name: "Second Manual", text: "Keep the spare cover in the lid pocket of the cabinet.",
                               sourceType: "vault_document", namespace: vault)
        let before = (standard.calls, contextual.calls)
        let hits = store.query("green lamp dial spare cover pocket", limit: 10, namespace: vault)
        XCTAssertEqual(Set(hits.map(\.documentName)), ["Second Manual"], "the other passages have no vector to compare")
        XCTAssertEqual(standard.calls - before.0, 1, "the question, once")
        XCTAssertEqual(contextual.calls, before.1)

        let vectors = DocumentStore.QueryVectors(text: "green lamp", store: store)
        XCTAssertNotNil(vectors.vector(forVersionTag: embedder(standard).version.tag))
        XCTAssertNil(vectors.vector(forVersionTag: embedder(contextual).version.tag))
    }

    // MARK: - The index being replaced by a new choice

    func testAnIndexBeingReplacedIsAnsweredByItsOwnModelWhenThatIsHere() async {
        // Standard was just chosen; the contextual index still answers until the new one swaps in.
        var asked = 0
        let store = await storeWithoutItsModel { [contextual] version in
            asked += 1
            return version.modelId == contextual.modelId ? Embedder(backend: contextual) : nil
        }
        let found = passages(retrieve("when does the green lamp light on the dial", in: store))
        XCTAssertEqual(found.first?.text.contains("green lamp"), true)
        XCTAssertEqual(found.first?.vectorPending, false)
        XCTAssertGreaterThan(found.first?.similarity ?? 0, 0, "compared with its own model's question")
        XCTAssertGreaterThan(asked, 0)
    }

    func testAModelThatIsNotHereIsLookedForOnceAndNotAtEachPassageOrSearch() async {
        var asked = 0
        let store = await storeWithoutItsModel { _ in asked += 1; return nil }
        asked = 0
        for _ in 0..<5 { _ = retrieve("when does the green lamp light on the dial", in: store) }
        XCTAssertEqual(asked, 1)
        store.otherLatinRetryInterval = 0
        _ = store.query("green lamp dial", namespace: vault)
        XCTAssertGreaterThan(asked, 1, "and again once the miss is old")
    }

    func testAModelOfAnotherVersionNeverStandsIn() async {
        let newer = Model("nl-contextual.newer", offset: 3)
        let store = await storeWithoutItsModel { _ in Embedder(backend: newer) }
        XCTAssertNil(store.embedderProducing(versionTag: embedder(contextual).version.tag, script: .latin))
        XCTAssertTrue(store.query("green lamp dial", namespace: vault).isEmpty)
        XCTAssertEqual(newer.calls, 0)
    }
}
