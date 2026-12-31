import XCTest
import AVFoundation
@testable import OpenGlasses

/// A notification, a reminder or an agent's message pauses a podcast without opening the conversation
/// mic (`SpokenLineSession`). Driven through `WakeWordService` with its own coordinator over a fake
/// session, never the shared one.
@MainActor
final class SpokenLineSessionTests: XCTestCase {

    // MARK: - The shape

    private func idle(_ listen: IdleAudioPlan.Listen) -> IdleAudioPlan {
        IdleAudioPlan(listen: listen, speechGate: false, strictGate: false)
    }

    func testInTheBackgroundItKeepsTheListenersMicAndAsksForSpokenAudioToPause() {
        let phone = SpokenLineSession.session(idle: idle(.phone), appInForeground: false)
        XCTAssertTrue(phone.holdsMicrophone)
        XCTAssertTrue(phone.options.isSuperset(of: [.interruptSpokenAudioAndMixWithOthers, .duckOthers, .allowBluetoothA2DP]))
        XCTAssertFalse(phone.options.contains(.allowBluetoothHFP), "the glasses stay in full quality")

        let glasses = SpokenLineSession.session(idle: idle(.bluetooth(.glasses)), appInForeground: false)
        XCTAssertTrue(glasses.options.contains(.allowBluetoothHFP), "already in hands-free mode: nothing changes")
    }

    func testInFrontItPausesEverything() {
        let line = SpokenLineSession.session(idle: idle(.phone), appInForeground: true)
        XCTAssertFalse(line.options.contains(.mixWithOthers))
        XCTAssertFalse(line.options.contains(.duckOthers))
        XCTAssertFalse(line.options.contains(.allowBluetoothHFP))
    }

    func testWithNoListenerNoMicrophoneIsHeld() {
        for front in [true, false] {
            let line = SpokenLineSession.session(idle: idle(.off), appInForeground: front)
            XCTAssertEqual(line.category, .playback)
            XCTAssertEqual(line.options.contains(.mixWithOthers), !front, "iOS refuses any other kind from the background")
        }
    }

    func testOnlyLinesNobodyAskedForAreUnprompted() {
        XCTAssertEqual(SpeechSource.allCases.filter(\.isUnprompted), [.alert, .agent])
    }

    // MARK: - The service

    private final class FakeSession: AudioSessionConforming, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [String] = []
        private var _refuses = false
        var calls: [String] { lock.withLock { _calls } }
        var refusesActivation: Bool {
            get { lock.withLock { _refuses } }
            set { lock.withLock { _refuses = newValue } }
        }
        func clear() { lock.withLock { _calls = [] } }
        var currentRoutePortTypes: [AVAudioSession.Port] = []
        func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                         options: AVAudioSession.CategoryOptions) throws {
            var name = category == .playback ? "playback" : "record"
            if options.contains(.interruptSpokenAudioAndMixWithOthers) {
                name += "+pausesPodcasts"
            } else if options.contains(.mixWithOthers) {
                name += "+mixes"
            }
            if options.contains(.allowBluetoothHFP) { name += "+handsFree" }
            lock.withLock { _calls.append(name) }
        }
        func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
            lock.withLock { _calls.append(active ? "on" : options.contains(.notifyOthersOnDeactivation) ? "offNotify" : "off") }
            if active, refusesActivation { throw NSError(domain: NSOSStatusErrorDomain, code: 560557684) }
        }
        func overrideOutputAudioPort(_ port: AVAudioSession.PortOverride) throws {}
        func setPreferredSampleRate(_ sampleRate: Double) throws {}
        func setPreferredIOBufferDuration(_ duration: TimeInterval) throws {}
    }

    private let session = FakeSession()
    private lazy var coordinator = AudioSessionCoordinator(session: session)
    private var graph = ListenerGraphSnapshot()
    private var starts = 0
    private var silentModeBefore = false

    override func setUp() {
        super.setUp()
        silentModeBefore = Config.silentMode
        Config.setSilentMode(false)
    }

    override func tearDown() {
        Config.setSilentMode(silentModeBefore)
        super.tearDown()
    }

    private func makeService(listening: Bool = true, foreground: Bool = false) async throws -> WakeWordService {
        let service = WakeWordService()
        let coordinator = coordinator
        service.sessionCoordinator = { coordinator }
        service.appInForeground = { foreground }
        service.playsOnPhoneSpeaker = { false }
        service.shouldAutoRestart = { listening }
        service.wakeListenInputs = {
            WakeListenPolicy.Inputs(listeningEnabled: listening, silentMode: false, wakeListenMic: .iPhone,
                                    micRoute: .glasses, speechGateEnabled: false)
        }
        service.permissionOverride = { true }
        service.recognizerAvailabilityOverride = { true }
        service.audioSessionConfigureOverride = {}
        service.cleanupAudioEngineOverride = { [unowned self] in graph = ListenerGraphSnapshot() }
        service.startRecognitionOverride = { [unowned self] in
            starts += 1
            graph = ListenerGraphSnapshot(engineRunning: true, tapInstalled: true, recognition: .running)
        }
        service.graphSnapshotOverride = { [unowned self] in graph }
        service.sessionLease = coordinator.assumeOwnership(.wakeWord)
        if listening { try await service.startListening() }
        starts = 0
        return service
    }

    private func waitForStart() async {
        for _ in 0..<2000 where starts == 0 { try? await Task.sleep(for: .milliseconds(1)) }
    }

    func testAListeningAppInTheBackgroundPausesThePodcastAndLetsItGoOnAfterwards() async throws {
        let service = try await makeService()

        await service.pauseOtherAudio(forUnpromptedLine: true)
        XCTAssertEqual(session.calls, ["offNotify", "record+pausesPodcasts", "on"], "afresh, and never hands-free")
        XCTAssertNil(service.turnMicRoute, "no conversation mic was taken")

        await waitForStart()
        XCTAssertEqual(starts, 1, "the listener runs through the line")
        XCTAssertTrue(service.isListening)

        session.clear()
        await service.resumeOtherAudio()
        XCTAssertEqual(session.calls.first, "offNotify", "what tells a podcast to go on")
        XCTAssertNil(service.lineSession)
        XCTAssertEqual(starts, 2, "the listener is back")
        XCTAssertTrue(service.isListening)
    }

    func testALineCutOffAtOnceLeavesNothingHeld() async throws {
        let service = try await makeService()
        await service.pauseOtherAudio(forUnpromptedLine: true)
        session.clear()
        await service.resumeOtherAudio()
        XCTAssertEqual(session.calls.first, "offNotify")
        XCTAssertNil(service.lineSession)
        XCTAssertTrue(service.isListening)
    }

    func testWithListeningOffNothingIsRecordedAndNoListenerIsStarted() async throws {
        let service = try await makeService(listening: false)
        await service.pauseOtherAudio(forUnpromptedLine: true)
        XCTAssertEqual(session.calls, ["offNotify", "playback+pausesPodcasts", "on"])
        await service.resumeOtherAudio()
        XCTAssertEqual(session.calls.last, "offNotify")
        XCTAssertNil(coordinator.currentOwner)
        XCTAssertEqual(starts, 0)
    }

    /// Pressing to talk while a reminder is said, with the listener off: the line's session has no mic.
    func testATurnUnderALineWithNoMicrophoneGetsOne() async throws {
        let service = try await makeService(listening: false, foreground: true)
        await service.pauseOtherAudio(forUnpromptedLine: true)
        session.clear()

        await service.configureAudioSession()
        XCTAssertEqual(session.calls.first, "record+mixes")
        await service.pauseOtherAudio()

        XCTAssertTrue(session.calls.contains("record+handsFree"), "the conversation's own mic")
        XCTAssertNil(service.lineSession)
        XCTAssertNotNil(service.turnMicRoute)
    }

    func testAReplyStillTakesTheConversationMic() async throws {
        let service = try await makeService(foreground: true)
        await service.pauseOtherAudio()
        XCTAssertEqual(session.calls, ["record+handsFree", "on"])
        XCTAssertNil(service.lineSession)
    }

    func testALineDuringARecordingOrATurnChangesNothingOfTheirs() async throws {
        let service = try await makeService(foreground: true)
        service.addAudioBufferConsumer(id: "recording") { _ in }
        await service.pauseOtherAudio(forUnpromptedLine: true)
        XCTAssertNil(service.lineSession)
        XCTAssertFalse(session.calls.contains("offNotify"), "a recording is not cut off")

        let inATurn = try await makeService(foreground: true)
        await inATurn.pauseOtherAudio()
        session.clear()
        await inATurn.pauseOtherAudio(forUnpromptedLine: true)
        XCTAssertEqual(session.calls, [])
    }

    func testASwitchThatMovesTheSoundToThePhoneSpeakerIsNotKept() async throws {
        let service = try await makeService()
        var checks = 0
        service.playsOnPhoneSpeaker = { checks += 1; return checks > 1 }
        await service.pauseOtherAudio(forUnpromptedLine: true)
        XCTAssertNil(service.lineSession)
        XCTAssertTrue(session.calls.contains("record+mixes+handsFree"), "the conversation route, as before")
    }

    func testARefusedSessionFallsBackAndTheListenerStillReturns() async throws {
        let service = try await makeService()
        session.refusesActivation = true
        await service.pauseOtherAudio(forUnpromptedLine: true)
        XCTAssertNil(service.lineSession)
        session.refusesActivation = false
        await service.resumeOtherAudio()
        XCTAssertTrue(service.isListening)
        XCTAssertEqual(starts, 1)
    }
}
