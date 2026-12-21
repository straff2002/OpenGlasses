import CryptoKit
import XCTest
@testable import OpenGlasses

/// Plan OB P1 — the agent's address: made from injected randomness, read back strictly, rotated
/// under the same name, never printed with its secret, and the read key derived from it.
final class AgentRelayAddressTests: XCTestCase {

    private let host = "relay.example.test"

    /// Hands out 0x01, 0x02, … so the mailbox id is bytes 0x01–0x10 and the secret 0x11–0x30.
    private func counting(from start: UInt8 = 1) -> AgentRelayAddress.RandomBytes {
        let box = Counter(next: start)
        return { count in box.take(count) }
    }

    private final class Counter: @unchecked Sendable {
        var next: UInt8
        init(next: UInt8) { self.next = next }
        func take(_ count: Int) -> Data {
            Data((0..<count).map { _ in defer { next &+= 1 }; return next })
        }
    }

    private var idOneToSixteen: String { AgentRelayBase64URL.encode(Data(1...16)) }
    private var secretSeventeenOn: String { AgentRelayBase64URL.encode(Data(17...48)) }

    // MARK: - Make

    func testMakeUsesTheRandomnessAndTheShape() throws {
        let address = try AgentRelayAddress.make(host: host, name: "Claude", random: counting())
        XCTAssertEqual(address.host, host)
        XCTAssertEqual(address.name, "Claude")
        XCTAssertEqual(address.mailboxID, idOneToSixteen)
        XCTAssertEqual(address.mailboxID.count, 22)
        XCTAssertEqual(address.secretURLString, "https://\(host)/a/\(idOneToSixteen).\(secretSeventeenOn)/mcp")
        XCTAssertEqual(secretSeventeenOn.count, 43)
    }

    func testTwoAddressesFromTheSystemDiffer() throws {
        let one = try AgentRelayAddress.make(host: host, name: "Claude")
        let two = try AgentRelayAddress.make(host: host, name: "Claude")
        XCTAssertNotEqual(one.mailboxID, two.mailboxID)
        XCTAssertNotEqual(one.secretURLString, two.secretURLString)
    }

    func testAShortRandomSourceIsTopped() throws {
        let address = try AgentRelayAddress.make(host: host, name: "desk", random: { _ in Data([7]) })
        let parsed = try AgentRelayAddress.parse(address.secretURLString, name: "desk")
        XCTAssertEqual(parsed, address)
    }

    func testTheHostIsAParameterAndIsChecked() throws {
        XCTAssertEqual(try AgentRelayAddress.make(host: "Relay.Example.TEST", name: "x", random: counting()).host,
                       host)
        for bad in ["", "localhost", "relay.example.test:443", "relay.example.test/path", "https://relay.example.test",
                    "-relay.example.test", "relay..example.test", "relay.example.test.", "10.0.0.1",
                    "relay_x.example.test", "rélay.example.test", String(repeating: "a", count: 64) + ".test"] {
            XCTAssertThrowsError(try AgentRelayAddress.make(host: bad, name: "x"), bad) { error in
                XCTAssertEqual(error as? AgentRelayAddress.AddressError, .invalidHost, bad)
            }
        }
    }

    // MARK: - Names

    func testNamesAreTrimmedAndCapped() throws {
        XCTAssertEqual(try AgentRelayAddress.displayName("  Claude \n"), "Claude")
        XCTAssertEqual(try AgentRelayAddress.displayName("👩‍💻 desk"), "👩‍💻 desk", "an emoji's joiner stays")
        let forty = String(repeating: "n", count: AgentRelayLimits.maxDisplayNameLength)
        XCTAssertEqual(try AgentRelayAddress.displayName(forty), forty)
        for bad in ["", "   ", forty + "n", "two\nlines", "tab\there", "nul\u{0}", "sep\u{2028}x"] {
            XCTAssertThrowsError(try AgentRelayAddress.displayName(bad), bad) { error in
                XCTAssertEqual(error as? AgentRelayAddress.AddressError, .invalidName)
            }
        }
        XCTAssertThrowsError(try AgentRelayAddress.make(host: host, name: " "))
    }

    func testRenameKeepsTheKey() throws {
        let address = try AgentRelayAddress.make(host: host, name: "Claude", random: counting())
        let renamed = try address.renamed(" Claude at work ")
        XCTAssertEqual(renamed.name, "Claude at work")
        XCTAssertEqual(renamed.secretURLString, address.secretURLString)
        XCTAssertThrowsError(try address.renamed(""))
    }

    // MARK: - Parse

    func testParseRoundTrips() throws {
        let address = try AgentRelayAddress.make(host: host, name: "Claude", random: counting())
        let parsed = try AgentRelayAddress.parse(address.secretURLString, name: "Claude", expectedHost: host)
        XCTAssertEqual(parsed, address)
        XCTAssertEqual(AgentRelayTestVectors.bytes(of: parsed.readKey()), AgentRelayTestVectors.bytes(of: address.readKey()))
    }

    func testParseRefusesEverythingElse() throws {
        let id = idOneToSixteen
        let secret = secretSeventeenOn
        let good = "https://\(host)/a/\(id).\(secret)/mcp"
        XCTAssertNoThrow(try AgentRelayAddress.parse(good, name: "x"))

        let bad: [String] = [
            "http://\(host)/a/\(id).\(secret)/mcp",
            "HTTPS://\(host)/a/\(id).\(secret)/mcp",
            "https://RELAY.example.test/a/\(id).\(secret)/mcp",
            "https://\(host):443/a/\(id).\(secret)/mcp",
            "https://user@\(host)/a/\(id).\(secret)/mcp",
            "https://\(host)/a/\(id).\(secret)/mcp/",
            "https://\(host)/a/\(id).\(secret)/mcp?x=1",
            "https://\(host)/a/\(id).\(secret)/mcp#f",
            "https://\(host)/b/\(id).\(secret)/mcp",
            "https://\(host)/a/\(id).\(secret)/sse",
            "https://\(host)//a/\(id).\(secret)/mcp",
            "https://\(host)/a/\(id)/mcp",
            "https://\(host)/a/\(id).\(secret).x/mcp",
            "https://\(host)/a/\(id)\(secret)/mcp",
            "https://\(host)/a/\(id.dropLast()).\(secret)/mcp",
            "https://\(host)/a/\(id)A.\(secret)/mcp",
            "https://\(host)/a/\(id).\(secret.dropLast())/mcp",
            "https://\(host)/a/\(id).\(secret)AA/mcp",
            "https://\(host)/a/\(id)==.\(secret)/mcp",
            "https://\(host)/a/\(id.replacingOccurrences(of: "A", with: "+")).\(secret)/mcp",
            "https://\(host)/a/\(id).\(secret.prefix(42))/mcp",
            "https://\(host)/a/\(id).\(secret.prefix(42))=/mcp",
            " \(good)",
            "\(good) ",
            "https:///a/\(id).\(secret)/mcp",
            "",
        ]
        for text in bad {
            XCTAssertThrowsError(try AgentRelayAddress.parse(text, name: "x"), text) { error in
                XCTAssertEqual(error as? AgentRelayAddress.AddressError, .malformed, text)
            }
        }
    }

    /// The last base64url character of a 16-byte id carries 4 spare bits; a spelling with any set is
    /// another text for the same bytes, and is refused.
    func testANonCanonicalSpellingIsRefused() {
        let id = idOneToSixteen   // ends in "EA": 0x10 → "EA" with the spare bits clear
        XCTAssertEqual(id.suffix(2), "EA")
        let sloppy = id.dropLast() + "B"
        XCTAssertNil(AgentRelayBase64URL.decode(String(sloppy)))
        XCTAssertThrowsError(try AgentRelayAddress.parse("https://\(host)/a/\(sloppy).\(secretSeventeenOn)/mcp",
                                                         name: "x"))
    }

    func testParseOnTheWrongHostIsRefused() {
        let good = "https://\(host)/a/\(idOneToSixteen).\(secretSeventeenOn)/mcp"
        XCTAssertThrowsError(try AgentRelayAddress.parse(good, name: "x", expectedHost: "other.example.test"))
        XCTAssertNoThrow(try AgentRelayAddress.parse(good, name: "x", expectedHost: "RELAY.example.test"))
    }

    func testParseChecksTheName() {
        let good = "https://\(host)/a/\(idOneToSixteen).\(secretSeventeenOn)/mcp"
        XCTAssertThrowsError(try AgentRelayAddress.parse(good, name: "")) { error in
            XCTAssertEqual(error as? AgentRelayAddress.AddressError, .invalidName)
        }
    }

    // MARK: - Rotate

    func testRotateReplacesIdAndSecretAndKeepsNameAndHost() throws {
        let address = try AgentRelayAddress.make(host: host, name: "Claude", random: counting())
        let rotated = address.rotated(random: counting(from: 100))
        XCTAssertEqual(rotated.name, "Claude")
        XCTAssertEqual(rotated.host, host)
        XCTAssertNotEqual(rotated.mailboxID, address.mailboxID)
        XCTAssertEqual(rotated.mailboxID, AgentRelayBase64URL.encode(Data(100...115)))
        XCTAssertNotEqual(rotated.secretURLString, address.secretURLString)
        XCTAssertNotEqual(AgentRelayTestVectors.bytes(of: rotated.readKey()),
                          AgentRelayTestVectors.bytes(of: address.readKey()))
    }

    func testRotateNeverHandsBackTheSameKey() throws {
        let address = try AgentRelayAddress.make(host: host, name: "Claude", random: counting())
        let rotated = address.rotated(random: counting())   // the same bytes again
        XCTAssertNotEqual(rotated.mailboxID, address.mailboxID)
        XCTAssertNotEqual(rotated.secretURLString, address.secretURLString)
    }

    // MARK: - Redaction

    func testTheSecretIsNeverPrinted() throws {
        let address = try AgentRelayAddress.make(host: host, name: "Claude", random: counting())
        let secret = secretSeventeenOn
        XCTAssertTrue(address.secretURLString.contains(secret))

        var dumped = ""
        dump(address, to: &dumped)
        let printed = [address.description, address.debugDescription, "\(address)", String(describing: address),
                       String(reflecting: address), dumped, "\([address])",
                       Mirror(reflecting: address).children.map { "\($0.value)" }.joined()]
        for text in printed {
            XCTAssertFalse(text.contains(secret), text)
            XCTAssertFalse(text.contains(secret.prefix(12)), text)
        }
        XCTAssertEqual(address.description, "https://\(host)/a/\(idOneToSixteen).<redacted>/mcp (Claude)")
    }

    // MARK: - Read key

    /// HKDF-SHA256(secret bytes 0x20…0x3f, salt = mailbox id bytes 0x01…0x10, info "avenkin agent
    /// relay read key v1", 32 bytes), computed once by an independent implementation and pinned.
    func testTheReadKeyIsPinned() throws {
        let id = AgentRelayBase64URL.encode(Data(1...16))
        let secret = AgentRelayBase64URL.encode(Data(0x20...0x3f))
        let address = try AgentRelayAddress.parse("https://\(host)/a/\(id).\(secret)/mcp", name: "Claude")
        let derived = AgentRelayTestVectors.bytes(of: address.readKey())
        XCTAssertEqual(AgentRelayTestVectors.hex(derived), AgentRelayTestVectors.readDerivationHex)
        XCTAssertEqual(AgentRelayAddress.readKeyInfo, Data("avenkin agent relay read key v1".utf8))
    }

    func testTheReadKeyDependsOnTheMailboxToo() throws {
        let secret = AgentRelayBase64URL.encode(Data(0x20...0x3f))
        let one = try AgentRelayAddress.parse("https://\(host)/a/\(AgentRelayBase64URL.encode(Data(1...16))).\(secret)/mcp",
                                              name: "x")
        let two = try AgentRelayAddress.parse("https://\(host)/a/\(AgentRelayBase64URL.encode(Data(2...17))).\(secret)/mcp",
                                              name: "x")
        XCTAssertNotEqual(AgentRelayTestVectors.bytes(of: one.readKey()), AgentRelayTestVectors.bytes(of: two.readKey()))
    }

    // MARK: - Base64url

    func testBase64URLIsStrict() {
        XCTAssertEqual(AgentRelayBase64URL.encode(Data([0xfb, 0xff])), "-_8")
        XCTAssertEqual(AgentRelayBase64URL.decode("-_8"), Data([0xfb, 0xff]))
        for bad in ["", "A", "+/8", "-_8=", "a b", "AAAAA", "-_9"] {
            XCTAssertNil(AgentRelayBase64URL.decode(bad), bad)
        }
    }
}
