import XCTest
@testable import OpenGlasses

/// Plan NY P2 (Plan FQ §2): the deterministic query variants, each rule, the cap, de-duplication,
/// and the low-recall trigger. Synthetic sentences written for the tests.
final class RetrievalQueryVariantsTests: XCTestCase {

    // MARK: - Content terms

    func testOrderedContentTermsKeepTheOrderSaidAndDropRepeats() {
        XCTAssertEqual(LexicalSupport.orderedContentTerms("the display shows E223 on a heat call, the display blinks"),
                       ["display", "show", "heat", "call", "blink"])
        XCTAssertEqual(Set(LexicalSupport.orderedContentTerms("pressure switches and pressures")),
                       LexicalSupport.contentTerms("pressure switches and pressures"))
    }

    func testContentTermVariantIsTheTurnsContentWords() {
        XCTAssertEqual(RetrievalQueryVariants.contentTermVariant(of: "the display shows E223 on a heat call"),
                       "display show heat call")
    }

    func testContentTermVariantNeedsTwoTermsAndADifference() {
        XCTAssertNil(RetrievalQueryVariants.contentTermVariant(of: "what is the voltage"), "one content term")
        XCTAssertNil(RetrievalQueryVariants.contentTermVariant(of: "inducer motor"), "already the content words")
        XCTAssertNil(RetrievalQueryVariants.contentTermVariant(of: "Inducer  Motor"), "differs only in case and spacing")
    }

    // MARK: - Quoted spans

    func testQuotedSpansAreEmittedWhole() {
        XCTAssertEqual(RetrievalQueryVariants.quotedSpans(in: #"the display says "low flame signal" after ignition"#),
                       ["low flame signal"])
        XCTAssertEqual(RetrievalQueryVariants.quotedSpans(in: "it shows \u{201C}check vent path\u{201D} and \u{00AB}lockout\u{00BB}"),
                       ["check vent path", "lockout"])
        XCTAssertEqual(RetrievalQueryVariants.quotedSpans(in: "no quotes in this one"), [])
    }

    // MARK: - The question word dropped

    func testLeadingFillerAndQuestionWordAreDropped() {
        XCTAssertEqual(RetrievalQueryVariants.interrogativeStripped("Right, so what's the purge time on the inducer?"),
                       "the purge time on the inducer")
        XCTAssertEqual(RetrievalQueryVariants.interrogativeStripped("um can you tell me the blower speed settings"),
                       "the blower speed settings")
        XCTAssertEqual(RetrievalQueryVariants.interrogativeStripped("How do I reset the pressure switch"),
                       "reset the pressure switch")
    }

    func testACurlyApostropheReadsAsAStraightOne() {
        XCTAssertEqual(RetrievalQueryVariants.interrogativeStripped("What\u{2019}s the purge time on the inducer"),
                       "the purge time on the inducer")
    }

    func testOnlyWholeWordsAreDropped() {
        // "so" is filler, "solder" is not; "which" is a question word, "whichever" is not.
        XCTAssertNil(RetrievalQueryVariants.interrogativeStripped("solder the board connections"))
        XCTAssertNil(RetrievalQueryVariants.interrogativeStripped("whichever fuse blows first"))
    }

    func testAStrippedTurnNeedsTwoContentTermsLeft() {
        XCTAssertNil(RetrievalQueryVariants.interrogativeStripped("what is the voltage"))
        XCTAssertNil(RetrievalQueryVariants.interrogativeStripped("inducer motor amperage"), "nothing to drop")
    }

    // MARK: - Clauses

    func testAClauseWithThreeContentTermsIsSearchedAlone() {
        XCTAssertEqual(RetrievalQueryVariants.clauses(of: "I've got no ignition and the pressure switch is chattering"),
                       ["the pressure switch is chattering"])
    }

    func testACommaInsideANumberIsNotAClauseBreak() {
        XCTAssertEqual(RetrievalQueryVariants.clauses(of: "measure blower motor speed at 1,200 rpm; check the static pressure reading"),
                       ["measure blower motor speed at 1,200 rpm", "check the static pressure reading"])
    }

    func testOneClauseIsNotAVariant() {
        XCTAssertEqual(RetrievalQueryVariants.clauses(of: "check the static pressure reading at the outlet"), [])
    }

    // MARK: - All of them

    func testVariantsComeInRuleOrderAndAreCappedAtThree() {
        let turn = #"right, what's the "flame sensor" reading; inducer motor hums loudly and the pressure switch keeps chattering"#
        let variants = RetrievalQueryVariants.variants(of: turn)
        XCTAssertEqual(variants.count, RetrievalQueryVariants.cap)
        XCTAssertEqual(variants.first, RetrievalQueryVariants.contentTermVariant(of: turn))
        XCTAssertEqual(variants[1], "flame sensor")
        XCTAssertEqual(variants[2], RetrievalQueryVariants.interrogativeStripped(turn))
    }

    func testVariantsNeverRepeatTheTurnOrEachOther() {
        // The quoted span is the whole turn once its quotes are gone; the stripped turn and a
        // clause can come out the same.
        let variants = RetrievalQueryVariants.variants(of: "what's the pressure switch setting, and the vent length")
        XCTAssertEqual(Set(variants.map(RetrievalQueryVariants.key)).count, variants.count)
        XCTAssertFalse(variants.map(RetrievalQueryVariants.key)
            .contains(RetrievalQueryVariants.key("what's the pressure switch setting, and the vent length")))
        XCTAssertEqual(RetrievalQueryVariants.variants(of: #""inducer motor amperage""#), [])
    }

    func testAShortSpanIsNotSearched() {
        XCTAssertEqual(RetrievalQueryVariants.variants(of: #""E2" on the board"#), [])
    }

    func testATurnThatIsAlreadyKeywordsOrEmptyGivesNothing() {
        XCTAssertEqual(RetrievalQueryVariants.variants(of: "inducer motor amperage"), [])
        XCTAssertEqual(RetrievalQueryVariants.variants(of: "   "), [])
        XCTAssertEqual(RetrievalQueryVariants.variants(of: "E223"), [])
    }

    func testTheSameTurnGivesTheSameVariants() {
        let turn = "um so how does the inducer prove the pressure switch, and what if the vent is blocked"
        XCTAssertEqual(RetrievalQueryVariants.variants(of: turn), RetrievalQueryVariants.variants(of: turn))
        XCTAssertFalse(RetrievalQueryVariants.variants(of: turn).isEmpty)
    }

    // MARK: - A rewrite's strings

    func testRewritesFollowTheVariantsDeduplicatedAndCapped() {
        let turn = "the display shows E223 on a heat call"
        let extra = RetrievalQueryVariants.extraQueries(
            for: turn, deterministic: true,
            rewrites: ["Display Show Heat Call", turn, "flame rod signal", "ab", "gas valve", "limit switch", "rollout switch"])
        XCTAssertEqual(extra, ["display show heat call", "flame rod signal", "gas valve", "limit switch"])
    }

    func testRewritesAloneWhenTheDeterministicVariantsAreOff() {
        XCTAssertEqual(RetrievalQueryVariants.extraQueries(for: "the display shows E223 on a heat call",
                                                           deterministic: false, rewrites: ["flame rod signal"]),
                       ["flame rod signal"])
        XCTAssertEqual(RetrievalQueryVariants.extraQueries(for: "", deterministic: true, rewrites: ["flame rod signal"]), [])
    }

    // MARK: - The trigger

    func testLowRecallIsFewerThanAskedOrAThinPoolWithoutACode() {
        XCTAssertTrue(RetrievalQueryVariants.isLowRecall(found: 0, anyCarriesToken: false, limit: 4))
        XCTAssertTrue(RetrievalQueryVariants.isLowRecall(found: 3, anyCarriesToken: true, limit: 4))
        XCTAssertTrue(RetrievalQueryVariants.isLowRecall(found: 7, anyCarriesToken: false, limit: 4))
        XCTAssertFalse(RetrievalQueryVariants.isLowRecall(found: 7, anyCarriesToken: true, limit: 4),
                       "a code already found its passage")
        XCTAssertFalse(RetrievalQueryVariants.isLowRecall(found: 8, anyCarriesToken: false, limit: 4))
        XCTAssertTrue(RetrievalQueryVariants.isLowRecall(found: 0, anyCarriesToken: false, limit: 0), "a limit of 0 reads as 1")
    }
}
