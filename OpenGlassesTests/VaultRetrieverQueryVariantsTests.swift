import XCTest
@testable import OpenGlasses

/// Plan NY P2: query variants inside `VaultRetriever` (Plan FQ §2). Off, retrieval is what it was;
/// on, a turn that was answered but found little also searches its variants, and what they find
/// may be sent but is judged on the turn's own words: a variant never turns a refusal into an
/// answer, and never vouches for a passage. Synthetic passages and an injected search only.
final class VaultRetrieverQueryVariantsTests: XCTestCase {

    /// The nl-word gate: three shared content terms, scaled 0.75 for a short question.
    private let policy = RetrievalEvidencePolicy(similarityFloor: 0.30, minSharedTerms: 3, sharedFraction: 0.75)

    /// Spoken, with filler and a question word: content terms "right", "inducer", "motor",
    /// "pressure", "switch", "stay", "open". Its variants are its content terms and the turn
    /// without "right so what's".
    private let turn = "right so what's the inducer motor doing when the pressure switch stays open"

    private func passage(_ index: Int, _ text: String, sim: Float, document: String = "d") -> DocumentStore.Passage {
        DocumentStore.Passage(documentId: document, documentName: "Furnace Manual", chunkIndex: index, text: text,
                              similarity: sim, page: index, section: nil)
    }

    /// Shares inducer, motor, pressure, switch: evidence for the turn.
    private lazy var answered = passage(1, "The inducer motor must prove the pressure switch closed before ignition.", sim: 0.5)
    /// Shares pressure, switch, open, inducer: evidence for the turn, found only by a variant.
    private lazy var reachedByVariant = passage(2, "If the pressure switch stays open, check the inducer hose for water.", sim: 0.6)
    /// Shares only "motor": not evidence for the turn whatever its similarity.
    private lazy var offTopic = passage(3, "Blower motor wiring colours are listed in the table.", sim: 0.9)

    /// The turn's own search finds `firstPass`; any other query finds `variantPass`.
    private func retriever(firstPass: [DocumentStore.Passage], variantPass: [DocumentStore.Passage],
                           expansion: VaultRetriever.QueryExpansion?, seen: @escaping (String) -> Void = { _ in }) -> VaultRetriever {
        let turn = self.turn
        var retriever = VaultRetriever(query: { query, _ in
            seen(query)
            return query == turn ? firstPass : variantPass
        }, policy: policy)
        retriever.queryExpansion = expansion
        return retriever
    }

    // MARK: - Off

    func testOffSearchesOnlyTheTurnAndSendsWhatItFound() {
        var queries: [String] = []
        let off = retriever(firstPass: [answered], variantPass: [reachedByVariant], expansion: nil) { queries.append($0) }
        let outcome = off.retrieve(.init(turn: turn))
        XCTAssertEqual(queries, [turn])
        XCTAssertEqual(outcome.passages.map(\.chunkIndex), [1])
        XCTAssertFalse(outcome.passages.contains(where: \.reachedByVariant))
    }

    func testOffIsTheSameOutcomeAsOnWhenTheFirstPassIsHealthy() {
        // Eight passages the gate keeps: nothing is low, so on and off do the same work.
        let many = (10..<18).map { passage($0, "Inducer motor and pressure switch check, step \($0).", sim: 0.5) }
        var onQueries: [String] = []
        var offQueries: [String] = []
        let off = retriever(firstPass: many, variantPass: [reachedByVariant], expansion: nil) { offQueries.append($0) }
        let on = retriever(firstPass: many, variantPass: [reachedByVariant],
                           expansion: .init(tried: { _ in XCTFail("variants tried on a healthy turn") })) { onQueries.append($0) }
        XCTAssertEqual(on.retrieve(.init(turn: turn)), off.retrieve(.init(turn: turn)))
        XCTAssertEqual(onQueries, offQueries)
        XCTAssertEqual(on.rankedCandidates(.init(turn: turn)), off.rankedCandidates(.init(turn: turn)))
    }

    func testACodeThatFoundItsPassageNeedsNoVariants() {
        let coded = "what does fault ZX9 mean for the inducer motor and pressure switch"
        let rows = (20..<25).map { passage($0, "Fault ZX9: inducer motor pressure switch fault, row \($0).", sim: 0.5) }
        var tried = false
        var retriever = VaultRetriever(query: { query, _ in query == coded ? rows : [self.reachedByVariant] }, policy: policy)
        retriever.queryExpansion = .init(tried: { _ in tried = true })
        XCTAssertTrue(retriever.retrieve(.init(turn: coded)).isSufficient)
        XCTAssertFalse(tried, "five passages the gate keeps, one carrying the turn's code")
    }

    // MARK: - On

    func testAVariantReachesAPassageTheTurnMissed() {
        var queries: [String] = []
        var triedWith: [Int] = []
        let on = retriever(firstPass: [answered], variantPass: [reachedByVariant],
                           expansion: .init(tried: { triedWith.append($0) })) { queries.append($0) }
        let outcome = on.retrieve(.init(turn: turn))
        XCTAssertTrue(outcome.isSufficient)
        XCTAssertEqual(Set(outcome.passages.map(\.chunkIndex)), [1, 2])
        XCTAssertEqual(outcome.passages.first { $0.chunkIndex == 2 }?.reachedByVariant, true)
        XCTAssertEqual(outcome.passages.first { $0.chunkIndex == 1 }?.reachedByVariant, false)
        XCTAssertEqual(queries.first, turn)
        XCTAssertEqual(Array(queries.dropFirst()), RetrievalQueryVariants.variants(of: turn))
        XCTAssertEqual(triedWith, [RetrievalQueryVariants.variants(of: turn).count])
    }

    func testAPassageTheTurnFoundKeepsWhatTheTurnGaveIt() {
        // The variant finds the turn's own passage with a higher similarity: it stays the turn's.
        let higher = passage(1, "The inducer motor must prove the pressure switch closed before ignition.", sim: 0.95)
        let on = retriever(firstPass: [answered], variantPass: [higher], expansion: .init())
        let found = on.retrieve(.init(turn: turn)).passages
        XCTAssertEqual(found.map(\.chunkIndex), [1])
        XCTAssertEqual(found.first?.similarity, 0.5)
        XCTAssertEqual(found.first?.reachedByVariant, false)
    }

    // MARK: - The gate stays the turn's

    func testTheGateStillRefusesWhenOnlyAVariantMatched() {
        // The turn's own search finds nothing the gate keeps; a variant would find an answer.
        var queries: [String] = []
        var tried = false
        let on = retriever(firstPass: [offTopic], variantPass: [reachedByVariant],
                           expansion: .init(tried: { _ in tried = true })) { queries.append($0) }
        let outcome = on.retrieve(.init(turn: turn))
        XCTAssertFalse(outcome.isSufficient)
        XCTAssertTrue(outcome.passages.isEmpty)
        XCTAssertFalse(tried, "variants are never tried on a refused turn")
        XCTAssertEqual(queries, [turn])
    }

    func testAVariantPassageIsJudgedOnTheTurnsWords() {
        // The rewrite's words are all in this passage, and none of the turn's but "motor": it is
        // reached, scores 0.9, and is still not evidence.
        let rewriteOnly = passage(4, "Flame rod microamp signal below 0.5 indicates a dirty flame rod motor.", sim: 0.9)
        let on = retriever(firstPass: [answered], variantPass: [],
                           expansion: .init(variants: false, rewrite: { _ in ["flame rod microamp signal"] }))
        var withRewrite = on
        withRewrite.query = { [turn = self.turn, answered = self.answered] query, _ in query == turn ? [answered] : [rewriteOnly] }
        let outcome = withRewrite.retrieve(.init(turn: turn))
        XCTAssertTrue(outcome.isSufficient)
        XCTAssertEqual(outcome.passages.map(\.chunkIndex), [1])
        let candidates = withRewrite.rankedCandidates(.init(turn: turn))
        XCTAssertEqual(candidates.first { $0.passage.chunkIndex == 4 }?.isEvidence, false, "reached, not justified")
    }

    func testAVariantsSimilarityNeverMovesTheBarForTheTurnsPassages() {
        // A relative margin of 0.1: measured from the variant's 0.95 it would drop the turn's 0.5.
        var margin = policy
        margin.margin = 0.1
        let strong = passage(5, "Pressure switch stays open: inducer motor, hose, and the switch itself.", sim: 0.95)
        var on = VaultRetriever(query: { [turn = self.turn, answered = self.answered] query, _ in query == turn ? [answered] : [strong] },
                                policy: margin)
        on.queryExpansion = .init()
        let found = on.retrieve(.init(turn: turn)).passages
        XCTAssertTrue(found.contains { $0.chunkIndex == 1 }, "the turn's passage is measured against the turn's best")
        XCTAssertTrue(found.contains { $0.chunkIndex == 5 })
        XCTAssertEqual(VaultRetriever.gateBestSimilarity(on.rankedCandidates(.init(turn: turn)).map(\.passage)), 0.5)
    }

    // MARK: - The rewrite seam

    func testARewriteIsAskedOnlyOnLowRecallAndSearchedLikeAVariant() {
        var asked: [String] = []
        var queries: [String] = []
        let rewritten = passage(6, "To test the pressure switch, jumper the inducer motor proving circuit open.", sim: 0.7)
        var on = VaultRetriever(query: { [turn = self.turn, answered = self.answered] query, _ in
            queries.append(query)
            return query == turn ? [answered] : (query == "pressure switch proving test" ? [rewritten] : [])
        }, policy: policy)
        on.queryExpansion = .init(variants: false, rewrite: { asked.append($0); return ["pressure switch proving test", self.turn] })
        let outcome = on.retrieve(.init(turn: turn))
        XCTAssertEqual(asked, [turn])
        XCTAssertEqual(queries, [turn, "pressure switch proving test"], "the turn itself is not searched twice")
        XCTAssertEqual(outcome.passages.first { $0.chunkIndex == 6 }?.reachedByVariant, true)

        // A healthy turn never asks.
        asked = []
        let many = (30..<38).map { passage($0, "Inducer motor and pressure switch check, step \($0).", sim: 0.5) }
        on.query = { [turn = self.turn] query, _ in query == turn ? many : [] }
        _ = on.retrieve(.init(turn: turn))
        XCTAssertEqual(asked, [])
    }

    // MARK: - The switch

    func testTheSwitchIsOffByDefaultAndReadsItsKey() {
        ExperimentalFeaturePolicy.includedForTesting = true
        defer { ExperimentalFeaturePolicy.includedForTesting = nil }
        let key = "manualQueryVariantsEnabled"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(Config.manualQueryVariantsEnabled)
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertTrue(Config.manualQueryVariantsEnabled)
    }
}
