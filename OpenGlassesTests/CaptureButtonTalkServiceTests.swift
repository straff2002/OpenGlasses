#if DAT_EXPERIMENTAL
import XCTest
@testable import OpenGlasses

/// The capture button's channel (Plan OD P1), with a fake channel behind `InputsSource` and a fake
/// app behind `TempleActionPerforming`. Compiled only in a flagged project. Never touches
/// `Wearables.shared`.
@MainActor
final class CaptureButtonTalkServiceTests: XCTestCase {

    @MainActor
    private final class FakeChannel: InputsChannel {
        let handlers: InputsChannelHandlers
        var stopCount = 0
        var resumeCount = 0
        var state: InputsProbeState
        init(handlers: InputsChannelHandlers, state: InputsProbeState) {
            self.handlers = handlers
            self.state = state
        }
        func stop() { stopCount += 1 }
        func resumeSession() { resumeCount += 1 }
    }

    @MainActor
    private final class FakeSource: InputsSource {
        var opened: [(deviceId: String, channel: FakeChannel)] = []
        var failure: InputsProbeFailure?
        var holds = false
        var hold: CheckedContinuation<Void, Never>?

        func open(deviceId: String, handlers: InputsChannelHandlers) async throws -> InputsChannel {
            if holds { await withCheckedContinuation { hold = $0 } }
            if let failure { throw failure }
            let channel = FakeChannel(handlers: handlers, state: .active)
            opened.append((deviceId, channel))
            return channel
        }

        var last: FakeChannel? { opened.last?.channel }
    }

    @MainActor
    private final class FakeApp: TempleActionPerforming {
        var context = TempleContext(activity: .standby, glassesCameraReady: true)
        var effects: [TempleEffect] = []
        var earcons: [TempleEarcon] = []
        var lines: [String] = []

        func templeContext() -> TempleContext { context }
        func performTempleEffect(_ effect: TempleEffect) async { effects.append(effect) }
        func playTempleEarcon(_ earcon: TempleEarcon) { earcons.append(earcon) }
        func announceTempleLine(_ line: String) async { lines.append(line) }
    }

    private var source = FakeSource()
    private var app = FakeApp()
    private var ledger = CaptureButtonLedger()
    private var enabled = true
    private var map = CaptureButtonMap.defaults
    private var shared = false
    private var worn: Bool? = true
    private var otherAppPlaying = false
    private var tapAction = TempleAction.musicPlayPause

    private func service() -> CaptureButtonTalkService {
        let service = CaptureButtonTalkService(source: source, isEnabled: { [unowned self] in self.enabled },
                                               loadMap: { [unowned self] in self.map }, ledger: ledger,
                                               sessionShared: { [unowned self] in self.shared },
                                               worn: { [unowned self] in self.worn },
                                               otherAppPlaying: { [unowned self] in self.otherAppPlaying },
                                               tapAction: { [unowned self] in self.tapAction },
                                               sleep: { _ in await Task.yield() })
        service.performer = app
        return service
    }

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    private static let shortPress = GlassesInput(kind: .capture(.shortPress), origin: .captureButton)
    private static let doublePress = GlassesInput(kind: .capture(.doublePress), origin: .captureButton)

    func testTheSDKConfigurationIsTheCaptureButtonAloneWithBackLeftToMeta() {
        XCTAssertEqual(CaptureButtonConfiguration.origins, CaptureButtonPolicy.origins)
        XCTAssertEqual(CaptureButtonConfiguration.origins, [.captureButton])
        XCTAssertFalse(CaptureButtonConfiguration.consumesBack)
        XCTAssertEqual(InputsPurpose.captureButton.configuration.sources, CaptureButtonConfiguration.sdk.sources)
        // The probe's and the page view's are unchanged: neither names the capture button.
        XCTAssertFalse(InputsProbeConfiguration.origins.contains(.captureButton))
        XCTAssertFalse(LensBandNavConfiguration.originsWithDrag.contains(.captureButton))
    }

    func testItOpensOnlyWhenConnectedAndSwitchedOn() async {
        enabled = false
        let button = service()
        button.update(connectedDeviceIds: ["pair-1"])
        await settle()
        XCTAssertTrue(source.opened.isEmpty, "switched off (the default): nothing opened")
        enabled = true
        button.refresh()
        await settle()
        XCTAssertEqual(source.opened.map(\.deviceId), ["pair-1"])
        XCTAssertEqual(ledger.record.channel, .listening)
        enabled = false
        button.refresh()
        XCTAssertFalse(button.isListening)
        XCTAssertEqual(source.last?.stopCount, 1)
        XCTAssertEqual(ledger.record.channel, .idle)
        enabled = true
        button.refresh()
        await settle()
        button.update(connectedDeviceIds: [])
        XCTAssertFalse(button.isListening, "the link went: closed")
        XCTAssertEqual(source.opened.count, 2)
    }

    /// The switch's answer can be slow at launch, so it isn't asked for until a pair is connected.
    func testTheSwitchIsNotReadWithNoPairConnected() async {
        var reads = 0
        let button = CaptureButtonTalkService(source: source, isEnabled: { reads += 1; return true },
                                              loadMap: { .defaults }, ledger: ledger,
                                              sessionShared: { false }, worn: { true },
                                              otherAppPlaying: { false }, tapAction: { .musicPlayPause },
                                              sleep: { _ in await Task.yield() })
        button.update(connectedDeviceIds: [])
        button.update(othersAhead: false)
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(ledger.record.channel, .idle)
        button.update(connectedDeviceIds: ["pair-1"])
        await settle()
        XCTAssertGreaterThan(reads, 0)
        XCTAssertEqual(source.opened.map(\.deviceId), ["pair-1"])
    }

    /// Decision 6: a probe run or the band channel comes first.
    func testItYieldsToAProbeOrTheBandAndComesBackAfter() async {
        let button = service()
        button.update(connectedDeviceIds: ["pair-1"])
        source.holds = true
        await settle()
        XCTAssertTrue(button.isListening, "an open is in flight")
        let yielded = Task { @MainActor in await button.yield() }
        await settle()
        source.hold?.resume()
        await yielded.value
        XCTAssertEqual(source.last?.stopCount, 1, "what the open added is taken off before the other adds it")
        XCTAssertFalse(button.isListening)
        source.holds = false
        button.refresh()
        await settle()
        XCTAssertEqual(source.opened.count, 1, "nothing opens while yielding")
        button.update(othersAhead: true)
        await settle()
        XCTAssertEqual(source.opened.count, 1, "nothing opens while another holds Inputs")
        XCTAssertEqual(ledger.record.channel, .heldBehind)
        button.update(othersAhead: false)
        await settle()
        XCTAssertEqual(source.opened.count, 2, "listening again once they are done")
        XCTAssertEqual(ledger.record.channel, .listening)
    }

    func testNothingOpensWhileSomeoneIsAhead() async {
        let button = service()
        button.update(othersAhead: true)
        button.update(connectedDeviceIds: ["pair-1"])
        await settle()
        XCTAssertTrue(source.opened.isEmpty)
    }

    func testAFailureIsNotRetriedForTheSameConnection() async {
        source.failure = .capabilityUnavailable
        let button = service()
        button.update(connectedDeviceIds: ["pair-1"])
        await settle()
        XCTAssertEqual(ledger.record.channel, .failed(.capabilityUnavailable), "the case goes to the report")
        source.failure = nil
        button.refresh()
        button.update(othersAhead: false)
        await settle()
        XCTAssertTrue(source.opened.isEmpty, "held off while the connection lasts")
        XCTAssertEqual(ledger.record.channel, .failed(.capabilityUnavailable), "the reading is kept")
        button.update(connectedDeviceIds: [])
        button.update(connectedDeviceIds: ["pair-1"])
        await settle()
        XCTAssertEqual(source.opened.count, 1, "a new connection asks again")
        source.last?.handlers.onInputsEnded()
        XCTAssertFalse(button.isListening)
        XCTAssertEqual(ledger.record.channel, .ended(.inputsEnded))
        button.refresh()
        await settle()
        XCTAssertEqual(source.opened.count, 1, "an ended channel is not reopened for the same connection")
        // The wearer switching it off and on again asks again.
        enabled = false
        button.refresh()
        enabled = true
        button.refresh()
        await settle()
        XCTAssertEqual(source.opened.count, 2)
    }

    func testAFailureOnAnOpenChannelCarriesItsCase() async {
        let button = service()
        button.update(connectedDeviceIds: ["pair-1"])
        await settle()
        source.last?.handlers.onFailure(.activationTimeout)
        XCTAssertFalse(button.isListening)
        XCTAssertEqual(ledger.record.channel, .failed(.activationTimeout))
        source.opened[0].channel.handlers.onEnded()
        XCTAssertEqual(ledger.record.channel, .failed(.activationTimeout), "a stopped channel's late end is ignored")
    }

    /// A press is a temple tap assigned the same action: resolved now, its earcon, then the effect.
    func testAPressIsResolvedAndCarriedOutAsATempleTap() async {
        let button = service()
        let short = await button.handle(Self.shortPress)
        XCTAssertEqual(short, .run(.startListening))
        let double = await button.handle(Self.doublePress)
        XCTAssertEqual(double, .run(.talkAboutView(interrupting: false)))
        XCTAssertEqual(app.effects, [.startListening, .talkAboutView(interrupting: false)])
        XCTAssertEqual(app.earcons, [.ownCue, .ownCue], "no tone of its own (decision 5)")
        XCTAssertEqual(ledger.record.totalPresses, 2)
        XCTAssertEqual(ledger.record.presses.map(\.gesture), [.shortPress, .doublePress])
    }

    func testARefusedPressSaysWhyAndRunsNothing() async {
        app.context.glassesCameraReady = false
        let button = service()
        let outcome = await button.handle(Self.doublePress)
        XCTAssertEqual(outcome, .ignored(.noGlassesCamera))
        XCTAssertTrue(app.effects.isEmpty)
        XCTAssertEqual(app.earcons, [.refused])
        XCTAssertEqual(app.lines, [TempleIgnoreReason.noGlassesCamera.spokenLine!])
    }

    func testTheWearersMapDecidesAndAHoldIsLeftToMeta() async {
        map.set(.hangUp, for: .shortPress)
        app.context.activity = .speaking
        let button = service()
        let outcome = await button.handle(Self.shortPress)
        XCTAssertEqual(outcome, .run(.endConversation))
        let hold = await button.handle(GlassesInput(kind: .capture(.hold), origin: .captureButton))
        XCTAssertNil(hold)
        let band = await button.handle(GlassesInput(kind: .select, origin: .neuralBand))
        XCTAssertNil(band)
        XCTAssertEqual(app.effects, [.endConversation])
        XCTAssertEqual(ledger.record.holds, 1)
        XCTAssertEqual(ledger.record.totalPresses, 1)
    }

    // MARK: - A touchpad tap, which the glasses show only as the session pausing

    private func listening() async -> CaptureButtonTalkService {
        let button = service()
        button.update(connectedDeviceIds: ["pair-1"])
        await settle()
        return button
    }

    func testATapPlaysOrPausesTheMusicAndTheSessionCarriesOn() async {
        let button = await listening()
        source.last?.handlers.onSessionPaused(true)
        await settle()
        XCTAssertEqual(app.effects, [.musicPlayPause])
        XCTAssertEqual(source.last?.resumeCount, 1)
        XCTAssertEqual(ledger.record.lastTap, .resolved(.run(.musicPlayPause)))
        source.last?.handlers.onSessionPaused(false)
        await settle()
        XCTAssertEqual(app.effects.count, 1, "our own resume is not a tap")
        source.last?.handlers.onSessionPaused(true)
        await settle()
        XCTAssertEqual(app.effects, [.musicPlayPause, .musicPlayPause], "the next tap toggles it back")
        XCTAssertEqual(ledger.record.sessionPauses, 2)
        XCTAssertTrue(button.isListening)
        XCTAssertEqual(ledger.record.totalPresses, 0, "a tap is not a press")
    }

    func testTakingTheGlassesOffOrASharedSessionStartsNothing() async {
        let button = await listening()
        worn = false
        source.last?.handlers.onSessionPaused(true)
        await settle()
        XCTAssertEqual(ledger.record.lastTap, .left(.notWorn))
        source.last?.handlers.onSessionPaused(false)
        worn = true
        shared = true
        source.last?.handlers.onSessionPaused(true)
        await settle()
        XCTAssertEqual(ledger.record.lastTap, .left(.sessionShared))
        XCTAssertTrue(app.effects.isEmpty)
        XCTAssertTrue(app.earcons.isEmpty)
        XCTAssertEqual(source.last?.resumeCount, 0)
        XCTAssertTrue(button.isListening)
    }

    func testAnotherAppsAudioGetsTheRefusedToneAndTheButtonKeepsListening() async {
        let button = await listening()
        otherAppPlaying = true
        source.last?.handlers.onSessionPaused(true)
        await settle()
        XCTAssertTrue(app.effects.isEmpty)
        XCTAssertEqual(app.earcons, [.refused])
        XCTAssertEqual(source.last?.resumeCount, 1)
        XCTAssertTrue(button.isListening)
    }

    func testATapDoesTheTempleTapsActionAndNothingOnceTheChannelIsClosed() async {
        let button = await listening()
        tapAction = .startTalking
        source.last?.handlers.onSessionPaused(true)
        await settle()
        XCTAssertEqual(app.effects, [.startListening])
        source.last?.handlers.onSessionPaused(false)
        source.last?.handlers.onSessionPaused(true)
        button.update(connectedDeviceIds: [])
        await settle()
        source.opened[0].channel.handlers.onSessionPaused(true)
        await settle()
        XCTAssertEqual(app.effects.count, 1, "a pause the link dropped under is not a tap")
    }

    func testAPressFromTheChannelReachesTheApp() async {
        let button = service()
        button.update(connectedDeviceIds: ["pair-1"])
        await settle()
        source.last?.handlers.onInput(Self.shortPress)
        await settle()
        XCTAssertEqual(app.effects, [.startListening])
        button.update(connectedDeviceIds: [])
        source.opened[0].channel.handlers.onInput(Self.shortPress)
        await settle()
        XCTAssertEqual(app.effects.count, 1, "a stopped channel's late press is ignored")
    }
}
#endif
