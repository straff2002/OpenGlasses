import XCTest
@testable import OpenGlasses

/// The Even G2 frame codec against the vendor's published example frames (`EvenFixture`), and the
/// splitting and joining of long messages.
final class EvenPacketTests: XCTestCase {

    private func payload(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) }
    }

    private func split(_ payload: [UInt8], limit: Int, sequence: UInt8 = 9,
                       file: StaticString = #filePath, line: UInt = #line) throws -> [EvenPacket] {
        try XCTUnwrap(EvenPacket.fragments(service: EvenService.evenHub, flags: EvenFlags.request,
                                           sequence: sequence, payload: payload, maximumWriteLength: limit),
                      file: file, line: line)
    }

    /// A long message from the glasses, as its frames.
    private func reply(_ payload: [UInt8], sequence: UInt8 = 9, limit: Int = 60) throws -> [[UInt8]] {
        try split(payload, limit: limit, sequence: sequence).map { packet in
            EvenPacket(type: EvenPacket.replyType, sequence: packet.sequence, packetTotal: packet.packetTotal,
                       packetSerial: packet.packetSerial, service: packet.service, flags: 0, body: packet.body,
                       crc: packet.crc).encoded()
        }
    }

    // MARK: - One frame

    func testEveryExampleFrameDecodesAndEncodesBackToItself() throws {
        let frames: [String] = [
            EvenFixture.signInRequest, EvenFixture.signInPushForMagic42, EvenFixture.signInAccepted,
            EvenFixture.signInPush, EvenFixture.timeSyncRequest, EvenFixture.timeSyncReply,
            EvenFixture.createPage, EvenFixture.createPageReply, EvenFixture.heartbeat,
            EvenFixture.heartbeatReply, EvenFixture.shutDownPage, EvenFixture.shutDownPageReply,
            EvenFixture.click,
        ]
        for frame in frames {
            let packet = try XCTUnwrap(EvenPacket.decode(EvenFixture.bytes(frame)), frame)
            XCTAssertEqual(EvenFixture.hex(packet.encoded()), frame)
        }
    }

    func testTheServiceAndTheFlagsAreSeparateBytes() throws {
        let create = try XCTUnwrap(EvenPacket.decode(EvenFixture.bytes(EvenFixture.createPage)))
        XCTAssertEqual(create.service, 0xE0)
        XCTAssertEqual(create.flags, 0x20)
        XCTAssertFalse(create.isNotification)
        XCTAssertFalse(create.isFromGlasses)
        let push = try XCTUnwrap(EvenPacket.decode(EvenFixture.bytes(EvenFixture.signInPush)))
        XCTAssertEqual(push.service, 0x80)
        XCTAssertTrue(push.isNotification)
        XCTAssertTrue(push.isFromGlasses)
        XCTAssertEqual(push.resultCode, 0)
    }

    func testABadChecksumIsRefused() {
        var frame = EvenFixture.bytes(EvenFixture.createPageReply)
        frame[frame.count - 1] ^= 0xFF
        XCTAssertNil(EvenPacket.decode(frame))
        var body = EvenFixture.bytes(EvenFixture.createPageReply)
        body[9] ^= 0x01
        XCTAssertNil(EvenPacket.decode(body))
    }

    func testABadHeaderIsRefused() {
        let good = EvenFixture.bytes(EvenFixture.createPageReply)
        let changes: [(Int, UInt8, String)] = [
            (0, 0xAB, "first byte"), (1, 0x32, "type"), (1, 0x13, "type"), (4, 0, "no packets"),
            (5, 0, "serial from 1"), (5, 2, "serial past the total"), (7, 0x40, "reserved flag"),
            (7, 0x80, "reserved flag"),
        ]
        for (index, value, what) in changes {
            var frame = good
            frame[index] = value
            XCTAssertNil(EvenPacket.decode(frame), what)
        }
        XCTAssertNil(EvenPacket.decode([]))
        XCTAssertNil(EvenPacket.decode(Array(good.prefix(7))))
        XCTAssertNil(EvenPacket.decode(Array(good.dropLast())), "shorter than it declares")
    }

    func testPaddingAfterTheDeclaredLengthIsIgnored() {
        let good = EvenFixture.bytes(EvenFixture.createPageReply)
        XCTAssertEqual(EvenPacket.decode(good + [0, 0, 0]), EvenPacket.decode(good))
    }

    func testAFailureCodeIsReadWithoutAPayload() throws {
        let packet = try XCTUnwrap(EvenPacket.decode(EvenFixture.refusal(service: 0xE0, sequence: 12, code: 5)))
        XCTAssertEqual(packet.resultCode, 5)
        XCTAssertEqual(packet.sequence, 12)
        XCTAssertEqual(packet.body, [])
        XCTAssertNil(packet.crc)
    }

    // MARK: - Splitting

    func testLongMessagesRoundTripAtSeveralWriteLengths() throws {
        for limit in [11, 20, 23, 64, 182, 244, 263, 512] {
            for count in [1, 9, 10, 11, 12, 243, 500, 700] {
                let original = payload(count)
                let packets = try split(original, limit: limit)
                XCTAssertTrue(packets.allSatisfy { $0.encoded().count <= limit }, "\(count) at \(limit)")
                XCTAssertEqual(packets.map(\.packetSerial), (1...packets.count).map { UInt8($0) })
                XCTAssertTrue(packets.allSatisfy { !$0.body.isEmpty })
                let read = packets.compactMap { EvenPacket.decode($0.encoded()) }
                XCTAssertEqual(read, packets)
                XCTAssertEqual(EvenPacket.reassemble(read.reversed()), original, "\(count) at \(limit)")
            }
        }
    }

    func testOnlyTheLastPacketCarriesTheChecksumAndItCoversTheWholeMessage() throws {
        let original = payload(500)
        let packets = try split(original, limit: 244)
        XCTAssertEqual(packets.count, 3)
        XCTAssertEqual(packets.dropLast().map(\.crc), [nil, nil])
        XCTAssertEqual(packets.last?.crc, CRC16CCITT.compute(original))
        XCTAssertEqual(Int(packets[0].encoded()[3]), packets[0].body.count, "no checksum in the first length")
        XCTAssertEqual(Int(packets[2].encoded()[3]), packets[2].body.count + 2)
    }

    /// The contract's own packet counts for text updates at a 244-byte write.
    func testTextUpdatesSplitIntoThePublishedNumberOfPackets() throws {
        let page = EvenFixture.contractPage
        for (bytes, expected) in [(13, 1), (243, 2), (263, 2), (1_999, 9)] {
            let payload = EvenHubCommands.updateText(page, text: String(repeating: "x", count: bytes), magic: 42)
            XCTAssertEqual(try split(payload, limit: 244).count, expected, "\(bytes) bytes of text")
        }
    }

    /// Published by the vendor: a packet carries up to `min(255, write length - 8)` bytes after its header.
    func testAPacketIsAsLongAsTheWriteAllowsAndNeverPastItsLengthByte() throws {
        let payload = [UInt8](repeating: 7, count: 1_000)
        for (limit, expected) in [(182, 182), (244, 244), (263, 263), (512, 263)] {
            let packets = try split(payload, limit: limit)
            XCTAssertGreaterThan(packets.count, 1)
            XCTAssertEqual(packets.first?.encoded().count, expected, "at \(limit)")
        }
    }

    func testWhatCannotBeSentIsRefused() {
        func fragments(_ payload: [UInt8], _ limit: Int) -> [EvenPacket]? {
            EvenPacket.fragments(service: 0xE0, flags: 0x20, sequence: 1, payload: payload, maximumWriteLength: limit)
        }
        XCTAssertNil(fragments([], 244), "an empty message")
        XCTAssertNil(fragments([1], 10), "no room beside the header")
        XCTAssertNil(fragments([UInt8](repeating: 0, count: 32_769), 512))
        XCTAssertNil(fragments([UInt8](repeating: 0, count: 2_000), 11), "more than 255 packets")
    }

    // MARK: - Joining

    func testTheTwoTemplesAreNeverMixed() throws {
        let leftMessage = payload(120), rightMessage = Array(payload(130).reversed())
        let left = try reply(leftMessage), right = try reply(rightMessage)
        XCTAssertEqual(left.count, right.count)
        var reassembler = EvenReassembler()
        var done: [EvenSide: [UInt8]] = [:]
        for index in left.indices {
            if let message = reassembler.append(left[index], from: .left, at: 0) { done[.left] = message.payload }
            if let message = reassembler.append(right[index], from: .right, at: 0) { done[.right] = message.payload }
        }
        XCTAssertEqual(done[.left], leftMessage)
        XCTAssertEqual(done[.right], rightMessage)
        XCTAssertEqual(reassembler.pendingCount, 0)
    }

    func testAGapOrARepeatDropsTheMessage() throws {
        let frames = try reply(payload(160))
        XCTAssertGreaterThan(frames.count, 2)
        var gap = EvenReassembler()
        XCTAssertNil(gap.append(frames[0], from: .left, at: 0))
        XCTAssertNil(gap.append(frames[2], from: .left, at: 0))
        XCTAssertEqual(gap.pendingCount, 0)
        var again = EvenReassembler()
        for index in [0, 1, 1, 2] { XCTAssertNil(again.append(frames[index], from: .left, at: 0)) }
    }

    func testAJoinedMessageWithABadChecksumIsDropped() throws {
        var frames = try reply(payload(160))
        frames[0][8] ^= 0x01
        var reassembler = EvenReassembler()
        XCTAssertTrue(frames.allSatisfy { reassembler.append($0, from: .left, at: 0) == nil })
        XCTAssertEqual(reassembler.pendingCount, 0)
    }

    func testAMessageNotFinishedInThreeSecondsIsDropped() throws {
        let frames = try reply(payload(80))
        XCTAssertEqual(frames.count, 2)
        var slow = EvenReassembler()
        XCTAssertNil(slow.append(frames[0], from: .left, at: 0))
        XCTAssertNil(slow.append(frames[1], from: .left, at: 3.1))
        var inTime = EvenReassembler()
        XCTAssertNil(inTime.append(frames[0], from: .left, at: 0))
        XCTAssertNotNil(inTime.append(frames[1], from: .left, at: 2.9))
    }

    func testAFailureCodeDropsWhatWasGathered() throws {
        let frames = try reply(payload(80), sequence: 12)
        var reassembler = EvenReassembler()
        XCTAssertNil(reassembler.append(frames[0], from: .left, at: 0))
        let refusal = EvenFixture.refusal(service: EvenService.evenHub, sequence: 12, code: 3)
        let message = reassembler.append(refusal, from: .left, at: 0)
        XCTAssertEqual(message?.resultCode, 3)
        XCTAssertEqual(message?.payload, [])
        XCTAssertEqual(reassembler.pendingCount, 0)
        XCTAssertNil(reassembler.append(frames[1], from: .left, at: 0))
    }

    func testOnlyFourUnfinishedMessagesAreKeptForATemple() throws {
        var reassembler = EvenReassembler()
        for sequence in UInt8(1)...6 {
            XCTAssertNil(reassembler.append(try reply(payload(80), sequence: sequence)[0], from: .left, at: 0))
        }
        XCTAssertEqual(reassembler.pendingCount, 4)
        XCTAssertNil(reassembler.append(try reply(payload(80), sequence: 1)[0], from: .right, at: 0))
        XCTAssertEqual(reassembler.pendingCount, 5, "the other temple has its own")
        reassembler.drop(.left)
        XCTAssertEqual(reassembler.pendingCount, 1)
    }

    func testOurOwnRequestsAreNotReadAsMessages() {
        var reassembler = EvenReassembler()
        XCTAssertNil(reassembler.append(EvenFixture.bytes(EvenFixture.signInRequest), from: .left, at: 0))
    }
}
