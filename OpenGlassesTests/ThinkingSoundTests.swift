import AVFoundation
import XCTest
@testable import OpenGlasses

/// The thinking pad: its switch, and the voicing that survives a Bluetooth call link.
@MainActor
final class ThinkingSoundTests: XCTestCase {

    private let key = "thinkingSoundEnabled"
    private var saved: Any?

    override func setUp() {
        super.setUp()
        saved = UserDefaults.standard.object(forKey: key)
    }

    override func tearDown() {
        if let saved { UserDefaults.standard.set(saved, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
        super.tearDown()
    }

    // MARK: - The setting

    func testTheSettingDefaultsOnAndRoundTrips() {
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertTrue(Config.thinkingSoundEnabled, "on unless the wearer turns it off")
        Config.thinkingSoundEnabled = false
        XCTAssertFalse(Config.thinkingSoundEnabled)
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? Bool, false)
        Config.thinkingSoundEnabled = true
        XCTAssertTrue(Config.thinkingSoundEnabled)
    }

    func testOffPlaysNothingAndSaysSo() {
        Config.thinkingSoundEnabled = false
        let service = TextToSpeechService()
        service.startThinkingSound()
        XCTAssertFalse(service.isPlayingThinkingSound,
                       "off, the flag stays false so VoiceOver still hears \"Thinking\"")
        service.stopThinkingSound()
        XCTAssertFalse(service.isPlayingThinkingSound)
    }

    func testOnStartsThePadAndStopEndsIt() {
        Config.thinkingSoundEnabled = true
        let service = TextToSpeechService()
        service.startThinkingSound()
        XCTAssertTrue(service.isPlayingThinkingSound, "the switch is what keeps it quiet, not the player")
        service.stopThinkingSound()
        XCTAssertFalse(service.isPlayingThinkingSound)
    }

    func testTheSessionAnnouncerSpeaksThinkingWhenThePadIsOff() {
        let context = AnnouncementContext(voiceOverRunning: true, thinkingSoundPlaying: false)
        XCTAssertNotNil(SessionAnnouncementPolicy.announcement(for: .thinking(true), context: context))
        let padOn = AnnouncementContext(voiceOverRunning: true, thinkingSoundPlaying: true)
        XCTAssertNil(SessionAnnouncementPolicy.announcement(for: .thinking(true), context: padOn))
    }

    // MARK: - The voicing

    func testOnlyAHandsFreeLinkIsACallLink() {
        XCTAssertEqual(ThinkingSoundVoicing.voicing(outputPorts: [.bluetoothHFP]), .callLink)
        XCTAssertEqual(ThinkingSoundVoicing.voicing(outputPorts: [.builtInSpeaker, .bluetoothHFP]), .callLink)
        XCTAssertEqual(ThinkingSoundVoicing.voicing(outputPorts: [.bluetoothA2DP]), .wideband)
        XCTAssertEqual(ThinkingSoundVoicing.voicing(outputPorts: [.bluetoothLE]), .wideband)
        XCTAssertEqual(ThinkingSoundVoicing.voicing(outputPorts: [.builtInSpeaker]), .wideband)
        XCTAssertEqual(ThinkingSoundVoicing.voicing(outputPorts: [.builtInReceiver]), .wideband)
        XCTAssertEqual(ThinkingSoundVoicing.voicing(outputPorts: [.headphones]), .wideband)
        XCTAssertEqual(ThinkingSoundVoicing.voicing(outputPorts: []), .wideband)
    }

    func testTheCallLinkChordSitsInsideTheSpeechBand() {
        for partial in ThinkingSoundVoicing.callLink.partials {
            XCTAssertGreaterThanOrEqual(partial.frequency, 300, "\(partial.frequency) Hz")
            XCTAssertLessThanOrEqual(partial.frequency, 3400, "\(partial.frequency) Hz")
        }
    }

    func testTheWidebandPadIsUnchanged() {
        let wide = ThinkingSoundVoicing.wideband
        XCTAssertEqual(wide.partials.map(\.frequency), [120, 180, 240])
        XCTAssertEqual(wide.partials.map(\.level), [1.0, 0.4, 0.15])
        XCTAssertEqual(wide.amplitude, 0.02)
        XCTAssertEqual(ThinkingSoundVoicing.playerVolume, 0.35)
        XCTAssertEqual(ThinkingSoundVoicing.duration, 1.2)
    }

    func testTheCallLinkPadIsTheSameChordAndNoLouder() {
        let wide = ThinkingSoundVoicing.wideband
        let call = ThinkingSoundVoicing.callLink
        XCTAssertEqual(call.partials.map(\.level), wide.partials.map(\.level))
        let ratios = zip(call.partials, wide.partials).map { $0.frequency / $1.frequency }
        XCTAssertEqual(Set(ratios), [4], "two octaves up")
        XCTAssertLessThan(call.amplitude, wide.amplitude)
        let callPeak = call.samples().map(abs).max() ?? 0
        let widePeak = wide.samples().map(abs).max() ?? 0
        XCTAssertLessThan(callPeak, widePeak)
    }

    func testTheCallLinkSamplesCarryNoEnergyBelowTheBand() {
        let samples = ThinkingSoundVoicing.callLink.samples()
        let inBand = Self.magnitude(of: samples, at: 480)
        XCTAssertGreaterThan(inBand, 0)
        for low in [120.0, 180, 240] {
            XCTAssertLessThan(Self.magnitude(of: samples, at: low), inBand * 0.01, "\(low) Hz")
        }
        let wide = ThinkingSoundVoicing.wideband.samples()
        XCTAssertGreaterThan(Self.magnitude(of: wide, at: 120), Self.magnitude(of: wide, at: 480) * 100)
    }

    func testTheSwellFadesInAndOut() {
        let samples = ThinkingSoundVoicing.callLink.samples()
        XCTAssertEqual(samples.count, Int(ThinkingSoundVoicing.sampleRate * ThinkingSoundVoicing.duration))
        XCTAssertEqual(samples.first ?? 1, 0, accuracy: 1e-6)
        XCTAssertLessThan(abs(samples.last ?? 1), 0.0005)
    }

    func testTheWavIsMono16BitPCM() throws {
        let voicing = ThinkingSoundVoicing.callLink
        let data = voicing.wavData()
        let frames = voicing.samples().count
        XCTAssertEqual(data.count, 44 + frames * 2)
        XCTAssertEqual(String(data: data[0..<4], encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: data[8..<12], encoding: .ascii), "WAVE")
        XCTAssertEqual(String(data: data[36..<40], encoding: .ascii), "data")
        func u32(_ at: Int) -> UInt32 { data[at..<at + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) } }
        func u16(_ at: Int) -> UInt16 { UInt16(data[at]) | UInt16(data[at + 1]) << 8 }
        XCTAssertEqual(u32(4), UInt32(data.count - 8))
        XCTAssertEqual(u16(20), 1, "PCM")
        XCTAssertEqual(u16(22), 1, "mono")
        XCTAssertEqual(u32(24), 44_100)
        XCTAssertEqual(u16(34), 16)
        XCTAssertEqual(u32(40), UInt32(frames * 2))
        // The player accepts it.
        XCTAssertNoThrow(try AVAudioPlayer(data: data))
    }

    /// Goertzel: the strength of one frequency in a block of samples.
    private static func magnitude(of samples: [Float], at frequency: Double) -> Double {
        let omega = 2 * Double.pi * frequency / ThinkingSoundVoicing.sampleRate
        let coefficient = 2 * cos(omega)
        var previous = 0.0, beforePrevious = 0.0
        for sample in samples {
            let current = Double(sample) + coefficient * previous - beforePrevious
            beforePrevious = previous
            previous = current
        }
        return sqrt(previous * previous + beforePrevious * beforePrevious - coefficient * previous * beforePrevious)
    }
}
