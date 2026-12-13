import Foundation
import XCTest
@testable import OpenGlasses

/// The capture-protocol codec (Plan CQ P4, corrected by Plan IG P2 against
/// `docs/heycyan-protocol.md`): CRC, frame layout, reassembly and the `0x41` reply.
///
/// The worked frames below are the spec's own (§3.1, §4.13), whose CRCs were checked there; the
/// rest are invented payloads.
final class CaptureProtocolTests: XCTestCase {

    private func bytes(_ hex: String) -> [UInt8] {
        hex.split(separator: " ").map { UInt8($0, radix: 16)! }
    }

    // MARK: - CRC-16/MODBUS

    func testCRCMatchesThePublishedCheckValue() {
        // The catalogue's check value for CRC-16/MODBUS: "123456789" → 0x4B37.
        XCTAssertEqual(CRC16Modbus.compute(Array("123456789".utf8)), 0x4B37)
    }

    func testCRCOfEmptyInputIsTheInitialValueAndTheSDKsEmptyFrame() {
        XCTAssertEqual(CRC16Modbus.compute([]), 0xFFFF)
        // The SDK writes `bc <cmd> 00 00 ff ff` for an empty payload; one rule covers it.
        XCTAssertEqual(CapturePacket(command: 0x45).encoded, bytes("bc 45 00 00 ff ff"))
    }

    func testTheSpecsExampleCRC() {
        XCTAssertEqual(CRC16Modbus.compute([0x00, 0x00]), 0xB001)
    }

    // MARK: - Frame encode / decode

    func testWorkedFramesFromTheSpec() {
        let cases: [(UInt8, String, String)] = [
            (0x43, "00 00", "bc 43 02 00 01 b0 00 00"),
            (0x41, "02 01 01", "bc 41 03 00 10 50 02 01 01"),
            (0x41, "02 01 06", "bc 41 03 00 51 92 02 01 06"),
            (0x41, "02 01 04 02", "bc 41 04 00 d3 5d 02 01 04 02"),
            (0x41, "02 01 09", "bc 41 03 00 11 96 02 01 09"),
            (0x41, "02 01 0b", "bc 41 03 00 90 57 02 01 0b"),
            (0xFD, "01 00 00", "bc fd 03 00 20 00 01 00 00"),
            (0x40, "31 02 03 04 05 06 01 03 01", "bc 40 09 00 bc 44 31 02 03 04 05 06 01 03 01"),
            (0x42, "00 00", "bc 42 02 00 01 b0 00 00"),
            (0x45, "07 01", "bc 45 02 00 c2 40 07 01"),
            (0x45, "04 01", "bc 45 02 00 c2 b0 04 01"),
            (0x44, "01 00", "bc 44 02 00 00 20 01 00"),
            (0x44, "02 01", "bc 44 02 00 c1 10 02 01"),
            (0x46, "01 00", "bc 46 02 00 00 20 01 00"),
            (0x47, "01 00", "bc 47 02 00 00 20 01 00"),
            (0x51, "01", "bc 51 01 00 7e 80 01"),
            (0x2E, "00", "bc 2e 01 00 bf 40 00"),
        ]
        for (command, payload, frame) in cases {
            XCTAssertEqual(CapturePacket(command: command, payload: bytes(payload)).encoded, bytes(frame),
                           "opcode \(String(format: "%02x", command))")
        }
    }

    func testRoundTripAndLittleEndianLength() {
        for length in [0, 1, 6, 255, 256, 1018] {
            let packet = CapturePacket(command: 0x59, payload: (0..<length).map { UInt8($0 % 256) })
            let decoded = CapturePacket.decode(packet.encoded)
            XCTAssertEqual(decoded?.packet, packet)
            XCTAssertEqual(decoded?.consumed, packet.encoded.count)
            XCTAssertEqual(decoded?.crcMatches, true)
        }
        let long = CapturePacket(command: 0x41, payload: [UInt8](repeating: 0, count: 300))
        XCTAssertEqual(long.encoded[2], 0x2C)
        XCTAssertEqual(long.encoded[3], 0x01)
    }

    func testDecodeRejectsBadSentinelTruncationAndOversizeButKeepsACRCMismatch() {
        let good = CapturePacket(command: 0x41, payload: [0x01, 0x02, 0x03]).encoded
        var badSentinel = good
        badSentinel[0] = 0x00
        XCTAssertNil(CapturePacket.decode(badSentinel))
        XCTAssertNil(CapturePacket.decode(Array(good.dropLast())))
        XCTAssertNil(CapturePacket.decode([]))
        XCTAssertNil(CapturePacket.decode([0xBC, 0x41, 0x01, 0x10, 0, 0]), "4097 bytes announced")

        var corrupt = good
        corrupt[corrupt.count - 1] ^= 0xFF
        let decoded = CapturePacket.decode(corrupt)
        XCTAssertNotNil(decoded, "a CRC mismatch is logged, not dropped (§3.2)")
        XCTAssertEqual(decoded?.crcMatches, false)
    }

    func testChunkingIsLosslessAndDefaultsToTheTwentyByteFloor() {
        let packet = CapturePacket(command: 0xFD, payload: [UInt8](repeating: 0x5A, count: 1018))
        let chunks = packet.chunked()
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 20 })
        XCTAssertEqual(chunks.flatMap { $0 }, packet.encoded)
        XCTAssertEqual(CapturePacket(command: 0x41, payload: [1]).chunked().count, 1)
    }

    // MARK: - Reassembly (§3.3)

    private func feed(_ assembler: inout CaptureFrameAssembler, _ notifies: [[UInt8]], at now: TimeInterval = 0) -> [CapturePacket] {
        notifies.flatMap { assembler.append($0, at: now) }.compactMap {
            if case .frame(let packet, _) = $0 { return packet }
            return nil
        }
    }

    func testAPhotoBlockSplitIntoFiveNotifiesIsReassembled() {
        let packet = CapturePacket(command: 0xFD, payload: [0x01, 0x05, 0x00, 0x00, 0x00] + (0..<1013).map { UInt8($0 % 251) })
        var assembler = CaptureFrameAssembler()
        let notifies = packet.chunked(size: 244)
        XCTAssertEqual(notifies.count, 5)
        XCTAssertEqual(feed(&assembler, notifies), [packet])
        XCTAssertFalse(assembler.isFrameInFlight)
        XCTAssertEqual(assembler.discardedBytes, 0)
    }

    /// The field-report failure: JPEG data that happens to begin a notify with `0xBC`. A reader that
    /// treats a leading `0xBC` as a new frame while one is in flight loses the photo.
    func testAContinuationNotifyStartingWithBCIsAppendedNotTreatedAsAFrame() {
        var body = [UInt8](repeating: 0x11, count: 300)
        body[244 - 6 - 5] = 0xBC // the first byte of the second notify
        body[244 - 6 - 5 + 1] = 0x41
        let packet = CapturePacket(command: 0xFD, payload: [0x01, 0x01, 0x00, 0x00, 0x00] + body)
        let notifies = packet.chunked(size: 244)
        XCTAssertEqual(notifies[1].first, 0xBC, "fixture: the continuation must start with 0xBC")
        var assembler = CaptureFrameAssembler()
        XCTAssertEqual(feed(&assembler, notifies), [packet])
    }

    func testSeveralFramesInOneNotifyAndABoundaryMidNotify() {
        let a = CapturePacket(command: 0x73, payload: [0x02])
        let b = CapturePacket(command: 0x42, payload: [0x64, 0x01])
        let c = CapturePacket(command: 0x41, payload: [0x03])
        var assembler = CaptureFrameAssembler()
        XCTAssertEqual(feed(&assembler, [a.encoded + b.encoded + c.encoded]), [a, b, c])

        let stream = a.encoded + b.encoded
        let split = a.encoded.count + 3 // inside b's header
        XCTAssertEqual(feed(&assembler, [Array(stream[0..<split])]), [a])
        XCTAssertTrue(assembler.isFrameInFlight, "a header split across notifies is kept")
        XCTAssertEqual(feed(&assembler, [Array(stream[split...])]), [b])
    }

    func testIdleBytesBeforeASentinelAreReportedAndSkipped() {
        let good = CapturePacket(command: 0x41, payload: [0x02, 0x04])
        var assembler = CaptureFrameAssembler()
        let outputs = assembler.append([0x00, 0x11, 0x22] + good.encoded, at: 0)
        XCTAssertEqual(outputs, [.unframed([0x00, 0x11, 0x22]), .frame(good, crcMatches: true)])
        XCTAssertEqual(assembler.discardedBytes, 3)
    }

    func testAShortNotifyStartingWithBCIsDropped() {
        var assembler = CaptureFrameAssembler()
        XCTAssertEqual(assembler.append([0xBC, 0x41, 0x01], at: 0), [])
        XCTAssertFalse(assembler.isFrameInFlight)
        XCTAssertEqual(assembler.discards, [.shortNotify])
    }

    func testAnOversizeHeaderIsDroppedAndTheReaderResyncs() {
        let good = CapturePacket(command: 0x73, payload: [0x05, 0x50])
        var assembler = CaptureFrameAssembler()
        let packets = feed(&assembler, [[0xBC, 0x41, 0x01, 0x10, 0x00, 0x00] + good.encoded])
        XCTAssertEqual(packets, [good])
        XCTAssertTrue(assembler.discards.contains(.oversizeHeader))
    }

    func testAStalePartialFrameIsDroppedAfterTwoSeconds() {
        let partial = Array(CapturePacket(command: 0xFD, payload: [UInt8](repeating: 1, count: 100)).encoded.prefix(40))
        var assembler = CaptureFrameAssembler()
        _ = assembler.append(partial, at: 10)
        XCTAssertTrue(assembler.isFrameInFlight)
        XCTAssertFalse(assembler.expireStale(at: 11.9))
        XCTAssertTrue(assembler.expireStale(at: 12.1))
        XCTAssertFalse(assembler.isFrameInFlight)
        // And the next frame reads cleanly.
        let next = CapturePacket(command: 0x42, payload: [0x50])
        XCTAssertEqual(feed(&assembler, [next.encoded], at: 12.2), [next])
    }

    func testACRCMismatchIsDeliveredFlaggedAndDoesNotSwallowTheNext() {
        var corrupt = CapturePacket(command: 0x41, payload: [0x02, 0x01, 0x06]).encoded
        corrupt[4] ^= 0xFF
        let good = CapturePacket(command: 0x73, payload: [0x02])
        var assembler = CaptureFrameAssembler()
        let outputs = assembler.append(corrupt + good.encoded, at: 0)
        XCTAssertEqual(outputs.count, 2)
        XCTAssertEqual(outputs.last, .frame(good, crcMatches: true))
        if case .frame(_, let matches) = outputs[0] { XCTAssertFalse(matches) } else { XCTFail() }
    }

    func testResetDropsAPartialFrame() {
        var assembler = CaptureFrameAssembler()
        _ = assembler.append(Array(CapturePacket(command: 0x41, payload: [2, 1, 6]).encoded.prefix(7)), at: 0)
        XCTAssertTrue(assembler.isFrameInFlight)
        assembler.reset()
        XCTAssertFalse(assembler.isFrameInFlight)
    }

    // MARK: - Control replies (§4.2.2, §2.3)

    func testTheOneByteThreeIsLockedAndNothingElseIs() {
        XCTAssertEqual(CaptureControlReply.parse([0x03]), .locked)
        XCTAssertNotEqual(CaptureControlReply.parse([0x02, 0x03]), .locked)
        XCTAssertNotEqual(CaptureControlReply.parse([0x03, 0x00]), .locked)
        XCTAssertEqual(CaptureControlReply.parse([]), .unreadable(payload: []))
        XCTAssertFalse(CaptureControlReply.locked.showsUnlocked)
    }

    /// Hardware acknowledges accepted commands with `ff ff`; the SDK would call that "not handled".
    /// Both readings are kept, and neither decides anything.
    func testAnFFFFAcknowledgementIsAnAcknowledgementWithBothReadingsKept() {
        guard case .mode(let ack) = CaptureControlReply.parse([0x02, 0x01, 0x01, 0xFF, 0xFF]) else {
            return XCTFail("expected a mode acknowledgement")
        }
        XCTAssertTrue(ack.echoes(.photo))
        XCTAssertFalse(ack.echoes(.aiPhoto))
        XCTAssertEqual(ack.status, 0xFF)
        XCTAssertEqual(ack.currentMode, 0xFF)
        XCTAssertEqual(ack.sdkReading, .notAccepted(status: 0xFF, currentMode: 0xFF))
        XCTAssertTrue(CaptureControlReply.mode(ack).showsUnlocked)
    }

    func testModeRepliesNeverReadAMissingByteAsZero() {
        XCTAssertEqual(CaptureControlReply.parse([0x02, 0x01, 0x06]),
                       .mode(.init(mode: 0x06, status: nil, currentMode: nil)))
        XCTAssertEqual(CaptureControlReply.parse([0x02, 0x01, 0x06, 0x00]),
                       .mode(.init(mode: 0x06, status: 0x00, currentMode: nil)))
        guard case .mode(let ack) = CaptureControlReply.parse([0x02, 0x01, 0x06, 0x00, 0x06]) else { return XCTFail() }
        XCTAssertEqual(ack.sdkReading, .accepted(currentMode: 0x06))
    }

    func testShortSetAcknowledgementsFromTheField() {
        // BV100: `bc 41 02 00 <crc> 02 02` and `… 02 06`.
        XCTAssertEqual(CaptureControlReply.parse([0x02, 0x02]), .setAcknowledged(dataType: 0x02))
        XCTAssertEqual(CaptureControlReply.parse([0x02, 0x06]), .setAcknowledged(dataType: 0x06))
        XCTAssertEqual(CaptureControlReply.parse([0x02]), .unreadable(payload: [0x02]))
    }

    func testTypedRepliesAndTheirMinimumLengths() {
        XCTAssertEqual(CaptureControlReply.parse([0x02, 0x04, 0x05, 0x00, 0x02, 0x00, 0x01, 0x01]),
                       .mediaCounts(photos: 5, videos: 2, audio: 257))
        XCTAssertEqual(CaptureControlReply.parse([0x02, 0x04, 0x05, 0x00]), .unreadable(payload: [0x02, 0x04, 0x05, 0x00]))
        XCTAssertEqual(CaptureControlReply.parse([0x02, 0x02, 0x5A, 0x3C, 0x00]), .videoLimits(angle: 0x5A, seconds: 60))
        XCTAssertEqual(CaptureControlReply.parse([0x02, 0x06, 0x00, 0x10, 0x0E]), .audioLimit(seconds: 3600))
        XCTAssertEqual(CaptureControlReply.parse([0x02, 0x03, 0x00, 192, 168, 31, 3]), .wiFiIP([192, 168, 31, 3]))
        XCTAssertEqual(CaptureControlReply.parse([0x02, 0x05, 0x00]), .acknowledged(dataType: 0x05))
    }

    func testRoutingByOpcode() {
        XCTAssertEqual(CaptureNotification.from(CapturePacket(command: 0x41, payload: [0x03])), .control(.locked))
        XCTAssertEqual(CaptureNotification.from(CapturePacket(command: 0x40, payload: [])), .timeSyncAcknowledged)
        XCTAssertEqual(CaptureNotification.from(CapturePacket(command: 0x42, payload: [])), .malformed(opcode: 0x42, payload: []))
        XCTAssertEqual(CaptureNotification.from(CapturePacket(command: 0x12, payload: [0x04])),
                       .unrecognised(opcode: 0x12, payload: [0x04]))
        XCTAssertEqual(CaptureNotification.from(CapturePacket(command: 0x44, payload: [0x01])), .voiceWakeUp(on: nil))
        XCTAssertEqual(CaptureNotification.from(CapturePacket(command: 0x46, payload: [0x01, 0x01])), .wearingDetection(on: true))
    }
}
