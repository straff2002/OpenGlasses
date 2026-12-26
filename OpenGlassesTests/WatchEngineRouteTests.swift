import XCTest
@testable import OpenGlasses

/// The two ways an engine gains an unasked line, and the rules each rests on (Plan OR P2).
final class WatchEngineRouteTests: XCTestCase {

    // MARK: - The silent question

    func testAQuestionCarriesTheSessionsInstructionsThenTheQuestion() {
        let whole = WatchSilentAsk.instructions(session: "Be brief. Never name anyone.", question: "[Watch] What changed?")
        XCTAssertEqual(whole, "Be brief. Never name anyone.\n\n[Watch] What changed?")
        XCTAssertEqual(WatchSilentAsk.instructions(session: "", question: "[Watch] What changed?"), "[Watch] What changed?")
    }

    func testEachQuestionHasItsOwnTag() {
        XCTAssertEqual(WatchSilentAsk.tag(1), "watch-1")
        XCTAssertNotEqual(WatchSilentAsk.tag(1), WatchSilentAsk.tag(2))
    }

    private func response(status: String? = "completed", metadata: [String: Any]? = [WatchSilentAsk.metadataKey: "watch-3"],
                          text: [String] = ["A door is ahead."]) -> [String: Any] {
        var response: [String: Any] = [
            "output": [["type": "message", "content": text.map { ["type": "output_text", "text": $0] }]],
        ]
        if let status { response["status"] = status }
        if let metadata { response["metadata"] = metadata }
        return response
    }

    func testAReplyIsKnownByTheTagItWasAskedUnder() {
        XCTAssertEqual(WatchSilentAsk.tag(ofResponse: response()), "watch-3")
        XCTAssertNil(WatchSilentAsk.tag(ofResponse: response(metadata: nil)))
        XCTAssertNil(WatchSilentAsk.tag(ofResponse: response(metadata: ["topic": "other"])))
        XCTAssertNil(WatchSilentAsk.tag(ofResponse: ["metadata": NSNull()]))
    }

    func testAReplysTextIsReadFromEveryPart() {
        XCTAssertEqual(WatchSilentAsk.text(ofResponse: response()), "A door is ahead.")
        XCTAssertEqual(WatchSilentAsk.text(ofResponse: response(text: ["A door ", "is ahead."])), "A door is ahead.")
        XCTAssertEqual(WatchSilentAsk.text(ofResponse: response(status: nil)), "A door is ahead.")
        XCTAssertEqual(WatchSilentAsk.text(ofResponse: ["status": "completed"]), "")
    }

    /// A question that was cancelled or failed has nothing to say, whatever it had written.
    func testAReplyThatDidNotFinishReadsAsNothing() {
        for status in ["cancelled", "failed", "incomplete"] {
            let text = WatchSilentAsk.text(ofResponse: response(status: status))
            XCTAssertEqual(text, "", status)
            XCTAssertEqual(WatchCueReply.read(text), .nothing, status)
        }
    }

    // MARK: - Gemini's proactive video

    func testOnlyTheTwoFamiliesThatHaveItTakeProactiveVideo() {
        for model in ["gemini-live-1", "models/gemini-live-1", "gemini-4-live", "gemini-4-live-latest",
                      "gemini-live-1-001", " Gemini-Live-1 "] {
            XCTAssertTrue(GeminiLiveProactivity.takesVideo(model), model)
        }
        for model in ["gemini-3.8-live", "gemini-3.8-live-extended-thinking", "gemini-3.1-flash-live-preview",
                      "gemini-2.5-flash-native-audio-preview-12-2025", "gemini-4-live-translate",
                      "gemini-live-duplex-1", "gemini-transcribe-live-1", "gemini-live-10", "gemini-4-liveness", ""] {
            XCTAssertFalse(GeminiLiveProactivity.takesVideo(model), model)
        }
    }

    /// The endpoint closes the socket on a field it does not know, so the field is left out
    /// unless it was asked for and the model takes it.
    func testTheSetupFieldGoesOutOnlyWhenAskedForOnAModelThatTakesIt() {
        XCTAssertNil(GeminiLiveProactivity.setup(wanted: false, model: "gemini-live-1"))
        XCTAssertNil(GeminiLiveProactivity.setup(wanted: true, model: "gemini-3.8-live"))
        let field = GeminiLiveProactivity.setup(wanted: true, model: "models/gemini-4-live")
        XCTAssertEqual(field?["proactiveVideo"] as? Bool, true)
        // Proactive video needs proactive audio.
        XCTAssertEqual(field?["proactiveAudio"] as? Bool, true)
        XCTAssertEqual(field?.count, 2)
    }

    // MARK: - What the OpenAI Realtime check passes

    private func reading(seen: String? = "There is a red circle.", unseen: String? = "NOTHING", sound: Int = 0,
                         turns: Int = 0, spoken: Bool = true) -> WatchAskCheckReading {
        WatchAskCheckReading(seenReply: seen, unseenReply: unseen, soundBytesWhileAsking: sound,
                             turnsEndedWhileAsking: turns, lineSpoken: spoken)
    }

    func testTheCheckPassesOnALineANothingNoSoundAndASpokenLine() {
        XCTAssertTrue(reading().passed)
        XCTAssertTrue(reading(unseen: "Nothing.").passed)
    }

    func testTheCheckFailsOnAnyOneOfThem() {
        XCTAssertFalse(reading(seen: nil).passed, "no reply to the first question")
        XCTAssertFalse(reading(unseen: nil).passed, "no reply to the second")
        XCTAssertFalse(reading(seen: "NOTHING").passed, "the model did not see what was there")
        XCTAssertFalse(reading(unseen: "There is a bicycle.").passed, "the model saw what was not there")
        XCTAssertFalse(reading(sound: 320).passed, "the wearer would have heard the answer")
        XCTAssertFalse(reading(turns: 1).passed, "a reply was taken for the model's turn")
        XCTAssertFalse(reading(spoken: false).passed, "the line was never said")
    }

    func testTheResultShowsWhatCameBackAndWhatItCost() {
        var seen = reading()
        seen.lineTranscript = "There is a red circle."
        seen.usage = [.init(tokensIn: 900, tokensOut: 8), .init(tokensIn: 905, tokensOut: 2), .init(tokensIn: 930, tokensOut: 40)]
        let result = seen.result
        XCTAssertTrue(result.passed)
        XCTAssertNil(result.problem)
        let text = result.allRows.map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.contains("There is a red circle."))
        XCTAssertTrue(text.contains("900"))
        XCTAssertTrue(text.contains("930"))
        XCTAssertEqual(result.allRows.count, 10)
    }

    func testAReplyIsShownOnOneShortLine() {
        XCTAssertEqual(WatchAskCheckReading.shown("A door\nis ahead. "), "A door is ahead.")
        XCTAssertEqual(WatchAskCheckReading.shown(String(repeating: "a", count: 300)).count, 121)
    }

    /// The check asks with the marker the watch questions use, and for the word they use.
    func testTheChecksQuestionsAreWatchQuestions() {
        for question in [WatchAskCheckScript.seenQuestion, WatchAskCheckScript.unseenQuestion] {
            XCTAssertTrue(question.hasPrefix(WatchModeInstructions.cueMarker))
            XCTAssertTrue(question.contains(WatchModeInstructions.nothing))
        }
        guard case .line = WatchCueReply.read(WatchAskCheckScript.fallbackLine) else { return XCTFail("not a line") }
    }
}
