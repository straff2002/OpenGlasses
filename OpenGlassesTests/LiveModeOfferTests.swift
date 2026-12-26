import XCTest
@testable import OpenGlasses

/// Which live modes a live model is offered (Plan OR §7).
final class LiveModeOfferTests: XCTestCase {

    private let shipped = LiveAIMode.builtIn.map(\.id)
    private let watch = WatchMode.allCases.map(\.id)

    private func engine(_ profile: RealtimeProtocolProfile, speaksByItself: Bool = false,
                        canAskSilently: Bool = false) -> LiveModeOffer.Engine {
        LiveModeOffer.Engine(capabilities: profile.capabilities, speaksByItself: speaksByItself,
                             canAskSilently: canAskSilently)
    }

    private func offeredWatchModes(_ engine: LiveModeOffer.Engine) -> [String] {
        LiveModeOffer.modes(engine: engine).map(\.id).filter(watch.contains)
    }

    // MARK: - What an engine can do

    func testNoLiveModelIsOfferedNoWatchMode() {
        XCTAssertEqual(LiveModeOffer.Engine(capabilities: nil, speaksByItself: true, canAskSilently: true), .none)
        XCTAssertEqual(LiveModeOffer.modes(engine: .none), LiveAIMode.builtIn)
    }

    /// A question whose answer may be `NOTHING` must not reach the wearer's ear. Until an engine
    /// has been checked for that against its live service, no phone has it switched on.
    func testNoRouteIsOnForEveryPhoneYet() {
        XCTAssertEqual(WatchEngineRoute.shipped, [])
        XCTAssertEqual(WatchEngineRoute.Switches(on: []), .none)
        for profile in RealtimeProtocolProfile.allCases {
            XCTAssertFalse(LiveModeOffer.asksSilently(profile, switches: .none), profile.rawValue)
        }
    }

    /// Only OpenAI's current protocol has a question that has a wire form here.
    func testOnlyTheCurrentOpenAIProtocolIsAskedAndOnlyWhereSwitchedOn() {
        let on = WatchEngineRoute.Switches(on: [.openAIRealtimeAsk], shipped: [])
        for profile in RealtimeProtocolProfile.allCases {
            XCTAssertEqual(LiveModeOffer.asksSilently(profile, switches: on), profile == .openAIRealtimeV1, profile.rawValue)
        }
        let other = WatchEngineRoute.Switches(on: [.geminiProactiveVideo], shipped: [])
        XCTAssertFalse(LiveModeOffer.asksSilently(.openAIRealtimeV1, switches: other))
    }

    func testAGeminiModelSpeaksByItselfOnlyWithProactiveVideoSwitchedOn() {
        let on = WatchEngineRoute.Switches(on: [.geminiProactiveVideo], shipped: [])
        XCTAssertTrue(LiveModeOffer.geminiSpeaksByItself(model: "gemini-live-1", chosenAtStart: false, switches: on))
        XCTAssertFalse(LiveModeOffer.geminiSpeaksByItself(model: "gemini-live-1", chosenAtStart: false, switches: .none))
        XCTAssertFalse(LiveModeOffer.geminiSpeaksByItself(model: "gemini-3.8-live", chosenAtStart: false, switches: on))
        // The app's own entry picks its model as the session starts, so nothing is promised for it.
        XCTAssertFalse(LiveModeOffer.geminiSpeaksByItself(model: "gemini-live-1", chosenAtStart: true, switches: on))
    }

    func testARouteThatShipsIsOnWithoutASwitch() {
        let shipped = WatchEngineRoute.Switches(on: [], shipped: [.openAIRealtimeAsk])
        XCTAssertTrue(shipped.isOn(.openAIRealtimeAsk))
        XCTAssertFalse(shipped.isOn(.geminiProactiveVideo))
    }

    func testAModelThatSeesButCannotBeAskedIsOfferedSilentAlone() {
        for profile in [RealtimeProtocolProfile.openAIRealtimeV1, .openAIBetaV1, .geminiLiveV1, .qwenOmniV1] {
            XCTAssertEqual(engine(profile), LiveModeOffer.Engine(sees: true, drive: .none), profile.rawValue)
            XCTAssertEqual(offeredWatchModes(engine(profile)), ["silent"], profile.rawValue)
        }
    }

    func testAModelThatCannotSeeIsOfferedNoWatchMode() {
        for profile in [RealtimeProtocolProfile.qwenAudioV1, .doubaoDuplexV3] {
            XCTAssertEqual(offeredWatchModes(engine(profile)), [], profile.rawValue)
            XCTAssertEqual(offeredWatchModes(engine(profile, speaksByItself: true, canAskSilently: true)), [],
                           profile.rawValue)
        }
    }

    func testAModelThatSpeaksByItselfIsOfferedAllFour() {
        let speaking = engine(.openAILiveV1, speaksByItself: true)
        XCTAssertEqual(speaking, LiveModeOffer.Engine(sees: true, drive: .engine))
        XCTAssertEqual(offeredWatchModes(speaking), watch)
    }

    /// What an engine gains with its own check: the three modes that speak unasked.
    func testAModelThatCanBeAskedSilentlyIsOfferedAllFour() {
        for profile in [RealtimeProtocolProfile.openAIRealtimeV1, .openAIBetaV1, .geminiLiveV1] {
            let asked = engine(profile, canAskSilently: true)
            XCTAssertEqual(asked.drive, .asked, profile.rawValue)
            XCTAssertEqual(offeredWatchModes(asked), watch, profile.rawValue)
        }
        // Qwen Omni sees and takes no text turn, so there is nothing to ask it with.
        XCTAssertEqual(offeredWatchModes(engine(.qwenOmniV1, canAskSilently: true)), ["silent"])
    }

    // MARK: - The list

    func testTheShippedModesAreOfferedOnEveryEngineInTheirOrder() {
        for candidate in [LiveModeOffer.Engine.none, .init(sees: true, drive: .none), .init(sees: true, drive: .engine)] {
            XCTAssertEqual(Array(LiveModeOffer.modes(engine: candidate).map(\.id).prefix(shipped.count)), shipped)
            for id in shipped { XCTAssertTrue(LiveModeOffer.offers(id, engine: candidate), id) }
        }
    }

    func testTheWatchModesFollowTheShippedOnesInTheirOwnOrder() {
        let all = LiveModeOffer.modes(engine: .init(sees: true, drive: .engine))
        XCTAssertEqual(all, LiveAIMode.builtIn + LiveAIMode.watchModes)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
    }

    // MARK: - The stored choice

    func testAStoredWatchModeStandsOnlyWhereItIsOffered() {
        let seesOnly = LiveModeOffer.Engine(sees: true, drive: .none)
        let speaks = LiveModeOffer.Engine(sees: true, drive: .engine)
        XCTAssertEqual(LiveModeOffer.mode(storedID: "observation", engine: speaks).id, "observation")
        XCTAssertEqual(LiveModeOffer.mode(storedID: "observation", engine: seesOnly).id, "standard")
        XCTAssertEqual(LiveModeOffer.mode(storedID: "silent", engine: seesOnly).id, "silent")
        XCTAssertEqual(LiveModeOffer.mode(storedID: "silent", engine: .none).id, "standard")
    }

    func testAStoredShippedModeStandsOnAnyEngine() {
        XCTAssertEqual(LiveModeOffer.mode(storedID: "reading", engine: .none).id, "reading")
        XCTAssertEqual(LiveModeOffer.mode(storedID: LiveAIMode.interpreterID, engine: .none).id, LiveAIMode.interpreterID)
    }

    func testAnIdThisBuildDoesNotHaveIsStandard() {
        XCTAssertEqual(LiveModeOffer.mode(storedID: "gone", engine: .init(sees: true, drive: .engine)).id, "standard")
    }

    /// The mode a session resolves is the list's own entry, prefix and all.
    func testTheResolvedWatchModeIsTheOneListEntry() {
        let speaks = LiveModeOffer.Engine(sees: true, drive: .engine)
        for mode in LiveAIMode.watchModes {
            XCTAssertEqual(LiveModeOffer.mode(storedID: mode.id, engine: speaks), mode)
        }
    }

    // MARK: - Starting

    func testTheStartCallReadsTheSameEngine() {
        let seesOnly = LiveModeOffer.Engine(sees: true, drive: .none)
        let session = LiveModeStart.Session(engine: seesOnly, cameraAvailable: true)
        XCTAssertEqual(session, LiveModeStart.Session(modelSees: true, cameraAvailable: true, drive: .none))
        for mode in LiveAIMode.watchModes {
            let starts = LiveModeStart.decide(modeID: mode.id, session: session) == .start(mode)
            XCTAssertEqual(starts, LiveModeOffer.offers(mode.id, engine: seesOnly), mode.id)
        }
    }
}
