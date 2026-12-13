import XCTest
@testable import OpenGlasses

/// `CaptionSegmentAssembler`: results kept by audio range, so nothing the transcriber finalised
/// is lost and nothing is committed twice.
final class CaptionSegmentAssemblerTests: XCTestCase {
    private typealias R = CaptionSegmentAssembler.Result
    private typealias E = SpeechAnalyzerCaptionEngine.Event

    private func vol(_ start: Double, _ end: Double, _ text: String, through: Double) -> R {
        R(start: start, end: end, text: text, isFinal: false, finalizedThrough: through)
    }

    private func fin(_ start: Double, _ end: Double, _ text: String) -> R {
        R(start: start, end: end, text: text, isFinal: true, finalizedThrough: end)
    }

    // MARK: - The ordinary sequence

    func testAVolatileLineRefinedThenFinalised() {
        var assembler = CaptionSegmentAssembler()
        XCTAssertEqual(assembler.apply(vol(0, 1, " the agenda ", through: 0)), [.volatile("the agenda")])
        XCTAssertEqual(assembler.apply(vol(0, 2, "the agenda has", through: 0)), [.volatile("the agenda has")])
        XCTAssertEqual(assembler.apply(fin(0, 3, "The agenda has three items. ")),
                       [.final("The agenda has three items.")])
        XCTAssertEqual(assembler.liveText, "")
    }

    func testAnEmptyVolatileClearsTheLineAndAnEmptyFinalCommitsNothing() {
        var assembler = CaptionSegmentAssembler()
        _ = assembler.apply(vol(0, 1, "um", through: 0))
        XCTAssertEqual(assembler.apply(vol(0, 1, "", through: 0)), [.volatile("")])
        XCTAssertEqual(assembler.apply(fin(0, 1, "   ")), [])
        XCTAssertEqual(assembler.liveText, "")
    }

    // MARK: - Finalised without being sent again

    func testAClauseFinalisedByALaterResultIsCommittedNotOverwritten() {
        var assembler = CaptionSegmentAssembler()
        _ = assembler.apply(vol(0, 3, "Close the gas valve.", through: 0))
        // The next result is for later audio and says everything before 3 s is final. The first
        // clause is never sent again.
        XCTAssertEqual(assembler.apply(vol(3, 5, "then check", through: 3)),
                       [.final("Close the gas valve."), .volatile("then check")])
        XCTAssertEqual(assembler.liveText, "then check")
    }

    func testSeveralClausesFinalisedAtOnceCommitInAudioOrder() {
        var assembler = CaptionSegmentAssembler()
        _ = assembler.apply(vol(0, 2, "one", through: 0))
        _ = assembler.apply(vol(2, 4, "two", through: 0))
        XCTAssertEqual(assembler.liveText, "one two")
        XCTAssertEqual(assembler.apply(vol(4, 6, "three", through: 4)),
                       [.final("one"), .final("two"), .volatile("three")])
    }

    func testAFinalResultAlsoCommitsWhatItsFinalizationTimePassed() {
        var assembler = CaptionSegmentAssembler()
        _ = assembler.apply(vol(0, 2, "one", through: 0))
        XCTAssertEqual(assembler.apply(fin(2, 4, "two")), [.final("one"), .final("two")])
    }

    // MARK: - Pieces of the live line

    func testVolatileResultsOverDifferentRangesAreBothOnTheLine() {
        var assembler = CaptionSegmentAssembler()
        _ = assembler.apply(vol(0, 2, "the pressure", through: 0))
        XCTAssertEqual(assembler.apply(vol(2, 4, "is low", through: 0)), [.volatile("the pressure is low")])
    }

    func testALaterResultReplacesEveryPieceItsRangeOverlaps() {
        var assembler = CaptionSegmentAssembler()
        _ = assembler.apply(vol(0, 2, "the pressure", through: 0))
        _ = assembler.apply(vol(2, 4, "is slow", through: 0))
        XCTAssertEqual(assembler.apply(vol(0, 4, "the pressure is low", through: 0)),
                       [.volatile("the pressure is low")])
        XCTAssertEqual(assembler.apply(fin(0, 4, "The pressure is low.")), [.final("The pressure is low.")])
    }

    func testAFinalLeavesLaterVolatileTextOnTheLine() {
        var assembler = CaptionSegmentAssembler()
        _ = assembler.apply(vol(0, 2, "one", through: 0))
        _ = assembler.apply(vol(2, 4, "two", through: 0))
        XCTAssertEqual(assembler.apply(fin(0, 2, "One.")), [.final("One."), .volatile("two")])
    }

    // MARK: - Never twice

    func testAResultForAudioAlreadyFinalIsNotCommittedAgain() {
        var assembler = CaptionSegmentAssembler()
        _ = assembler.apply(vol(0, 3, "Close the gas valve.", through: 0))
        _ = assembler.apply(vol(3, 5, "then check", through: 3))
        // Against the contract, the transcriber sends the first clause again as final.
        XCTAssertEqual(assembler.apply(fin(0, 3, "Close the gas valve.")), [])
        XCTAssertEqual(assembler.liveText, "then check")
    }

    func testTheSameFinalTwiceCommitsOnce() {
        var assembler = CaptionSegmentAssembler()
        XCTAssertEqual(assembler.apply(fin(0, 2, "One.")), [.final("One.")])
        XCTAssertEqual(assembler.apply(fin(0, 2, "One.")), [])
    }

    // MARK: - Results without a usable range

    func testResultsWithoutARangeAreReadAsTheWholeLine() {
        var assembler = CaptionSegmentAssembler()
        XCTAssertEqual(assembler.apply(R(text: "the agenda", isFinal: false)), [.volatile("the agenda")])
        XCTAssertEqual(assembler.apply(R(text: "the agenda has", isFinal: false)), [.volatile("the agenda has")])
        XCTAssertEqual(assembler.apply(R(text: "The agenda has three items.", isFinal: true)),
                       [.final("The agenda has three items.")])
        XCTAssertEqual(assembler.liveText, "")
    }

    func testAnUnusableRangeIsNoRange() {
        XCTAssertNil(R(start: .nan, end: 2, text: "x", isFinal: false).range)
        XCTAssertNil(R(start: 3, end: 2, text: "x", isFinal: false).range)
        XCTAssertNil(R(start: 0, end: 2, text: "x", isFinal: false, finalizedThrough: .infinity).finalizedThrough)
    }
}
