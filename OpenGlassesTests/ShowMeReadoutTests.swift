import XCTest
@testable import OpenGlasses

/// Build 799: "the voltage shows me 125 V", written by speech recognition as "show me", opened an
/// unrelated vent-length table and sent a glasses photo. A "show me" with an instrument or quantity
/// before it and a number straight after is a reading. So is one in a turn that is only a
/// measurement and a known result with no number (build 802). Every other "show me" is a request.
final class ShowMeReadoutTests: XCTestCase {

    func testAMetersReadingIsAReadout() {
        let readouts = [
            "I missed voltage on the igniter and the voltage show me 125 V",
            "the meter shows me 3.2 amps",
            "the meter's showing me about 120",
            "it show me 125v",
            "manometer showed me 0.28",
            "the clamp show me like 4.5 A",
        ]
        for turn in readouts {
            XCTAssertTrue(ShowMeReadout.isReadout(turn), turn)
        }
    }

    func testARequestToSeeSomethingIsNot() {
        let requests = [
            "show me the page",
            "show me page 47",
            "show me 47",
            "can you show me 47",
            "please show me table 8",
            "show me the wiring diagram on page 52",
            "the manual should show me the wiring",
            "show me what the meter says",
            "the voltage is 125",
        ]
        for turn in requests {
            XCTAssertFalse(ShowMeReadout.isReadout(turn), turn)
        }
    }

    func testANumberWithAUnitGluedOnCounts() {
        for word in ["125", "3.2", "1,200", "125v", "40psi", "0.28"] {
            XCTAssertTrue(ShowMeReadout.isNumberWithUnit(word), word)
        }
        for word in ["page", "v125", "table8x", "125voltsabc"] {
            XCTAssertFalse(ShowMeReadout.isNumberWithUnit(word), word)
        }
    }

    // MARK: - Where it is used

    func testTheTurnIsAReadingSoNoPageOpens() {
        let turn = "I missed voltage on the igniter and the voltage show me 125 V"
        XCTAssertEqual(ManualTurnClassifier.classify(turn), .reading)
        XCTAssertEqual(FigureAutoOpenPolicy.decide(turnKind: .reading, passageKind: .captioned, tokenHits: []),
                       .none(reason: .reading), "a reading puts no page on the phone")
        XCTAssertEqual(ManualTurnClassifier.classify("show me page 47"), .showMe)
        XCTAssertEqual(ManualTurnClassifier.classify("show me the page"), .showMe)
    }

    func testTheReadingTakesNoPhoto() {
        XCTAssertEqual(VisionIntentDetector.classify("the voltage show me 125 V"), .textOnly)
        XCTAssertEqual(VisionIntentDetector.classify("show me the page"), .vision, "a request still looks")
        XCTAssertEqual(VisionIntentDetector.classify("the meter show me 125 V, what is this"), .vision,
                       "another camera phrase in the same turn still looks")
    }

    // MARK: - A result with no number

    private static let results = [
        "the measurement of the igniter resistance show me shows me the open circuits",
        "The measurement of the igniter resistance show me, shows me the open circuits.",
        "the meter show me an open circuit",
        "OK, the meter show me open circuit",
        "so my multimeter show me OL",
        "the meter show me O.L.",
        "the continuity test show me no continuity",
        "the continuity test on the wiring harness show me an open circuit",
        "this reading show me a dead short",
        "the test results show me a short to ground",
        "the resistance across the coil show me like an open line",
        "the voltage at the board show me no voltage",
        "our ohm meter show me just open",
        "the resistance show me infinite resistance",
        "igniter resistance shows me show me open circuits",
        "the winding test showed me show me shorted",
    ]

    /// Each of these is a "show me" that has to be seen, its near misses included.
    private static let requests = [
        "show me the open circuit diagram",
        "can you show me the open circuit table",
        "could you please show me the open circuit table",
        "for the resistance measurement show me the open circuit diagram",
        "the meter reads 125, show me the open circuit chart",
        "I measured the resistance, show me open circuits in the manual",
        "show me what an open circuit looks like",
        "show me where the short is",
        "Sam, could you show me where the short is",
        "hey Sam show me what an open circuit looks like",
        "please show me the open circuits",
        "show me the open circuits",
        "show me the open circuit show me the diagram",
        // Something to look at after the result.
        "the meter show me an open circuit diagram",
        "the meter show me the open circuit page",
        "the resistance test show me the short circuit current table",
        "the resistance show me open circuit voltage",
        "the continuity test show me the continuity figure",
        "the meter show me open circuits in the manual",
        "the meter show me the short on the wiring",
        "the meter show me a short video",
        "the meter show me an open circuit example",
        "the meter show me open windings",
        "the meter show me the open circuit photo",
        "the meter show me where the open circuit is",
        "the meter show me how to find a short",
        "the meter show me what a short looks like",
        "the meter show me that open circuit",
        "the meter show me this short",
        // A reading, and a request of its own.
        "the meter show me an open circuit show me the wiring diagram",
        "the meter show me an open circuit so show me the igniter page",
        "the meter show me an open circuit and pull up the diagram",
        "the meter show me shows me an open circuit can you show me the diagram",
        "pull up the manual the meter show me an open circuit",
        "the meter shows me an open circuit now show me the diagram",
        "the resistance reads open show me an open circuit",
        "the meter show me an open circuit?",
        "the igniter the resistance show me an open circuit",
        // What comes before is an instruction, a topic or a clause of its own.
        "use the meter show me an open circuit",
        "check the resistance show me open circuits",
        "with the meter show me an open circuit",
        "for the resistance test show me a short",
        "on the meter show me a short",
        "now the resistance show me the open circuit",
        "the meter can you show me an open circuit",
        "the resistance test could you please show me an open circuit",
        "the reading on the igniter please show me an open circuit",
        "the reading in the manual show me an open circuit",
        "the reading on the screen show me the short",
        "the test from earlier show me the open circuit",
        "the continuity test procedure show me an open circuit",
        "the meter manual show me open circuit",
        "I measured the resistance show me open circuits",
        "I measured the resistance and now show me open circuits",
        "I checked the voltage and the resistance show me an open circuit",
        "the meter is on show me an open circuit",
        "the meter reads 125 show me an open circuit",
        "the reading on terminal 2 show me an open circuit",
        "the resistance of the igniter and show me open circuits",
        "the meter on show me an open circuit",
        "the resistance test, show me an open circuit",
        "the resistance test. Show me an open circuit",
        "the resistance of the igniter, Sam, show me an open circuit",
        "the resistance test \u{2014} show me an open circuit",
        // No measurement before it, or only a topic.
        "the igniter show me an open circuit",
        "it show me an open circuit",
        "igniter resistance show me open circuits",
        "the wiring show me the short",
    ]

    func testAResultWithNoNumberIsAReadout() {
        for turn in Self.results {
            XCTAssertTrue(ShowMeReadout.isReadout(turn), turn)
        }
        for turn in Self.requests {
            XCTAssertFalse(ShowMeReadout.isReadout(turn), turn)
        }
    }

    /// The camera: no photo for the result, and one for each request as before.
    func testAResultWithNoNumberTakesNoPhoto() {
        let nothingOpen = SmartCameraPolicy.Context()
        let pagesOpen = SmartCameraPolicy.Context(citedManualPagesOpen: true, manualPageOnScreen: true,
                                                  manualsToSearch: true)
        for turn in Self.results {
            XCTAssertEqual(VisionIntentDetector.classify(turn), .textOnly, turn)
            for context in [nothingOpen, pagesOpen] {
                XCTAssertEqual(SmartCameraPolicy.intent(for: turn, context: context), .textOnly, turn)
            }
        }
        for turn in Self.requests {
            XCTAssertEqual(VisionIntentDetector.classify(turn), .vision, turn)
        }
        XCTAssertEqual(VisionIntentDetector.classify("the meter show me an open circuit what is this"), .vision)
    }

    /// The page: the result opens nothing, whatever was found, and the model may not open one for
    /// it either. Each request still opens the page.
    func testAResultWithNoNumberOpensNoPage() {
        let passages: [FigureAutoOpenPolicy.PassageKind] = [.diagram, .captioned, .tableRow, .chart, .criticalChart]
        for turn in Self.results {
            let kind = ManualTurnClassifier.classify(turn)
            XCTAssertEqual(kind, .reading, turn)
            for passage in passages {
                XCTAssertEqual(FigureAutoOpenPolicy.decide(turnKind: kind, passageKind: passage, tokenHits: []),
                               .none(reason: .reading), turn)
            }
            XCTAssertFalse(TechnicianRequest.asksToSee(turn), turn)
        }
        for turn in Self.requests {
            let kind = ManualTurnClassifier.classify(turn)
            XCTAssertEqual(kind, .showMe, turn)
            for passage in passages {
                XCTAssertEqual(FigureAutoOpenPolicy.decide(turnKind: kind, passageKind: passage, tokenHits: []),
                               .present(reason: .askedForPage), turn)
            }
            XCTAssertTrue(TechnicianRequest.asksToSee(turn), turn)
        }
    }

    /// Heard right, the same words were never a request. They stay a statement, so the finding is
    /// still there for the job's next search.
    func testTheSameResultHeardRightIsReadAsBefore() {
        for turn in ["the measurement of the igniter resistance shows me the open circuits",
                     "measured the igniter and it shows me an open circuit"] {
            XCTAssertFalse(ShowMeReadout.isReadout(turn), turn)
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .statement, turn)
            XCTAssertEqual(VisionIntentDetector.classify(turn), .textOnly, turn)
            XCTAssertFalse(TechnicianRequest.asksToSee(turn), turn)
            XCTAssertTrue(JobSearchContext.describesTheJob(turn), turn)
        }
    }
}
