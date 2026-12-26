import XCTest
@testable import OpenGlasses

/// Plan OQ — what each live preset asks GPT-Live to watch for.
final class LiveWatchPolicyTests: XCTestCase {

    private let existing = ["standard", "accessibility", "reading", "museum", "translator", "tutor", "golf"]

    func testTheBlocksAreExactlyThePlans() {
        XCTAssertEqual(LiveWatchPolicy.watchBlock("observation"), "Watch policy: You are the wearer's eyes. They cannot see. Without being asked, say in one short sentence when something they need to know comes into view or changes: an obstacle or step in their path, a door, stairs or a kerb, a vehicle or person moving toward them, a change of room or surroundings, a sign that matters for where they are going. Say where it is (left, right, ahead, or a clock direction) and roughly how far. Do not describe what has not changed. Do not repeat yourself. If nothing has changed, stay silent. Stop at once when the wearer speaks. What you say under this watch policy is a report from the view, not a reply: the instruction to reply only when the user is speaking to you is about other people's speech and the room's noise, and does not stop these reports.")
        XCTAssertEqual(LiveWatchPolicy.watchBlock("audioDescription"), "Watch policy: Describe what is happening for someone who cannot see it: what people are doing, how they move, their gestures, and events as they unfold. Use short present-tense sentences, in the gaps, as an audio describer would. Describe people only by what is visible and by what they do. Never name anyone, never say who someone is or might be, and never guess a person's age, identity or feelings. If you can't tell what is happening, say so. Stay silent while nothing happens. Stop when the wearer speaks. What you say under this watch policy is a report from the view, not a reply: the instruction to reply only when the user is speaking to you is about other people's speech and the room's noise, and does not stop these reports.")
        XCTAssertEqual(LiveWatchPolicy.watchBlock("findSomething"), "Watch policy: The wearer will name a thing to look for. Until they do, wait. Once they have, stay silent while it is not in view. The moment it is in view, say so and say where it is: left, right or ahead, near what, and how far. If they ask, say you are still looking. Keep looking until they say they have it or ask you to stop. If you are not sure it is the same thing, say what you see and that you are not sure. If asked to find a particular person, say you can't identify people. The blind-assistance guidance to offer an observation by default does not apply in this preset: staying quiet is what the wearer chose. Its other rules still govern everything you do say.")
        XCTAssertEqual(LiveWatchPolicy.watchBlock("silent"), "Watch policy: Watch and listen, and stay completely silent until the wearer speaks to you. A quiet line is not a reason to speak. Do not greet, comment, check in or acknowledge silence. When they ask, answer briefly from what you see now, then be silent again. The blind-assistance guidance to offer an observation by default does not apply in this preset: staying quiet is what the wearer chose. Its other rules still govern everything you do say.")
        XCTAssertEqual(LiveWatchPolicy.watchBlock("reading"), "Watch policy: When text is in view and the wearer asks, read it exactly. For small or dense print, or when you are not certain of a word or a number, delegate to the backend to read it. Never guess a number, a dose, a price or a date.")
        for id in ["standard", "accessibility", "museum", "translator", "tutor", "golf", "a wearer's own"] {
            XCTAssertEqual(LiveWatchPolicy.watchBlock(id), "Watch policy: Speak when spoken to. Answer questions about the view from what you see now.", id)
        }
    }

    func testEachWatchBlockSettlesWhatTheRestOfThePromptSays() {
        let reports = "What you say under this watch policy is a report from the view, not a reply: the instruction to reply only when the user is speaking to you is about other people's speech and the room's noise, and does not stop these reports."
        let quiet = "The blind-assistance guidance to offer an observation by default does not apply in this preset: staying quiet is what the wearer chose. Its other rules still govern everything you do say."
        for id in ["observation", "audioDescription", "silent", "findSomething", "reading", "standard"] {
            let block = LiveWatchPolicy.watchBlock(id)
            XCTAssertEqual(block.contains(reports), ["observation", "audioDescription"].contains(id), id)
            XCTAssertEqual(block.contains(quiet), ["silent", "findSomething"].contains(id), id)
        }
    }

    func testEagernessIsLowWhereTheWearerPauses() {
        XCTAssertEqual(LiveWatchPolicy.eagerness("reading"), .low)
        XCTAssertEqual(LiveWatchPolicy.eagerness("silent"), .low)
        for id in ["standard", "accessibility", "observation", "audioDescription", "findSomething", "museum"] {
            XCTAssertEqual(LiveWatchPolicy.eagerness(id), .medium, id)
        }
    }

    private func model(_ id: String, profile: RealtimeProtocolProfile = .openAILiveV1) -> RealtimeModelConfig {
        RealtimeModelConfig(id: "m", name: "OpenAI", providerID: "openai", profileID: profile.rawValue,
                            endpoint: "", apiKey: "k", model: id, voice: "")
    }

    private func offered(_ model: RealtimeModelConfig?, gptLiveOffered: Bool = true) -> [LiveAIMode] {
        LiveModeOffer.modes(engine: LiveModeOffer.Engine(model: model, gptLiveOffered: gptLiveOffered, switches: .none))
    }

    func testTheWatchPresetsNeedAModelThatTakesVideo() {
        let withVideo = offered(model("gpt-live-1.2")).map(\.id)
        let without = offered(model("gpt-live-1.1")).map(\.id)
        for id in LiveWatchPolicy.watchPresets {
            XCTAssertTrue(LiveWatchPolicy.wantsCamera(id), id)
            XCTAssertTrue(withVideo.contains(id), id)
            XCTAssertFalse(without.contains(id), id)
        }
        for id in existing {
            XCTAssertTrue(without.contains(id), id)
        }
    }

    /// They are listed only where the live model can run them, so they stay out of `builtIn`.
    func testTheWatchPresetsAreNotBuiltIn() {
        let builtIn = Set(LiveAIMode.builtIn.map(\.id))
        XCTAssertTrue(Set(existing).isSubset(of: builtIn))
        XCTAssertTrue(LiveWatchPolicy.watchPresets.isDisjoint(with: builtIn))
    }

    /// One list of them for every engine (Plan OR). GPT-Live adds a lead-in and a watch block.
    func testThePresetsAreTheOneListOfWatchModes() {
        XCTAssertEqual(LiveWatchPolicy.watchPresets, Set(LiveAIMode.watchModes.map(\.id)))
        XCTAssertEqual(LiveWatchPolicy.watchPresets.count, LiveAIMode.watchModes.count)
        XCTAssertEqual(Set(LiveWatchPolicy.leadIns.keys), LiveWatchPolicy.watchPresets)
    }

    func testEveryPresetThePickerCanShowHasItsName() {
        for preset in offered(model("gpt-live-1.2")) {
            XCTAssertEqual(ShippedNames.liveModes[preset.id]?.key, preset.name, preset.id)
        }
    }

    func testTheWatchPresetsAreListedOnlyForALiveModelThatTakesVideo() {
        XCTAssertTrue(LiveWatchPolicy.takesVideo(model("gpt-live-1.2"), isOffered: true))
        XCTAssertFalse(LiveWatchPolicy.takesVideo(model("gpt-live-1.2"), isOffered: false))
        XCTAssertFalse(LiveWatchPolicy.takesVideo(model("gpt-live-1.1"), isOffered: true))
        XCTAssertFalse(LiveWatchPolicy.takesVideo(model("gpt-realtime-2.1", profile: .openAIRealtimeV1), isOffered: true))
        XCTAssertFalse(LiveWatchPolicy.takesVideo(nil, isOffered: true))
        XCTAssertEqual(offered(model("gpt-live-1.2")), LiveAIMode.builtIn + LiveAIMode.watchModes)
        XCTAssertEqual(offered(model("gpt-live-1.1")), LiveAIMode.builtIn)
        XCTAssertEqual(offered(model("gpt-live-1.2"), gptLiveOffered: false), LiveAIMode.builtIn)
        XCTAssertEqual(offered(nil), LiveAIMode.builtIn)
    }

    /// The shared engine sees and can't yet be asked, so it is offered Silent alone.
    func testAnotherLiveModelThatSeesIsOfferedSilentAlone() {
        let realtime = offered(model("gpt-realtime-2.1", profile: .openAIRealtimeV1))
        XCTAssertEqual(realtime, LiveAIMode.builtIn + LiveAIMode.watchModes.filter { $0.id == "silent" })
    }

    func testAPresetTheModelCannotRunFallsBackToStandard() {
        let video = LiveModeOffer.Engine(model: model("gpt-live-1.2"), gptLiveOffered: true, switches: .none)
        let noVideo = LiveModeOffer.Engine(model: model("gpt-live-1.1"), gptLiveOffered: true, switches: .none)
        XCTAssertEqual(LiveModeOffer.mode(storedID: "silent", engine: video).id, "silent")
        XCTAssertEqual(LiveModeOffer.mode(storedID: "silent", engine: noVideo).id, "standard")
        XCTAssertEqual(LiveModeOffer.mode(storedID: "reading", engine: noVideo).id, "reading")
        XCTAssertEqual(LiveModeOffer.mode(storedID: "gone", engine: video).id, "standard")
    }

    /// GPT-Live's instruction starts with its own lead-in. Every other engine has no watch block,
    /// so there the mode's own prefix has to say what the mode is.
    func testGPTLiveKeepsItsOwnLeadInAndOtherEnginesTheModesPrefix() {
        for mode in LiveAIMode.watchModes {
            let leadIn = LiveWatchPolicy.prefix(of: mode, onLiveEngine: true)
            XCTAssertEqual(leadIn, LiveWatchPolicy.leadIns[mode.id], mode.id)
            XCTAssertTrue(leadIn.hasSuffix("\n\n"), mode.id)
            XCTAssertFalse(leadIn.contains(BlindAssistanceContract.heading), mode.id)
            XCTAssertEqual(LiveWatchPolicy.prefix(of: mode, onLiveEngine: false), mode.promptPrefix, mode.id)
        }
        for mode in LiveAIMode.builtIn {
            XCTAssertEqual(LiveWatchPolicy.prefix(of: mode, onLiveEngine: true), mode.promptPrefix, mode.id)
        }
    }

    func testAQuietWatchSessionGetsAnHour() {
        let ten = LiveIdlePolicy(idleLimit: 600)
        func policy(_ id: String, live: Bool = true, _ configured: LiveIdlePolicy?) -> LiveIdlePolicy? {
            LiveWatchPolicy.idlePolicy(presetID: id, onLiveEngine: live, configured: configured)
        }
        for id in LiveWatchPolicy.watchPresets {
            XCTAssertEqual(policy(id, ten)?.idleLimit, 3600, id)
            XCTAssertEqual(policy(id, ten)?.warningLead, 60, id)
            XCTAssertEqual(policy(id, live: false, ten)?.idleLimit, 600, id)
            XCTAssertNil(policy(id, nil), "the wearer's Off stays off")
        }
        XCTAssertEqual(policy("accessibility", ten)?.idleLimit, 600)
        XCTAssertEqual(policy("silent", ten)?.spokenWarning,
                       "I'll end this session in one minute unless you say something.")
        XCTAssertEqual(ten.spokenWarning, LiveIdlePolicy.warningLine)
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

    // MARK: - From the manager's own instruction

    private let policy = "\n\nPOLICY one.\n\nPOLICY two."

    private func start(_ instruction: String, mode: String = "standard", capabilities: [Composer.Capability] = [],
                       camera: Composer.Camera = .on, maxTokens: Int = Composer.maxInstructionTokens) -> Composer.Start {
        Composer.start(instruction: instruction, modeID: mode, capabilities: capabilities, camera: camera,
                       closingPolicy: policy, maxTokens: maxTokens)
    }

    func testAnInstructionThatFitsIsKeptWithItsPolicyLast() {
        let result = start("BASE.\n\nMORE." + policy)
        XCTAssertTrue(result.text.hasPrefix("BASE.\n\nMORE.\n\n" + Composer.backchannelPolicy))
        XCTAssertTrue(result.text.contains(LiveWatchPolicy.watchBlock("standard")))
        XCTAssertTrue(result.text.hasSuffix(Composer.liveVideoLine + policy))
        XCTAssertEqual(result.overflow, [])
    }

    private func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

    func testAWatchPresetCarriesTheBlindAssistanceContractOnce() throws {
        for id in LiveWatchPolicy.watchPresets {
            let prompts = [start("BASE." + policy, mode: id).text, compose(mode: id, prefix: "PREFIX ").text]
            for text in prompts {
                XCTAssertEqual(count(BlindAssistanceContract.heading, in: text), 1, id)
                XCTAssertTrue(text.hasPrefix(BlindAssistanceContract.presetPrefix), id)
                let note = try XCTUnwrap(text.range(of: BlindAssistanceContract.precedenceNote), id)
                let block = try XCTUnwrap(text.range(of: LiveWatchPolicy.watchBlock(id)), id)
                XCTAssertLessThan(note.upperBound, block.lowerBound, id)
            }
        }
    }

    /// Blind Assistant's instruction arrives with the contract already in it.
    func testTheContractIsNotAddedToAPresetThatHasItOrDoesNotNeedIt() {
        let id = BlindAssistanceContract.presetID
        let blind = BlindAssistanceContract.composeLiveInstruction(
            modePrefix: BlindAssistanceContract.presetPrefix, basePrompt: "BASE.", modeID: id)
        XCTAssertEqual(count(BlindAssistanceContract.heading, in: start(blind + policy, mode: id).text), 1)
        XCTAssertEqual(count(BlindAssistanceContract.heading, in: start(blind + policy, mode: "observation").text), 1)
        XCTAssertEqual(count(BlindAssistanceContract.heading, in: start("BASE." + policy).text), 0)
    }

    func testALongVaultNeverPushesTheContractOut() {
        let vault = (0..<60).map { "Section \($0). " + String(repeating: "word ", count: 60) }
        let result = start(vault.joined(separator: "\n\n") + policy, mode: "observation", maxTokens: 3000)
        XCTAssertLessThanOrEqual(GPTLiveTokens.estimate(result.text), 3000)
        XCTAssertTrue(result.text.hasPrefix(BlindAssistanceContract.presetPrefix))
        XCTAssertTrue(result.text.contains(BlindAssistanceContract.precedenceNote))
        XCTAssertFalse(result.overflow.isEmpty)
        XCTAssertFalse(result.overflow.contains { $0.contains(BlindAssistanceContract.heading) })
    }

    func testTheCameraLineFollowsTheView() {
        XCTAssertTrue(start("B", camera: .off).text.contains(Composer.cameraOffNowLine))
        XCTAssertTrue(start("B", camera: .none).text.contains(Composer.cameraOffLine))
        XCTAssertFalse(start("B", camera: .none).text.contains(Composer.liveVideoLine))
    }

    func testALongVaultOverflowsInOrderAndNeverPushesThePolicyOut() {
        let vault = (0..<60).map { "Section \($0). " + String(repeating: "word ", count: 60) }
        let result = start((["BASE."] + vault).joined(separator: "\n\n") + policy, maxTokens: 3000)
        XCTAssertLessThanOrEqual(GPTLiveTokens.estimate(result.text), 3000)
        XCTAssertTrue(result.text.hasPrefix("BASE."))
        XCTAssertTrue(result.text.hasSuffix(policy))
        XCTAssertFalse(result.overflow.isEmpty)
        let kept = GPTLiveInstructionBudget.paragraphs(result.text).filter { $0.hasPrefix("Section") }
        XCTAssertEqual(kept + result.overflow, vault.map { $0.trimmingCharacters(in: .whitespaces) })
    }

    func testOnlyNewParagraphsAreAdded() {
        XCTAssertEqual(GPTLiveInstructionBudget.added(in: "A\n\nC\n\nB", since: "A\n\nB"), ["C"])
        XCTAssertEqual(GPTLiveInstructionBudget.added(in: "A", since: "A\n\nB"), [])
    }

    func testACapabilityIsTheToolsFirstSentence() {
        let tools: [[String: Any]] = [["name": "weather", "description": "Tells the weather. Needs a place."],
                                      ["name": "timer"], ["description": "nameless"]]
        XCTAssertEqual(Composer.capabilities(from: tools), [Composer.Capability(name: "weather", detail: "Tells the weather."),
                                                            Composer.Capability(name: "timer", detail: "")])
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
