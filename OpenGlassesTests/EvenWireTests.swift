import XCTest
@testable import OpenGlasses

/// The small protobuf writer and reader the Even G2 commands use.
final class EvenWireTests: XCTestCase {

    func testVarintsRoundTrip() {
        for value: UInt64 in [0, 1, 127, 128, 300, 16_383, 16_384, 1_700_000_000, UInt64.max] {
            var reader = EvenWire.Reader(EvenWire.varint(value))
            XCTAssertEqual(reader.readVarint(), value)
            XCTAssertTrue(reader.isAtEnd)
        }
        XCTAssertEqual(EvenWire.varint(300), [0xAC, 0x02])
        XCTAssertEqual(EvenWire.varint(UInt64(bitPattern: -14)).count, 10, "a negative number takes ten bytes")
    }

    func testAZeroIsLeftOutUnlessAskedFor() {
        XCTAssertEqual(EvenWire.number(1, 0), [])
        XCTAssertEqual(EvenWire.number(1, 0, evenIfZero: true), [0x08, 0x00])
        XCTAssertEqual(EvenWire.text(1, ""), [])
        XCTAssertEqual(EvenWire.bytes(3, []), [0x1A, 0x00], "an empty message is still said")
    }

    func testFieldsAreReadByNumberAndUnknownOnesPassedOver() throws {
        let nested = EvenWire.number(1, 5)
        var bytes = EvenWire.number(1, 7) + EvenWire.bytes(3, nested) + EvenWire.number(200, 1)
        bytes += EvenWire.varint(9 << 3 | 5) + [1, 2, 3, 4]
        bytes += EvenWire.varint(10 << 3 | 1) + [1, 0, 0, 0, 0, 0, 0, 0]
        let message = try XCTUnwrap(EvenWire.Message(bytes))
        XCTAssertEqual(message.numbers, [1, 3, 9, 10, 200])
        XCTAssertEqual(message.number(1), .value(7))
        XCTAssertEqual(message.number(2), .absent)
        XCTAssertEqual(message.numberOrZero(2), 0)
        XCTAssertEqual(message.message(3)?.number(1), .value(5))
        XCTAssertEqual(message.fields.last { $0.number == 9 }?.value, .fixed32(0x0403_0201))
        XCTAssertEqual(message.fields.last { $0.number == 10 }?.value, .fixed64(1))
    }

    func testAFieldOfTheWrongKindOrSentTwiceIsNotReadAsZero() throws {
        let twice = try XCTUnwrap(EvenWire.Message(EvenWire.number(1, 7) + EvenWire.number(1, 7)))
        XCTAssertEqual(twice.number(1), .invalid)
        XCTAssertNil(twice.numberOrZero(1))
        let wrong = try XCTUnwrap(EvenWire.Message(EvenWire.bytes(1, [1])))
        XCTAssertNil(wrong.numberOrZero(1))
        let number = try XCTUnwrap(EvenWire.Message(EvenWire.number(3, 1)))
        XCTAssertEqual(number.bytes(3), .invalid)
        XCTAssertNil(number.message(3))
    }

    func testAnythingCutShortIsRefusedWhole() {
        let good = EvenWire.number(1, 300) + EvenWire.bytes(3, [1, 2, 3])
        XCTAssertNotNil(EvenWire.Message(good))
        for length in [1, 2, 4, 5, 7] {
            XCTAssertNil(EvenWire.Message(Array(good.prefix(length))), "\(length) bytes")
        }
        XCTAssertNil(EvenWire.Message([0x1A, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]),
                     "a length past the end")
        XCTAssertNil(EvenWire.Message([0x00, 0x00]), "field zero")
        XCTAssertNil(EvenWire.Message([0x0B]), "a group")
        XCTAssertNil(EvenWire.Message([UInt8](repeating: 0xFF, count: 11)), "a number that never ends")
    }

    func testAnEmptyMessageHasNoFields() {
        XCTAssertEqual(EvenWire.Message([])?.fields, [])
    }
}
