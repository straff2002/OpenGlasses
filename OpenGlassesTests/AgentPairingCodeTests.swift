import XCTest
@testable import OpenGlasses

/// Plan OB P2b: the one-time code an agent signs in with.
final class AgentPairingCodeTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func code(_ text: String = "ABCD2345") throws -> AgentPairingCode {
        try XCTUnwrap(AgentPairingCode(wireText: text, validFrom: now))
    }

    // MARK: - Make

    func testTheAlphabetHasNoLookAlikes() {
        XCTAssertEqual(String(AgentPairingCode.alphabet), "ABCDEFGHJKMNPQRSTVWXYZ23456789")
        XCTAssertEqual(Set(AgentPairingCode.alphabet).count, 30)
        XCTAssertEqual(AgentRelayLimits.pairingCodeLength, 8)
        XCTAssertEqual(AgentRelayLimits.pairingCodeLifetime, 600)
    }

    func testMadeFromTheBytesGiven() {
        let made = AgentPairingCode.make(at: now, random: { _ in Data([0, 1, 29, 30, 59, 60, 210, 239]) })
        XCTAssertEqual(made.wireText, "AB9A9AA9")
        XCTAssertEqual(made.validFrom, now)
    }

    /// 240 to 255 would make the first 16 characters likelier than the rest.
    func testABytePastTheLastWholeMultipleIsThrownAway() {
        let source = Bytes([240, 255, 0, 250, 1, 2, 3, 241] + [4, 5, 244, 6, 7, 8, 9, 10])
        XCTAssertEqual(AgentPairingCode.make(at: now, random: source.take).wireText, "ABCDEFGH")
        // Every byte once: each character comes up exactly as often as the others.
        var counts: [Character: Int] = [:]
        for byte in UInt8.min...239 {
            let text = AgentPairingCode.make(at: now, random: { Data(repeating: byte, count: $0) }).wireText
            counts[text.first!, default: 0] += 1
        }
        XCTAssertEqual(counts.count, 30)
        XCTAssertEqual(Set(counts.values), [8])
    }

    private final class Bytes: @unchecked Sendable {
        private var left: [UInt8]
        init(_ bytes: [UInt8]) { left = bytes }
        var take: AgentRelayAddress.RandomBytes {
            { count in defer { self.left.removeFirst(min(count, self.left.count)) }; return Data(self.left.prefix(count)) }
        }
    }

    func testABrokenSourceStillGivesAWholeCode() {
        let nothing: AgentRelayAddress.RandomBytes = { _ in Data() }
        let stuck: AgentRelayAddress.RandomBytes = { Data(repeating: UInt8(255), count: $0) }
        for broken in [nothing, stuck] {
            let one = AgentPairingCode.make(at: now, random: broken), two = AgentPairingCode.make(at: now, random: broken)
            XCTAssertEqual(one.wireText.count, 8)
            XCTAssertNotEqual(one.wireText, two.wireText)
        }
        XCTAssertNotEqual(AgentPairingCode.make(at: now).wireText, AgentPairingCode.make(at: now).wireText)
    }

    func testARelayTakesOnlyAWholeCode() {
        for bad in ["", "ABCD234", "ABCD23456", "ABCD-234", "abcd2345", "ABCD234O", "ABCD2341", "ABCD234É"] {
            XCTAssertNil(AgentPairingCode(wireText: bad, validFrom: now), bad)
        }
    }

    // MARK: - Show

    func testTheThreeForms() throws {
        let code = try code()
        XCTAssertEqual(code.wireText, "ABCD2345")
        XCTAssertEqual(code.displayText, "ABCD-2345")
        XCTAssertEqual(code.halves, ["ABCD", "2345"])
        XCTAssertEqual(code.spokenText, "A, B, C, D, 2, 3, 4, 5")
    }

    func testTheCodeIsNeverPrinted() throws {
        let code = try code()
        var dumped = ""
        dump(code, to: &dumped)
        for text in ["\(code)", String(reflecting: code), "\([code])", dumped,
                     Mirror(reflecting: code).children.map { "\($0.value)" }.joined()] {
            XCTAssertFalse(text.contains("ABCD") || text.contains("2345"), text)
        }
    }

    // MARK: - Compare

    func testHoweverItIsTyped() throws {
        let code = try code()
        for typed in ["ABCD2345", "ABCD-2345", "abcd 2345", " a b c d - 2 3 4 5\n", "abcd\u{2013}2345", "ABCD\u{200B}2345"] {
            XCTAssertTrue(code.matches(typed: typed), typed)
        }
        for typed in ["", "ABCD", "ABCD2346", "ABCD23455", "2345ABCD"] { XCTAssertFalse(code.matches(typed: typed), typed) }
        XCTAssertEqual(AgentPairingCode.normalise("ab-cd é 0o1l"), "ABCD0O1L", "a look-alike is not corrected, only not a match")
    }

    // MARK: - Ten minutes, once

    func testTenMinutes() throws {
        let code = try code()
        XCTAssertEqual(code.expiresAt, now + 600)
        XCTAssertTrue(code.isUsable(at: now))
        XCTAssertTrue(code.isUsable(at: now + 599.9))
        XCTAssertFalse(code.isUsable(at: now + 600))
        XCTAssertEqual(code.timeLeft(at: now + 590), 10)
        XCTAssertEqual(code.timeLeft(at: now + 5_000), 0)
        XCTAssertEqual(code.timeLeft(at: now - 5_000), 600, "a clock put back does not show more than ten minutes")
    }

    func testOnce() throws {
        var code = try code()
        XCTAssertFalse(code.use(typed: "ABCD2346", at: now))
        XCTAssertFalse(code.isUsed)
        XCTAssertTrue(code.use(typed: "abcd-2345", at: now))
        XCTAssertTrue(code.isUsed)
        XCTAssertFalse(code.use(typed: "abcd-2345", at: now))
        XCTAssertFalse(code.isUsable(at: now))
        var late = try self.code()
        XCTAssertFalse(late.use(typed: "ABCD2345", at: now + 600))
    }
}
