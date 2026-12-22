import AVFoundation
import XCTest
@testable import OpenGlasses

/// Plan OO: the service plays what the wearer chose for a conversation's moments, and nothing the
/// wearer chose ever reaches a sound that has to stay the same.
@MainActor
final class ConversationSoundWiringTests: XCTestCase {

    private final class SilentSound: ToneSound, @unchecked Sendable {
        let duration: TimeInterval
        @MainActor var onEnd: (@MainActor (TonePlayerKeeper.End) -> Void)?
        init(_ duration: TimeInterval) { self.duration = duration }
        func start() -> Bool { true }
        func stop() {}
    }

    private struct Made: Equatable { let data: Data, volume: Float }

    private var folder: URL!
    private var store: SoundStore!
    private var service: TextToSpeechService!
    private var made: [Made] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("oo-\(UUID().uuidString)", isDirectory: true)
        store = SoundStore(directory: folder)
        service = TextToSpeechService()
        service.conversationSounds = ConversationSoundPlayer(store: store, callLink: { false }, thinkingSoundOn: { true })
        made = []
        service.makeTone = { [unowned self] data, volume in
            made.append(Made(data: data, volume: volume))
            return SilentSound(0.01)
        }
    }

    override func tearDown() async throws {
        service.stopThinkingSound()
        service = nil
        try? FileManager.default.removeItem(at: folder)
    }

    /// The sounds `play` makes, sample for sample.
    private func sounds(_ play: () -> Void) -> [Made] {
        made = []
        play()
        return made
    }

    func testWithNothingChosenEveryMomentIsExactlyTheSoundItWas() throws {
        XCTAssertEqual(sounds { service.playConversationSound(.listening) }, sounds { service.playAcknowledgmentTone() })
        XCTAssertEqual(sounds { service.playConversationSound(.heard) }, sounds { service.playEndListeningTone() })
        XCTAssertEqual(sounds { service.playConversationSound(.ended) }, sounds { service.playDisconnectTone() })
        XCTAssertEqual(sounds { service.playConversationSound(.answer) }, [], "silent until it is chosen")
        let yawn = try Data(contentsOf: XCTUnwrap(SleepCuePolicy.recordingURL))
        XCTAssertEqual(sounds { service.playConversationSound(.asleep) }, [Made(data: yawn, volume: SleepCuePolicy.volume)])
    }

    /// The lengths the conversation waits for are the lengths of what is played.
    func testTheStandardLengthsAreTrue() throws {
        for moment in [ConversationSound.listening, .heard, .ended] {
            var seconds = 0.0
            let sound = try XCTUnwrap(sounds { seconds = service.playConversationSound(moment) }.first)
            XCTAssertEqual(Double(sound.data.count - 44) / 2 / 44_100, seconds, accuracy: 0.001, moment.rawValue)
        }
        XCTAssertEqual(service.endedSoundSeconds, 0.24, accuracy: 0.001)
        XCTAssertLessThan(ConversationSoundTiming.endedSettle(seconds: service.endedSoundSeconds,
                                                              standard: TurnAudioRelease.toneSettleSeconds),
                          TurnAudioRelease.toneSettleSeconds + 0.001)
    }

    func testAChosenSoundPlaysForItsMomentAndIsNeverUsedForAFixedSound() throws {
        let fixedBefore = fixedSounds()
        for moment in ConversationSound.allCases {
            let tone = (0..<13_230).map { Float(sin(Double($0) * 0.05 * Double(moment.rawValue.count))) }
            XCTAssertTrue(store.add(try SoundPreparation.prepare(tone, from: 0, for: moment), for: moment))
        }
        XCTAssertTrue(store.use(.wood))
        for moment in ConversationSound.allCases where moment != .working {
            let own = try XCTUnwrap(store.profile.ownSound(for: moment))
            XCTAssertEqual(sounds { service.playConversationSound(moment) }.map(\.data), [store.data(for: own)])
        }
        XCTAssertEqual(fixedSounds(), fixedBefore)
        for moment in ConversationSound.allCases { XCTAssertTrue(store.choose(.off, for: moment)) }
        XCTAssertEqual(fixedSounds(), fixedBefore, "turning the moments off turns none of these off")
        for moment in ConversationSound.allCases where moment != .working {
            XCTAssertEqual(sounds { service.playConversationSound(moment) }, [], moment.rawValue)
        }
    }

    /// The first sound of each: the later notes of some come on a timer.
    private func fixedSounds() -> [Made] {
        FixedSound.allCases.flatMap { sound in sounds { service.preview(sound) } }
            + sounds { service.playPhotoTone() }
            + sounds { service.playLifecycleEarcon(.lost) }
    }

    func testAChosenSoundThatWillNotPlayGivesWayToTheSets() throws {
        XCTAssertTrue(store.use(.soft))
        let tone = (0..<13_230).map { Float(sin(Double($0) * 0.1)) }
        XCTAssertTrue(store.add(try SoundPreparation.prepare(tone, from: 0, for: .heard), for: .heard))
        var failures = 1
        service.makeTone = { [unowned self] data, volume in
            if failures > 0 { failures -= 1; throw CocoaError(.fileReadCorruptFile) }
            made.append(Made(data: data, volume: volume))
            return SilentSound(0.01)
        }
        guard case .clip(let set) = service.conversationSounds.playback(of: .soft, for: .heard) else { return XCTFail() }
        XCTAssertEqual(sounds { service.playConversationSound(.heard) }.map(\.data), [set.data])
    }

    func testTheWorkingSoundOffPlaysNothingAndSaysSo() {
        XCTAssertTrue(store.choose(.off, for: .working))
        service.startThinkingSound()
        XCTAssertFalse(service.isPlayingThinkingSound, "VoiceOver says Thinking instead")
        XCTAssertTrue(store.choose(.wood, for: .working))
        service.startThinkingSound()
        XCTAssertTrue(service.isPlayingThinkingSound)
    }

    // MARK: - Read from the source

    private func body(_ start: String, in path: String) throws -> String {
        let text = try XCTUnwrap(SourceTree.appSource(path)).text
        let from = try XCTUnwrap(text.range(of: start), "\(start) is gone from \(path)")
        let to = try XCTUnwrap(text.range(of: "\n    }\n", range: from.upperBound..<text.endIndex))
        return String(text[from.lowerBound..<to.lowerBound])
    }

    /// The sounds that warn, and the two that share the listening pair, never ask what was chosen.
    func testNoFixedSoundReadsTheWearersChoices() throws {
        let service = "Services/TextToSpeechService.swift"
        for name in ["playShutterTone()", "playAgentMessageChime()", "playPhotoTone()", "playAcknowledgmentTone()",
                     "playEndListeningTone()", "playQuietDoneTone()", "playDisconnectTone()", "playConnectTone()",
                     "playRecoveryTone()", "playLinkLostTone()", "playFailureTone()", "playMetronomeTick()",
                     "playLifecycleEarcon(", "playTone(", "playEarcon("] {
            let code: String
            if name.hasPrefix("playShutter") || name.hasPrefix("playAgentMessage") {
                let text = try XCTUnwrap(SourceTree.appSource(service)).text
                code = try XCTUnwrap(text.components(separatedBy: "\n").first { $0.contains("func \(name)") })
                XCTAssertTrue(code.contains("{ playAcknowledgmentTone() }"), name)
            } else {
                code = try body("func \(name)", in: service)
            }
            for choice in ["playConversationSound", "conversationSounds", "SoundStore", "playback(for"] {
                XCTAssertFalse(code.contains(choice), "\(name) must not follow the wearer's choices")
            }
        }
    }

    /// Each moment goes through the one call, and the photo and the agent's chime through their own.
    func testEachMomentGoesThroughTheChosenSounds() throws {
        let app = "App/OpenGlassesApp.swift"
        XCTAssertTrue(try body("func handleWakeWordDetected(manual:", in: app).contains("playConversationSound(.listening)"))
        XCTAssertTrue(try body("func returnToWakeWord() async", in: app).contains("playConversationSound(.ended)"))
        let text = try XCTUnwrap(SourceTree.appSource(app)).text
        XCTAssertTrue(text.contains("speechService.playConversationSound(.heard)"))
        XCTAssertTrue(text.contains("if !talksAboutView { self.speechService.playShutterTone() }"))
        XCTAssertTrue(try XCTUnwrap(SourceTree.appSource("Services/AgentNotificationQueue.swift")).text
            .contains("speechService.playAgentMessageChime()"))
        // Nowhere else plays a moment's standard sound behind the wearer's back.
        for file in SourceTree.appSources() where file.path != "Services/TextToSpeechService.swift" {
            guard file.mentions("speechService.play") else { continue }
            for call in ["speechService.playAcknowledgmentTone()", "speechService.playEndListeningTone()",
                         "speechService.playDisconnectTone()"] {
                XCTAssertFalse(file.text.contains(call), "\(file.path) plays \(call)")
            }
        }
    }

    /// Only the store opens the files, and only the player and the screen open the store.
    func testTheSoundsAreReadInFewPlaces() {
        let allowed = ["Services/Audio/ConversationSounds/", "App/Views/SoundsSettingsView.swift",
                       "App/Views/MomentSoundView.swift", "Services/Privacy/DataStoreRegistry.swift"]
        for file in SourceTree.appSources() where file.mentions("SoundStore") {
            guard file.codeWithoutCommentsOrStrings.range(of: #"\bSoundStore\b"#, options: .regularExpression) != nil else { continue }
            XCTAssertTrue(allowed.contains { file.path.hasPrefix($0) }, "\(file.path) opens the wearer's sounds")
        }
    }
}
