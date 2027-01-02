import XCTest
import AVFoundation
@testable import OpenGlasses

/// Talking over a reply on the phone's own loudspeaker: when iOS is asked to cancel its echo, that the
/// request never outlives the conversation that made it, and that it is believed only for the phone's
/// own mic and speaker. Whether the cancelling is good enough is a question for a phone, not for here.
@MainActor
final class EchoCancelledInputTests: XCTestCase {

    private final class EchoSession: AudioSessionConforming, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [String] = []
        var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }
        var available = true
        var refuses = false
        private(set) var prefersEchoCancelledInput = false
        var isEchoCancelledInputAvailable: Bool { available }
        var isEchoCancelledInputEnabled: Bool { prefersEchoCancelledInput }
        var currentRoutePortTypes: [AVAudioSession.Port] = []
        private func record(_ call: String) { lock.lock(); _calls.append(call); lock.unlock() }

        func setPrefersEchoCancelledInput(_ value: Bool) throws {
            record("echo:\(value)")
            if refuses { throw NSError(domain: NSOSStatusErrorDomain, code: -50) }
            prefersEchoCancelledInput = value
        }
        func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                         options: AVAudioSession.CategoryOptions) throws { record("category") }
        func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
            record(active ? "activate" : "deactivate")
        }
        func overrideOutputAudioPort(_ port: AVAudioSession.PortOverride) throws {}
        func setPreferredSampleRate(_ sampleRate: Double) throws {}
        func setPreferredIOBufferDuration(_ duration: TimeInterval) throws {}
    }

    // MARK: - When it is asked for

    func testItIsAskedForOnlyWithTheSwitchOnAndThePhonesMic() {
        XCTAssertTrue(EchoCancelledInputPolicy.wanted(switchOn: true, route: .phone))
        XCTAssertFalse(EchoCancelledInputPolicy.wanted(switchOn: false, route: .phone))
        XCTAssertFalse(EchoCancelledInputPolicy.wanted(switchOn: true, route: .glasses))
        XCTAssertFalse(EchoCancelledInputPolicy.wanted(switchOn: true, route: .headset))
    }

    private func calls(switchOn: Bool, micRoute: MicRoute) async -> [String] {
        let session = EchoSession()
        let coordinator = AudioSessionCoordinator(session: session)
        let service = WakeWordService()
        service.sessionCoordinator = { coordinator }
        service.appInForeground = { true }
        service.talkOverLoudspeaker = { switchOn }
        service.wakeListenInputs = {
            WakeListenPolicy.Inputs(listeningEnabled: true, silentMode: false, wakeListenMic: .iPhone,
                                    micRoute: micRoute, speechGateEnabled: false)
        }
        service.sessionLease = coordinator.assumeOwnership(.wakeWord)
        await service.pauseOtherAudio()
        return session.calls
    }

    func testAConversationOnThePhonesMicAsksBetweenTheCategoryAndTheActivation() async {
        let asked = await calls(switchOn: true, micRoute: .phone)
        XCTAssertEqual(asked, ["category", "echo:true", "activate"])
    }

    /// The switch is off for everyone who has not turned it on: their session is what it was.
    func testSwitchedOffOrOnTheGlassesTheSessionIsNotTouched() async {
        let off = await calls(switchOn: false, micRoute: .phone)
        XCTAssertEqual(off, ["category", "activate"])
        let glasses = await calls(switchOn: true, micRoute: .glasses)
        XCTAssertEqual(glasses, ["category", "activate"])
    }

    // MARK: - It ends with the conversation

    private func ask(_ coordinator: AudioSessionCoordinator) async throws {
        try await coordinator.reconfigure(category: .playAndRecord, mode: .default,
                                          options: [.defaultToSpeaker], echoCancelledInput: true)
    }

    func testTheNextSessionPutsItBackBeforeItsCategory() async throws {
        let session = EchoSession()
        let coordinator = AudioSessionCoordinator(session: session)
        try await ask(coordinator)
        XCTAssertEqual(coordinator.echoCancelledInputOutcome, .on)
        let before = session.calls.count
        try await coordinator.reconfigure(category: .playAndRecord, mode: .voiceChat, options: [])
        XCTAssertEqual(Array(session.calls.dropFirst(before)), ["echo:false", "category", "activate"])
        XCTAssertNotEqual(coordinator.echoCancelledInputOutcome, .on)
    }

    func testALiveSessionTakingTheAudioPutsItBackToo() async throws {
        let session = EchoSession()
        let coordinator = AudioSessionCoordinator(session: session)
        try await ask(coordinator)
        _ = try coordinator.acquire(.transcription, category: .playAndRecord, mode: .voiceChat, options: [])
        XCTAssertFalse(session.prefersEchoCancelledInput)
    }

    // MARK: - A phone that can't, or won't

    func testAPhoneWithoutItIsNotAskedAndStillTalks() async throws {
        let session = EchoSession()
        session.available = false
        let coordinator = AudioSessionCoordinator(session: session)
        try await ask(coordinator)
        XCTAssertEqual(session.calls, ["category", "activate"])
        XCTAssertEqual(coordinator.echoCancelledInputOutcome, .unavailable)
    }

    func testARefusalNeverCostsTheConversation() async throws {
        let session = EchoSession()
        session.refuses = true
        let coordinator = AudioSessionCoordinator(session: session)
        try await ask(coordinator)
        XCTAssertEqual(session.calls, ["category", "echo:true", "activate"])
        XCTAssertEqual(coordinator.echoCancelledInputOutcome, .notHonoured)
    }

    // MARK: - When it is believed

    func testItCountsForThePhonesOwnMicAndSpeakerAlone() {
        func noEchoPath(_ inputs: [AVAudioSession.Port], _ outputs: [AVAudioSession.Port], on: Bool = true) -> Bool {
            MicRoutePolicy.hasNoEchoPath(inputs: inputs, outputs: outputs, echoCancelledInput: on)
        }
        XCTAssertFalse(noEchoPath([.builtInMic], [.builtInSpeaker]))
        XCTAssertTrue(noEchoPath([.builtInMic], [.builtInSpeaker], on: false))
        for output: AVAudioSession.Port in [.bluetoothA2DP, .bluetoothLE, .airPlay, .carAudio] {
            XCTAssertTrue(noEchoPath([.builtInMic], [output]), output.rawValue)
            XCTAssertTrue(noEchoPath([.builtInMic], [.builtInSpeaker, output]), output.rawValue)
        }
        XCTAssertTrue(noEchoPath([.bluetoothHFP], [.builtInSpeaker]))
        XCTAssertTrue(noEchoPath([], [.builtInSpeaker]))
    }

    /// Cancelled, speech cuts the reply off. The reply's own words leaking through still do not.
    func testWithTheEchoCancelledTheWearerCutsInAndTheReplyDoesNot() {
        let reply = "The copper pipe should be replaced before the next inspection in March"
        func decide(_ heard: String, cancelled: Bool) -> BargeInPolicy.Decision {
            let open = MicRoutePolicy.hasNoEchoPath(inputs: [.builtInMic], outputs: [.builtInSpeaker],
                                                    echoCancelledInput: cancelled)
            return BargeInPolicy.decide(transcript: heard, isStopPhrase: false, matchedWakePhrase: nil,
                                        generalBargeInEnabled: true,
                                        assistantSpeech: .speaking(text: reply, openSpeaker: open))
        }
        let question = "wait what about plastic instead"
        XCTAssertEqual(decide(question, cancelled: true), .interrupt(text: question))
        XCTAssertEqual(decide(question, cancelled: false), .ignore)
        XCTAssertEqual(decide("copper pipe should be replaced", cancelled: true), .ignore)
    }
}
