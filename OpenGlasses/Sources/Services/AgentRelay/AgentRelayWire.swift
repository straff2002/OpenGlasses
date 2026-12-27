import Foundation

/// The phone's side of the relay contract (Plan OB, "The contract from P2b").
///
/// Five calls, JSON but for the picture's body, all with `Authorization: Bearer <owner token>`:
///
/// ```
/// PUT    https://<host>/phone/<mailbox id>/mailbox     make a mailbox
/// POST   https://<host>/phone/<mailbox id>/check-in    check in
/// POST   https://<host>/phone/<mailbox id>/sign-in     a new sign-in
/// PUT    https://<host>/phone/<mailbox id>/picture     send a picture, already sealed
/// DELETE https://<host>/phone/<mailbox id>/mailbox     delete the mailbox
/// ```
///
/// - The path holds the mailbox id and nothing secret.
/// - The owner token (`AgentRelayOwnerToken`) proves the caller is the phone: the relay stores a hash
///   of the one it was given when the mailbox was made, and refuses every later call without it.
/// - The one-time code and the read secret travel only in the body of a make or a new sign-in.
/// - The wearer's name for the agent is never sent.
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

    // MARK: - Signing an agent in

    /// What the relay needs to sign one agent in. It holds both only until the sign-in finishes or the
    /// code runs out. Redacted in print, and so in every request that holds one.
    struct Pairing: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        /// `AgentPairingCode.wireText`.
        let code: String
        /// `AgentRelayAddress.secretText`: the root of the read key.
        let secret: String

        var description: String { "Pairing(<redacted>)" }
        var debugDescription: String { description }
        var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
    }

    /// A new code after the last ran out, or Sign in again. Every token of the mailbox stops at once;
    /// its tools and its waiting messages stay.
    struct SignInRequest: Codable, Equatable, Sendable {
        var v = AgentRelayWire.version
        let pairing: Pairing
    }

    struct SignInResponse: Codable, Equatable, Sendable {
        var v = AgentRelayWire.version
        let standing: Standing
    }

    /// The agent's side of the sign-in, as the relay last saw it.
    struct Agent: Codable, Equatable, Sendable {
        /// An agent has finished the sign-in and its tokens have not been stopped.
        let signedIn: Bool
        /// What it registered as. Its own claim: cleaned (`AgentRelayAddress.claimedName`) before it is
        /// kept or shown, and never used in place of the wearer's name for it.
        var name: String?

        enum CodingKeys: String, CodingKey {
            case name
            case signedIn = "signed_in"
        }
    }

    // MARK: - Make a mailbox

    struct MakeRequest: Codable, Equatable, Sendable {
        var v = AgentRelayWire.version
        /// The 32-byte X25519 public key messages are sealed to, base64url without padding.
        let phoneKey: String
        let proof: Proof
        /// The tools this agent may use (`AgentGrant.listedTools`); anything else is refused at once.
        let tools: [String]
        /// The "tell the agent why" switch: false makes the relay say `not_now` for every
        /// reason, its own `not_checked_in_since` included.
        let reasons: Bool
        /// The same mailbox made again (a lost answer, tried again) takes this one in place of the last.
        let pairing: Pairing

        enum CodingKeys: String, CodingKey {
            case v, proof, tools, reasons, pairing
            case phoneKey = "phone_key"
        }
    }

    struct MakeResponse: Codable, Equatable, Sendable {
        var v = AgentRelayWire.version
        let standing: Standing
    }

    // MARK: - Send a picture

    /// The request's body is the sealed box itself (`ReadKeyPurpose.picture`), not JSON.
    struct PictureResponse: Codable, Equatable, Sendable {
        var v = AgentRelayWire.version
        let standing: Standing
        /// False when nobody could see it: the mailbox is paused, or no agent is signed in.
        let kept: Bool
        var agent: Agent?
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
        /// Absent reads as not signed in.
        var agent: Agent?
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

/// Where a call goes and what proves it is the phone. Holds neither the read secret nor a code.
struct AgentRelayCredentials: Equatable, Sendable {
    let host: String
    let mailboxID: String
    let ownerToken: AgentRelayOwnerToken

    init(address: AgentRelayAddress, ownerToken: AgentRelayOwnerToken) {
        host = address.host
        mailboxID = address.mailboxID
        self.ownerToken = ownerToken
    }

    enum Call: String, CaseIterable, Sendable {
        case make, checkIn, signIn, picture, delete

        var method: String {
            switch self {
            case .make, .picture: return "PUT"
            case .checkIn, .signIn: return "POST"
            case .delete: return "DELETE"
            }
        }

        fileprivate var path: String {
            switch self {
            case .make, .delete: return "mailbox"
            case .checkIn: return "check-in"
            case .signIn: return "sign-in"
            case .picture: return "picture"
            }
        }

        var contentType: String { self == .picture ? "application/octet-stream" : "application/json" }
    }

    /// The call's URL. Nothing in it is secret.
    func url(for call: Call) -> URL? { URL(string: "https://\(host)/phone/\(mailboxID)/\(call.path)") }
}
