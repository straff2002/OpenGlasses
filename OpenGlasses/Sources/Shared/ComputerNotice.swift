import CryptoKit
import Foundation
import Security

/// What the phone and Avenkin's push service keep between them for one paired computer (Plan IC P8), and
/// what the notification extension needs to fetch the words from that computer.
struct ComputerPushAddress: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
                            CustomReflectable {
    /// The paired computer's id on this phone.
    let computer: UUID
    var name: String
    var hosts: [String]
    let fingerprint: String
    let key: String

    /// The address at the push service. A notification carries it, which is how the phone knows whom to ask.
    let id: String
    /// Lets its holder have the one fixed notification shown. The computer gets it.
    let send: String
    /// Lets its holder change or remove the address. It stays on the phone.
    let owner: String

    /// The Apple token the service has, and when it was last told.
    var token: String
    var sandbox: Bool
    var renewedAt: Date

    var description: String { "ComputerPushAddress(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// Quiet hours worked out ahead, for someone whose hours change with their shifts (Plan PS). The
/// extension is told when to be quiet, and not what the shifts are.
struct QuietSpells: Codable, Equatable, Sendable {
    /// How far ahead they are worked out.
    static let days = 14

    let spells: [DateInterval]
    /// Nothing is known from here on.
    let until: Date
}

/// Everything about notifications from computers, in one device-only Keychain item that the app and its
/// notification extension share. Registered in `DataStoreRegistry` as `computerNotifications`.
struct ComputerPushShelf: Codable, Equatable, Sendable {
    var addresses: [ComputerPushAddress] = []
    /// Addresses to be removed at the service, for computers that are gone from the phone.
    var leaving: [Leaving] = []
    /// Minutes from midnight. A notification then arrives without a sound.
    var quietStart: Int?
    var quietEnd: Int?
    /// In place of the two above, for as long as they reach.
    var quietSpells: QuietSpells?

    struct Leaving: Codable, Equatable, Sendable { let id: String, owner: String }

    func isQuiet(at now: Date, calendar: Calendar) -> Bool {
        if let quiet = quietSpells, now < quiet.until {
            return quiet.spells.contains { $0.start <= now && now < $0.end }
        }
        let clock = calendar.dateComponents([.hour, .minute], from: now)
        return isQuiet(minute: (clock.hour ?? 0) * 60 + (clock.minute ?? 0))
    }

    func isQuiet(minute: Int) -> Bool {
        guard let start = quietStart, let end = quietEnd, start != end else { return false }
        return start < end ? (start..<end).contains(minute) : minute >= start || minute < end
    }

    static let keychainKey = "computerNotifications.v1"
    /// **Storage key, not a product name.** The App Group, which is also a Keychain group its members share.
    /// Pinned by `StorageIdentifierGuardTests`.
    static let accessGroup = "group.com.openglasses.app"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "computer-notifications",
         kSecAttrAccount as String: keychainKey, kSecAttrAccessGroup as String: accessGroup]
    }

    enum StoreError: Error { case keychain }

    /// Throws when the Keychain can't be read, which is not the same as having nothing.
    static func read() throws -> ComputerPushShelf {
        var asked = query, found: CFTypeRef?
        asked[kSecReturnData as String] = true
        switch SecItemCopyMatching(asked as CFDictionary, &found) {
        case errSecSuccess: return (found as? Data).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init()
        case errSecItemNotFound: return .init()
        default: throw StoreError.keychain
        }
    }

    func write() throws {
        guard self != .init() else { return try Self.deleteAll() }
        let values: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(self),
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(Self.query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(Self.query.merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw StoreError.keychain }
    }

    static func deleteAll() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError.keychain }
    }
}

/// Something waiting on a paired computer, as a notification says it (`notify.go` in avenkin-desk). The words
/// are someone else's: shown, and never read as an instruction.
struct ComputerNotice: Decodable, Equatable, Sendable {
    let kind: String
    let from: String?
    let text: String

    /// Asking for these takes them: the computer doesn't offer them for a notification again. Avenkin still
    /// gets them when it is opened.
    static let path = "/v1/push/show"
    static let maxShown = 5
    static let maxCharacters = 600

    private struct Listing: Decodable { let notices: [ComputerNotice] }

    static func read(_ body: Data) -> [ComputerNotice]? {
        (try? JSONDecoder().decode(Listing.self, from: body))?.notices.suffix(maxShown).filter { !clean($0.text).isEmpty }
    }

    /// One line, with nothing that hides or reorders words.
    private static func clean(_ text: String) -> String {
        let shown = text.unicodeScalars.map { scalar -> Character in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
                return scalar == "\u{200d}" ? Character(scalar) : " "
            default: return Character(scalar)
            }
        }
        return String(String(shown).split(separator: " ").joined(separator: " ").prefix(maxCharacters))
    }

    var line: String {
        let words = Self.clean(text), who = Self.clean(from ?? "")
        switch kind {
        case "question" where !who.isEmpty:
            return String(localized: "\(who) asks: \(words)", comment: "A notification. An agent's name, such as Codex, then its question.")
        case "approval":
            return String(localized: "Waiting for your approval: \(words)", comment: "A notification. What an agent on the computer wants to do.")
        case "failed":
            return String(localized: "It didn't finish: \(words)", comment: "A notification. Why a question to an agent on the computer got no answer.")
        default: return words
        }
    }

    /// The session they are all from, or nothing.
    static func session(of notices: [ComputerNotice]) -> String? {
        guard let first = notices.first?.from, notices.allSatisfy({ $0.from == first && $0.kind != "question" }) else { return nil }
        let name = String(clean(first).prefix(60))
        return name.isEmpty ? nil : name
    }

    static func body(of notices: [ComputerNotice]) -> String { notices.map(\.line).joined(separator: "\n") }
}

/// Trusts one certificate, by fingerprint, and follows no redirect: neither the key nor a pairing code
/// may follow one.
final class CertificatePin: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let fingerprint: String
    private let lock = NSLock()
    private var refused = false

    init(fingerprint: String) { self.fingerprint = fingerprint }

    var refusedCertificate: Bool { lock.withLock { refused } }

    /// SHA-256 of a certificate as it was sent (DER), base64url without padding.
    static func fingerprint(of der: Data) -> String {
        Data(SHA256.hash(data: der)).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    // Asked for the connection or for the request, depending on how the request was made. Both answer
    // the same, and as callbacks: the `async` form was never asked for a request made with `bytes(for:)`.
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        answer(challenge, completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        answer(challenge, completionHandler)
    }

    private func answer(_ challenge: URLAuthenticationChallenge,
                        _ reply: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let certificate = chain.first,
              Self.fingerprint(of: SecCertificateCopyData(certificate) as Data) == fingerprint else {
            lock.withLock { refused = true }
            return reply(.cancelAuthenticationChallenge, nil)
        }
        reply(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
