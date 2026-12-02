import XCTest
@testable import OpenGlasses

/// A manual question put to Apple's on-device model gets the app's own line, not an invented
/// refusal (Plan JD, the field report of 2026-12-02, build 808). The turns and replies are the
/// report's.
final class AppleManualAskTests: XCTestCase {

    private typealias Call = AppleRecordCall

    private let line = AppleManualAsk.line(settingsPath: "Settings > Assistant")

    /// The report's four turns, each with the reply it got.
    private let inventedRefusal = "I cannot access external manuals or documents, including Manual 4.4.6, as it is not "
        + "stored within the smart glasses' system. You may need to refer to the manual directly or use an external "
        + "device to access it."
    private let converterRefusal = "I cannot provide instructions on how to use a USB converter as it is an external "
        + "device and is not directly controlled by the smart glasses. You may need to refer to the user manual for the "
        + "specific model of the USB converter for detailed instructions."
    private var fieldTurns: [(turn: String, reply: String)] {
        [("Check Manual 4.4.6", inventedRefusal),
         ("See item 4.4.6 in the manual", inventedRefusal),
         ("See internal manual item 4.4.6 in the manual on page 55", inventedRefusal),
         ("How to use usb converter?", converterRefusal)]
    }

    private let honest = "Manual answers need a cloud model on this phone, chosen in Settings > Assistant."

    private func check(_ reply: String, turn: String, history: [(role: String, content: String)] = [],
                       calls: [Call] = [], manualLine: String?, fieldAssist: Bool = true) -> AppleReplyCheck.Outcome {
        AppleReplyCheck.check(.init(reply: reply, turn: turn, history: history, calls: calls, job: nil,
                                    fieldAssistActive: fieldAssist, assistantName: "Avenkin",
                                    manualLine: manualLine))
    }

    // MARK: - The line

    func testTheLineIsTheAppsOwnWords() {
        XCTAssertEqual(line, "This phone's built-in model can't read the equipment manuals. A cloud or downloaded "
                       + "model can, chosen in Settings > Assistant. To see a page on your phone, say \"show page\" "
                       + "and its number.")
        XCTAssertTrue(line.hasPrefix(AppleManualAsk.lineOpening))
    }

    // MARK: - The turn

    func testATurnThatNamesTheManualOrAPlaceInItAsksTheManual() {
        for turn in ["Check Manual 4.4.6", "See item 4.4.6 in the manual",
                     "See internal manual item 4.4.6 in the manual on page 55",
                     "What does the service manual say about the limit switch?",
                     "What's on page 55 of the spec sheet?", "Read section 3.2", "Check the datasheet",
                     "What's clause 4.2 about?"] {
            XCTAssertTrue(AppleManualAsk.asksTheManual(turn), turn)
        }
    }

    func testEverythingElseDoesNot() {
        for turn in ["the manual says 140 but I got 135", "Start a new job", "Close the job as deferred",
                     "Set a timer for 10 minutes", "What time is it?", "Supply air is 140",
                     "How to use usb converter?", "",
                     // A page asked for by number is opened in code (`ApplePageRoute`).
                     "Show page 61", "show me figure 58"] {
            XCTAssertFalse(AppleManualAsk.asksTheManual(turn), turn)
        }
    }

    // MARK: - The reply

    func testTheFieldRepliesDisclaimTheManual() {
        XCTAssertTrue(AppleManualAsk.disclaimsTheManual(inventedRefusal))
        XCTAssertTrue(AppleManualAsk.disclaimsTheManual(converterRefusal))
        XCTAssertTrue(AppleManualAsk.disclaimsTheManual("I don't have access to the service manual."))
        XCTAssertTrue(AppleManualAsk.disclaimsTheManual("Please refer to the manual for that."))
        XCTAssertTrue(AppleManualAsk.disclaimsTheManual("You can use an external device to look it up."))
    }

    func testHonestRepliesDoNot() {
        for reply in [honest, "It's 3:15 PM.", "The job is started.", "No reading was saved."] {
            XCTAssertFalse(AppleManualAsk.disclaimsTheManual(reply), reply)
        }
    }

    func testTheLineIsRecognisedWhenTheModelGivesIt() {
        XCTAssertTrue(AppleManualAsk.givesTheLine(honest))
        XCTAssertTrue(AppleManualAsk.givesTheLine(line))
        XCTAssertTrue(AppleManualAsk.givesTheLine("THIS MODEL CANNOT READ MANUALS. A DOWNLOADED MODEL CAN."))
        for reply in [inventedRefusal, converterRefusal, "It's 3:15 PM.", "The job is started."] {
            XCTAssertFalse(AppleManualAsk.givesTheLine(reply), reply)
        }
    }

    // MARK: - Through the check

    func testEachFieldTurnGetsTheLineAndIsHeldForTheCloud() {
        for (turn, reply) in fieldTurns {
            let outcome = check(reply, turn: turn, manualLine: line)
            XCTAssertEqual(outcome.text, line, turn)
            XCTAssertEqual(outcome.verdict, .manualAnswerNeeded, turn)
            XCTAssertTrue(outcome.missed, turn)
        }
    }

    func testWithTheRuleOffNothingChanges() {
        for (turn, reply) in fieldTurns {
            XCTAssertNotEqual(check(reply, turn: turn, manualLine: nil).verdict, .manualAnswerNeeded, turn)
        }
        // Nor off a Field Assist turn.
        XCTAssertNotEqual(check(inventedRefusal, turn: "Check Manual 4.4.6", manualLine: line, fieldAssist: false).verdict,
                          .manualAnswerNeeded)
    }

    func testATableLookupThatAnsweredKeepsTheModelsReply() {
        let reply = "The limit is 140 °F."
        let lookup = Call(name: "table_lookup", arguments: ["table": "Table 16"],
                          result: "Table 16, limit switch: 140 °F (Service Manual, page 63).")
        let outcome = check(reply, turn: "What does the manual say the limit is?", calls: [lookup], manualLine: line)
        XCTAssertEqual(outcome.text, reply)
        XCTAssertEqual(outcome.verdict, .kept)
        // One that failed doesn't.
        let failed = Call(name: "table_lookup", arguments: ["table": "Table 16"], result: "Error: no such table")
        XCTAssertEqual(check(reply, turn: "What does the manual say the limit is?", calls: [failed],
                             manualLine: line).verdict, .manualAnswerNeeded)
    }

    func testAnEverydayTurnIsKept() {
        let outcome = check("It's 3:15 PM.", turn: "What time is it?", manualLine: line)
        XCTAssertEqual(outcome.text, "It's 3:15 PM.")
        XCTAssertEqual(outcome.verdict, .kept)
    }

    func testTheHonestReplyIsKept() {
        let outcome = check(honest, turn: "Check Manual 4.4.6", manualLine: line)
        XCTAssertEqual(outcome.text, honest)
        XCTAssertEqual(outcome.verdict, .kept)
        XCTAssertFalse(outcome.missed)
    }

    func testTheLineSaidAgainIsNotARepeat() {
        let history: [(role: String, content: String)] = [("user", "Check Manual 4.4.6"), ("assistant", line)]
        let outcome = check(line, turn: "See item 4.4.6 in the manual", history: history, manualLine: line)
        XCTAssertEqual(outcome.text, line)
        XCTAssertNotEqual(outcome.verdict, .repeated)
        // And the exchange isn't shown to the model as one to copy.
        XCTAssertTrue(AppleReplyCheck.carryable(history).isEmpty)
    }
}
