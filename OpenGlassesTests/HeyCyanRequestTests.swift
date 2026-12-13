import Foundation
import XCTest
@testable import OpenGlasses

/// Plan IG P2 — every request the app may send, byte for byte, and the do-not-send list.
final class HeyCyanRequestTests: XCTestCase {

    private func frame(_ command: CaptureCommand) throws -> String {
        try command.packet().encoded.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    func testSDKFormsMatchTheSpecsWorkedFrames() throws {
        XCTAssertEqual(try frame(.version(.sdk)), "bc 43 02 00 01 b0 00 00")
        XCTAssertEqual(try frame(.battery(.sdk)), "bc 42 02 00 01 b0 00 00")
        XCTAssertEqual(try frame(.capability(.sdk)), "bc 47 02 00 00 20 01 00")
        XCTAssertEqual(try frame(.heartbeat(mode: 7, form: .sdk)), "bc 45 02 00 c2 40 07 01")
        XCTAssertEqual(try frame(.voiceWakeUp(.read)), "bc 44 02 00 00 20 01 00")
        XCTAssertEqual(try frame(.voiceWakeUp(.set(true))), "bc 44 02 00 c1 10 02 01")
        XCTAssertEqual(try frame(.wearingDetection(.read)), "bc 46 02 00 00 20 01 00")
        XCTAssertEqual(try frame(.photoBlock(index: 0)), "bc fd 03 00 20 00 01 00 00")
    }

    func testShortFormsFromTheFieldReport() throws {
        XCTAssertEqual(try frame(.version(.short)), "bc 43 01 00 7e 80 01")
        XCTAssertEqual(try frame(.battery(.short)), "bc 42 01 00 7e 80 01")
        XCTAssertEqual(try frame(.capability(.short)), "bc 47 01 00 7e 80 01")
        XCTAssertEqual(try frame(.heartbeat(mode: 7, form: .short)), "bc 45 00 00 ff ff")
    }

    func testControlRequests() throws {
        XCTAssertEqual(try frame(.control(.setMode(.photo))), "bc 41 03 00 10 50 02 01 01")
        XCTAssertEqual(try frame(.control(.setMode(.speechRecognitionStop))), "bc 41 03 00 90 57 02 01 0b")
        XCTAssertEqual(CaptureCommand.control(.aiPhoto(quality: .smooth)).payload, [0x02, 0x01, 0x06, 0x02, 0x02])
        XCTAssertEqual(CaptureCommand.control(.aiPhoto(quality: .detailed)).payload, [0x02, 0x01, 0x06, 0x05, 0x05])
        XCTAssertEqual(CaptureCommand.control(.readMediaCounts).payload, [0x02, 0x04])
        XCTAssertEqual(CaptureCommand.control(.readWiFiIP).payload, [0x02, 0x03])
    }

    func testPhotoBlockIndexIsLittleEndianAtOffsetOne() {
        XCTAssertEqual(CaptureCommand.photoBlock(index: 0x0123).payload, [0x01, 0x23, 0x01])
    }

    /// Amendment: every `0x41` payload starts `02`.
    func testEveryControlPayloadStartsWithTwo() {
        var requests: [CaptureCommand.ControlRequest] = [.readMediaCounts, .readWiFiIP]
        requests += HeyCyanPhotoQuality.allCases.map { .aiPhoto(quality: $0) }
        requests += HeyCyanMode.allCases.map { .setMode($0) }
        for request in requests {
            XCTAssertEqual(request.payload.first, 0x02, "\(request)")
        }
        XCTAssertEqual(CaptureCommand.refusal(for: CapturePacket(command: 0x41, payload: [0x01, 0x01, 0x06])),
                       .controlNotASet)
    }

    func testTheDoNotSendListIsEnforcedOnEveryPath() {
        for mode in [HeyCyanMode.ota, .factoryReset, .restart, .restartWiFiPeerToPeer] {
            XCTAssertThrowsError(try CaptureCommand.control(.setMode(mode)).packet()) { error in
                XCTAssertEqual(error as? CaptureCommand.Refusal, .destructiveMode(mode.rawValue))
            }
        }
        for opcode: UInt8 in [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0xFC] {
            XCTAssertEqual(CaptureCommand.refusal(for: CapturePacket(command: opcode, payload: [0x02])),
                           .firmwareUpdate(opcode: opcode))
        }
        for opcode: UInt8 in [0x71, 0x72] {
            XCTAssertEqual(CaptureCommand.refusal(for: CapturePacket(command: opcode, payload: [])),
                           .authorisation(opcode: opcode))
        }
        // Harmless modes pass.
        XCTAssertNoThrow(try CaptureCommand.control(.setMode(.photo)).packet())
        XCTAssertNoThrow(try CaptureCommand.control(.setMode(.findDevice)).packet())
    }

    func testInferredRequestsAreMarked() {
        XCTAssertTrue(CaptureCommand.control(.readWiFiIP).isInferred)
        XCTAssertTrue(CaptureCommand.control(.setMode(.videoStart)).isInferred)
        XCTAssertTrue(CaptureCommand.control(.setMode(.speechRecognition)).isInferred)
        XCTAssertFalse(CaptureCommand.control(.setMode(.photo)).isInferred)
        XCTAssertFalse(CaptureCommand.control(.aiPhoto(quality: .quick)).isInferred)
        XCTAssertFalse(CaptureCommand.control(.readMediaCounts).isInferred)
        XCTAssertFalse(CaptureCommand.version(.sdk).isInferred)
    }

    /// The session's opening sequence sends nothing inferred and nothing on the do-not-send list.
    func testTheOpeningSequenceSendsOnlyAttestedRequests() {
        var machine = HeyCyanSessionMachine()
        machine.makeTimeSync = { HeyCyanTimeSync(date: Date(timeIntervalSince1970: 0), timeZone: .gmt, languageCode: "en", regionCode: nil) }
        var sent: [CaptureCommand] = []
        for (index, input) in [HeyCyanSessionMachine.Input.connectRequested, .linkConnected, .serialChannelReady].enumerated() {
            sent += machine.handle(input, at: Double(index)).compactMap { if case .send(let c) = $0 { return c }; return nil }
        }
        for step in 1...10 {
            sent += machine.handle(.tick, at: 3 + Double(step) * 0.2).compactMap { if case .send(let c) = $0 { return c }; return nil }
        }
        XCTAssertEqual(sent.count, 5)
        for command in sent {
            XCTAssertFalse(command.isInferred, "\(command)")
            XCTAssertNoThrow(try command.packet())
        }
    }
}
