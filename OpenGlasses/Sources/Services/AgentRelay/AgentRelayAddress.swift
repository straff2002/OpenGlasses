import CryptoKit
import Foundation

/// One agent's private address on the relay (Plan OB, "The address is the key").
///
/// ```
/// https://<relay host>/a/<mailbox id>.<secret>/mcp
/// ```
///
/// - `mailbox id`: 128 random bits, base64url without padding (22 characters). It only routes.
/// - `secret`: 256 random bits, base64url without padding (43 characters). It authenticates the
///   caller and is the root of the address's read key (`readKey()`). The relay stores a hash of it,
///   never the secret itself.
///
/// The wearer names each address ("Claude", "desk"); the name labels its messages ("From Claude: …")
/// and survives a rotation, which replaces both the mailbox id and the secret.
///
/// The address is a password. `description`, `debugDescription` and the reflection mirror redact the
/// secret, so it never reaches a log, an assertion message or `dump()` by accident; only
/// `secretURLString` spells it out, for the Copy button and the keychain.
///
/// The relay's host name is still an owner decision, so it is a parameter everywhere: nothing here
/// names a domain.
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
    /// The wearer's name for this address, trimmed and checked (`displayName(_:)`).
    let name: String

    private init(host: String, mailboxID: String, secret: String, name: String) {
        self.host = host
        self.mailboxID = mailboxID
        self.secret = secret
        self.name = name
    }

    // MARK: - Make, parse, rotate

    /// A new address with a fresh mailbox id and secret.
    static func make(host: String, name: String,
                     random: RandomBytes = AgentRelayAddress.systemRandom) throws -> AgentRelayAddress {
        let checkedHost = try validHost(host)
        let checkedName = try displayName(name)
        return fresh(host: checkedHost, name: checkedName, random: random)
    }

    /// Reads an address back, strictly: `https`, the exact path shape, canonical base64url of the
    /// exact lengths. No port, user, query or fragment. Anything else is refused.
    /// - Parameter expectedHost: when given, the address must be on this host.
    static func parse(_ string: String, name: String, expectedHost: String? = nil) throws -> AgentRelayAddress {
        let checkedName = try displayName(name)
        let prefix = "https://"
        guard string.hasPrefix(prefix) else { throw AddressError.malformed }
        let rest = string.dropFirst(prefix.count)
        guard let slash = rest.firstIndex(of: "/") else { throw AddressError.malformed }
        let rawHost = String(rest[..<slash])
        // Reject a host written in capitals rather than folding it: a stored address is canonical.
        guard rawHost == rawHost.lowercased(), let host = try? validHost(rawHost) else {
            throw AddressError.malformed
        }
        if let expectedHost, host != expectedHost.lowercased() { throw AddressError.malformed }

        let path = rest[slash...]
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        // "/a/<id>.<secret>/mcp" splits into ["", "a", "<id>.<secret>", "mcp"].
        guard parts.count == 4, parts[0].isEmpty, parts[1] == "a", parts[3] == "mcp" else {
            throw AddressError.malformed
        }
        let key = parts[2].split(separator: ".", omittingEmptySubsequences: false)
        guard key.count == 2,
              let id = AgentRelayBase64URL.decode(String(key[0])), id.count == mailboxIDByteCount,
              let secretBytes = AgentRelayBase64URL.decode(String(key[1])), secretBytes.count == secretByteCount
        else { throw AddressError.malformed }
        return AgentRelayAddress(host: host,
                                 mailboxID: AgentRelayBase64URL.encode(id),
                                 secret: AgentRelayBase64URL.encode(secretBytes),
                                 name: checkedName)
    }

    /// A new mailbox id and secret on the same host, keeping the wearer's name. The old address
    /// stops working once the relay deletes its mailbox.
    func rotated(random: RandomBytes = AgentRelayAddress.systemRandom) -> AgentRelayAddress {
        var next = Self.fresh(host: host, name: name, random: random)
        // A rotation that drew the same bytes (only a broken random source can) must not look done.
        while next.mailboxID == mailboxID || next.secret == secret {
            next = Self.fresh(host: host, name: name, random: Self.systemRandom)
        }
        return next
    }

    /// The same address under a new name.
    func renamed(_ newName: String) throws -> AgentRelayAddress {
        AgentRelayAddress(host: host, mailboxID: mailboxID, secret: secret, name: try Self.displayName(newName))
    }

    // MARK: - The URL and the read key

    /// The whole address, secret included: what the wearer pastes into the agent. Treat as a password.
    var secretURLString: String { "https://\(host)/a/\(mailboxID).\(secret)/mcp" }

    /// The address's read key: HKDF-SHA256 over the secret's 32 bytes, salted with the mailbox id's
    /// 16 bytes, `info` = `readKeyInfo`, 32 bytes out. The relay derives the same key from the address
    /// in flight and keeps neither.
    func readKey() -> SymmetricKey {
        // Both decode: the initialiser only ever stores canonical encodings of the right length.
        let ikm = SymmetricKey(data: AgentRelayBase64URL.decode(secret) ?? Data())
        let salt = AgentRelayBase64URL.decode(mailboxID) ?? Data()
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Self.readKeyInfo,
                                      outputByteCount: 32)
    }

    // MARK: - Names and hosts

    /// The wearer's name for an address: trimmed, not empty, at most `maxDisplayNameLength`
    /// characters, no control characters (it is spoken and shown on one line).
    static func displayName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= AgentRelayLimits.maxDisplayNameLength,
              !trimmed.unicodeScalars.contains(where: breaksTheLine)
        else { throw AddressError.invalidName }
        return trimmed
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

    private static func fresh(host: String, name: String, random: RandomBytes) -> AgentRelayAddress {
        AgentRelayAddress(host: host,
                          mailboxID: AgentRelayBase64URL.encode(exactly(mailboxIDByteCount, from: random)),
                          secret: AgentRelayBase64URL.encode(exactly(secretByteCount, from: random)),
                          name: name)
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
    /// "https://relay.example.test/a/<mailbox id>.<redacted>/mcp (Claude)". Never the secret.
    var description: String { "https://\(host)/a/\(mailboxID).<redacted>/mcp (\(name))" }
    var debugDescription: String { "AgentRelayAddress(\(description))" }
    var customMirror: Mirror {
        Mirror(self, children: ["host": host, "mailboxID": mailboxID, "secret": "<redacted>", "name": name],
               displayStyle: .struct)
    }
}

/// Base64url without padding (RFC 4648 §5), strict: decoding refuses padding, other alphabets and
/// any non-canonical spelling (stray low bits in the last character), so one address has one text.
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
