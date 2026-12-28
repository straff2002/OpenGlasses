import XCTest
@testable import OpenGlasses

/// Plan OD P0: the capture button's map and its storage, the press policy, the support report's
/// lines, and the one-turn "talk about what I see" flag with what that turn asks and says. Every
/// build; nothing here touches the SDK.
@MainActor
final class CaptureButtonTests: XCTestCase {

    private func defaults() -> UserDefaults {
        let name = "CaptureButtonTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    // MARK: - The map (decision 3)

    func testAPressTalksAndADoublePressTalksAboutWhatTheWearerSees() {
        XCTAssertEqual(CaptureButtonMap.defaults.shortPress, .startTalking)
        XCTAssertEqual(CaptureButtonMap.defaults.doublePress, .talkAboutView)
        XCTAssertEqual(CaptureButtonMap.defaults.action(for: .shortPress), .startTalking)
        XCTAssertEqual(CaptureButtonMap.defaults.action(for: .doublePress), .talkAboutView)
    }

    func testHoldIsNeverMapped() {
        XCTAssertEqual(CaptureButtonGesture.allCases, [.shortPress, .doublePress])
        XCTAssertNil(CaptureButtonPolicy.gesture(for: GlassesInput(kind: .capture(.hold), origin: .captureButton)))
    }

    func testAMissingKeyIsThatPresssDefault() {
        XCTAssertEqual(CaptureButtonMapStore(defaults: defaults()).load(), .defaults)
    }

    func testTheMapRoundTripsEachPressOnItsOwnKey() {
        let defaults = defaults()
        let store = CaptureButtonMapStore(defaults: defaults)
        var map = CaptureButtonMap.defaults
        map.set(.talkAboutView, for: .shortPress)
        map.set(.quickAction("qa-1"), for: .doublePress)
        store.save(map)
        XCTAssertEqual(store.load(), map)
        XCTAssertEqual(defaults.string(forKey: "captureButton.shortPress"), "talkAboutView")
        XCTAssertEqual(defaults.string(forKey: "captureButton.doublePress"), "quickAction:qa-1")
        XCTAssertNil(defaults.object(forKey: "captureButton.hold"), "a hold has no key: it is never mapped")
        // Separate from the temple taps' keys.
        XCTAssertNotEqual(CaptureButtonMapStore.key(for: .shortPress), TempleGestureMapStore.key(for: .one))
    }

    func testAnUnreadableValueIsNothingNotSomeOtherAction() {
        let defaults = defaults()
        defaults.set("fromANewerBuild", forKey: CaptureButtonMapStore.key(for: .doublePress))
        let map = CaptureButtonMapStore(defaults: defaults).load()
        XCTAssertEqual(map.doublePress, .nothing)
        XCTAssertEqual(map.shortPress, .startTalking)
    }

    // MARK: - The policy

    func testOnlyShortAndDoublePressesOfTheCaptureButtonAreGestures() {
        XCTAssertEqual(CaptureButtonPolicy.gesture(for: GlassesInput(kind: .capture(.shortPress), origin: .captureButton)),
                       .shortPress)
        XCTAssertEqual(CaptureButtonPolicy.gesture(for: GlassesInput(kind: .capture(.doublePress), origin: .captureButton)),
                       .doublePress)
        // Another source sending a capture kind, or the button sending anything else, is nothing.
        XCTAssertNil(CaptureButtonPolicy.gesture(for: GlassesInput(kind: .capture(.shortPress), origin: .neuralBand)))
        XCTAssertNil(CaptureButtonPolicy.gesture(for: GlassesInput(kind: .capture(.shortPress), origin: .unknown)))
        for kind: GlassesInputKind in [.select, .back, .actionButton, .nav(.left), .drag(.down), .unknown] {
            XCTAssertNil(CaptureButtonPolicy.gesture(for: GlassesInput(kind: kind, origin: .captureButton)), "\(kind)")
        }
        XCTAssertEqual(CaptureButtonPolicy.origins, [.captureButton])
        XCTAssertFalse(CaptureButtonPolicy.consumesBack)
    }

    // MARK: - The report (decision 8)

    func testABuildWithoutTheFeatureSaysSoInOneLine() {
        XCTAssertEqual(CaptureButtonLedger.lines(for: .init()), ["Capture button: not in this build"])
    }

    func testTheReportSaysTheVerdictTheChannelTheMapAndEachPress() {
        let clock = Date(timeIntervalSince1970: 3_600)
        let ledger = CaptureButtonLedger(now: { clock })
        ledger.noteChannel(.listening)
        ledger.notePress(.shortPress, action: .startTalking, outcome: .run(.startListening))
        ledger.notePress(.doublePress, action: .talkAboutView, outcome: .ignored(.noGlassesCamera))
        ledger.notePress(.doublePress, action: .quickAction("secret-id"), outcome: .run(.quickAction("secret-id")))
        ledger.noteHold()
        let lines = CaptureButtonLedger.lines(for: ledger.snapshot(verdict: .runs), map: .defaults,
                                              timeZone: TimeZone(identifier: "UTC"))
        XCTAssertEqual(lines, [
            "Capture button: runs · channel listening · press startTalking, double talkAboutView · 3 presses, 1 hold left to Meta",
            "Capture button presses: 01:00:00 shortPress startTalking → startListening, "
                + "01:00:00 doublePress talkAboutView → ignored.noGlassesCamera, "
                + "01:00:00 doublePress quickAction → quickAction",
        ])
        XCTAssertFalse(lines.joined().contains("secret-id"), "a Quick Action's id is never in the report")
    }

    func testAFailureKeepsItsCaseAndOnlyTheLastFewPressesAreKept() {
        let ledger = CaptureButtonLedger()
        ledger.noteChannel(.failed(.permissionDenied))
        for _ in 0..<(CaptureButtonLedger.pressCapacity + 3) {
            ledger.notePress(.shortPress, action: .startTalking, outcome: .ignored(.busy))
        }
        let record = ledger.snapshot(verdict: .runs)
        XCTAssertEqual(record.presses.count, CaptureButtonLedger.pressCapacity)
        XCTAssertEqual(record.totalPresses, CaptureButtonLedger.pressCapacity + 3)
        let first = CaptureButtonLedger.lines(for: record, map: .defaults)[0]
        XCTAssertTrue(first.contains("channel failed (permissionDenied)"), first)
        XCTAssertTrue(first.hasSuffix("8 presses"), first)
        XCTAssertEqual(CaptureButtonLedger.ChannelState.ended(.inputsEnded).reportToken, "ended (inputsEnded)")
        XCTAssertEqual(CaptureButtonLedger.ChannelState.heldBehind.reportToken, "heldBehind")
        XCTAssertTrue(CaptureButtonLedger.lines(for: ledger.snapshot(verdict: .switchedOff), map: .defaults)[0]
            .hasPrefix("Capture button: switchedOff"))
    }

    func testTheReportSaysHowOftenTheSessionPausedAndWhatTheLastOneCameTo() {
        let ledger = CaptureButtonLedger()
        XCTAssertFalse(CaptureButtonLedger.lines(for: ledger.snapshot(verdict: .runs), map: .defaults)[0]
            .contains("paused"), "nothing to say until it happens")
        ledger.noteSessionPause()
        ledger.noteTap(.resolved(.run(.musicPlayPause)))
        XCTAssertTrue(CaptureButtonLedger.lines(for: ledger.snapshot(verdict: .runs), map: .defaults)[0]
            .hasSuffix(" · session paused 1 time, last musicPlayPause"))
        ledger.noteSessionPause()
        ledger.noteTap(.left(.notWorn))
        XCTAssertTrue(CaptureButtonLedger.lines(for: ledger.snapshot(verdict: .runs), map: .defaults)[0]
            .hasSuffix(" · session paused 2 times, last left.notWorn"))
    }

    // MARK: - A touchpad tap while the channel's session is open

    func testAPauseOfASessionOnlyTheButtonUsesIsTheWearersTap() {
        for worn in [true, nil] as [Bool?] {
            let decision = SessionTapPolicy.decide(.init(worn: worn))
            XCTAssertEqual(decision, .answerTap)
            XCTAssertTrue(decision.resumesSession, "or the button stays silent until the next tap")
        }
    }

    func testAPauseThatIsNotATapForTheAppDoesNothingAndIsLeftPaused() {
        let shared = SessionTapPolicy.decide(.init(sessionShared: true, worn: true))
        XCTAssertEqual(shared, .leave(.sessionShared), "the camera or the lens is on it: their pause")
        let off = SessionTapPolicy.decide(.init(worn: false))
        XCTAssertEqual(off, .leave(.notWorn), "taking the glasses off never starts music")
        let back = SessionTapPolicy.decide(.init(stillPaused: false, worn: true))
        XCTAssertEqual(back, .leave(.resumedAlready))
        for decision in [shared, off, back] { XCTAssertFalse(decision.resumesSession) }
    }

    /// Avenkin can't pause a podcast app, and toggling music would play over it.
    func testATapOverAnotherAppsAudioStartsNothingButKeepsTheButtonListening() {
        let decision = SessionTapPolicy.decide(.init(worn: true, otherAppPlaying: true))
        XCTAssertEqual(decision, .leave(.otherAppPlaying))
        XCTAssertTrue(decision.resumesSession)
    }

    func testTheTapIsPlayPauseUnlessTheTempleTapsHoldIt() {
        let map = TempleGestureMap(one: .hangUp, two: .nothing, three: .nothing)
        XCTAssertEqual(SessionTapPolicy.action(templeTapsHeld: false, map: map), .musicPlayPause)
        XCTAssertEqual(SessionTapPolicy.action(templeTapsHeld: true, map: map), .hangUp)
    }

    // MARK: - The one-turn flag and the turn (decision 4)

    func testTheFlagIsTakenByOneTurnOnly() {
        var flag = TalkAboutViewFlag()
        XCTAssertFalse(flag.take(), "nothing armed: an ordinary turn")
        flag.arm()
        XCTAssertTrue(flag.isArmed)
        XCTAssertTrue(flag.take(), "the turn the action asked for")
        XCTAssertFalse(flag.take(), "the next turn is ordinary again")
        flag.arm()
        flag.clear()
        XCTAssertFalse(flag.take(), "the conversation ended before a question: nothing carries over")
    }

    func testTheWearersOwnWordsAreThePrompt() {
        XCTAssertEqual(TalkAboutViewTurn.prompt(for: "  what model is this unit? \n"), "what model is this unit?")
        XCTAssertEqual(TalkAboutViewTurn.prompt(for: "   "), TalkAboutViewTurn.describePrompt)
    }

    func testAnAnswerWithoutThePictureSaysSo() {
        XCTAssertEqual(TalkAboutViewTurn.reply("It is a compressor.", stillTaken: true), "It is a compressor.")
        let without = TalkAboutViewTurn.reply("I can't tell without seeing it.", stillTaken: false)
        XCTAssertTrue(without.hasPrefix(TalkAboutViewTurn.noPictureNotice), without)
        XCTAssertTrue(without.hasSuffix("I can't tell without seeing it."), without)
        XCTAssertFalse(TalkAboutViewTurn.noPictureNotice.isEmpty)
    }

    // MARK: - The camera starts with the press (P4)

    func testAPreparedCameraIsUsedAndAFailedStartIsTriedAgain() {
        XCTAssertEqual(CapturePreparationPolicy.next(after: nil), .takePhoto)
        XCTAssertEqual(CapturePreparationPolicy.next(after: CameraError.streamNotReady), .bringUp)
        XCTAssertEqual(CapturePreparationPolicy.next(after: CameraError.permissionNotRequested), .bringUp,
                       "the preparation may not ask for the permission; the photo may")
        XCTAssertEqual(CapturePreparationPolicy.next(after: CancellationError()), .bringUp)
        XCTAssertEqual(CapturePreparationPolicy.next(after: CameraError.incompatible("Update the app.")), .fail,
                       "the glasses refused this build, and a second try asks them the same question")
    }

    func testAnUnusedCameraIsPutAwayUnlessSomethingElseWantsIt() {
        XCTAssertTrue(CapturePreparationPolicy.putsAway(streamWanted: false, photosUnderWay: 0))
        XCTAssertFalse(CapturePreparationPolicy.putsAway(streamWanted: true, photosUnderWay: 0))
        XCTAssertFalse(CapturePreparationPolicy.putsAway(streamWanted: false, photosUnderWay: 1))
    }

    @MainActor
    func testThePressStartsTheGlassesCameraAndTakesNoPhoto() async throws {
        let backend = MockCameraBackend()
        let phone = MockPhoneCamera()
        let camera = CameraService(backend: backend, phoneCamera: phone)

        camera.prepareForGlassesPhoto()
        XCTAssertEqual(backend.prepareCount, 1)
        XCTAssertEqual(backend.captureCount, 0)
        XCTAssertEqual(phone.captureCount, 0)

        _ = try await camera.capturePhoto(allowPhoneFallback: false)
        XCTAssertEqual(backend.captureCount, 1, "the photo is taken when it is asked for")

        camera.endGlassesPhotoPreparation()
        XCTAssertEqual(backend.endPreparationCount, 1)
    }

    @MainActor
    func testAPressWithNoGlassesCameraStartsNothing() {
        let away = MockCameraBackend()
        let camera = CameraService(backend: away, phoneCamera: MockPhoneCamera())
        camera.isGlassesLinkUp = { false }
        camera.prepareForGlassesPhoto()
        XCTAssertEqual(away.prepareCount, 0, "registered, but not connected")

        let refused = MockCameraBackend()
        let refusedCamera = CameraService(backend: refused, phoneCamera: MockPhoneCamera())
        refused.events.send(.sdkRefused)
        refusedCamera.prepareForGlassesPhoto()
        XCTAssertEqual(refused.prepareCount, 0, "the glasses refused this build")
    }
}
