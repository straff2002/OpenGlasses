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

    // MARK: - A request after a reading

    /// The turns reported with build 802, and the request in each. The last has no reading: all of
    /// it is the request.
    private static let reported: [(turn: String, request: String?, photo: Bool)] = [
        ("The meter show me 125 volts show me the wiring diagram", "show me the wiring diagram", true),
        ("The meter show me 125 V pull up the wiring diagram", "pull up the wiring diagram", false),
        ("the meter reads 125 show me 47", "show me 47", true),
        ("I need the resistance table show me 47", nil, true),
    ]

    func testTheReportedRequestsAreNotReadouts() {
        for (turn, request, _) in Self.reported {
            XCTAssertFalse(ShowMeReadout.isReadout(turn), turn)
            XCTAssertEqual(ShowMeReadout.requestAfterReading(in: turn), request, turn)
        }
    }

    func testTheReportedRequestsOpenAPage() {
        for (turn, _, _) in Self.reported {
            let kind = ManualTurnClassifier.classify(turn)
            XCTAssertEqual(kind, .showMe, turn)
            XCTAssertEqual(FigureAutoOpenPolicy.decide(turnKind: kind, passageKind: .diagram, tokenHits: []),
                           .present(reason: .askedForPage), turn)
        }
    }

    @MainActor
    func testShowSourceMayOpenForTheReportedRequests() {
        for (turn, _, _) in Self.reported {
            XCTAssertTrue(ShowSourceTool.mayOpen(said: turn), turn)
        }
        XCTAssertFalse(ShowSourceTool.mayOpen(said: "the meter show me 125 volts"))
    }

    /// "Pull up the wiring diagram" takes no photo on its own, so it takes none after a reading.
    func testTheReportedRequestsTakeAPhotoOnlyWhereTheyWouldAlone() {
        for (turn, request, photo) in Self.reported {
            XCTAssertEqual(VisionIntentDetector.classify(turn), photo ? .vision : .textOnly, turn)
            XCTAssertEqual(VisionIntentDetector.classify(request ?? "show me 47"), photo ? .vision : .textOnly, turn)
        }
    }

    private static let requestsAfterAReading = [
        "show me the wiring diagram", "show me page 47", "show me the resistance table for the igniter",
        "show me the wiring", "show me the wiring diagram and tell me what R is", "show me the manual",
        "show me where the limit switch is", "show me how to test the igniter", "show the wiring diagram",
        "pull up the wiring diagram", "bring up table 8", "put up the schematic", "let me see the chart",
        "can I see the venting table", "open the manual", "display the figure", "go to page 47", "turn to page 47",
        "see table 8",
    ]

    /// Every way the classifier hears a request, after each kind of reading. The photo, with and
    /// without pages to show, is the request's own, and so are the words the page is found by.
    func testARequestAfterAReadingIsTakenAsItWouldBeAlone() {
        let readings = [
            "the meter show me 125 volts", "The meter shows me 125V,", "it showed me 0.28 inches of water column.",
            "the clamp show me about 3.2 amps on L1 and", "the voltage show me 125 volts AC, so can you",
            "the meter show me 125 on L1 and show me 120 on L2",
        ]
        let contexts = [SmartCameraPolicy.Context(),
                        SmartCameraPolicy.Context(citedManualPagesOpen: true, manualPageOnScreen: true, manualsToSearch: true),
                        SmartCameraPolicy.Context(manualsToSearch: true)]
        for reading in readings {
            for request in Self.requestsAfterAReading {
                let turn = "\(reading) \(request)"
                XCTAssertFalse(ShowMeReadout.isReadout(turn), turn)
                XCTAssertEqual(ShowMeReadout.requestAfterReading(in: turn), request, turn)
                XCTAssertEqual(ManualTurnClassifier.classify(turn), .showMe, turn)
                XCTAssertTrue(TechnicianRequest.asksToSee(turn), turn)
                XCTAssertEqual(VisionIntentDetector.classify(turn), VisionIntentDetector.classify(request), turn)
                for context in contexts {
                    XCTAssertEqual(SmartCameraPolicy.intent(for: turn, context: context),
                                   SmartCameraPolicy.intent(for: request, context: context), turn)
                }
            }
        }
    }

    func testARequestMayBeASentenceOfItsOwnOrAskedOutright() {
        let turns = [
            ("The meter show me 125 volts. So the igniter is good. Pull up the wiring diagram.", "Pull up the wiring diagram."),
            ("the meter show me 125 volts and I don't know what's next show me the wiring diagram", "show me the wiring diagram"),
            ("the meter show me 125 volts can you show me the igniter", "show me the igniter"),
            ("the meter show me 125 volts please show me 47", "show me 47"),
        ]
        for (turn, request) in turns {
            XCTAssertEqual(ShowMeReadout.requestAfterReading(in: turn), request, turn)
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .showMe, turn)
        }
    }

    func testANumberAskedForIsARequest() {
        let afterAReading = [
            "The meter reads 125. Show me 47.", "the meter reads 125 volts show me 47", "my multimeter says 125v show me 47",
            "the voltage at the igniter is about 125 show me 47 please", "the meter reads 140 degrees show me 47",
            "the meter reads 125 can you show me 47",
        ]
        for turn in afterAReading {
            XCTAssertFalse(ShowMeReadout.isReadout(turn), turn)
            XCTAssertEqual(ShowMeReadout.requestAfterReading(in: turn)?.lowercased().hasPrefix("show me 47"), true, turn)
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .showMe, turn)
        }
        let wholeTurn = [
            "show me 47", "can you show me 47", "OK so I need the resistance table and show me 47 please",
            "I want the chart, show me 47", "pull up the resistance table show me 47",
            "open the resistance table and show me 47",
        ]
        for turn in wholeTurn {
            XCTAssertFalse(ShowMeReadout.isReadout(turn), turn)
            XCTAssertNil(ShowMeReadout.requestAfterReading(in: turn), turn)
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .showMe, turn)
        }
    }

    /// Each of these was a reading before and still is: no photo, no page, nothing for `show_source`.
    @MainActor
    func testReadingsAndUnclearTurnsStayReadings() {
        let turns = [
            "the meter show me 125 volts",
            // Corrections, and more than one reading.
            "no, it show me 135",
            "the meter reads 125 no it show me 135",
            "show me 125 on L1 and show me 120 on L2",
            "the meter show me 125 on L1 and show me 120 on L2",
            "the meter show me 125 volts show me 47",
            "the meter show me 125 volts and L2 show me the same",
            "the meter show me 125 volts and the igniter show me an open circuit",
            "the meter show me 125 volts and L2 show me no voltage on the wiring",
            "the meter show me 125 volts and L2 show me less than the chart",
            "the meter show me 125 volts and L2 show me zero the manual wants 120",
            "the meter show me 125 volts and L2 show me the wiring is open",
            "the meter show me 125 volts and L2 show me a figure of 120",
            "the meter show me 125 volts and the board show me step 3",
            "the meter show me 125 volts show me forty seven",
            // A request's words, not asking for anything.
            "the meter show me 125 volts let me see",
            "the meter show me 125 volts let me see if the wiring is open",
            "the meter show me 125 volts, let me see, the chart says 120",
            "the meter show me 125 volts go figure",
            "the meter show me 125 volts when I pull up the diagram cover",
            "the meter show me 125 volts with the door open the manual says 24",
            "it show me 125 volts and I can see the wiring",
            // "Show me" and a number, with something that may show it, or more than a page number.
            "the meter reads 125 and show me 120",
            "the meter reads 125 now show me 120",
            "the meter reads 125 show me 120 volts",
            "the meter reads 125 show me 120v",
            "the meter reads 125 show me 3.2",
            "the meter reads 125 show me about 120",
            "the meter reads 125 on L1 show me 120",
            "the nameplate says 120 show me 125",
            "the meter on terminal 3 show me 125",
            "I need a new igniter the voltage show me 125 V",
            "I need the voltage the table show me 125",
            "I need to know why the table show me 125",
            "I need the resistance table show me 47 ohms",
            "I need the part show me 47",
            "I can see the chart show me 125",
            "let me see the chart show me 125",
            // The reading comes last, so nothing says where the request before it ends.
            "pull up the wiring diagram the meter show me 125 volts",
            "I need the wiring diagram the meter show me 125 volts",
            "the meter show me 125 volts show me the wiring diagram and now it show me 130",
            // Unclear, or cut off.
            "the meter show me 125 volts show me",
            "the meter show me 125 volts show me that",
            "the meter show me 125 volts show me the igniter",
            "the meter show me 125 volts pull up the part",
        ]
        let pagesOpen = SmartCameraPolicy.Context(citedManualPagesOpen: true, manualPageOnScreen: true, manualsToSearch: true)
        for turn in turns {
            XCTAssertTrue(ShowMeReadout.isReadout(turn), turn)
            XCTAssertNil(ShowMeReadout.requestAfterReading(in: turn), turn)
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .reading, turn)
            XCTAssertEqual(VisionIntentDetector.classify(turn), .textOnly, turn)
            XCTAssertEqual(SmartCameraPolicy.intent(for: turn, context: pagesOpen), .textOnly, turn)
            XCTAssertFalse(ShowSourceTool.mayOpen(said: turn), turn)
        }
    }

    // MARK: - A reading said in words

    private static let spokenReadings = [
        "the meter show me one hundred twenty five volts",
        "I missed voltage on the igniter and the voltage show me one twenty five",
        "OK the meter show me a hundred and twenty volts AC",
        "it show me forty seven ohms",
        "it show me one twenty-five",
        "the clamp show me about three point two amps",
        "the voltage at the board show me zero volts",
        "the pressure test show me point two eight inches of water column",
        "the capacitor show me forty five microfarads",
        "the meter show me minus twelve volts on L1",
        "the voltage show me one twenty five on L1 and one twenty on L2",
        "the meter show me one amp",
        "the resistance, show me forty seven ohms",
        "the meter shows me one hundred twenty five volts",
        "the manometer showed me zero point two eight",
        "the meter show me one hundred twenty five volts show me forty seven",
        "the meter show me 125 volts and L2 show me one hundred twenty volts",
    ]

    /// With no captured words to go on but these, each opens nothing by any route and takes no photo.
    @MainActor
    func testAReadingInWordsTakesNoPhotoAndOpensNoPage() {
        let pagesOpen = SmartCameraPolicy.Context(citedManualPagesOpen: true, manualPageOnScreen: true, manualsToSearch: true)
        for turn in Self.spokenReadings {
            XCTAssertTrue(ShowMeReadout.isReadout(turn), turn)
            XCTAssertNil(ShowMeReadout.requestAfterReading(in: turn), turn)
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .reading, turn)
            XCTAssertEqual(VisionIntentDetector.classify(turn), .textOnly, turn)
            XCTAssertEqual(SmartCameraPolicy.intent(for: turn, context: pagesOpen), .textOnly, turn)
            XCTAssertFalse(ShowSourceTool.mayOpen(said: turn), turn)
            XCTAssertFalse(UnaskedPagePolicy.mayOpen(said: turn, answersQuestion: false), turn)
            XCTAssertFalse(UnaskedPagePolicy.asksToSee(turn), turn)
        }
    }

    /// A number word that names a page, or counts things, is still asked for.
    @MainActor
    func testARequestWithANumberInWordsStaysARequest() {
        let requests = [
            "show me page forty seven", "show me forty seven", "can you show me forty seven", "please show me forty seven",
            "show me table eight", "show me the figure on page fifty two", "hey Sam show me forty seven",
            "Sam, could you show me one more", "show me one", "show me two diagrams", "Sam show me twenty amp fuses",
            "the meter show me one", "the meter show me one of the wires", "the test show me two examples",
            "the continuity test show me three photos", "the manual should show me twenty amp breakers",
            "the voltage table show me forty seven", "the next page show me forty seven volts",
            "the resistance test, show me forty seven", "for the resistance test show me forty seven",
            "igniter resistance show me forty seven", "use the meter show me forty seven",
            "the meter show me twenty amp breakers", "the meter can you show me forty seven",
            "I need the resistance table show me forty seven", "pull up the chart and show me forty seven",
            "let me see one", "show me one second",
        ]
        for turn in requests {
            XCTAssertFalse(ShowMeReadout.isReadout(turn), turn)
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .showMe, turn)
            XCTAssertTrue(ShowSourceTool.mayOpen(said: turn), turn)
            XCTAssertTrue(UnaskedPagePolicy.mayOpen(said: turn, answersQuestion: false), turn)
            XCTAssertTrue(UnaskedPagePolicy.asksToSee(turn), turn)
            XCTAssertEqual(FigureAutoOpenPolicy.decide(turnKind: .showMe, passageKind: .diagram, tokenHits: []),
                           .present(reason: .askedForPage), turn)
            if turn.contains("show me") { XCTAssertEqual(VisionIntentDetector.classify(turn), .vision, turn) }
        }
    }

    /// Every request, and a bare number, after a reading in words, as after one in figures.
    func testARequestAfterAReadingInWordsIsTakenAsItWouldBeAlone() {
        for reading in ["the meter show me one hundred twenty five volts", "The meter shows me one twenty five volts,",
                        "it showed me point two eight inches of water column.", "the voltage show me one twenty five"] {
            for request in Self.requestsAfterAReading {
                let turn = "\(reading) \(request)"
                XCTAssertFalse(ShowMeReadout.isReadout(turn), turn)
                XCTAssertEqual(ShowMeReadout.requestAfterReading(in: turn), request, turn)
                XCTAssertEqual(ManualTurnClassifier.classify(turn), .showMe, turn)
                XCTAssertTrue(TechnicianRequest.asksToSee(turn), turn)
                XCTAssertEqual(VisionIntentDetector.classify(turn), VisionIntentDetector.classify(request), turn)
            }
        }
        for turn in ["the meter reads one hundred twenty five show me forty seven",
                     "the meter reads 125 show me forty seven", "the meter reads one twenty five volts show me forty seven",
                     "the voltage is about a hundred and twenty volts, can you show me forty seven"] {
            XCTAssertFalse(ShowMeReadout.isReadout(turn), turn)
            XCTAssertEqual(ShowMeReadout.requestAfterReading(in: turn), "show me forty seven", turn)
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .showMe, turn)
        }
    }

    /// "It's forty seven ohms" was a statement, so the model could open a page on it.
    func testAPlainReadingInWordsIsReadAsOneInFigures() {
        for turn in ["it's forty seven ohms", "one hundred twenty five volts", "suction is sixty eight psi",
                     "the voltage across the igniter is one hundred twenty five volts", "it draws one amp",
                     "forty-seven degrees", "a hundred and twenty volts on L1"] {
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .reading, turn)
            XCTAssertFalse(UnaskedPagePolicy.mayOpen(said: turn, answersQuestion: false), turn)
            XCTAssertEqual(VisionIntentDetector.classify(turn), .textOnly, turn)
        }
        let long = "I put my leads across the two terminals on the old igniter and got forty seven ohms which seems right"
        XCTAssertEqual(ManualTurnClassifier.classify(long), .statement, "too long to be only a reading")
        XCTAssertFalse(UnaskedPagePolicy.mayOpen(said: long, answersQuestion: false))

        for turn in ["what does forty seven ohms mean", "is one hundred twenty five volts OK"] {
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .question, turn)
        }
        for turn in ["the old one looks fine", "there are two wires on it", "give me one second",
                     "it needs a twenty amp breaker", "one in the attic", "it took two hours"] {
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .statement, turn)
        }
    }

    func testHowManyWordsANumberTakes() {
        let counts = [
            ("one hundred twenty five volts", 4), ("one hundred and twenty five volts", 5), ("one twenty five", 3),
            ("four oh eight", 3), ("a hundred and twenty volts", 4), ("a hundred and the rest", 2), ("three point two amps", 3),
            ("point two eight inches", 3), ("zero", 1), ("two thousand three hundred", 4), ("the one", 0),
            ("point to it", 0), ("a page", 0), ("o l", 0), ("", 0),
        ]
        for (said, expected) in counts {
            XCTAssertEqual(SpokenNumber.wordCount(opening: ManualTurnClassifier.words(said)[...]), expected, said)
        }
    }

    /// A correction opens no page, so the request in one takes no photo either.
    func testACorrectionStaysACorrection() {
        for turn in ["sorry, the meter show me 125 volts show me the wiring diagram",
                     "sorry, the meter reads 125 show me 135"] {
            XCTAssertNil(ShowMeReadout.requestAfterReading(in: turn), turn)
            XCTAssertEqual(ManualTurnClassifier.classify(turn), .correction, turn)
            XCTAssertEqual(VisionIntentDetector.classify(turn), .textOnly, turn)
        }
    }

    /// Asking to look still looks when a request for a page comes later in the turn.
    func testACameraPhraseBesideTheRequestStillLooks() {
        let turn = "what is this, the meter show me 125 volts, pull up the wiring diagram"
        XCTAssertEqual(VisionIntentDetector.classify(turn), .vision)
        XCTAssertEqual(SmartCameraPolicy.intent(for: "look at the board, the meter show me 125 volts, show me the manual",
                                                context: SmartCameraPolicy.Context(manualsToSearch: true)), .vision)
    }
}
