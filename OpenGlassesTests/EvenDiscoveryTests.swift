import XCTest
@testable import OpenGlasses

/// Two Bluetooth devices into one pair of Even G2 glasses.
final class EvenDiscoveryTests: XCTestCase {

    private let serial = "TESTSERIAL0042"

    private func data(_ serial: String, prefix: [UInt8] = [0x45, 0x52], extra: [UInt8] = []) -> [UInt8] {
        prefix + Array(serial.utf8) + extra
    }

    func testANameAndTheMakersDataGiveASerialAndASide() {
        XCTAssertEqual(EvenDiscovery.identify(name: "G2_1_L_A", manufacturerData: data(serial)),
                       EvenDiscovery.Identity(serial: serial, side: .left))
        XCTAssertEqual(EvenDiscovery.identify(name: "G2_1_R_A", manufacturerData: data(serial, extra: [1, 2, 3])),
                       EvenDiscovery.Identity(serial: serial, side: .right))
    }

    func testAnythingElseIsNotTheseGlasses() {
        XCTAssertNil(EvenDiscovery.identify(name: nil, manufacturerData: data(serial)))
        XCTAssertNil(EvenDiscovery.identify(name: "G2_1_L_A", manufacturerData: nil))
        XCTAssertNil(EvenDiscovery.identify(name: "G2_1", manufacturerData: data(serial)), "no side")
        XCTAssertNil(EvenDiscovery.identify(name: "G2_1_L_A", manufacturerData: data(serial, prefix: [0x4C, 0x00])))
        XCTAssertNil(EvenDiscovery.identify(name: "G2_1_L_A", manufacturerData: data("SHORT")))
        XCTAssertNil(EvenDiscovery.identify(name: "G2_1_L_A", manufacturerData: [0x45, 0x52] + [UInt8](repeating: 0, count: 14)))
    }

    func testAPairIsCompleteWithBothTemples() {
        let left = UUID(), right = UUID()
        var found = EvenFoundPairs()
        XCTAssertTrue(found.add(.init(serial: serial, side: .right), peripheral: right))
        XCTAssertEqual(found.complete, [])
        XCTAssertEqual(found.pairs.first?.missingSide, .left)
        XCTAssertTrue(found.add(.init(serial: serial, side: .left), peripheral: left))
        XCTAssertEqual(found.complete, [EvenFoundPair(serial: serial, left: left, right: right)])
        XCTAssertNil(found.pairs.first?.missingSide)
        XCTAssertFalse(found.add(.init(serial: serial, side: .left), peripheral: left), "seen again changes nothing")
    }

    func testTwoPairsNearbyStayApart() {
        var found = EvenFoundPairs()
        found.add(.init(serial: serial, side: .left), peripheral: UUID())
        found.add(.init(serial: "TESTSERIAL0099", side: .right), peripheral: UUID())
        XCTAssertEqual(found.pairs.count, 2)
        XCTAssertEqual(found.complete, [], "one temple of each is no pair")
    }

    func testOnlyTheEndOfTheSerialIsShown() {
        let pair = EvenFoundPair(serial: serial)
        XCTAssertEqual(pair.ending, "0042")
        XCTAssertTrue(EvenPairingFlow.name(of: pair).contains("0042"))
        XCTAssertFalse(EvenPairingFlow.name(of: pair).contains("SERIAL"))
    }
}
