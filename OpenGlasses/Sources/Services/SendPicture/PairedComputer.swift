import CryptoKit
import Foundation

/// A computer of the wearer's that runs `avenkin-desk` (`Tools/avenkin-desk`, Plan IC): where it is on
/// their network, which certificate it shows, and the key it asks for. The key and the fingerprint
/// work like a password, so nothing here is printed.
struct PairedComputer: Codable, Equatable, Identifiable, Sendable, CustomStringConvertible,
                       CustomDebugStringConvertible, CustomReflectable {
    let id: UUID
    let name: String
    /// "192.168.1.20:8791", likeliest first. Private addresses only.
    var hosts: [String]
    /// SHA-256 of its certificate, base64url without padding. The only thing its certificate is
    /// trusted by.
    let fingerprint: String
    let key: String
    /// Ids of messages said or listed here that the computer couldn't be told about (`ComputerMessages`).
    var unconfirmedMessages: [String]?

    var description: String { "PairedComputer(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }

    static let maxNameLength = 40
    static let maxHosts = 4

    enum CodeError: Error, Equatable, LocalizedError {
        case notACode
        case newerVersion

        var errorDescription: String? {
            switch self {
            case .notACode: return String(localized: "That isn't a code from Avenkin Desk. On your computer, run avenkin-desk pair, then scan or paste the code it shows.")
            case .newerVersion: return String(localized: "This code is from a newer Avenkin Desk. Update Avenkin on this phone, then try again.")
            }
        }
    }

    /// Reads `avenkin-desk://pair?v=2&h=<host:port>&f=<fingerprint>&c=<one-time code>&n=<name>`, or an
    /// older program's `v=1`, which has the key itself as `t` in place of `c`.
    static func read(code: String) throws -> PairingCode {
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
        // Go writes a space in a query as "+", and base64url has none of its own.
        guard text.count <= 1_000,
              let parts = URLComponents(string: text.replacingOccurrences(of: "+", with: "%20")),
              parts.scheme?.lowercased() == "avenkin-desk", parts.host == "pair" else { throw CodeError.notACode }
        func values(_ key: String) -> [String] { (parts.queryItems ?? []).filter { $0.name == key }.compactMap(\.value) }
        guard let version = values("v").first.flatMap(Int.init) else { throw CodeError.notACode }
        guard version == 1 || version == 2 else { throw CodeError.newerVersion }
        let hosts = values("h")
        guard let print = values("f").first, AgentRelayBase64URL.decode(print)?.count == SHA256.byteCount,
              let secret = values(version == 1 ? "t" : "c").first, isSecret(secret),
              (1...maxHosts).contains(hosts.count), hosts.allSatisfy(isOwnNetwork) else { throw CodeError.notACode }
        let name = AgentRelayAddress.claimedName(values("n").first).map { String($0.prefix(maxNameLength)) }
            ?? String(localized: "My computer", comment: "Name for a paired computer that gave none.")
        return version == 1
            ? .computer(PairedComputer(id: UUID(), name: name, hosts: hosts, fingerprint: print, key: secret))
            : .invitation(PairingInvitation(name: name, hosts: hosts, fingerprint: print, secret: secret))
    }

    /// The shape of a key or a one-time code: 16 to 200 printable ASCII characters, no spaces.
    static func isSecret(_ text: String) -> Bool {
        (16...200).contains(text.count) && text.utf8.allSatisfy { $0 > 0x20 && $0 < 0x7f }
    }

    /// An IPv4 address on a private network or a tailnet, with a port. The same ranges the computer
    /// listens on (`pairing.go`): a code can never point the phone at the open internet.
    static func isOwnNetwork(_ host: String) -> Bool {
        let halves = host.split(separator: ":", omittingEmptySubsequences: false)
        guard halves.count == 2, let port = Int(halves[1]), (1...65_535).contains(port), String(port) == halves[1] else { return false }
        let bytes = halves[0].split(separator: ".", omittingEmptySubsequences: false)
        let octets = bytes.compactMap { part in UInt8(part).flatMap { String($0) == part ? $0 : nil } }
        guard bytes.count == 4, octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (192, 168), (172, 16...31), (100, 64...127): return true
        default: return false
        }
    }

    /// Whether a certificate, as the computer sent it (DER), is this computer's.
    func shows(certificate der: Data) -> Bool {
        Self.fingerprint(of: der) == fingerprint
    }

    static func fingerprint(of der: Data) -> String {
        AgentRelayBase64URL.encode(Data(SHA256.hash(data: der)))
    }
}

/// What a scanned or pasted code holds.
enum PairingCode: Equatable, Sendable {
    /// From Avenkin Desk before 0.6.0: the key is in the code.
    case computer(PairedComputer)
    /// Swapped for a key of this phone's own (`ComputerClient.claim`).
    case invitation(PairingInvitation)
}

/// A code that works once, for ten minutes. The secret is never kept or printed.
struct PairingInvitation: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let name: String
    let hosts: [String]
    let fingerprint: String
    let secret: String

    var description: String { "PairingInvitation(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}
