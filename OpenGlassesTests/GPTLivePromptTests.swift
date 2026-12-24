import XCTest
@testable import OpenGlasses

/// Plan OQ — what each live preset asks GPT-Live to watch for.
final class LiveWatchPolicyTests: XCTestCase {

    private let existing = ["standard", "accessibility", "reading", "museum", "translator", "tutor", "golf"]

    func testTheBlocksAreExactlyThePlans() {
        XCTAssertEqual(LiveWatchPolicy.watchBlock("observation"), "Watch policy: You are the wearer's eyes. They cannot see. Without being asked, say in one short sentence when something they need to know comes into view or changes: an obstacle or step in their path, a door, stairs or a kerb, a vehicle or person moving toward them, a change of room or surroundings, a sign that matters for where they are going. Say where it is (left, right, ahead, or a clock direction) and roughly how far. Do not describe what has not changed. Do not repeat yourself. If nothing has changed, stay silent. Stop at once when the wearer speaks.")
        XCTAssertEqual(LiveWatchPolicy.watchBlock("audioDescription"), "Watch policy: Describe what is happening for someone who cannot see it: what people are doing, how they move, their gestures, and events as they unfold. Use short present-tense sentences, in the gaps, as an audio describer would. Describe people only by what is visible and by what they do. Never name anyone, never say who someone is or might be, and never guess a person's age, identity or feelings. If you can't tell what is happening, say so. Stay silent while nothing happens. Stop when the wearer speaks.")
        XCTAssertEqual(LiveWatchPolicy.watchBlock("findSomething"), "Watch policy: The wearer will name a thing to look for. Until they do, wait. Once they have, stay silent while it is not in view. The moment it is in view, say so and say where it is: left, right or ahead, near what, and how far. If they ask, say you are still looking. Keep looking until they say they have it or ask you to stop. If you are not sure it is the same thing, say what you see and that you are not sure. If asked to find a particular person, say you can't identify people.")
        XCTAssertEqual(LiveWatchPolicy.watchBlock("silent"), "Watch policy: Watch and listen, and stay completely silent until the wearer speaks to you. A quiet line is not a reason to speak. Do not greet, comment, check in or acknowledge silence. When they ask, answer briefly from what you see now, then be silent again.")
        XCTAssertEqual(LiveWatchPolicy.watchBlock("reading"), "Watch policy: When text is in view and the wearer asks, read it exactly. For small or dense print, or when you are not certain of a word or a number, delegate to the backend to read it. Never guess a number, a dose, a price or a date.")
        for id in ["standard", "accessibility", "museum", "translator", "tutor", "golf", "a wearer's own"] {
            XCTAssertEqual(LiveWatchPolicy.watchBlock(id), "Watch policy: Speak when spoken to. Answer questions about the view from what you see now.", id)
        }
    }

    func testEagernessIsLowWhereTheWearerPauses() {
        XCTAssertEqual(LiveWatchPolicy.eagerness("reading"), .low)
        XCTAssertEqual(LiveWatchPolicy.eagerness("silent"), .low)
        for id in ["standard", "accessibility", "observation", "audioDescription", "findSomething", "museum"] {
            XCTAssertEqual(LiveWatchPolicy.eagerness(id), .medium, id)
        }
    }

    func testTheWatchPresetsNeedAModelThatTakesVideo() {
        for id in LiveWatchPolicy.watchPresets {
            XCTAssertTrue(LiveWatchPolicy.wantsCamera(id), id)
            XCTAssertTrue(LiveWatchPolicy.offered(presetID: id, modelTakesVideo: true), id)
            XCTAssertFalse(LiveWatchPolicy.offered(presetID: id, modelTakesVideo: false), id)
        }
        for id in existing {
            XCTAssertTrue(LiveWatchPolicy.offered(presetID: id, modelTakesVideo: false), id)
        }
    }

    /// The policy's ids are the presets' own, and the four new ones are not presets yet.
    func testTheIDsMatchTheBuiltInPresets() {
        let builtIn = Set(LiveAIMode.builtIn.map(\.id))
        XCTAssertTrue(Set(existing).isSubset(of: builtIn))
        XCTAssertTrue(LiveWatchPolicy.watchPresets.isDisjoint(with: builtIn))
    }
}

/// Plan OQ — the prompt for the model that talks, and the one for the model that works.
final class GPTLivePromptComposerTests: XCTestCase {
    private typealias Composer = GPTLivePromptComposer

    private func compose(mode: String = "standard", prefix: String = "", capabilities: [Composer.Capability] = [],
                         hasVideo: Bool = true, maxTokens: Int = Composer.maxInstructionTokens) -> Composer.Result {
        Composer.conversation(basePrompt: "BASE", modePrefix: prefix, modeID: mode, capabilities: capabilities,
                              hasVideo: hasVideo, maxTokens: maxTokens)
    }

    func testTheSectionsComeInOrderAsParagraphs() {
        let weather = Composer.Capability(name: "weather", detail: "Tells the\nweather.")
        let result = compose(prefix: "PREFIX ", capabilities: [weather], hasVideo: false)
        XCTAssertEqual(result.text.components(separatedBy: "\n\n"), [
            "PREFIX BASE",
            "Backchannel policy: Use few backchannels. Never talk over the wearer.",
            "Interruption policy: Stop speaking the moment the wearer speaks, even mid-sentence. Answer their latest request, not the one they replaced. If they say stop or wait, stop without acknowledging.",
            "Delegation policy:\nBackend tools:\n- weather: Tells the weather.\nDelegate to the backend when the request needs one of these tools, a lookup, or careful reasoning. Do not delegate what you can answer from the conversation or from what you see. Delegate before giving an answer that depends on backend work, and do not guess the result while waiting.",
            LiveWatchPolicy.watchBlock("standard"),
            "The camera is off for this conversation. You cannot see.",
        ])
        XCTAssertFalse(result.isOverBudget)
        XCTAssertEqual(result.droppedCapabilities, 0)
    }

    func testWithNothingToDelegateTheSectionIsLeftOut() {
        let text = compose().text
        XCTAssertFalse(text.contains("Delegation policy:"))
        XCTAssertFalse(text.contains("The camera is off"))
    }

    func testBlindAssistantKeepsItsContract() {
        let prefix = BlindAssistanceContract.presetPrefix
        let text = compose(mode: BlindAssistanceContract.presetID, prefix: prefix).text
        XCTAssertTrue(text.hasPrefix(prefix))
        XCTAssertTrue(text.contains(BlindAssistanceContract.precedenceNote))
        XCTAssertFalse(compose(mode: "museum").text.contains(BlindAssistanceContract.precedenceNote))
    }

    func testALongCapabilityLineIsCut() {
        let line = Composer.Capability(name: "n", detail: String(repeating: "word ", count: 60)).line
        XCTAssertLessThanOrEqual(line.count, 120)
        XCTAssertTrue(line.hasPrefix("- n: word"))
        XCTAssertTrue(line.hasSuffix("…"))
    }

    func testOverTheBudgetTheLastCapabilitiesGoFirst() {
        let tools = (0..<20).map { Composer.Capability(name: "tool\($0)", detail: String(repeating: "d", count: 90)) }
        let whole = compose(capabilities: tools)
        let limit = GPTLiveTokens.estimate(whole.text) - 60
        let result = compose(capabilities: tools, maxTokens: limit)
        XCTAssertFalse(result.isOverBudget)
        XCTAssertGreaterThan(result.droppedCapabilities, 0)
        XCTAssertLessThan(result.droppedCapabilities, 20)
        XCTAssertTrue(result.text.contains("tool0:"))
        XCTAssertFalse(result.text.contains("tool19:"))
        XCTAssertLessThanOrEqual(GPTLiveTokens.estimate(result.text), limit)
    }

    func testAPromptThatCannotFitSaysSo() {
        let tools = [Composer.Capability(name: "a", detail: "b")]
        let result = compose(capabilities: tools, maxTokens: 5)
        XCTAssertTrue(result.isOverBudget)
        XCTAssertEqual(result.droppedCapabilities, 1)
        XCTAssertFalse(result.text.contains("Delegation policy:"))
    }

    func testTheBackendIsToldItWorksForAVoice() {
        XCTAssertEqual(Composer.backend(toolRules: " RULES \n"), "RULES\n\n" + Composer.voiceContext)
        XCTAssertEqual(Composer.backend(toolRules: ""), Composer.voiceContext)
    }
}

/// Plan OQ — what the model hears about its view, how many frames it gets, and what that costs.
final class GPTLiveCameraAndCostTests: XCTestCase {

    func testTheNotesAreExactlyThePlans() {
        XCTAssertEqual(GPTLiveCameraNotes.View.off.note, "The camera is off. Anything you saw earlier is history. If asked what is visible now, say you have no live view. Don't announce this change.")
        XCTAssertEqual(GPTLiveCameraNotes.View.on.note, "The camera is on again. Use new frames for the current view. Don't announce this change.")
        XCTAssertEqual(GPTLiveCameraNotes.View.pinned.note, "The view is held on one frame until the wearer releases it. Don't announce this change.")
        XCTAssertEqual(GPTLiveCameraNotes.View.withheld.note, "The camera view is paused while the phone is locked. Anything you saw earlier is history. Don't announce this change.")
    }

    func testANoteIsSentOnlyWhenTheViewChanges() {
        var notes = GPTLiveCameraNotes(view: .on)
        XCTAssertNil(notes.changed(to: .on))
        XCTAssertEqual(notes.changed(to: .off), GPTLiveCameraNotes.View.off.note)
        XCTAssertNil(notes.changed(to: .off))
        XCTAssertEqual(notes.sessionResumed(), GPTLiveCameraNotes.View.off.note)
        XCTAssertEqual(notes.changed(to: .pinned), GPTLiveCameraNotes.View.pinned.note)
        XCTAssertEqual(notes.view, .pinned)
    }

    func testThePacerHoldsTheRate() {
        var pacer = GPTLiveVideoPacer()
        let times = (0..<30).map { Double($0) / 30 }
        XCTAssertEqual(times.filter { pacer.accepts(at: $0) }.count, 5, "one second at 30 frames")
        var exact = GPTLiveVideoPacer()
        XCTAssertEqual((0..<10).filter { exact.accepts(at: Double($0) * 0.2) }.count, 10, "a camera at the cap loses none")
    }

    func testPowerStretchesTheIntervalAndNeverShortensIt() {
        var pacer = GPTLiveVideoPacer(powerMultiplier: 3)
        XCTAssertEqual(pacer.interval, 0.6, accuracy: 0.0001)
        XCTAssertTrue(pacer.accepts(at: 10))
        XCTAssertFalse(pacer.accepts(at: 10.5))
        XCTAssertTrue(pacer.accepts(at: 10.6))
        pacer.powerMultiplier = 0.1
        XCTAssertEqual(pacer.interval, 0.2, accuracy: 0.0001)
        XCTAssertTrue(pacer.accepts(at: 1), "a clock that went back doesn't stop the video")
    }

    func testFramesAreScaledDownAndNeverUp() {
        XCTAssertEqual(GPTLiveVideoPacer.targetSize(for: CGSize(width: 2560, height: 1440)),
                       CGSize(width: 1280, height: 720))
        XCTAssertEqual(GPTLiveVideoPacer.targetSize(for: CGSize(width: 1500, height: 3000)),
                       CGSize(width: 640, height: 1280))
        for size in [CGSize(width: 1280, height: 720), CGSize(width: 360, height: 640), .zero] {
            XCTAssertEqual(GPTLiveVideoPacer.targetSize(for: size), size)
        }
    }

    func testTheEstimateFollowsOpenAIsRates() {
        let hour = GPTLiveUsage(seconds: 3600)
        XCTAssertEqual(GPTLiveCost.estimate(hour), 3, accuracy: 0.0001)
        XCTAssertEqual(GPTLiveCost.estimate(GPTLiveUsage(seconds: 3600, videoSeconds: 3600)), 4.2, accuracy: 0.0001)
        let mixed = GPTLiveUsage(seconds: 120, activeSeconds: 60, pausedSeconds: 60, videoSeconds: 30)
        XCTAssertEqual(GPTLiveCost.estimate(mixed), 0.05 + 0.02 + 0.01, accuracy: 0.0001)
        XCTAssertEqual(GPTLiveCost.estimate(GPTLiveUsage(seconds: 120, pausedSeconds: 60)), 0.07, accuracy: 0.0001,
                       "without an active figure, what wasn't paused was active")
    }

    func testThePriceInWords() {
        XCTAssertEqual(GPTLiveCost.priceLine, "OpenAI bills GPT-Live by the minute: about 5 US cents a minute, 7 with the camera on. That is about $3 an hour, or $4.20 with the camera.")
        XCTAssertEqual(GPTLiveCost.extrasLine, "Lookups and tools are billed on top.")
        XCTAssertEqual(GPTLiveCost.connectionCheckLine, "Opens a short session with no microphone and no camera, then closes it. OpenAI bills about one US cent.")
    }
}
