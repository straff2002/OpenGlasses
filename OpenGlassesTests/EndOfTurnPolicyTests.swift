import XCTest
@testable import OpenGlasses

/// Plan CU P2 — the four rules that decide when the wearer has finished talking. Each test below
/// pins one, and rule 3's tests are written to fail loudly: it is the rule that looks like a
/// latency win while quietly re-breaking the case CO shipped to fix.
final class EndOfTurnPolicyTests: XCTestCase {

    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)
    private func at(_ offset: TimeInterval) -> Date { epoch.addingTimeInterval(offset) }

    private func input(now: TimeInterval,
                       detectorAvailable: Bool = true,
                       speechObserved: Bool = true,
                       lastRecognizerActivity: TimeInterval? = nil,
                       acousticSpeechEnded: TimeInterval? = nil,
                       timerWindow: TimeInterval = SpeechContinuationPolicy.baseWindow)
    -> EndOfTurnPolicy.Input {
        .init(now: at(now),
              detectorAvailable: detectorAvailable,
              speechObserved: speechObserved,
              lastRecognizerActivityAt: lastRecognizerActivity.map(at),
              acousticSpeechEndedAt: acousticSpeechEnded.map(at),
              timerWindow: timerWindow)
    }

    // MARK: - Rule 1: no detector ⇒ byte-for-byte today

    func testWithoutADetectorTheTimerDecidesAlone() {
        let waiting = EndOfTurnPolicy.decide(input(now: 1.0,
                                                   detectorAvailable: false,
                                                   lastRecognizerActivity: 0.0))
        XCTAssertEqual(waiting, .wait(until: at(2.0)),
                       "the deadline must still be the last partial plus CO's window, exactly as before P2")

        let fired = EndOfTurnPolicy.decide(input(now: 2.0,
                                                 detectorAvailable: false,
                                                 lastRecognizerActivity: 0.0))
        XCTAssertEqual(fired, .commit(.silenceTimer))
    }

    /// A detector that is installed but has not loaded is the same as no detector — soft-fail is
    /// the whole contract of the seam, and it is the state a wearer is in when the model is missing.
    func testAnUnavailableDetectorIsIndistinguishableFromNone() {
        let withNone = EndOfTurnPolicy.decide(input(now: 1.0, detectorAvailable: false,
                                                    lastRecognizerActivity: 0.0))
        let withUnavailable = EndOfTurnPolicy.decide(input(now: 1.0, detectorAvailable: false,
                                                           speechObserved: true,
                                                           lastRecognizerActivity: 0.0,
                                                           acousticSpeechEnded: 0.5))
        XCTAssertEqual(withNone, withUnavailable,
                       "an acoustic stamp from an unavailable detector must not change a single decision")
    }

    // MARK: - Rule 2: speech observed then ended ⇒ short grace

    func testAcousticEndCommitsOnTheGraceNotTheWindow() {
        // Speech ended at 0.5 s; the recognizer's last partial was at 0.4 s, so the old floor would
        // have held this turn until 2.4 s.
        let early = EndOfTurnPolicy.decide(input(now: 0.6,
                                                 lastRecognizerActivity: 0.4,
                                                 acousticSpeechEnded: 0.5))
        XCTAssertEqual(early, .wait(until: at(0.5 + EndOfTurnPolicy.acousticGrace)))

        let committed = EndOfTurnPolicy.decide(input(now: 0.5 + EndOfTurnPolicy.acousticGrace,
                                                     lastRecognizerActivity: 0.4,
                                                     acousticSpeechEnded: 0.5))
        XCTAssertEqual(committed, .commit(.acoustic),
                       "this is the case the plan exists for: 0.9 s instead of 2.4 s of dead air")
    }

    /// Once the detector agrees speech is over, an earlier timer deadline is strictly faster and is
    /// what would have happened anyway — there is nothing to protect the wearer from, so it wins.
    func testAnEarlierTimerDeadlineStillWinsOnceSpeechHasEnded() {
        let decision = EndOfTurnPolicy.decide(input(now: 2.0,
                                                    lastRecognizerActivity: 0.0,
                                                    acousticSpeechEnded: 1.9))
        XCTAssertEqual(decision, .commit(.silenceTimer),
                       "the timer's 2.0 s deadline beats the acoustic 2.3 s, and the reason must say so")
    }

    // MARK: - Rule 3: speech never started ⇒ the timer keeps CO's window

    /// The subtle half. `questionWindow` exists for a wearer who is *thinking*, and acoustic
    /// endpointing has nothing to say about someone who has not spoken. If the detector's silence
    /// were allowed to commit here, the 6 s window would collapse to the grace and CO Item 4 would
    /// be silently undone.
    func testAWearerWhoHasNotSpokenYetKeepsTheFullQuestionWindow() {
        let decision = EndOfTurnPolicy.decide(input(now: 1.0,
                                                    speechObserved: false,
                                                    lastRecognizerActivity: 0.0,
                                                    acousticSpeechEnded: 0.1,
                                                    timerWindow: SpeechContinuationPolicy.questionWindow))
        XCTAssertEqual(decision, .wait(until: at(SpeechContinuationPolicy.questionWindow)),
                       "silence from someone who never started talking is thinking, not an end of turn")
    }

    func testTheQuestionWindowStillEndsTheTurnWhenItExpires() {
        let decision = EndOfTurnPolicy.decide(input(now: SpeechContinuationPolicy.questionWindow,
                                                    speechObserved: false,
                                                    lastRecognizerActivity: 0.0,
                                                    timerWindow: SpeechContinuationPolicy.questionWindow))
        XCTAssertEqual(decision, .commit(.silenceTimer),
                       "a wearer who walked away must not be left with a hot mic either")
    }

    // MARK: - Rule 4: a stuck detector never gets an unbounded hold

    /// While the detector claims speech is still going, the timer must not cut — that firing is the
    /// mid-sentence bug P2 removes.
    func testTheTimerDoesNotCutWhileTheDetectorSaysTheWearerIsStillTalking() {
        let decision = EndOfTurnPolicy.decide(input(now: 3.0,
                                                    lastRecognizerActivity: 0.0,
                                                    acousticSpeechEnded: nil))
        XCTAssertEqual(decision, .wait(until: at(EndOfTurnPolicy.stuckDetectorBackstop)),
                       "the recognizer's burst gap is not silence; the detector is the authority here")
    }

    /// But a noisy HFP link scoring as speech forever would otherwise hang the turn with a hot mic.
    func testAStuckDetectorHandsTheDecisionBackAtTheBackstop() {
        let decision = EndOfTurnPolicy.decide(input(now: EndOfTurnPolicy.stuckDetectorBackstop,
                                                    lastRecognizerActivity: 0.0,
                                                    acousticSpeechEnded: nil))
        XCTAssertEqual(decision, .commit(.detectorBackstop),
                       "the reason must be distinct — a rising share of these is how a bad threshold announces itself")
    }

    /// The backstop is past the longest window CO can ask for, so rule 4 can never pre-empt rule 3.
    func testTheBackstopCannotPreemptTheQuestionWindow() {
        XCTAssertGreaterThan(EndOfTurnPolicy.stuckDetectorBackstop,
                             SpeechContinuationPolicy.questionWindow)
    }

    // MARK: - Degenerate inputs

    /// Before the first partial there is no timer deadline to compute. The no-speech timeout owns
    /// that turn; the policy must return a bounded re-check rather than committing on nothing.
    func testNoRecognizerActivityYetIsAWaitNotACommit() {
        let decision = EndOfTurnPolicy.decide(input(now: 0.0,
                                                    detectorAvailable: false,
                                                    speechObserved: false,
                                                    lastRecognizerActivity: nil))
        XCTAssertEqual(decision, .wait(until: at(SpeechContinuationPolicy.baseWindow)))
    }

    /// A detector that heard a voice the recognizer never parsed still holds the turn — and with no
    /// partial to measure from, the hold is bounded from now.
    func testSpeechHeardOnlyByTheDetectorIsStillSpeech() {
        let decision = EndOfTurnPolicy.decide(input(now: 1.0,
                                                    speechObserved: true,
                                                    lastRecognizerActivity: nil,
                                                    acousticSpeechEnded: nil))
        XCTAssertEqual(decision, .wait(until: at(1.0 + EndOfTurnPolicy.stuckDetectorBackstop)))
    }

    // MARK: - Rule 5: a sentence that stops in the middle waits for the timer

    /// "Send this to Max and…", a breath. The last partial was at 0.4 s and speech ended at 0.5 s.
    private func unfinished(now: TimeInterval, speechEnded: TimeInterval? = 0.5,
                            detectorAvailable: Bool = true,
                            timerWindow: TimeInterval = SpeechContinuationPolicy.baseWindow) -> EndOfTurnPolicy.Input {
        var held = input(now: now, detectorAvailable: detectorAvailable, lastRecognizerActivity: 0.4,
                         acousticSpeechEnded: speechEnded, timerWindow: timerWindow)
        held.sentenceUnfinished = true
        return held
    }

    func testAnUnfinishedSentenceWaitsForTheTimerNotTheGrace() {
        XCTAssertEqual(EndOfTurnPolicy.decide(unfinished(now: 0.9)), .wait(until: at(2.4)),
                       "the detector alone would have sent it here")
        XCTAssertEqual(EndOfTurnPolicy.decide(unfinished(now: 2.4)), .commit(.unfinishedHold),
                       "and the wait is bounded by the window already in force")
    }

    func testTheHoldFollowsTheWearersOwnWindow() {
        XCTAssertEqual(EndOfTurnPolicy.decide(unfinished(now: 3.0, timerWindow: 4.0)), .wait(until: at(4.4)))
        XCTAssertEqual(EndOfTurnPolicy.decide(unfinished(now: 4.4, timerWindow: 4.0)), .commit(.unfinishedHold))
    }

    /// The whole contract: across every timing, an unfinished sentence never ends a turn sooner than
    /// a finished one, and never later than it would end with no detector.
    func testTheRuleOnlyEverLengthensAndNeverPastTheTimer() {
        func end(_ turn: EndOfTurnPolicy.Input) -> Date {
            var asked = turn
            for _ in 0..<5 {
                guard case .wait(let until) = EndOfTurnPolicy.decide(asked) else { return asked.now }
                asked.now = until
            }
            XCTFail("never ended")
            return asked.now
        }
        for lastPartial in stride(from: 0.0, through: 3.0, by: 0.25) {
            for speechEnded in stride(from: 0.0, through: 3.0, by: 0.25) {
                for window in [1.0, 1.5, 2.0, 6.0, 10.0] {
                    let start = max(lastPartial, speechEnded)
                    let finished = input(now: start, lastRecognizerActivity: lastPartial,
                                         acousticSpeechEnded: speechEnded, timerWindow: window)
                    var held = finished
                    held.sentenceUnfinished = true
                    let timerAlone = input(now: start, detectorAvailable: false, lastRecognizerActivity: lastPartial,
                                           timerWindow: window)
                    let label = "partial \(lastPartial), ended \(speechEnded), window \(window)"
                    XCTAssertGreaterThanOrEqual(end(held), end(finished), label)
                    XCTAssertLessThanOrEqual(end(held), end(timerAlone), label)
                }
            }
        }
    }

    /// The timer already had the earlier deadline, so the rule has nothing to add and takes no credit.
    func testWithNoLaterTimerTheOrdinaryRuleDecides() {
        var late = input(now: 2.0, lastRecognizerActivity: 0.0, acousticSpeechEnded: 1.9)
        late.sentenceUnfinished = true
        XCTAssertEqual(EndOfTurnPolicy.decide(late), .commit(.silenceTimer))
        var noPartial = input(now: 1.0, lastRecognizerActivity: nil, acousticSpeechEnded: 0.5)
        noPartial.sentenceUnfinished = true
        XCTAssertEqual(EndOfTurnPolicy.decide(noPartial), .commit(.acoustic))
    }

    func testTheOtherRulesIgnoreTheLastWord() {
        XCTAssertEqual(EndOfTurnPolicy.decide(unfinished(now: 2.4, detectorAvailable: false)), .commit(.silenceTimer),
                       "no detector: exactly as before")
        XCTAssertEqual(EndOfTurnPolicy.decide(unfinished(now: 3.0, speechEnded: nil)),
                       .wait(until: at(0.4 + EndOfTurnPolicy.stuckDetectorBackstop)), "still talking: rule 4")
    }

    func testHeldMidSentenceIsOnlyTheTimeTheRuleAdded() {
        XCTAssertFalse(EndOfTurnPolicy.isHeldMidSentence(unfinished(now: 0.6)), "still inside the ordinary grace")
        XCTAssertTrue(EndOfTurnPolicy.isHeldMidSentence(unfinished(now: 0.9)))
        XCTAssertFalse(EndOfTurnPolicy.isHeldMidSentence(unfinished(now: 2.4)), "over")
        XCTAssertFalse(EndOfTurnPolicy.isHeldMidSentence(unfinished(now: 1.0, detectorAvailable: false)))
        XCTAssertFalse(EndOfTurnPolicy.isHeldMidSentence(input(now: 0.6, lastRecognizerActivity: 0.4,
                                                               acousticSpeechEnded: 0.5)))
    }

    // MARK: - Rule 5's wiring

    /// The live transcript reaches the policy, read afresh each time it is asked.
    @MainActor
    func testTheServiceJudgesTheLiveTranscript() {
        let service = TranscriptionService()
        XCTAssertFalse(service.endOfTurnInput(now: epoch).sentenceUnfinished, "nothing heard yet")
        // A comma counts in every language with a list, whichever one this simulator resolves to.
        let language = SpeechLocaleResolver.current.identifier
        service.currentTranscription = "Max,"
        XCTAssertEqual(service.endOfTurnInput(now: epoch).sentenceUnfinished,
                       UnfinishedSentence.wordList(for: language) != nil, language)
        service.currentTranscription = "Max"
        XCTAssertFalse(service.endOfTurnInput(now: epoch).sentenceUnfinished)
    }
}
