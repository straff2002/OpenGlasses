import XCTest
@testable import OpenGlasses

/// Plan NY P7 — the support report's manual lookup counts: what they count, the reason each refusal
/// is filed under, the older-edition reading, and the report line. Every title is invented.
@MainActor
final class ManualLookupTallyTests: XCTestCase {

    override func setUp() {
        super.setUp()
        ManualLookupRecorder.reset()
    }

    override func tearDown() {
        ManualLookupRecorder.reset()
        super.tearDown()
    }

    private func passage(_ title: String, id: String? = nil) -> VaultRetriever.Passage {
        VaultRetriever.Passage(documentId: id ?? title, documentName: title, chunkIndex: 0, text: "x", page: 3,
                               section: nil, similarity: 0.5, score: 0.5, matchedTokens: [])
    }

    // MARK: - The line

    func testNothingIsPrintedBeforeTheFirstLookup() {
        XCTAssertEqual(ManualLookupTally().reportLines, [])
        XCTAssertEqual(ManualLookupRecorder.reportLines, [])
    }

    func testTheLineCountsLookupsRefusalsSecondMissesAndOlderEditions() {
        var tally = ManualLookupTally()
        tally.record(.turn, refusal: nil)
        tally.record(.turn, refusal: nil, fromOlderEdition: true)
        tally.record(.turn, refusal: .otherMachine)
        tally.record(.tool, refusal: .noPassage)
        tally.record(.tool, refusal: .noPassage)
        tally.noteSecondMiss()
        tally.record(.tool, refusal: .modelPageOnly)
        XCTAssertEqual(tally.reportLines, [
            "Manual lookups: 6 (turn 3, tool 3) · answered 2 · refused 4 (noPassage 2, modelPageOnly 1, otherMachine 1)"
                + " · second misses in a turn 1 · answered from an older edition 1",
        ])
    }

    func testARefusedLookupIsNeverCountedAsAnOlderEdition() {
        var tally = ManualLookupTally()
        tally.record(.tool, refusal: .noPassage, fromOlderEdition: true)
        XCTAssertEqual(tally.olderEdition, 0)
        XCTAssertEqual(tally.reportLines.first?.hasSuffix("refused 1 (noPassage 1) · second misses in a turn 0"
                                                          + " · answered from an older edition 0"), true)
    }

    // MARK: - Refusal reasons

    func testEachRefusalIsFiledUnderTheSentenceThatMadeIt() {
        typealias R = ManualLookupTally.Refusal
        XCTAssertNil(R.of(.sufficient([passage("Invented Manual")])))
        XCTAssertNil(R.of(.teamLearningOnly([passage("Invented Learning")])))
        XCTAssertEqual(R.of(.insufficient(reason: RetrievalEvidencePolicy.insufficientSentence)), .noPassage)
        XCTAssertEqual(R.of(.insufficient(reason: RetrievalEvidencePolicy.modelPageOnlySentence)), .modelPageOnly)
        XCTAssertEqual(R.of(.insufficient(reason: "A sentence nobody wrote a reason for.")), .other)
    }

    func testEvidenceTooLongToSendIsCountedAsTheRefusalItBecomes() {
        let long = VaultRetriever.Passage(documentId: "d", documentName: "Invented Manual", chunkIndex: 0,
                                          text: String(repeating: "word ", count: 5_000), page: 1, section: nil,
                                          similarity: 0.9, score: 0.9, matchedTokens: [])
        let bounded = VaultRetriever.boundedOutcome(.sufficient([long]),
                                                    characterLimit: VaultRetriever.promptBlockCharacterLimit).outcome
        XCTAssertEqual(ManualLookupTally.Refusal.of(bounded), .didNotFit)

        ManualLookupRecorder.record(.turn, outcome: .sufficient([long]), editions: .none)
        XCTAssertEqual(ManualLookupRecorder.tally.refusals[.didNotFit], 1)
        XCTAssertEqual(ManualLookupRecorder.tally.answered, 0)
    }

    // MARK: - Older editions

    func testAnAnswerFromAnEditionThatDoesNotAnswerByDefaultIsCounted() {
        let editions = DocumentEditions(entries: [(title: "Invented Code 2021", kind: "standard", edition: nil),
                                                  (title: "Invented Code 2024", kind: "standard", edition: nil),
                                                  (title: "Invented Guide", kind: "handbook", edition: nil)])
        XCTAssertFalse(editions.works.isEmpty)
        let newest = RetrievalOutcome.sufficient([passage("Invented Code 2024"), passage("Invented Guide")])
        let older = RetrievalOutcome.sufficient([passage("Invented Code 2021")])
        let compared = RetrievalOutcome.sufficient([passage("Invented Code 2024"), passage("Invented Code 2021")])
        XCTAssertFalse(ManualLookupTally.answersFromOlderEdition(newest, editions: editions))
        XCTAssertTrue(ManualLookupTally.answersFromOlderEdition(older, editions: editions))
        XCTAssertTrue(ManualLookupTally.answersFromOlderEdition(compared, editions: editions))
        XCTAssertFalse(ManualLookupTally.answersFromOlderEdition(older, editions: .none), "no editions, nothing older")

        ManualLookupRecorder.record(.turn, outcome: newest, editions: editions)
        ManualLookupRecorder.record(.tool, outcome: older, editions: editions)
        XCTAssertEqual(ManualLookupRecorder.tally.answered, 2)
        XCTAssertEqual(ManualLookupRecorder.tally.olderEdition, 1)
    }

    // MARK: - In the support report

    /// The counts as a support report from the simulator prints them: the technical section's phone
    /// lines, built from the report's fixtures with lookups recorded through the app's recorder.
    func testTheCountsAppearInTheSupportReport() {
        ManualLookupRecorder.recordOtherMachine(.turn)
        ManualLookupRecorder.record(.turn, outcome: .sufficient([passage("Invented Manual")]), editions: .none)
        ManualLookupRecorder.record(.tool, outcome: .insufficient(reason: RetrievalEvidencePolicy.insufficientSentence),
                                    editions: .none)
        ManualLookupRecorder.record(.tool, outcome: .insufficient(reason: RetrievalEvidencePolicy.insufficientSentence),
                                    editions: .none)
        ManualLookupRecorder.noteSecondMiss()

        var technical = ReportFixtures.technical
        technical.counts.manualLookups = ManualLookupRecorder.tally
        let lines = technical.phoneLines(now: ReportFixtures.now, timeZone: ReportFixtures.calendar.timeZone)
        let line = "Manual lookups: 4 (turn 2, tool 2) · answered 1 · refused 3 (noPassage 2, otherMachine 1)"
            + " · second misses in a turn 1 · answered from an older edition 0"
        XCTAssertTrue(lines.contains(line), lines.joined(separator: "\n"))
        // Beside the document counts, in the place a full report prints it.
        let documents = lines.firstIndex { $0.hasPrefix("Document languages: ") }
        let lookups = lines.firstIndex(of: line)
        XCTAssertNotNil(documents)
        XCTAssertGreaterThan(lookups ?? -1, documents ?? Int.max)
        // No title reaches the line.
        XCTAssertFalse(lines.joined().contains("Invented Manual"))
        XCTAssertEqual(ManualLookupRecorder.reportLines, [line])
    }
}
