import XCTest
@testable import OpenGlasses

/// A cloud reply that says something was saved on the job needs a call behind it (`CloudSaveClaim`):
/// the rule itself, and the speech stream holding the claim back until the tool loop has decided.
/// The loop's re-ask and replacement are in `ToolLoopDriverTests`.
@MainActor
final class CloudSaveClaimTests: XCTestCase {

    private let assistant = "Avenkin"

    private func call(_ name: String, completed: Bool = true, readOnly: Bool = false,
                      result: String = "ok") -> CloudSaveClaim.Call {
        .init(name: name, completed: completed, readOnly: readOnly, resultText: result)
    }

    // MARK: - Which turns

    func testOnlyAJobTurnThatDidMoreThanAskIsChecked() {
        XCTAssertTrue(CloudSaveClaim.applies(toTurn: "Log suction pressure 118 psi", jobOpen: true))
        XCTAssertTrue(CloudSaveClaim.applies(toTurn: "Supply air is 140 degrees", jobOpen: true))
        XCTAssertTrue(CloudSaveClaim.applies(toTurn: "Can you record supply air 140?", jobOpen: true),
                      "a question that asks for a save is a request")
        XCTAssertFalse(CloudSaveClaim.applies(toTurn: "Has the pressure been recorded?", jobOpen: true),
                       "the answer to a question about the record says 'recorded' and claims nothing")
        XCTAssertFalse(CloudSaveClaim.applies(toTurn: "What was my last reading?", jobOpen: true))
        XCTAssertFalse(CloudSaveClaim.applies(toTurn: "Log suction pressure 118 psi", jobOpen: false))
    }

    // MARK: - What claims

    func testWhatClaimsASave() {
        for claim in ["Done, I've recorded supply air at 140 degrees.", "Logged 118 psi.",
                      "I have saved that reading.", "It has been logged on the job.",
                      "I\u{2019}ve recorded it.", "Avenkin has logged it.",
                      "I have set the job number to 4471."] {
            XCTAssertTrue(CloudSaveClaim.claimsSave(claim, assistantName: assistant), claim)
        }
        for plain in ["Supply air is 140 degrees.", "I'll record that now.", "Do you want me to log it?",
                      "I haven't saved that. Please say it again.", "That reading is high for this unit.",
                      "The drop is about 3 volts."] {
            XCTAssertFalse(CloudSaveClaim.claimsSave(plain, assistantName: assistant), plain)
        }
        XCTAssertFalse(CloudSaveClaim.claimsSave(CloudSaveClaim.notSavedLine, assistantName: assistant),
                       "the line said in a claim's place must not be a claim itself")
    }

    // MARK: - What backs one

    func testACompletedChangeOrAReadOfTheRecordBacksAClaim() {
        XCTAssertFalse(CloudSaveClaim.isBacked(by: []))
        XCTAssertTrue(CloudSaveClaim.isBacked(by: [call("reading", result: "Recorded suction pressure 118 psi.")]))
        XCTAssertTrue(CloudSaveClaim.isBacked(by: [call("notes")]), "any change that completed")
        XCTAssertTrue(CloudSaveClaim.isBacked(by: [call("field_session", readOnly: true)]),
                      "the model read the record back, and says what it holds")
        XCTAssertFalse(CloudSaveClaim.isBacked(by: [call("web_search", readOnly: true)]))
        XCTAssertFalse(CloudSaveClaim.isBacked(by: [call("reading", completed: false)]))
        XCTAssertFalse(CloudSaveClaim.isBacked(by: [call("reading", result: "There is no reading called return air.")]),
                       "a refused reading is worded as an ordinary result, and saved nothing")
    }

    func testUnbackedIsAClaimWithNothingBehindIt() {
        let claim = "Done, I've recorded supply air at 140 degrees."
        XCTAssertTrue(CloudSaveClaim.isUnbacked(claim, calls: [], assistantName: assistant))
        XCTAssertFalse(CloudSaveClaim.isUnbacked(claim, calls: [call("reading")], assistantName: assistant))
        XCTAssertFalse(CloudSaveClaim.isUnbacked("Supply air is 140 degrees.", calls: [], assistantName: assistant))
    }

    // MARK: - What is said instead

    func testTheClaimIsTakenOutAndTheLineSaidOnce() {
        XCTAssertEqual(CloudSaveClaim.withoutClaims("Done, I've recorded supply air at 140 degrees.", assistantName: assistant),
                       CloudSaveClaim.notSavedLine)
        XCTAssertEqual(
            CloudSaveClaim.withoutClaims("That is high for this unit. I've logged 118 psi. Anything else?", assistantName: assistant),
            "That is high for this unit. \(CloudSaveClaim.notSavedLine) Anything else?")
        XCTAssertEqual(
            CloudSaveClaim.withoutClaims("I've logged 118 psi. I've recorded the return air too.", assistantName: assistant),
            CloudSaveClaim.notSavedLine, "two claims, one line")
    }

    // MARK: - The speech stream

    private func normalised(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func testAClaimIsNotSpokenBeforeTheTurnIsOver() async {
        let speech = RecordingStreamedSpeech()
        let stream = DirectReplySpeechStream(speaker: speech)
        stream.holdSentence = { CloudSaveClaim.claimsSave($0, assistantName: "Avenkin") }
        stream.ingest("That suction pressure is on the high side for this unit today. ")
        stream.ingest("I've logged 118 psi on the job for you. ")
        stream.ingest("Is there anything else you would like to add to it?")
        XCTAssertEqual(stream.queue?.sentenceCount, 1, "only what came before the claim was released")

        let reply = "That suction pressure is on the high side for this unit today. "
            + CloudSaveClaim.notSavedLine + " Is there anything else you would like to add to it?"
        await stream.finish(reply: reply)

        XCTAssertFalse(speech.played.contains { $0.contains("logged") }, "the false claim was never heard")
        XCTAssertEqual(normalised(speech.played.joined(separator: " ")), normalised(reply))
        XCTAssertEqual(speech.wholeReplies, [])
    }

    func testABackedClaimHeldBackIsSaidAtTheEndAsWritten() async {
        let speech = RecordingStreamedSpeech()
        let stream = DirectReplySpeechStream(speaker: speech)
        stream.holdSentence = { CloudSaveClaim.claimsSave($0, assistantName: "Avenkin") }
        let reply = "Logged suction pressure at 118 psi on this job. Is there anything else to add?"
        stream.ingest(reply)
        XCTAssertNil(stream.queue, "the claim opens the reply, so nothing was released")
        await stream.finish(reply: reply)
        XCTAssertEqual(speech.wholeReplies, [reply], "said whole once the loop let it through")
    }

    func testTheHoldEndsWithTheIteration() async {
        let speech = RecordingStreamedSpeech()
        let stream = DirectReplySpeechStream(speaker: speech)
        stream.holdSentence = { CloudSaveClaim.claimsSave($0, assistantName: "Avenkin") }
        stream.ingest("I'm recording that reading on the job for you right now. ")
        stream.streamDidReset()
        XCTAssertNil(stream.queue, "a claim made before its call ran is not said as a preamble")
        let reply = "Recorded suction pressure at 118 psi on this job. That is high for this unit."
        stream.ingest(reply)
        await stream.finish(reply: reply)
        XCTAssertEqual(speech.wholeReplies, [reply])
        XCTAssertEqual(speech.played, [])
    }

    func testWithNoHoldTheStreamIsUnchanged() async {
        let speech = RecordingStreamedSpeech()
        let stream = DirectReplySpeechStream(speaker: speech)
        stream.ingest("I've logged 118 psi on the job for you just now. ")
        stream.ingest("Is there anything else you would like to add to it?")
        XCTAssertEqual(stream.queue?.sentenceCount, 1)
    }
}
