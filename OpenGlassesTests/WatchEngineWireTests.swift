import XCTest
@testable import OpenGlasses

/// The wire form of each engine's way to an unasked line, and what a saved model is offered with
/// each switched on (Plan OR P2).
final class WatchEngineWireTests: XCTestCase {

    private func model(_ id: String, provider: String, profile: RealtimeProtocolProfile,
                       saved: String = "m") -> RealtimeModelConfig {
        RealtimeModelConfig(id: saved, name: "Model", providerID: provider, profileID: profile.rawValue,
                            endpoint: "", apiKey: "k", model: id, voice: "")
    }

    private let watch = WatchMode.allCases.map(\.id)

    private func offered(_ model: RealtimeModelConfig, _ on: Set<WatchEngineRoute>) -> [String] {
        let switches = WatchEngineRoute.Switches(on: on, shipped: [])
        let engine = LiveModeOffer.Engine(model: model, gptLiveOffered: false, switches: switches)
        return LiveModeOffer.modes(engine: engine).map(\.id).filter(watch.contains)
    }

    // MARK: - What a saved model is offered

    func testOpenAIRealtimeIsOfferedAllFourOnlyWithItsRouteOn() {
        let realtime = model("gpt-realtime-2.1", provider: "openai", profile: .openAIRealtimeV1)
        XCTAssertEqual(offered(realtime, []), ["silent"])
        XCTAssertEqual(offered(realtime, [.geminiProactiveVideo]), ["silent"])
        XCTAssertEqual(offered(realtime, [.openAIRealtimeAsk]), watch)
    }

    /// The beta protocol and Qwen Omni have no question with a wire form here.
    func testNoOtherProtocolIsAskedWithTheRouteOn() {
        let beta = model("fixture", provider: "compatible", profile: .openAIBetaV1)
        let qwen = model("qwen-omni", provider: "qwen", profile: .qwenOmniV1)
        let audio = model("qwen-audio", provider: "qwen", profile: .qwenAudioV1)
        XCTAssertEqual(offered(beta, [.openAIRealtimeAsk, .geminiProactiveVideo]), ["silent"])
        XCTAssertEqual(offered(qwen, [.openAIRealtimeAsk, .geminiProactiveVideo]), ["silent"])
        XCTAssertEqual(offered(audio, [.openAIRealtimeAsk, .geminiProactiveVideo]), [])
    }

    func testGeminiLiveIsOfferedAllFourOnlyOnAModelWithProactiveVideoAndItsRouteOn() {
        let live1 = model("gemini-live-1", provider: "gemini", profile: .geminiLiveV1)
        let older = model("gemini-3.8-live", provider: "gemini", profile: .geminiLiveV1)
        XCTAssertEqual(offered(live1, []), ["silent"])
        XCTAssertEqual(offered(live1, [.openAIRealtimeAsk]), ["silent"])
        XCTAssertEqual(offered(live1, [.geminiProactiveVideo]), watch)
        XCTAssertEqual(offered(older, [.geminiProactiveVideo]), ["silent"])
        let engine = LiveModeOffer.Engine(model: live1, gptLiveOffered: false,
                                          switches: .init(on: [.geminiProactiveVideo], shipped: []))
        XCTAssertEqual(engine.drive, .engine)
    }

    /// The app's own Gemini entry picks its model as the session starts.
    func testTheAppsOwnGeminiEntryIsOfferedSilentAlone() {
        let own = model("gemini-live-1", provider: "gemini", profile: .geminiLiveV1,
                        saved: RealtimeModelConfig.legacyGeminiID)
        XCTAssertEqual(offered(own, [.geminiProactiveVideo]), ["silent"])
    }

    // MARK: - OpenAI Realtime: the question

    func testTheQuestionIsATextOnlyResponseOutsideTheConversation() throws {
        let messages = try OpenAIRealtimeGAAdapter().encode(.ask(instructions: "Rules.\n\n[Watch] What changed?", tag: "watch-1"))
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0]["type"] as? String, "response.create")
        let response = try XCTUnwrap(messages[0]["response"] as? [String: Any])
        XCTAssertEqual(response["conversation"] as? String, "none")
        XCTAssertEqual(response["output_modalities"] as? [String], ["text"])
        XCTAssertEqual(response["instructions"] as? String, "Rules.\n\n[Watch] What changed?")
        XCTAssertEqual(response["tool_choice"] as? String, "none")
        XCTAssertEqual((response["metadata"] as? [String: Any])?[WatchSilentAsk.metadataKey] as? String, "watch-1")
        // Nothing of it is put in the conversation, so no item is created for it.
        XCTAssertNil(response["input"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(messages[0]))
    }

    func testNoOtherAdapterHasAQuestion() {
        let ask = RealtimeCommand.ask(instructions: "x", tag: "watch-1")
        XCTAssertThrowsError(try OpenAIRealtimeAdapter().encode(ask))
        XCTAssertThrowsError(try QwenRealtimeAdapter(voice: "").encode(ask))
        XCTAssertThrowsError(try QwenAudioRealtimeAdapter(voice: "").encode(ask))
        XCTAssertThrowsError(try DoubaoRealtimeAdapter(model: "m", voice: "v").encode(ask))
    }

    private func done(metadata: [String: Any]?, text: String = "A door is ahead.", status: String = "completed") -> [String: Any] {
        var response: [String: Any] = [
            "status": status,
            "output": [["type": "message", "content": [["type": "output_text", "text": text]]]],
            "usage": ["input_tokens": 900, "output_tokens": 8],
        ]
        if let metadata { response["metadata"] = metadata }
        return ["type": "response.done", "response": response]
    }

    /// The reply is not the model's turn: nothing was said, and a turn being spoken beside it
    /// has not ended.
    func testAReplyToAQuestionIsNotATurn() {
        let events = OpenAIRealtimeGAAdapter().decode(done(metadata: [WatchSilentAsk.metadataKey: "watch-4"]))
        guard case .askAnswered(let text, let tag)? = events.first else { return XCTFail("no reply decoded") }
        XCTAssertEqual(text, "A door is ahead.")
        XCTAssertEqual(tag, "watch-4")
        XCTAssertFalse(events.contains { if case .turnComplete = $0 { return true } else { return false } })
        // What it cost is still counted.
        XCTAssertTrue(events.contains { if case .usage(900, 8) = $0 { return true } else { return false } })
    }

    func testAnOrdinaryResponseIsStillATurn() {
        for metadata in [nil, ["topic": "other"]] as [[String: Any]?] {
            let events = OpenAIRealtimeGAAdapter().decode(done(metadata: metadata))
            guard case .turnComplete? = events.first else { return XCTFail("the turn did not end") }
            XCTAssertFalse(events.contains { if case .askAnswered = $0 { return true } else { return false } })
        }
    }

    func testACancelledQuestionAnswersWithNothing() {
        let events = OpenAIRealtimeGAAdapter().decode(
            done(metadata: [WatchSilentAsk.metadataKey: "watch-5"], text: "A do", status: "cancelled"))
        guard case .askAnswered(let text, _)? = events.first else { return XCTFail("no reply decoded") }
        XCTAssertEqual(WatchCueReply.read(text), .nothing)
    }

    // MARK: - Gemini Live: the setup

    private func setup(proactivity: [String: Any]?) -> [String: Any] {
        GeminiLiveSetup.body(model: "models/gemini-live-1", responseModalities: ["AUDIO"], systemInstruction: "be brief",
                             tools: [], sessionResumption: [:], proactivity: proactivity)
    }

    func testProactivityIsAbsentUnlessAskedFor() {
        XCTAssertNil(setup(proactivity: nil)["proactivity"])
        let plain = GeminiLiveSetup.body(model: "models/gemini-live-1", responseModalities: ["AUDIO"],
                                         systemInstruction: "be brief", tools: [], sessionResumption: [:])
        XCTAssertNil(plain["proactivity"])
    }

    /// A sibling of `generationConfig`, never a member: a misplaced field closes the socket.
    func testProactivitySitsAtTheTopLevelOfSetup() {
        let body = setup(proactivity: GeminiLiveProactivity.setup(wanted: true, model: "gemini-live-1"))
        let field = body["proactivity"] as? [String: Any]
        XCTAssertEqual(field?["proactiveVideo"] as? Bool, true)
        XCTAssertEqual(field?["proactiveAudio"] as? Bool, true)
        XCTAssertNil((body["generationConfig"] as? [String: Any])?["proactivity"])
        XCTAssertNil((body["realtimeInputConfig"] as? [String: Any])?["proactivity"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(["setup": body]))
    }

    /// Proactive video needs every frame counted in the turn, which the setup already asks for.
    func testTheSetupStillCountsEveryFrameInTheTurn() {
        let realtime = setup(proactivity: ["proactiveAudio": true, "proactiveVideo": true])["realtimeInputConfig"] as? [String: Any]
        XCTAssertEqual(realtime?["turnCoverage"] as? String, "TURN_INCLUDES_ALL_INPUT")
    }
}
