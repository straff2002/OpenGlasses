import AVFoundation
import Foundation
import XCTest
@testable import OpenGlasses

/// Plan IG P2 — the glasses' microphone stream: start, heartbeats, start timeout, stalls, stop and
/// the camera hand-back window; and the Opus decoder, which skips where none is available.
final class HeyCyanMicrophoneTests: XCTestCase {

    private func sends(_ effects: [HeyCyanMicrophoneStream.Effect]) -> [CaptureCommand] {
        effects.compactMap { if case .send(let command) = $0 { return command }; return nil }
    }

    private let packet = [0x4B] + [UInt8](repeating: 0x00, count: 39)

    func testStartSendsModeSevenAndAnImmediateHeartbeat() {
        var stream = HeyCyanMicrophoneStream()
        XCTAssertEqual(sends(stream.start(at: 0)), [.control(.setMode(.speechRecognition)),
                                                    .heartbeat(mode: 0x07, form: .sdk)])
        XCTAssertTrue(stream.isOpen)
        XCTAssertTrue(stream.start(at: 0.1).isEmpty, "starting twice sends nothing")
    }

    func testShortHeartbeatForm() {
        var stream = HeyCyanMicrophoneStream()
        stream.heartbeatForm = .short
        XCTAssertEqual(sends(stream.start(at: 0)).last, .heartbeat(mode: 0x07, form: .short))
    }

    func testAudioIsPassedOnUntouchedAndHeartbeatsKeepItOpen() {
        var stream = HeyCyanMicrophoneStream()
        _ = stream.start(at: 0)
        let effects = stream.receive(HeyCyanOpusFrame(payload: packet + packet), at: 0.5)
        XCTAssertEqual(effects, [.audio([Data(packet), Data(packet)])], "identical packets are not deduplicated")
        XCTAssertEqual(stream.packetsReceived, 2)
        for time in stride(from: 1.0, through: 2.9, by: 0.5) {
            _ = stream.receive(HeyCyanOpusFrame(payload: packet), at: time)
        }
        XCTAssertEqual(sends(stream.tick(at: 3.0)), [.heartbeat(mode: 0x07, form: .sdk)])
        XCTAssertTrue(sends(stream.tick(at: 3.1)).isEmpty)
    }

    func testNoAudioWithinThreeSecondsFailsAndLeavesTheMode() {
        var stream = HeyCyanMicrophoneStream()
        _ = stream.start(at: 0)
        XCTAssertTrue(stream.tick(at: 2.9).isEmpty)
        let effects = stream.tick(at: 3.0)
        XCTAssertEqual(effects, [.failedToStart, .send(.control(.setMode(.speechRecognitionStop)))])
        XCTAssertFalse(stream.isOpen)
        XCTAssertEqual(stream.photoBlockedUntil, 3.7)
    }

    func testAStallAndAResume() {
        var stream = HeyCyanMicrophoneStream()
        _ = stream.start(at: 0)
        _ = stream.receive(HeyCyanOpusFrame(payload: packet), at: 0.5)
        XCTAssertEqual(stream.tick(at: 2.0), [.stalled])
        XCTAssertTrue(stream.isOpen, "a stall keeps the camera refused")
        XCTAssertEqual(stream.receive(HeyCyanOpusFrame(payload: packet), at: 2.2), [.resumed, .audio([Data(packet)])])
    }

    func testStopReleasesTheModeAndHoldsTheCameraBriefly() {
        var stream = HeyCyanMicrophoneStream()
        _ = stream.start(at: 0)
        XCTAssertEqual(sends(stream.stop(at: 5)), [.control(.setMode(.speechRecognitionStop))])
        XCTAssertFalse(stream.isOpen)
        XCTAssertEqual(stream.photoBlockedUntil, 5.7)
        XCTAssertTrue(stream.stop(at: 6).isEmpty)
        XCTAssertTrue(stream.receive(HeyCyanOpusFrame(payload: packet), at: 6).isEmpty, "audio after stop is dropped")
    }

    func testDisconnectClosesWithoutSending() {
        var stream = HeyCyanMicrophoneStream()
        _ = stream.start(at: 0)
        stream.disconnected()
        XCTAssertFalse(stream.isOpen)
        XCTAssertNil(stream.photoBlockedUntil)
    }

    func testUnevenFramesAreCounted() {
        var stream = HeyCyanMicrophoneStream()
        _ = stream.start(at: 0)
        _ = stream.receive(HeyCyanOpusFrame(payload: packet + [0x4B]), at: 0.1)
        XCTAssertEqual(stream.unevenFrames, 1)
        XCTAssertEqual(stream.packetsReceived, 1)
    }

    func testTheBeepWindow() {
        var stream = HeyCyanMicrophoneStream()
        _ = stream.start(at: 10)
        XCTAssertTrue(stream.isInBeepWindow(at: 10.5))
        XCTAssertFalse(stream.isInBeepWindow(at: 11.1))
    }

    /// Whether this OS build carries an Opus decoder is not ours to decide; skip where it doesn't.
    func testOpusDecoderWhenAvailable() throws {
        guard let decoder = OpusPacketDecoder() else {
            throw XCTSkip("No Opus decoder on this OS build")
        }
        // A silent CELT frame shape is not guaranteed to decode; the call must not crash, and a
        // result, if any, is 16-bit mono PCM.
        if let pcm = decoder.decode(Data(packet)) {
            XCTAssertEqual(pcm.count % 2, 0)
        }
        XCTAssertNil(decoder.decode(Data()), "empty input decodes to nothing")
    }
}
