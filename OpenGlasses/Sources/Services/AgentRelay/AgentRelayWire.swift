import Foundation

/// The phone's side of the relay contract (Plan OB P2, "The phone's side of the relay").
///
/// Three calls, all under the address's own path, all JSON, all with
/// `Authorization: Bearer <owner token>`:
///
/// ```
/// PUT    https://<host>/a/<mailbox id>.<secret>/phone/mailbox     make a mailbox
/// POST   https://<host>/a/<mailbox id>.<secret>/phone/check-in    check in
/// DELETE https://<host>/a/<mailbox id>.<secret>/phone/mailbox     delete the mailbox
/// ```
///
/// - The address's secret travels only in the path. The relay stores a hash of it.
/// - The agent holds the address too, so the address alone proves nothing about the phone. The
///   owner token (`AgentRelayOwnerToken`) does: the relay stores a hash of the one it was given when
///   the mailbox was made, and refuses every later call without it.
/// - The wearer's name for the address is never sent.
/// - Every body carries `v`, the contract version. Unknown keys are ignored on both sides.
enum AgentRelayWire {

    static let version = 1

    // MARK: - Subscription proof

    /// Something already signed by someone else, which the relay checks offline.
    struct Proof: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable {
            /// StoreKit 2's signed transaction (`jwsRepresentation`).
            case appStore = "app_store"
            /// The team's signed licence code.
            case teamLicence = "team_licence"
        }

        let kind: Kind
        let token: String
    }

    // MARK: - Make a mailbox

    struct MakeRequest: Codable, Equatable, Sendable {
        var v = AgentRelayWire.version
        /// The 32-byte X25519 public key messages are sealed to, base64url without padding.
        let phoneKey: String
        let proof: Proof
        /// The tools this address may use (`AgentGrant.listedTools`); anything else is refused at once.
        let tools: [String]
        /// The address's "tell the agent why" switch: false makes the relay say `not_now` for every
        /// reason, its own `not_checked_in_since` included.
        let reasons: Bool
        /// The mailbox this one takes over from, when the address is rotated. The relay lets a
        /// rotation go one over the cap, because the old mailbox is deleted next.
        let replaces: String?

        enum CodingKeys: String, CodingKey {
            case v, proof, tools, reasons, replaces
            case phoneKey = "phone_key"
        }
    }

    struct MakeResponse: Codable, Equatable, Sendable {
        var v = AgentRelayWire.version
        let standing: Standing
    }

    // MARK: - Check in

    /// How the phone finished with a message, so the agent hears the truth and nothing finer.
    enum Outcome: String, Codable, CaseIterable, Sendable {
        /// Said, put on the notification list, noted, or the reminder set.
        case delivered
        /// The wearer said no, or the tool is set to Never.
        case refused
        /// The wearer was asked, or could not be asked, and nothing came back within the hour.
        case noAnswer = "no_answer"
        /// Too old to be read out.
        case expired
        /// The phone could not open it, read it or do it.
        case failed
    }

    struct Finished: Codable, Equatable, Sendable {
        let id: String
        let outcome: Outcome
    }

    struct CheckInRequest: Codable, Equatable, Sendable {
        var v = AgentRelayWire.version
        /// Sent when it is due (`AgentRelayEligibility.proofResendDue`) or the mailbox is paused.
        let proof: Proof?
        let tools: [String]
        let reasons: Bool
        /// `AgentReachabilityReason.wireText`; absent when nothing stands in the way.
        let reachability: String?
        /// Messages the phone has finished with. The relay deletes them. A message not named here
        /// comes back at the next check-in.
        let finished: [Finished]
    }

    /// One message still waiting. The id is outside the seal so the phone can finish with a message
    /// it cannot open; the opened message must carry the same one.
    struct Waiting: Codable, Equatable, Sendable {
        let id: String
        /// `AgentRelaySealing`'s message format, base64url without padding.
        let sealed: String
    }

    struct CheckInResponse: Codable, Equatable, Sendable {
        var v = AgentRelayWire.version
        let standing: Standing
        /// Oldest first.
        let waiting: [Waiting]
        /// Messages dropped for being over `AgentRelayLimits.maxWaitingMessages`, counted since the
        /// mailbox was made. A running total, so a reply that never arrives loses no count.
        let dropped: Int
    }

    /// How the mailbox stands at the relay.
    enum Standing: String, Codable, CaseIterable, Sendable {
        case active
        /// The subscription lapsed: no new messages; the waiting ones can still be read.
        case paused
        /// Deleted, or never there.
        case gone
    }

    // MARK: - Errors

    /// The body of any 4xx answer.
    struct ErrorBody: Codable, Equatable, Sendable {
        var v = AgentRelayWire.version
        let error: String
    }

    // MARK: - Encoding

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }

    /// Whether a message id from the relay is one the phone will keep: 1–64 of `A–Z a–z 0–9 - _`.
    static func isMessageID(_ id: String) -> Bool {
        (1...64).contains(id.count) && id.unicodeScalars.allSatisfy { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", "-", "_": return true
            default: return false
            }
        }
    }
}

/// The phone's own credential for one mailbox: 256 random bits, base64url, made with the mailbox and
/// kept in the keychain. Never printed: `description` and the mirror are redacted.
struct AgentRelayOwnerToken: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    static let byteCount = 32

    /// The bearer value. Treat as a password.
    let secretText: String

    static func make(random: AgentRelayAddress.RandomBytes = AgentRelayAddress.systemRandom) -> AgentRelayOwnerToken {
        var bytes = Data(random(byteCount).prefix(byteCount))
        if bytes.count < byteCount { bytes.append(AgentRelayAddress.systemRandom(byteCount - bytes.count)) }
        return AgentRelayOwnerToken(unchecked: AgentRelayBase64URL.encode(bytes))
    }

    /// Back from storage; nil for anything that is not 32 canonical bytes.
    init?(secretText: String) {
        guard AgentRelayBase64URL.decode(secretText)?.count == Self.byteCount else { return nil }
        self.secretText = secretText
    }

    private init(unchecked: String) { secretText = unchecked }

    var description: String { "AgentRelayOwnerToken(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["secretText": "<redacted>"], displayStyle: .struct) }
}

/// Where a call goes and what proves it is the phone. Both parts redact themselves when printed.
struct AgentRelayCredentials: Equatable, Sendable {
    let address: AgentRelayAddress
    let ownerToken: AgentRelayOwnerToken

    enum Call: String, CaseIterable, Sendable {
        case make, checkIn, delete

        var method: String {
            switch self {
            case .make: return "PUT"
            case .checkIn: return "POST"
            case .delete: return "DELETE"
            }
        }

        fileprivate var path: String {
            switch self {
            case .make, .delete: return "phone/mailbox"
            case .checkIn: return "phone/check-in"
            }
        }
    }

    /// The call's URL: the address with `mcp` replaced by the phone's own path. Holds the secret.
    func url(for call: Call) -> URL? {
        let agentPath = "mcp"
        let whole = address.secretURLString
        guard whole.hasSuffix("/" + agentPath) else { return nil }
        return URL(string: whole.dropLast(agentPath.count) + call.path)
    }
}
