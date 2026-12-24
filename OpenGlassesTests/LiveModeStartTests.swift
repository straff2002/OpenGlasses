import XCTest
@testable import OpenGlasses

/// Starting a live mode by its id, and the rules a watch session runs under (Plan OR P1).
final class LiveModeStartTests: XCTestCase {

    private typealias Session = LiveModeStart.Session

    private let asking = Session(modelSees: true, cameraAvailable: true, drive: .asked)
    private let seeingOnly = Session(modelSees: true, cameraAvailable: true, drive: .none)
    private let blind = Session(modelSees: false, cameraAvailable: true, drive: .none)
    private let noCamera = Session(modelSees: true, cameraAvailable: false, drive: .asked)

    private func mode(_ id: String) -> LiveAIMode {
        LiveModeStart.allModes.first { $0.id == id }!
    }

    // MARK: - The decision

    func testAnOrdinaryModeAlwaysStarts() {
        for session in [asking, seeingOnly, blind, noCamera] {
            XCTAssertEqual(LiveModeStart.decide(modeID: "standard", session: session), .start(mode("standard")))
            XCTAssertEqual(LiveModeStart.decide(modeID: "museum", session: session), .start(mode("museum")))
        }
    }

    func testEveryWatchModeStartsWhereItCanBeDriven() {
        for watch in WatchMode.allCases {
            XCTAssertEqual(LiveModeStart.decide(modeID: watch.id, session: asking), .start(watch.liveMode))
        }
        let byItself = Session(modelSees: true, cameraAvailable: true, drive: .engine)
        for watch in WatchMode.allCases {
            XCTAssertEqual(LiveModeStart.decide(modeID: watch.id, session: byItself), .start(watch.liveMode))
        }
    }

    func testOnlySilentStartsWhereTheModelCannotBeAsked() {
        XCTAssertEqual(LiveModeStart.decide(modeID: "silent", session: seeingOnly), .start(WatchMode.silent.liveMode))
        for watch in [WatchMode.observation, .audioDescription, .findSomething] {
            XCTAssertEqual(LiveModeStart.decide(modeID: watch.id, session: seeingOnly),
                           .refused(.cantSpeakUnasked(watch.name)))
        }
    }

    func testNoWatchModeStartsOnAModelThatCannotSee() {
        for watch in WatchMode.allCases {
            XCTAssertEqual(LiveModeStart.decide(modeID: watch.id, session: blind), .refused(.modelCantSee(watch.name)))
        }
    }

    func testNoWatchModeStartsWithoutACamera() {
        for watch in WatchMode.allCases {
            XCTAssertEqual(LiveModeStart.decide(modeID: watch.id, session: noCamera), .refused(.noCamera(watch.name)))
        }
    }

    func testAnUnknownModeIsRefused() {
        XCTAssertEqual(LiveModeStart.decide(modeID: "telepathy", session: asking), .refused(.unknownMode))
    }

    func testEveryRefusalNamesTheModeAndIsWorthSaying() {
        let refusals: [LiveModeStart.Refusal] = [.modelCantSee("Observation"), .noCamera("Observation"),
                                                 .cantSpeakUnasked("Observation")]
        for refusal in refusals {
            XCTAssertTrue(refusal.spoken.contains("Observation"), refusal.spoken)
        }
        XCTAssertFalse(LiveModeStart.Refusal.unknownMode.spoken.isEmpty)
        XCTAssertEqual(Set(refusals.map(\.spoken)).count, refusals.count, "each reason is its own sentence")
    }

    func testModeIdsAreUniqueAcrossBothLists() {
        let ids = LiveModeStart.allModes.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    // MARK: - A stored choice

    func testAStoredModeThatStillStartsIsKeptWithoutANotice() {
        let kept = LiveModeStart.resolved(storedID: "observation", session: asking)
        XCTAssertEqual(kept.mode, WatchMode.observation.liveMode)
        XCTAssertNil(kept.notice)
    }

    func testAStoredModeThatCannotStartFallsBackToStandardAndSaysWhy() {
        let fallen = LiveModeStart.resolved(storedID: "observation", session: seeingOnly)
        XCTAssertEqual(fallen.mode.id, "standard")
        XCTAssertEqual(fallen.notice, LiveModeStart.Refusal.cantSpeakUnasked("Observation").spoken)
    }

    func testAStoredIdThisBuildDoesNotHaveFallsBackWithoutANotice() {
        let fallen = LiveModeStart.resolved(storedID: "telepathy", session: asking)
        XCTAssertEqual(fallen.mode.id, "standard")
        XCTAssertNil(fallen.notice)
    }

    // MARK: - The one call

    @MainActor
    func testStartingKeepsTheChoiceBringsTheSessionUpAndSaysTheName() async {
        var steps: [String] = []
        let started = await LiveModeStart.perform(
            modeID: "findSomething", session: asking,
            store: { steps.append("store \($0)") },
            restart: { steps.append("restart") },
            say: { steps.append("say \($0)") })
        XCTAssertTrue(started)
        XCTAssertEqual(steps, ["store findSomething", "restart", "say Find Something"])
    }

    @MainActor
    func testARefusalIsSaidAndNothingElseHappens() async {
        var steps: [String] = []
        let started = await LiveModeStart.perform(
            modeID: "observation", session: blind,
            store: { steps.append("store \($0)") },
            restart: { steps.append("restart") },
            say: { steps.append("say \($0)") })
        XCTAssertFalse(started)
        XCTAssertEqual(steps, ["say \(LiveModeStart.Refusal.modelCantSee("Observation").spoken)"])
    }

    @MainActor
    func testBackToNormalIsTheSameCallWithStandard() async {
        var steps: [String] = []
        let started = await LiveModeStart.perform(
            modeID: "standard", session: blind,
            store: { steps.append("store \($0)") },
            restart: { steps.append("restart") },
            say: { steps.append("say \($0)") })
        XCTAssertTrue(started)
        XCTAssertEqual(steps, ["store standard", "restart", "say Standard"])
    }

    // MARK: - The drive a session really has

    func testAskingNeedsASilentWayToAsk() {
        let seesAndTakesText = RealtimeProtocolProfile.geminiLiveV1.capabilities
        XCTAssertEqual(WatchDrive.drive(for: seesAndTakesText), .asked)
        XCTAssertEqual(WatchDrive.session(capabilities: seesAndTakesText, canAskSilently: false), .none)
        XCTAssertEqual(WatchDrive.session(capabilities: seesAndTakesText, canAskSilently: true), .asked)
    }

    func testAnEngineThatSpeaksByItselfNeedsNoWayToAsk() {
        let capabilities = RealtimeProtocolProfile.geminiLiveV1.capabilities
        XCTAssertEqual(WatchDrive.session(capabilities: capabilities, canAskSilently: false, speaksByItself: true), .engine)
    }

    func testAModelThatCannotSeeHasNoDriveHoweverItIsAsked() {
        let capabilities = RealtimeProtocolProfile.qwenAudioV1.capabilities
        XCTAssertEqual(WatchDrive.session(capabilities: capabilities, canAskSilently: true, speaksByItself: true), .none)
    }

    // MARK: - How long a quiet watch session may run

    func testAWatchSessionRunsAnHourWithoutTheWearerDoingAnything() {
        XCTAssertEqual(WatchIdleRule.policy(configured: LiveIdlePolicy(idleLimit: 600))?.idleLimit, 3600)
    }

    func testALongerLimitOfTheWearersIsKept() {
        XCTAssertEqual(WatchIdleRule.policy(configured: LiveIdlePolicy(idleLimit: 7200))?.idleLimit, 7200)
    }

    func testALimitTurnedOffStaysOff() {
        XCTAssertNil(WatchIdleRule.policy(configured: nil))
    }

    // MARK: - The reply check

    func testAWatchModesAnswersAreCheckedAsBlindAssistantsAre() {
        for watch in WatchMode.allCases {
            XCTAssertEqual(WatchMode.replyCheckModeID(for: watch.id), BlindAssistanceContract.presetID)
        }
    }

    func testEveryOtherModeIsCheckedUnderItsOwnId() {
        for mode in LiveAIMode.builtIn {
            XCTAssertEqual(WatchMode.replyCheckModeID(for: mode.id), mode.id)
        }
    }
}
