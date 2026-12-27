import CryptoKit
import Foundation

/// Encryption at rest, both directions (Plan OB, "Encrypted at rest, in both directions").
///
/// **Agent → wearer** (messages, notes, reminders). The phone gives the relay the X25519 public key
/// of its `PhoneKey`. On every tool call the relay seals the message JSON to that key and stores only
/// the sealed bytes:
///
/// - HPKE (RFC 9180) base mode, ciphersuite DHKEM(X25519, HKDF-SHA256) / HKDF-SHA256 /
///   ChaCha20-Poly1305 (`HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly`; ids 0x0020 / 0x0001 / 0x0003).
/// - `info` = the UTF-8 bytes of `"avenkin agent relay message v1"` (`messageInfo`).
/// - Additional authenticated data = the UTF-8 bytes of the address's mailbox id as written in the
///   address (22 base64url characters). A message cannot be moved to another of the wearer's
///   mailboxes, which would put another agent's name on it.
/// - One message per HPKE context (sequence number 0).
///
/// **Message wire format** (bytes; base64url without padding wherever it travels in JSON):
///
/// ```
/// offset 0      1 byte    version, 0x01
/// offset 1      32 bytes  the HPKE encapsulated key (the sender's ephemeral X25519 public key)
/// offset 33     n + 16    the ChaCha20-Poly1305 ciphertext of the n-byte message JSON, tag last
/// ```
///
/// **Wearer → agent** (a picture; later P3 snapshots, P5 Shortcut names and results). Sealed with the address's read
/// key (`AgentRelayAddress.readKey()`), ChaCha20-Poly1305, a random 12-byte nonce, and the purpose's
/// label (`ReadKeyPurpose`) as additional authenticated data, so a Shortcut result cannot be passed off
/// as the list of names:
///
/// ```
/// offset 0      1 byte    version, 0x01
/// offset 1      12 bytes  nonce
/// offset 13     n + 16    ciphertext, tag last
/// ```
///
/// Every failure is a typed `SealingError`; nothing here traps on hostile bytes.
enum AgentRelaySealing {

    enum SealingError: Error, Equatable {
        /// Too short, or not the shape above.
        case malformed
        /// A version byte this build does not read.
        case unsupportedVersion
        /// The bytes do not open: wrong key, wrong mailbox, wrong purpose, or tampered.
        case openFailed
        /// A stored key that is not a valid X25519 key.
        case invalidKey
    }

    static let ciphersuite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly
    static let messageInfo = Data("avenkin agent relay message v1".utf8)
    static let wireVersion: UInt8 = 0x01

    static let encapsulatedKeyByteCount = 32
    static let tagByteCount = 16
    static let nonceByteCount = 12

    // MARK: - The phone's key

    /// The phone's X25519 key pair for one mailbox. The private half stays on the phone (keychain, P2).
    struct PhoneKey: Sendable {
        let privateKey: Curve25519.KeyAgreement.PrivateKey

        init() { privateKey = Curve25519.KeyAgreement.PrivateKey() }

        /// Back from storage.
        init(rawRepresentation: Data) throws {
            do { privateKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: rawRepresentation) }
            catch { throw SealingError.invalidKey }
        }

        /// The 32-byte public key the relay seals to.
        var publicKeyRaw: Data { privateKey.publicKey.rawRepresentation }
        /// The same, base64url without padding, as the relay is given it.
        var publicKeyBase64URL: String { AgentRelayBase64URL.encode(publicKeyRaw) }
    }

    // MARK: - Agent → wearer

    /// Opens one sealed message for the mailbox it was sealed for.
    static func open(_ wire: Data, with key: PhoneKey, mailboxID: String) throws -> Data {
        let bytes = [UInt8](wire)
        guard bytes.count >= 1 + encapsulatedKeyByteCount + tagByteCount else { throw SealingError.malformed }
        guard bytes[0] == wireVersion else { throw SealingError.unsupportedVersion }
        let encapsulated = Data(bytes[1 ..< 1 + encapsulatedKeyByteCount])
        let ciphertext = Data(bytes[(1 + encapsulatedKeyByteCount)...])
        do {
            var recipient = try HPKE.Recipient(privateKey: key.privateKey, ciphersuite: ciphersuite,
                                               info: messageInfo, encapsulatedKey: encapsulated)
            return try recipient.open(ciphertext, authenticating: Data(mailboxID.utf8))
        } catch {
            throw SealingError.openFailed
        }
    }

    /// The same, from the base64url text the relay hands over.
    static func open(base64URL text: String, with key: PhoneKey, mailboxID: String) throws -> Data {
        guard let wire = AgentRelayBase64URL.decode(text) else { throw SealingError.malformed }
        return try open(wire, with: key, mailboxID: mailboxID)
    }

    /// Seals a message the way the relay does. The relay is the real sender; this is for tests and
    /// for checking the relay's output against the phone's reading of the format.
    static func seal(_ plaintext: Data, to publicKeyRaw: Data, mailboxID: String) throws -> Data {
        let recipientKey: Curve25519.KeyAgreement.PublicKey
        do { recipientKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKeyRaw) }
        catch { throw SealingError.invalidKey }
        var sender = try HPKE.Sender(recipientKey: recipientKey, ciphersuite: ciphersuite, info: messageInfo)
        let ciphertext = try sender.seal(plaintext, authenticating: Data(mailboxID.utf8))
        return Data([wireVersion]) + sender.encapsulatedKey + ciphertext
    }

    // MARK: - Wearer → agent

    /// What a read-key box carries. The label is the box's additional authenticated data.
    enum ReadKeyPurpose: String, CaseIterable, Sendable {
        /// The Shortcut names an address may run (P5).
        case shortcutNames = "shortcut-names"
        /// One Shortcut run's result (P5).
        case shortcutResult = "shortcut-result"
        /// A read-tool snapshot (P3).
        case snapshot = "snapshot"
        /// A picture the wearer sent (`OutgoingPicture`).
        case picture = "picture"
    }

    /// Seals for the agent's side with the address's read key. `nonce` is for test vectors only.
    static func seal(_ plaintext: Data, readKey: SymmetricKey, purpose: ReadKeyPurpose,
                     nonce: ChaChaPoly.Nonce? = nil) throws -> Data {
        let box = try ChaChaPoly.seal(plaintext, using: readKey, nonce: nonce ?? ChaChaPoly.Nonce(),
                                      authenticating: Data(purpose.rawValue.utf8))
        return Data([wireVersion]) + box.combined
    }

    /// Opens a read-key box (the phone reads back what it uploaded, and tests check the format).
    static func open(_ wire: Data, readKey: SymmetricKey, purpose: ReadKeyPurpose) throws -> Data {
        let bytes = [UInt8](wire)
        guard bytes.count >= 1 + nonceByteCount + tagByteCount else { throw SealingError.malformed }
        guard bytes[0] == wireVersion else { throw SealingError.unsupportedVersion }
        do {
            let box = try ChaChaPoly.SealedBox(combined: Data(bytes[1...]))
            return try ChaChaPoly.open(box, using: readKey, authenticating: Data(purpose.rawValue.utf8))
        } catch {
            throw SealingError.openFailed
        }
    }
}
