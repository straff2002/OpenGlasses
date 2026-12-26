import XCTest
@testable import OpenGlasses

/// The Captions button and its spoken phrases: what a press does, why a start is refused, and that
/// the microphone and the screen are held only while captions run.
@MainActor
final class CaptionsControlTests: XCTestCase {

    private final class Phone {
        var running = false
        var suspended = false
        var held = false
        var featureOn = true
        var muted = false
        var liveSession = false
        var permissions = (microphone: true, speech: true)
        var engine = false
        var listenerWanted = false
        var engineFails = false
        var recognizerAvailable = true
        var awake = false
        var engineStarts = 0
        var notices: [String] = []
        var whilePermissionsAreAsked: () -> Void = {}
        var controller: CaptionsController!

        @MainActor init() {
            controller = CaptionsController(.init(
                isRunning: { [unowned self] in running },
                isTranscribing: { [unowned self] in running && !suspended },
                start: { [unowned self] in
                    guard recognizerAvailable else { return }
                    running = true
                    controller.transcribingChanged(true)
                },
                stop: { [unowned self] in
                    running = false
                    controller.transcribingChanged(false)
                },
                heldBySession: { [unowned self] in held },
                featureOn: { [unowned self] in featureOn },
                micMuted: { [unowned self] in muted },
                liveSessionOwnsMic: { [unowned self] in liveSession },
                requestPermissions: { [unowned self] in
                    whilePermissionsAreAsked()
                    return permissions
                },
                engineRunning: { [unowned self] in engine },
                listenerWanted: { [unowned self] in listenerWanted },
                ensureEngine: { [unowned self] in
                    if engineFails { throw CancellationError() }
                    if !engine { engineStarts += 1 }
                    engine = true
                },
                releaseEngineIfUnneeded: { [unowned self] in
                    if !(running && !suspended), !listenerWanted { engine = false }
                },
                keepScreenAwake: { [unowned self] in awake = $0 },
                notify: { [unowned self] in notices.append($0) }))
        }
    }

    // MARK: - The button

    func testAPressTurnsCaptionsOnAndAnotherTurnsThemOff() async {
        let phone = Phone()
        let started = await phone.controller.toggle()
        XCTAssertEqual(started, .started)
        XCTAssertTrue(phone.running)
        XCTAssertTrue(phone.engine, "push-to-talk holds no microphone, so captions open it")
        XCTAssertTrue(phone.awake, "a locked phone suspends captions")

        let pressedAgain = await phone.controller.toggle()
        XCTAssertEqual(pressedAgain, .stopped)
        XCTAssertFalse(phone.running)
        XCTAssertFalse(phone.engine, "the microphone is not left open")
        XCTAssertFalse(phone.awake)
        XCTAssertTrue(phone.notices.isEmpty)
    }

    func testTheListenersEngineIsLeftRunning() async {
        let phone = Phone()
        phone.listenerWanted = true
        phone.engine = true
        await phone.controller.toggle()
        XCTAssertEqual(phone.engineStarts, 0)
        await phone.controller.toggle()
        XCTAssertTrue(phone.engine)
    }

    func testCaptionsASessionIsReadingAreNotTakenAway() async {
        let phone = Phone()
        phone.running = true
        phone.held = true
        let press = await phone.controller.toggle()
        XCTAssertTrue(phone.running)
        XCTAssertEqual(press, .explained(CaptionsCopy.heldBySession))
    }

    // MARK: - Refusals

    func testEveryRefusalSaysSoAndLeavesNothingRunning() async {
        let cases: [(CaptionsRefusal, (Phone) -> Void)] = [
            (.switchedOff, { $0.featureOn = false }),
            (.liveSession, { $0.liveSession = true }),
            (.muted, { $0.muted = true }),
            (.microphoneDenied, { $0.permissions = (false, true) }),
            (.speechDenied, { $0.permissions = (true, false) }),
            (.unavailable, { $0.engineFails = true }),
            (.unavailable, { $0.recognizerAvailable = false }),
        ]
        for (refusal, arrange) in cases {
            let phone = Phone()
            arrange(phone)
            let press = await phone.controller.toggle()
            XCTAssertEqual(press, .explained(refusal.message), "the button itself says why")
            XCTAssertFalse(phone.running, "\(refusal)")
            XCTAssertFalse(phone.engine, "\(refusal)")
            XCTAssertFalse(phone.awake, "\(refusal)")
            XCTAssertFalse(phone.controller.startedByWearer, "\(refusal)")
        }
    }

    func testAMuteWhileThePermissionSheetIsUpIsRespected() async {
        let phone = Phone()
        phone.whilePermissionsAreAsked = { [unowned phone] in phone.muted = true }
        let refusal = await phone.controller.start()
        XCTAssertEqual(refusal, .muted)
        XCTAssertEqual(phone.engineStarts, 0)
    }

    // MARK: - While captions run

    func testAnEngineClosedUnderCaptionsComesBack() async {
        let phone = Phone()
        await phone.controller.toggle()
        phone.engine = false
        await phone.controller.check()
        XCTAssertTrue(phone.engine)
    }

    func testAMutedMicrophoneStaysClosedUntilUnmuted() async {
        let phone = Phone()
        await phone.controller.toggle()
        phone.muted = true
        phone.engine = false
        await phone.controller.check()
        XCTAssertFalse(phone.engine)
        phone.muted = false
        await phone.controller.check()
        XCTAssertTrue(phone.engine)
    }

    func testALiveSessionTakingTheMicrophoneEndsTheWearersCaptions() async {
        let phone = Phone()
        await phone.controller.toggle()
        phone.liveSession = true
        for _ in 0..<CaptionsController.liveSessionChecks { await phone.controller.check() }
        XCTAssertFalse(phone.running)
        XCTAssertEqual(phone.notices, [CaptionsCopy.endedByLiveSession])
    }

    func testLeavingTheAppLetsTheMicrophoneAndTheScreenGoAndComingBackTakesThem() async {
        let phone = Phone()
        await phone.controller.toggle()
        phone.suspended = true
        phone.controller.transcribingChanged(false)
        XCTAssertFalse(phone.engine)
        XCTAssertFalse(phone.awake)
        XCTAssertTrue(phone.controller.startedByWearer, "suspended, not stopped")

        phone.suspended = false
        phone.controller.transcribingChanged(true)
        await phone.controller.check()
        XCTAssertTrue(phone.engine)
        XCTAssertTrue(phone.awake)
        await phone.controller.toggle()
    }

    func testCaptionsASessionStartedDoNotHoldTheScreenAwake() async {
        let phone = Phone()
        phone.running = true
        phone.controller.transcribingChanged(true)
        XCTAssertFalse(phone.awake)
        await phone.controller.check()
        XCTAssertTrue(phone.engine, "a session's captions need the microphone in push-to-talk too")
        phone.running = false
        phone.controller.transcribingChanged(false)
    }

    func testTheEngineIsNotRestartedWhileTheListenerOwnsIt() {
        func restart(transcribing: Bool = true, running: Bool = false, listener: Bool = false,
                     muted: Bool = false, live: Bool = false) -> Bool {
            CaptionsControlPolicy.shouldRestartEngine(transcribing: transcribing, engineRunning: running,
                                                      listenerWanted: listener, micMuted: muted,
                                                      liveSessionOwnsMic: live)
        }
        XCTAssertTrue(restart())
        XCTAssertFalse(restart(transcribing: false))
        XCTAssertFalse(restart(running: true))
        XCTAssertFalse(restart(listener: true))
        XCTAssertFalse(restart(muted: true))
        XCTAssertFalse(restart(live: true))
    }

    // MARK: - The spoken phrases

    func testThePhrases() {
        for phrase in ["Start captions", "okay, turn on captions please.", "captions on"] {
            XCTAssertEqual(CaptionsVoiceCommand.parse(phrase), .start, phrase)
        }
        XCTAssertEqual(CaptionsVoiceCommand.parse("Captions off."), .stop)
        for phrase in ["how do I turn on captions", "write captions for this photo", "stop"] {
            XCTAssertNil(CaptionsVoiceCommand.parse(phrase), phrase)
        }
        for group in [CommandPhrases.Group.captionsStart, .captionsStop] {
            for phrase in CommandPhrases.shipped.rows["en"]?.groups[group]?.phrases ?? [] {
                XCTAssertNil(LiveHintsVoiceCommand.parse(phrase), phrase)
            }
        }
    }

    // MARK: - The button's place

    func testTheButtonIsAlwaysThereAndSitsWithTheFirstControls() throws {
        let closed = HomeGridTilePresence(canType: false, assistiveAvailable: false, connected: false)
        XCTAssertTrue(closed.isPresent(.captions))
        let index = try XCTUnwrap(DockLayout.canonical.firstIndex(of: .captions))
        XCTAssertLessThan(index, 6, "within the first two rows of three")
    }
}
