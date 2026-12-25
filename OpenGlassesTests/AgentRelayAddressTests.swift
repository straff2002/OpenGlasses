import CryptoKit
import XCTest
@testable import OpenGlasses

/// Plan OB — one agent's mailbox: made from injected randomness, restored strictly, given a new secret
/// for a new sign-in, never printed with its secret, and the read key derived from it. The public
/// address holds none of it.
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
        XCTAssertEqual(address.secretText, secretSeventeenOn)
        XCTAssertEqual(secretSeventeenOn.count, 43)
    }

    func testTwoAddressesFromTheSystemDiffer() throws {
        let one = try AgentRelayAddress.make(host: host, name: "Claude")
        let two = try AgentRelayAddress.make(host: host, name: "Claude")
        XCTAssertNotEqual(one.mailboxID, two.mailboxID)
        XCTAssertNotEqual(one.secretText, two.secretText)
    }

    func testAShortRandomSourceIsTopped() throws {
        let address = try AgentRelayAddress.make(host: host, name: "desk", random: { _ in Data([7]) })
        XCTAssertEqual(AgentRelayBase64URL.decode(address.mailboxID)?.count, 16)
        XCTAssertEqual(AgentRelayBase64URL.decode(address.secretText)?.count, 32)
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
        XCTAssertEqual(renamed.secretText, address.secretText)
        XCTAssertThrowsError(try address.renamed(""))
    }

    // MARK: - The public address

    /// The same for every agent, and nothing in it to steal.
    func testThePublicAddressHoldsNoSecretAndNoMailbox() throws {
        let one = try AgentRelayAddress.make(host: host, name: "Claude")
        let two = try AgentRelayAddress.make(host: host, name: "desk")
        XCTAssertEqual(one.publicURLString, "https://\(host)/mcp")
        XCTAssertEqual(one.publicURLString, two.publicURLString)
        XCTAssertEqual(AgentRelayAddress.publicURLString(host: host), one.publicURLString)
    }

    // MARK: - Restore

    func testRestoreRoundTrips() throws {
        let address = try AgentRelayAddress.make(host: host, name: "Claude", random: counting())
        let back = try AgentRelayAddress.restore(host: address.host, mailboxID: address.mailboxID,
                                                 secret: address.secretText, name: address.name)
        XCTAssertEqual(back, address)
        XCTAssertEqual(AgentRelayTestVectors.bytes(of: back.readKey()), AgentRelayTestVectors.bytes(of: address.readKey()))
    }

    func testRestoreRefusesEverythingElse() {
        let id = idOneToSixteen, secret = secretSeventeenOn
        XCTAssertNoThrow(try AgentRelayAddress.restore(host: host, mailboxID: id, secret: secret, name: "x"))
        let bad: [(String, String, String)] = [
            ("RELAY.example.test", id, secret), ("\(host):443", id, secret), ("\(host)/a", id, secret), ("", id, secret),
            (host, String(id.dropLast()), secret), (host, id + "A", secret), (host, id + "==", secret), (host, "", secret),
            (host, id + "/x", secret), (host, secret, id),
            (host, id, String(secret.dropLast())), (host, id, secret + "AA"), (host, id, secret + "="), (host, id, ""),
        ]
        for (host, id, secret) in bad {
            XCTAssertThrowsError(try AgentRelayAddress.restore(host: host, mailboxID: id, secret: secret, name: "x"), "\(host) \(id)") {
                XCTAssertEqual($0 as? AgentRelayAddress.AddressError, .malformed)
            }
        }
        XCTAssertThrowsError(try AgentRelayAddress.restore(host: host, mailboxID: id, secret: secret, name: "")) {
            XCTAssertEqual($0 as? AgentRelayAddress.AddressError, .invalidName)
        }
    }

    /// The last base64url character of a 16-byte id carries 4 spare bits; a spelling with any set is
    /// another text for the same bytes, and is refused.
    func testANonCanonicalSpellingIsRefused() {
        let id = idOneToSixteen   // ends in "EA": 0x10 → "EA" with the spare bits clear
        XCTAssertEqual(id.suffix(2), "EA")
        let sloppy = String(id.dropLast() + "B")
        XCTAssertNil(AgentRelayBase64URL.decode(sloppy))
        XCTAssertThrowsError(try AgentRelayAddress.restore(host: host, mailboxID: sloppy, secret: secretSeventeenOn, name: "x"))
    }

    // MARK: - A new secret

    func testAFreshSecretKeepsTheMailbox() throws {
        let address = try AgentRelayAddress.make(host: host, name: "Claude", random: counting())
        let fresh = address.withFreshSecret(random: counting(from: 100))
        XCTAssertEqual(fresh.name, "Claude")
        XCTAssertEqual(fresh.host, host)
        XCTAssertEqual(fresh.mailboxID, address.mailboxID)
        XCTAssertEqual(fresh.secretText, AgentRelayBase64URL.encode(Data(100...131)))
        XCTAssertNotEqual(AgentRelayTestVectors.bytes(of: fresh.readKey()), AgentRelayTestVectors.bytes(of: address.readKey()))
    }

    func testAFreshSecretIsNeverTheSameOne() throws {
        let same = Data(repeating: 9, count: 32)
        let address = try AgentRelayAddress.make(host: host, name: "Claude", random: { same.prefix($0) })
        XCTAssertNotEqual(address.withFreshSecret(random: { same.prefix($0) }).secretText, address.secretText)
    }

    // MARK: - The agent's own name

    func testAClaimedNameIsCleanedAndClamped() {
        XCTAssertEqual(AgentRelayAddress.claimedName("Claude Code (avenkin)"), "Claude Code (avenkin)")
        XCTAssertEqual(AgentRelayAddress.claimedName("  Claude\r\n\tCode \u{2028} 2 "), "Claude Code 2")
        XCTAssertEqual(AgentRelayAddress.claimedName("Cla\u{202E}ude\u{0}\u{200B}\u{7}"), "Claude")
        XCTAssertEqual(AgentRelayAddress.claimedName(String(repeating: "n", count: 500)), String(repeating: "n", count: 80))
        for nothing in [nil, "", " \n ", "\u{202E}\u{200B}", "\u{200E}"] { XCTAssertNil(AgentRelayAddress.claimedName(nothing)) }
        // Marks piled on one character don't get past the clamp.
        let piled = "a" + String(repeating: "\u{301}", count: 5_000)
        XCTAssertLessThanOrEqual(AgentRelayAddress.claimedName(piled)?.unicodeScalars.count ?? 0, 320)
    }

    // MARK: - Redaction

    func testTheSecretIsNeverPrinted() throws {
        let address = try AgentRelayAddress.make(host: host, name: "Claude", random: counting())
        let secret = secretSeventeenOn
        XCTAssertEqual(address.secretText, secret)

        var dumped = ""
        dump(address, to: &dumped)
        let printed = [address.description, address.debugDescription, "\(address)", String(describing: address),
                       String(reflecting: address), dumped, "\([address])",
                       Mirror(reflecting: address).children.map { "\($0.value)" }.joined()]
        for text in printed {
            XCTAssertFalse(text.contains(secret), text)
            XCTAssertFalse(text.contains(secret.prefix(12)), text)
        }
        XCTAssertEqual(address.description, "\(host) mailbox \(idOneToSixteen) (Claude)")
        XCTAssertFalse(address.description.contains("/"))
    }

    // MARK: - Read key

    /// HKDF-SHA256(secret bytes 0x20…0x3f, salt = mailbox id bytes 0x01…0x10, info "avenkin agent
    /// relay read key v1", 32 bytes), computed once by an independent implementation and pinned.
    func testTheReadKeyIsPinned() throws {
        let id = AgentRelayBase64URL.encode(Data(1...16))
        let secret = AgentRelayBase64URL.encode(Data(0x20...0x3f))
        let address = try AgentRelayAddress.restore(host: host, mailboxID: id, secret: secret, name: "Claude")
        let derived = AgentRelayTestVectors.bytes(of: address.readKey())
        XCTAssertEqual(AgentRelayTestVectors.hex(derived), AgentRelayTestVectors.readDerivationHex)
        XCTAssertEqual(AgentRelayAddress.readKeyInfo, Data("avenkin agent relay read key v1".utf8))
    }

    func testTheReadKeyDependsOnTheMailboxToo() throws {
        let secret = AgentRelayBase64URL.encode(Data(0x20...0x3f))
        let one = try AgentRelayAddress.restore(host: host, mailboxID: AgentRelayBase64URL.encode(Data(1...16)), secret: secret, name: "x")
        let two = try AgentRelayAddress.restore(host: host, mailboxID: AgentRelayBase64URL.encode(Data(2...17)), secret: secret, name: "x")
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
