import CryptoKit
import Foundation

/// One agent's mailbox on the relay, and the secret its read key comes from (Plan OB).
///
/// Every agent is given the same public address, `https://<relay host>/mcp`, which holds no secret.
/// A sign-in with a one-time code (`AgentPairingCode`) ties an agent to one mailbox.
///
/// - `mailbox id`: 128 random bits, base64url without padding (22 characters). It only routes.
/// - `secret`: 256 random bits, base64url without padding (43 characters): the root of the mailbox's
///   read key (`readKey()`). It goes to the relay with the one-time code and rides inside the
///   agent's tokens from then on. The relay keeps neither it nor the key.
///
/// The wearer names each agent ("Claude", "desk"); the name labels its messages ("From Claude: …") and
/// stays on the phone.
///
/// `description`, `debugDescription` and the reflection mirror redact the secret, so it never reaches
/// a log, an assertion message or `dump()` by accident; only `secretText` spells it out, for the
/// keychain and the pairing.
///
/// The relay's host name is a parameter everywhere: nothing here names a domain.
struct AgentRelayAddress: Equatable, Hashable, Sendable {

    enum AddressError: Error, Equatable {
        case invalidHost
        case invalidName
        case malformed
    }

    /// Bytes of randomness, for tests to pin. Must be cryptographically secure in the app.
    typealias RandomBytes = @Sendable (Int) -> Data

    static let mailboxIDByteCount = 16
    static let secretByteCount = 32

    /// The `info` label for the read key's HKDF. Versioned: a new derivation gets a new label.
    static let readKeyInfo = Data("avenkin agent relay read key v1".utf8)

    /// The relay's host, lowercased ("relay.example.test").
    let host: String
    /// 22 base64url characters: 16 random bytes.
    let mailboxID: String
    /// 43 base64url characters: 32 random bytes. Never logged, never shown.
    private let secret: String
    /// The wearer's name for this agent, trimmed and checked (`displayName(_:)`).
    let name: String

    private init(host: String, mailboxID: String, secret: String, name: String) {
        self.host = host
        self.mailboxID = mailboxID
        self.secret = secret
        self.name = name
    }

    // MARK: - Make and restore

    /// A new mailbox id and secret.
    static func make(host: String, name: String,
                     random: RandomBytes = AgentRelayAddress.systemRandom) throws -> AgentRelayAddress {
        let checkedHost = try validHost(host)
        let checkedName = try displayName(name)
        return AgentRelayAddress(host: checkedHost,
                                 mailboxID: AgentRelayBase64URL.encode(exactly(mailboxIDByteCount, from: random)),
                                 secret: AgentRelayBase64URL.encode(exactly(secretByteCount, from: random)),
                                 name: checkedName)
    }

    /// Back from storage, strictly: a canonical host, id and secret of the exact lengths.
    static func restore(host: String, mailboxID: String, secret: String, name: String) throws -> AgentRelayAddress {
        let checkedName = try displayName(name)
        guard let checkedHost = try? validHost(host), checkedHost == host,
              AgentRelayBase64URL.decode(mailboxID)?.count == mailboxIDByteCount,
              AgentRelayBase64URL.decode(secret)?.count == secretByteCount else { throw AddressError.malformed }
        return AgentRelayAddress(host: host, mailboxID: mailboxID, secret: secret, name: checkedName)
    }

    /// The same mailbox with a new secret, for Sign in again. The read key changes with it.
    func withFreshSecret(random: RandomBytes = AgentRelayAddress.systemRandom) -> AgentRelayAddress {
        var fresh = AgentRelayBase64URL.encode(Self.exactly(Self.secretByteCount, from: random))
        // Drawing the same bytes (only a broken random source can) must not look done.
        while fresh == secret { fresh = AgentRelayBase64URL.encode(Self.systemRandom(Self.secretByteCount)) }
        return AgentRelayAddress(host: host, mailboxID: mailboxID, secret: fresh, name: name)
    }

    /// The same mailbox under a new name.
    func renamed(_ newName: String) throws -> AgentRelayAddress {
        AgentRelayAddress(host: host, mailboxID: mailboxID, secret: secret, name: try Self.displayName(newName))
    }

    // MARK: - The public address, the secret and the read key

    /// What every agent on this relay is given. It holds no secret: it can be shown, copied and sent.
    static func publicURLString(host: String) -> String { "https://\(host)/mcp" }

    var publicURLString: String { Self.publicURLString(host: host) }

    /// The secret, for the keychain and the pairing. Treat as a password.
    var secretText: String { secret }

    /// The mailbox's read key: HKDF-SHA256 over the secret's 32 bytes, salted with the mailbox id's
    /// 16 bytes, `info` = `readKeyInfo`, 32 bytes out. The relay derives the same key from the secret
    /// inside the agent's token, for the length of one request, and keeps neither.
    func readKey() -> SymmetricKey {
        // Both decode: `make` and `restore` only ever store canonical encodings of the right length.
        let ikm = SymmetricKey(data: AgentRelayBase64URL.decode(secret) ?? Data())
        let salt = AgentRelayBase64URL.decode(mailboxID) ?? Data()
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Self.readKeyInfo,
                                      outputByteCount: 32)
    }

    // MARK: - Names and hosts

    /// The wearer's name for an agent: trimmed, not empty, at most `maxDisplayNameLength`
    /// characters, no control characters (it is spoken and shown on one line).
    static func displayName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= AgentRelayLimits.maxDisplayNameLength,
              !trimmed.unicodeScalars.contains(where: breaksTheLine)
        else { throw AddressError.invalidName }
        return trimmed
    }

    /// The name an agent registered under, fit to show: no hidden characters, one line, at most
    /// `maxClaimedNameLength` characters. nil when nothing is left. It is the agent's own claim, so it
    /// is shown as that and never takes the place of the wearer's name.
    static func claimedName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let length = AgentRelayLimits.maxClaimedNameLength
        var line = String.UnicodeScalarView()
        for scalar in HiddenCharacters.removed(from: raw).unicodeScalars {
            line.append(breaksTheLine(scalar) ? " " : scalar)
        }
        let words = String(line).split(separator: " ").joined(separator: " ")
        // One character can carry any number of marks: the marks are capped too.
        let capped = String(String.UnicodeScalarView(words.unicodeScalars.prefix(length * 4)))
        let name = String(capped.prefix(length)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// A control character or a line or paragraph separator. Format characters stay (an emoji's
    /// zero-width joiner is one).
    private static func breaksTheLine(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }

    /// A plain DNS host name: dot-separated labels of letters, digits and hyphens, at least two
    /// labels, no port or path. Lowercased.
    static func validHost(_ raw: String) throws -> String {
        let host = raw.lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.count <= 253, labels.count >= 2 else { throw AddressError.invalidHost }
        for label in labels {
            guard (1...63).contains(label.count), label.first != "-", label.last != "-",
                  label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
            else { throw AddressError.invalidHost }
        }
        // A name, not an IP address: the last label has a letter in it.
        guard labels.last?.contains(where: \.isLetter) == true else { throw AddressError.invalidHost }
        return host
    }

    // MARK: - Randomness

    static let systemRandom: RandomBytes = { count in
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    /// Exactly `count` bytes, whatever the source returned (a short source is padded from the system).
    private static func exactly(_ count: Int, from random: RandomBytes) -> Data {
        var bytes = random(count).prefix(count)
        if bytes.count < count { bytes.append(systemRandom(count - bytes.count)) }
        return Data(bytes)
    }
}

// MARK: - Redaction

extension AgentRelayAddress: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// "relay.example.test mailbox <mailbox id> (Claude)". Never the secret.
    var description: String { "\(host) mailbox \(mailboxID) (\(name))" }
    var debugDescription: String { "AgentRelayAddress(\(description))" }
    var customMirror: Mirror {
        Mirror(self, children: ["host": host, "mailboxID": mailboxID, "secret": "<redacted>", "name": name],
               displayStyle: .struct)
    }
}

/// Base64url without padding (RFC 4648 §5), strict: decoding refuses padding, other alphabets and
/// any non-canonical spelling (stray low bits in the last character), so one value has one text.
enum AgentRelayBase64URL {

    static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> Data? {
        guard !text.isEmpty, text.count % 4 != 1,
              text.unicodeScalars.allSatisfy({ isAlphabet($0) }) else { return nil }
        var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        standard += String(repeating: "=", count: (4 - standard.count % 4) % 4)
        guard let data = Data(base64Encoded: standard), encode(data) == text else { return nil }
        return data
    }

    private static func isAlphabet(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "A"..."Z", "a"..."z", "0"..."9", "-", "_": return true
        default: return false
        }
    }
}
