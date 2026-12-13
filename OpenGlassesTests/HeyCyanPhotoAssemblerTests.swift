import Foundation
import XCTest
@testable import OpenGlasses

/// Plan IG P2 — joining photo blocks: start at block 0, in order, stable total, duplicates and late
/// tails ignored, caps, JPEG validation.
final class HeyCyanPhotoAssemblerTests: XCTestCase {

    /// An invented JPEG-shaped body split into blocks of `size` bytes.
    static func blocks(bodyLength: Int = 2500, size: Int = 1013) -> [HeyCyanPhotoBlock] {
        var body = [UInt8](repeating: 0x42, count: bodyLength)
        body[0] = 0xFF; body[1] = 0xD8
        body[bodyLength - 2] = 0xFF; body[bodyLength - 1] = 0xD9
        let chunks = stride(from: 0, to: bodyLength, by: size).map { Array(body[$0..<min($0 + size, bodyLength)]) }
        return chunks.enumerated().map {
            HeyCyanPhotoBlock(total: UInt16(chunks.count), index: UInt16($0.offset), data: $0.element)
        }
    }

    func testInOrderBlocksCompleteAValidJPEG() {
        let blocks = Self.blocks()
        var assembler = HeyCyanPhotoAssembler()
        XCTAssertEqual(assembler.accept(blocks[0]), .requestNext(1))
        XCTAssertEqual(assembler.accept(blocks[1]), .requestNext(2))
        guard case .complete(let data) = assembler.accept(blocks[2]) else { return XCTFail() }
        XCTAssertEqual(data.count, 2500)
        XCTAssertEqual(assembler.accept(blocks[2]), .ignored(.alreadyFinished), "duplicate completion is ignored")
    }

    func testOnlyBlockZeroStartsAnAttempt() {
        let blocks = Self.blocks()
        var assembler = HeyCyanPhotoAssembler()
        XCTAssertEqual(assembler.accept(blocks[2]), .ignored(.waitingForFirstBlock(index: 2)), "late tail of an earlier attempt")
        XCTAssertEqual(assembler.accept(blocks[0]), .requestNext(1))
    }

    func testDuplicatesAndOutOfOrderBlocksAreIgnored() {
        let blocks = Self.blocks()
        var assembler = HeyCyanPhotoAssembler()
        _ = assembler.accept(blocks[0])
        XCTAssertEqual(assembler.accept(blocks[0]), .ignored(.duplicate(index: 0)))
        XCTAssertEqual(assembler.accept(blocks[2]), .ignored(.outOfOrder(index: 2)))
        XCTAssertEqual(assembler.wanted, 1)
        XCTAssertEqual(assembler.accept(blocks[1]), .requestNext(2))
    }

    func testAChangedOrZeroTotalEndsTheAttempt() {
        let blocks = Self.blocks()
        var assembler = HeyCyanPhotoAssembler()
        _ = assembler.accept(blocks[0])
        XCTAssertEqual(assembler.accept(HeyCyanPhotoBlock(total: 9, index: 1, data: [1])), .failed(.totalChanged(from: 3, to: 9)))

        var second = HeyCyanPhotoAssembler()
        _ = second.accept(blocks[0])
        XCTAssertEqual(second.accept(HeyCyanPhotoBlock(total: 0, index: 1, data: [1])), .failed(.transferEndedByGlasses))

        var third = HeyCyanPhotoAssembler()
        XCTAssertEqual(third.accept(HeyCyanPhotoBlock(total: 0, index: 0, data: [1])), .failed(.transferEndedByGlasses))
    }

    func testEmptyDataAndIndexPastTotal() {
        var assembler = HeyCyanPhotoAssembler()
        XCTAssertEqual(assembler.accept(HeyCyanPhotoBlock(total: 2, index: 0, data: [])), .failed(.emptyBlock(index: 0)))
        var second = HeyCyanPhotoAssembler()
        XCTAssertEqual(second.accept(HeyCyanPhotoBlock(total: 0x0101, index: 0, data: [1])), .failed(.tooLarge),
                       "more than the block cap")
    }

    func testNotAJPEGFails() {
        var assembler = HeyCyanPhotoAssembler()
        XCTAssertEqual(assembler.accept(HeyCyanPhotoBlock(total: 1, index: 0, data: [0x00, 0x01, 0x02, 0x03])),
                       .failed(.notAJPEG))
        XCTAssertTrue(HeyCyanPhotoAssembler.isJPEG([0xFF, 0xD8, 0x00, 0xFF, 0xD9]))
        XCTAssertFalse(HeyCyanPhotoAssembler.isJPEG([0xFF, 0xD8, 0xFF, 0xD9].dropLast() + [0x00]))
    }

    func testTheFourMebibyteCap() {
        var assembler = HeyCyanPhotoAssembler()
        let big = [UInt8](repeating: 0, count: 1013)
        var outcome = HeyCyanPhotoAssembler.Outcome.requestNext(0)
        var index: UInt16 = 0
        // 200 blocks × 1013 bytes stays under 4 MiB, so the block cap is what bites first in practice;
        // here a single oversized block proves the byte cap.
        outcome = assembler.accept(HeyCyanPhotoBlock(total: 2, index: index,
                                                     data: [UInt8](repeating: 0, count: HeyCyanPhotoAssembler.maxBytes + 1)))
        XCTAssertEqual(outcome, .failed(.tooLarge))
        index += 1
        XCTAssertFalse(big.isEmpty)
    }
}
