import CryptoKit
import XCTest
@testable import OpenGlasses

/// Fixed vectors for Plan OB P1, computed once by an independent RFC 9180 / RFC 5869 implementation
/// (not CryptoKit) from invented, obviously-test inputs, and pinned here so the wire format cannot
/// drift from what the relay produces:
///
/// - the phone's private key: 32 bytes of 0x42; the sender's ephemeral key: 32 bytes of 0x7e;
/// - the mailbox id: bytes 0x01…0x10 (`AQIDBAUGBwgJCgsMDQ4PEA`); the secret: bytes 0x20…0x3f;
/// - the read-key box's nonce: bytes 0xa0…0xab.
enum AgentRelayTestVectors {

    static let phonePrivateBytes = Data(repeating: 0x42, count: 32)
    static let phonePublicHex = "132c442be010fbd57e72603328aa76e71fccc1503aae219327d14d9c9993f472"
    static let mailboxID = "AQIDBAUGBwgJCgsMDQ4PEA"

    static let messageJSON =
        #"{"id":"msg-0001","kind":"tell","text":"The 3 pm moved to 4.","urgency":"soon","created_at":"2026-12-19T10:00:00Z"}"#

    /// 0x01 ‖ encapsulated key (32) ‖ ciphertext and tag, 163 bytes.
    static let sealedMessageHex = [
        "015dfb9d72f34949c098d52891cb8045495858aad5ab000a75addcbc9c4e256533",
        "4384d898bb2638ae990c1f50c8f2fbdbe35c9a044769f1dc756f27ea7579f7d73a",
        "69a63ce7c840aded659701969fdb66883e80ef25915401ccdb63c075c11f912871",
        "7b58975e51fc82194a91e94e3c890ed69f1cafa859166002114db022c4757985d5",
        "08c4ad706ad75250125a1749119f249874c38b35a926da4874c8351ae7e21c",
    ].joined()

    /// HKDF output for the secret above (see `AgentRelayAddressTests.testTheReadKeyIsPinned`).
    static let readDerivationHex = "7754acd83e18da69204dedc904532ff50e5cc20da909a3b844889fff2e51da9b"

    /// 0x01 ‖ nonce (12) ‖ ciphertext and tag of `["Log water","Start focus"]`, purpose shortcut-names.
    static let sealedShortcutNamesHex = [
        "01a0a1a2a3a4a5a6a7a8a9aaab80c46a4625fc83c6b3f5d9fab96cbd8274d0665d6d",
        "0e185513f15c575a2641b833a74a0dccc77a3f64d564",
    ].joined()
    static let shortcutNamesJSON = #"["Log water","Start focus"]"#

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    static func data(hex: String) -> Data {
        let characters = Array(hex)
        return Data(stride(from: 0, to: characters.count, by: 2).map {
            UInt8(String(characters[$0 ... $0 + 1]), radix: 16)!
        })
    }

    static func bytes(of key: SymmetricKey) -> Data { key.withUnsafeBytes { Data($0) } }

    static func phoneKey() throws -> AgentRelaySealing.PhoneKey {
        try AgentRelaySealing.PhoneKey(rawRepresentation: phonePrivateBytes)
    }

    static func readKey() throws -> SymmetricKey {
        let secret = AgentRelayBase64URL.encode(Data(0x20...0x3f))
        return try AgentRelayAddress.restore(host: "relay.example.test", mailboxID: mailboxID, secret: secret,
                                             name: "Claude").readKey()
    }
}

/// Plan OB P1 — opening what the relay sealed to the phone, and sealing the agent's side with the
/// address's read key. Round trips, every way of failing, and the pinned wire format.
final class AgentRelaySealingTests: XCTestCase {

    private let mailboxID = AgentRelayTestVectors.mailboxID
    private let plaintext = Data(#"{"id":"m1","kind":"note","text":"Buy milk","created_at":"2026-12-19T10:00:00Z"}"#.utf8)

    // MARK: - The phone's key

    func testThePhoneKeyRoundTripsThroughStorage() throws {
        let key = AgentRelaySealing.PhoneKey()
        let back = try AgentRelaySealing.PhoneKey(rawRepresentation: key.privateKey.rawRepresentation)
        XCTAssertEqual(back.publicKeyRaw, key.publicKeyRaw)
        XCTAssertEqual(key.publicKeyRaw.count, 32)
        XCTAssertEqual(AgentRelayBase64URL.decode(key.publicKeyBase64URL), key.publicKeyRaw)
    }

    func testAStoredKeyOfTheWrongLengthIsRefused() {
        XCTAssertThrowsError(try AgentRelaySealing.PhoneKey(rawRepresentation: Data(repeating: 1, count: 31))) { error in
            XCTAssertEqual(error as? AgentRelaySealing.SealingError, .invalidKey)
        }
    }

    func testTheFixedPhoneKeyHasTheExpectedPublicHalf() throws {
        XCTAssertEqual(AgentRelayTestVectors.hex(try AgentRelayTestVectors.phoneKey().publicKeyRaw),
                       AgentRelayTestVectors.phonePublicHex)
    }

    // MARK: - Agent → wearer

    func testRoundTripWithAnHPKESender() throws {
        let key = AgentRelaySealing.PhoneKey()
        let wire = try AgentRelaySealing.seal(plaintext, to: key.publicKeyRaw, mailboxID: mailboxID)
        XCTAssertEqual(wire.first, 0x01)
        XCTAssertEqual(wire.count, 1 + 32 + plaintext.count + 16)
        XCTAssertEqual(try AgentRelaySealing.open(wire, with: key, mailboxID: mailboxID), plaintext)
        XCTAssertEqual(try AgentRelaySealing.open(base64URL: AgentRelayBase64URL.encode(wire), with: key,
                                                  mailboxID: mailboxID), plaintext)
    }

    /// Sealed with CryptoKit's own `HPKE.Sender`, framed by hand: the reader is not just reading its
    /// own writer.
    func testOpensWhatAPlainHPKESenderSealed() throws {
        let key = AgentRelaySealing.PhoneKey()
        var sender = try HPKE.Sender(recipientKey: key.privateKey.publicKey,
                                     ciphersuite: .Curve25519_SHA256_ChachaPoly,
                                     info: Data("avenkin agent relay message v1".utf8))
        let ciphertext = try sender.seal(plaintext, authenticating: Data(mailboxID.utf8))
        let wire = Data([0x01]) + sender.encapsulatedKey + ciphertext
        XCTAssertEqual(sender.encapsulatedKey.count, 32)
        XCTAssertEqual(try AgentRelaySealing.open(wire, with: key, mailboxID: mailboxID), plaintext)
    }

    func testTheWrongKeyFails() throws {
        let wire = try AgentRelaySealing.seal(plaintext, to: AgentRelaySealing.PhoneKey().publicKeyRaw,
                                              mailboxID: mailboxID)
        assertFails(.openFailed) { try AgentRelaySealing.open(wire, with: AgentRelaySealing.PhoneKey(), mailboxID: mailboxID) }
    }

    func testAnotherMailboxFails() throws {
        let key = AgentRelaySealing.PhoneKey()
        let wire = try AgentRelaySealing.seal(plaintext, to: key.publicKeyRaw, mailboxID: mailboxID)
        assertFails(.openFailed) { try AgentRelaySealing.open(wire, with: key, mailboxID: "AgIDBAUGBwgJCgsMDQ4PEA") }
    }

    func testTheWrongInfoFails() throws {
        let key = AgentRelaySealing.PhoneKey()
        var sender = try HPKE.Sender(recipientKey: key.privateKey.publicKey,
                                     ciphersuite: .Curve25519_SHA256_ChachaPoly,
                                     info: Data("avenkin agent relay message v2".utf8))
        let wire = Data([0x01]) + sender.encapsulatedKey + (try sender.seal(plaintext, authenticating: Data(mailboxID.utf8)))
        assertFails(.openFailed) { try AgentRelaySealing.open(wire, with: key, mailboxID: mailboxID) }
    }

    func testEveryTamperedByteFails() throws {
        let key = AgentRelaySealing.PhoneKey()
        let wire = try AgentRelaySealing.seal(plaintext, to: key.publicKeyRaw, mailboxID: mailboxID)
        for index in 1 ..< wire.count {
            var bent = wire
            bent[bent.startIndex + index] ^= 0x01
            XCTAssertThrowsError(try AgentRelaySealing.open(bent, with: key, mailboxID: mailboxID), "byte \(index)") { error in
                XCTAssertEqual(error as? AgentRelaySealing.SealingError, .openFailed, "byte \(index)")
            }
        }
    }

    func testTruncatedOrShortInputFails() throws {
        let key = AgentRelaySealing.PhoneKey()
        let wire = try AgentRelaySealing.seal(plaintext, to: key.publicKeyRaw, mailboxID: mailboxID)
        assertFails(.malformed) { try AgentRelaySealing.open(Data(), with: key, mailboxID: self.mailboxID) }
        assertFails(.malformed) { try AgentRelaySealing.open(Data([0x01]), with: key, mailboxID: self.mailboxID) }
        assertFails(.malformed) { try AgentRelaySealing.open(wire.prefix(48), with: key, mailboxID: self.mailboxID) }
        // Long enough to parse, short of the whole: the tag no longer matches.
        assertFails(.openFailed) { try AgentRelaySealing.open(wire.prefix(49), with: key, mailboxID: self.mailboxID) }
        assertFails(.openFailed) { try AgentRelaySealing.open(wire.dropLast(), with: key, mailboxID: self.mailboxID) }
        assertFails(.malformed) { try AgentRelaySealing.open(base64URL: "not base64url!", with: key, mailboxID: self.mailboxID) }
    }

    func testAnotherVersionIsRefused() throws {
        let key = AgentRelaySealing.PhoneKey()
        var wire = try AgentRelaySealing.seal(plaintext, to: key.publicKeyRaw, mailboxID: mailboxID)
        wire[wire.startIndex] = 0x02
        assertFails(.unsupportedVersion) { try AgentRelaySealing.open(wire, with: key, mailboxID: self.mailboxID) }
    }

    /// An all-zero (low-order) encapsulated key must fail cleanly, not trap.
    func testALowOrderEncapsulatedKeyFailsCleanly() throws {
        let key = AgentRelaySealing.PhoneKey()
        let wire = Data([0x01]) + Data(repeating: 0, count: 32) + Data(repeating: 0xaa, count: 40)
        assertFails(.openFailed) { try AgentRelaySealing.open(wire, with: key, mailboxID: self.mailboxID) }
    }

    func testSealingToABadPublicKeyIsRefused() {
        assertFails(.invalidKey) {
            try AgentRelaySealing.seal(self.plaintext, to: Data(repeating: 1, count: 12), mailboxID: self.mailboxID)
        }
    }

    // MARK: - The pinned vector

    func testThePinnedMessageVectorOpens() throws {
        let wire = AgentRelayTestVectors.data(hex: AgentRelayTestVectors.sealedMessageHex)
        XCTAssertEqual(wire.count, 163)
        let opened = try AgentRelaySealing.open(wire, with: try AgentRelayTestVectors.phoneKey(),
                                                mailboxID: AgentRelayTestVectors.mailboxID)
        XCTAssertEqual(String(decoding: opened, as: UTF8.self), AgentRelayTestVectors.messageJSON)
        let message = try AgentRelayMessage.decode(opened)
        XCTAssertEqual(message.text, "The 3 pm moved to 4.")
        XCTAssertEqual(message.urgency, .soon)
    }

    func testThePinnedConstantsAreWhatTheVectorUsed() {
        XCTAssertEqual(AgentRelaySealing.messageInfo, Data("avenkin agent relay message v1".utf8))
        XCTAssertEqual(AgentRelaySealing.wireVersion, 0x01)
        XCTAssertEqual(AgentRelayTestVectors.mailboxID, AgentRelayBase64URL.encode(Data(1...16)))
    }

    // MARK: - Wearer → agent (read key)

    func testReadKeyRoundTripAndPurposeBinding() throws {
        let key = try AgentRelayTestVectors.readKey()
        let names = Data(AgentRelayTestVectors.shortcutNamesJSON.utf8)
        let box = try AgentRelaySealing.seal(names, readKey: key, purpose: .shortcutNames)
        XCTAssertEqual(box.first, 0x01)
        XCTAssertEqual(box.count, 1 + 12 + names.count + 16)
        XCTAssertEqual(try AgentRelaySealing.open(box, readKey: key, purpose: .shortcutNames), names)
        assertFails(.openFailed) { try AgentRelaySealing.open(box, readKey: key, purpose: .shortcutResult) }
        assertFails(.openFailed) { try AgentRelaySealing.open(box, readKey: SymmetricKey(size: .bits256), purpose: .shortcutNames) }
        assertFails(.malformed) { try AgentRelaySealing.open(box.prefix(28), readKey: key, purpose: .shortcutNames) }
        var bent = box
        bent[bent.startIndex + 20] ^= 0x80
        assertFails(.openFailed) { try AgentRelaySealing.open(bent, readKey: key, purpose: .shortcutNames) }
        var versioned = box
        versioned[versioned.startIndex] = 0x09
        assertFails(.unsupportedVersion) { try AgentRelaySealing.open(versioned, readKey: key, purpose: .shortcutNames) }
    }

    func testTwoSealsOfTheSameTextDiffer() throws {
        let key = try AgentRelayTestVectors.readKey()
        let one = try AgentRelaySealing.seal(Data("x".utf8), readKey: key, purpose: .snapshot)
        let two = try AgentRelaySealing.seal(Data("x".utf8), readKey: key, purpose: .snapshot)
        XCTAssertNotEqual(one, two, "a fresh nonce each time")
    }

    func testThePinnedReadKeyVector() throws {
        let key = try AgentRelayTestVectors.readKey()
        let nonce = try ChaChaPoly.Nonce(data: Data(0xa0...0xab))
        let names = Data(AgentRelayTestVectors.shortcutNamesJSON.utf8)
        let box = try AgentRelaySealing.seal(names, readKey: key, purpose: .shortcutNames, nonce: nonce)
        XCTAssertEqual(AgentRelayTestVectors.hex(box), AgentRelayTestVectors.sealedShortcutNamesHex)
        let pinned = AgentRelayTestVectors.data(hex: AgentRelayTestVectors.sealedShortcutNamesHex)
        XCTAssertEqual(try AgentRelaySealing.open(pinned, readKey: key, purpose: .shortcutNames), names)
    }

    func testPurposeLabelsAreFixed() {
        XCTAssertEqual(AgentRelaySealing.ReadKeyPurpose.allCases.map(\.rawValue),
                       ["shortcut-names", "shortcut-result", "snapshot", "picture"])
    }

    // MARK: - Helper

    private func assertFails(_ expected: AgentRelaySealing.SealingError, file: StaticString = #filePath,
                             line: UInt = #line, _ body: () throws -> Any) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            XCTAssertEqual(error as? AgentRelaySealing.SealingError, expected, file: file, line: line)
        }
    }
}
