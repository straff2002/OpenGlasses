import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto // swift-crypto: the same API on Linux (the service's containers)
#endif

// Plan QB: a company on Microsoft Entra is matched to its licence, and its staff join by signing in
// with their work account.
//
// The rules both sides hold a sign-in to: what a checked token says, who it may act for, which company
// a directory belongs to, and the join that hands a phone what an activation key would. Checking a
// token's signature and fetching Microsoft's keys are the service's; nothing here reaches a network.
//
// **Self-contained**: it refers to nothing else in this package, so the app compiles it into its own
// target, as it does `SeatLearning.swift`.

// MARK: - What a token says

/// The claims read from a Microsoft token **whose signature has already been checked**. A directory and
/// a person are recognised by `tid` and `oid` alone: a name, an email or a domain can change, be reused,
/// or be set by another directory's administrator, so those are only ever shown.
public struct EntraClaims: Decodable, Equatable, Sendable {
    public var aud: String
    public var iss: String
    public var exp: Double
    public var nbf: Double?
    public var tid: String
    public var oid: String
    public var ver: String?
    /// The permissions the person gave the app, space-separated. Access tokens only.
    public var scp: String?
    /// The app the token was issued to. Access tokens only.
    public var azp: String?
    /// ID tokens only.
    public var nonce: String?
    /// 0 a member of the directory, 1 a guest. An optional claim the registration has to ask for.
    public var acct: Int?
    /// The directory roles the person holds. Read only when a directory is being connected.
    public var wids: [String]?
    public var name: String?
    public var preferredUsername: String?

    enum CodingKeys: String, CodingKey {
        case aud, iss, exp, nbf, tid, oid, ver, scp, azp, nonce, acct, wids, name
        case preferredUsername = "preferred_username"
    }
}

/// What a token has to be for.
public enum EntraExpectation: Equatable, Sendable {
    /// A phone's access token for the seat service: our audience, our permission, one of our apps.
    case seatService(audience: String, scope: String, clients: Set<String>)
    /// An administrator signing in to connect a directory: an ID token for the portal, with its nonce.
    case connecting(clientID: String, nonce: String)
}

/// Why a token was not accepted. For the service's own tests and counters; a phone is told only
/// `signInRefused`, so a refusal explains nothing to someone trying tokens.
public enum CompanySignInProblem: String, Error, Equatable, Sendable, CaseIterable {
    case wrongAudience, wrongIssuer, wrongVersion, expired, notYetValid, wrongApp, missingScope, wrongNonce
    case malformedIdentity, personalAccount
}

/// A person whose sign-in was checked.
public struct SignedInPerson: Codable, Equatable, Sendable {
    public let directoryId: String
    public let objectId: String
    /// Nil when the token did not say; treated as a guest wherever guests are refused.
    public let isGuest: Bool?
    public let name: String?
    public let workEmail: String?
    public init(directoryId: String, objectId: String, isGuest: Bool?, name: String? = nil, workEmail: String? = nil) {
        self.directoryId = directoryId; self.objectId = objectId; self.isGuest = isGuest
        self.name = name; self.workEmail = workEmail
    }
}

public enum EntraSignIn {
    /// Every personal Microsoft account shares this directory id.
    public static let personalAccountsDirectory = "9188040d-6c67-4c5b-b112-36a304b66dad"
    /// How far a token's start may lie ahead of our clock.
    public static let clockSlack: TimeInterval = 60
    /// The most a displayed name or address may hold.
    static let maximumDisplay = 120
    /// The directory roles that may connect a directory: Global, Application and Cloud Application
    /// Administrator (Microsoft's fixed role template ids).
    public static let connectingRoles: Set<String> = [
        "62e90394-69f5-4237-9190-012177145e10", "9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3", "158c047a-c907-4556-b7ef-446551a6b5f7",
    ]

    public static func issuer(directoryId: String) -> String { "https://login.microsoftonline.com/\(directoryId)/v2.0" }

    /// A lowercase GUID: 8-4-4-4-12 hex digits.
    public static func isIdentifier(_ text: String) -> Bool {
        text.split(separator: "-", omittingEmptySubsequences: false).map(\.count) == [8, 4, 4, 4, 12]
            && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || $0 == 45 }
    }

    /// The person a token names, when every claim holds for `expectation` at `now`.
    public static func person(_ claims: EntraClaims, for expectation: EntraExpectation,
                              now: Date) -> Result<SignedInPerson, CompanySignInProblem> {
        guard isIdentifier(claims.tid), isIdentifier(claims.oid) else { return .failure(.malformedIdentity) }
        guard claims.tid != personalAccountsDirectory else { return .failure(.personalAccount) }
        guard claims.ver == "2.0" else { return .failure(.wrongVersion) }
        guard claims.iss == issuer(directoryId: claims.tid) else { return .failure(.wrongIssuer) }
        switch expectation {
        case .seatService(let audience, let scope, let clients):
            guard !audience.isEmpty, claims.aud == audience else { return .failure(.wrongAudience) }
            guard let app = claims.azp, clients.contains(app) else { return .failure(.wrongApp) }
            let granted = (claims.scp ?? "").split(separator: " ").map(String.init)
            guard !scope.isEmpty, granted.contains(scope) else { return .failure(.missingScope) }
        case .connecting(let clientID, let nonce):
            guard !clientID.isEmpty, claims.aud == clientID else { return .failure(.wrongAudience) }
            guard !nonce.isEmpty, claims.nonce == nonce else { return .failure(.wrongNonce) }
        }
        let seconds = now.timeIntervalSince1970
        guard seconds < claims.exp else { return .failure(.expired) }
        guard (claims.nbf ?? 0) <= seconds + clockSlack else { return .failure(.notYetValid) }
        return .success(SignedInPerson(directoryId: claims.tid, objectId: claims.oid, isGuest: claims.acct.map { $0 != 0 },
                                       name: shown(claims.name), workEmail: shown(claims.preferredUsername)))
    }

    /// Text from a token, fit to show: one line, trimmed, bounded.
    static func shown(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) })
            .trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : String(line.prefix(maximumDisplay))
    }
}

// MARK: - The company's directory

/// Whether a company's staff may, or must, sign in to take a seat.
public enum CompanySignInMode: String, Codable, CaseIterable, Sendable {
    case off
    /// Staff may join by signing in, or with the activation key.
    case allowed
    /// A new seat needs a sign-in. Phones that already hold one without a sign-in keep it.
    case required
}

/// The Microsoft directory a company connected.
public struct CompanyDirectory: Codable, Equatable, Sendable {
    public let directoryId: String
    public let connectedAt: Date
    /// Who connected it, as the service names an actor; never a name or an address.
    public let connectedBy: String
    public var mode: CompanySignInMode
    public var allowsGuests: Bool
    public init(directoryId: String, connectedAt: Date, connectedBy: String, mode: CompanySignInMode = .allowed, allowsGuests: Bool = false) {
        self.directoryId = directoryId; self.connectedAt = connectedAt; self.connectedBy = connectedBy
        self.mode = mode; self.allowsGuests = allowsGuests
    }

    /// Whether `person` may take a seat through this directory.
    public func admits(_ person: SignedInPerson) -> Bool {
        mode != .off && person.directoryId == directoryId && (allowsGuests || person.isGuest == false)
    }
}

public enum CompanyDirectoryRefusal: String, Error, Codable, Equatable, Sendable {
    /// The person who signed in does not administer that directory, or is a guest in it.
    case notDirectoryAdministrator
    /// Another company already has it. Only the vendor may add a second company to one directory.
    case connectedElsewhere
}

public enum CompanyDirectoryPolicy {
    /// Connect `person`'s directory to a company. The directory comes from a checked token, never from
    /// an address. `others` are the directories every other company has connected.
    public static func connect(_ person: SignedInPerson, roles: [String], current: CompanyDirectory?, others: [CompanyDirectory],
                               byVendor: Bool = false, connectedBy: String, now: Date) -> Result<CompanyDirectory, CompanyDirectoryRefusal> {
        guard person.isGuest == false, !EntraSignIn.connectingRoles.isDisjoint(with: roles) else { return .failure(.notDirectoryAdministrator) }
        // Connecting the same directory again changes nothing the company chose.
        if let current, current.directoryId == person.directoryId { return .success(current) }
        guard byVendor || !others.contains(where: { $0.directoryId == person.directoryId }) else { return .failure(.connectedElsewhere) }
        return .success(CompanyDirectory(directoryId: person.directoryId, connectedAt: now, connectedBy: connectedBy))
    }
}

// MARK: - A person on a seat

/// Who took a seat by signing in. Present only on such a seat.
public struct SeatPerson: Codable, Equatable, Sendable {
    public let directoryId: String
    public let objectId: String
    /// Shown to the company's own administrator, and to nobody else.
    public var name: String?
    public var workEmail: String?
    public init(directoryId: String, objectId: String, name: String? = nil, workEmail: String? = nil) {
        self.directoryId = directoryId; self.objectId = objectId; self.name = name; self.workEmail = workEmail
    }
    public init(_ person: SignedInPerson) {
        self.init(directoryId: person.directoryId, objectId: person.objectId, name: person.name, workEmail: person.workEmail)
    }
    public func isSamePerson(as other: SeatPerson) -> Bool { directoryId == other.directoryId && objectId == other.objectId }
}

/// What came with a claim or a renewal, once the service has looked at it.
public enum SeatSignIn: Equatable, Sendable {
    case none
    case checked(SignedInPerson)
    /// A token was sent and did not pass.
    case refused
}

public enum SeatSignInPolicy {
    public enum Verdict: Equatable, Sendable {
        /// Go on to the seat rules. `person` is who the seat belongs to, or nil for a seat held by key.
        case proceed(person: SeatPerson?)
        case signInRequired
        case signInRefused
    }

    /// Whether a claim or a renewal may go on. `holdsSeat` is whether this phone holds a seat now, and
    /// `current` the person it last held one for.
    ///
    /// - With sign-in off, or no directory, a token is ignored and no person is kept.
    /// - A seat taken by sign-in needs one every time, whatever the mode: that is what stops a leaver.
    /// - A bad token is never treated as no token.
    public static func check(_ signIn: SeatSignIn, directory: CompanyDirectory?, holdsSeat: Bool, current: SeatPerson?) -> Verdict {
        guard let directory, directory.mode != .off else { return .proceed(person: nil) }
        switch signIn {
        case .refused: return .signInRefused
        case .checked(let person): return directory.admits(person) ? .proceed(person: SeatPerson(person)) : .signInRefused
        case .none:
            if current != nil { return .signInRequired }
            return directory.mode == .required && !holdsSeat ? .signInRequired : .proceed(person: nil)
        }
    }
}

// MARK: - Joining

public enum CompanyJoinWire {
    /// The seat action's name, inside the signature, and its path beside the others.
    public static let action = "join"
    public static let path = "/seats/" + action
    public static let requestDomain = "openglasses.seat-request.v1\n"
    /// A Microsoft token runs to a few kilobytes.
    public static let maximumRequestBytes = 16 * 1024
    /// HKDF info and the first line of the sealed reply's authenticated data. Never change it.
    public static let sealDomain = "openglasses.company-join.v1"

    public static func signedBytes(nonce: String, request: Data) -> Data {
        Data((requestDomain + action + "\n" + nonce + "\n").utf8) + request
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
    public static func decoder() -> JSONDecoder { JSONDecoder() }

    /// Seal what an activation key would have given to the one key this request named. Only the phone
    /// that asked can open it.
    public static func seal(_ grant: CompanyJoinGrant, to sealingKey: Data) throws -> String {
        try seal(grant, to: sealingKey, ephemeral: Curve25519.KeyAgreement.PrivateKey(), nonce: ChaChaPoly.Nonce())
    }

    static func seal(_ grant: CompanyJoinGrant, to sealingKey: Data, ephemeral: Curve25519.KeyAgreement.PrivateKey,
                     nonce: ChaChaPoly.Nonce) throws -> String {
        guard grant.isWellFormed, let recipient = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: sealingKey) else {
            throw CompanyJoinProblem.malformed
        }
        let key = try cipherKey(own: ephemeral, peer: recipient, ephemeral: ephemeral.publicKey, recipient: recipient)
        let box = try ChaChaPoly.seal(encoder().encode(grant), using: key, nonce: nonce, authenticating: Data(sealDomain.utf8))
        return (ephemeral.publicKey.rawRepresentation + box.combined).base64EncodedString()
    }

    public static func open(_ sealed: String, with key: Curve25519.KeyAgreement.PrivateKey) throws -> CompanyJoinGrant {
        guard sealed.utf8.count <= 16 * 1024, let data = Data(base64Encoded: sealed), data.count > 60,
              let ephemeral = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: data.prefix(32)),
              let cipher = try? cipherKey(own: key, peer: ephemeral, ephemeral: ephemeral, recipient: key.publicKey),
              let box = try? ChaChaPoly.SealedBox(combined: data.dropFirst(32)),
              let plain = try? ChaChaPoly.open(box, using: cipher, authenticating: Data(sealDomain.utf8)),
              let grant = try? decoder().decode(CompanyJoinGrant.self, from: plain), grant.isWellFormed
        else { throw CompanyJoinProblem.unreadable }
        return grant
    }

    private static func cipherKey(own: Curve25519.KeyAgreement.PrivateKey, peer: Curve25519.KeyAgreement.PublicKey,
                                  ephemeral: Curve25519.KeyAgreement.PublicKey,
                                  recipient: Curve25519.KeyAgreement.PublicKey) throws -> SymmetricKey {
        let shared = try own.sharedSecretFromKeyAgreement(with: peer)
        guard shared.withUnsafeBytes({ bytes in bytes.contains { $0 != 0 } }) else { throw CompanyJoinProblem.malformed }
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeral.rawRepresentation + recipient.rawRepresentation,
                                              sharedInfo: Data(sealDomain.utf8), outputByteCount: 32)
    }
}

public enum CompanyJoinProblem: Error, Equatable { case malformed, unreadable }

/// `POST /seats/join`, in a seat envelope signed by `devicePublicKey`. Joining takes no seat.
public struct CompanyJoinRequest: Codable, Equatable, Sendable {
    public let build: String
    /// P-256, X9.63, base64: the key the phone will claim its seat with.
    public let devicePublicKey: String
    /// X25519, raw, base64: made for this request and forgotten after it.
    public let sealingKey: String
    /// The Microsoft access token for the seat service.
    public let signIn: String
    /// The profile the person chose, when the first answer offered more than one company.
    public let company: String?
    public init(build: String, devicePublicKey: String, sealingKey: String, signIn: String, company: String? = nil) {
        self.build = build; self.devicePublicKey = devicePublicKey; self.sealingKey = sealingKey
        self.signIn = signIn; self.company = company
    }
}

/// What an activation key gives a phone: the licence code and, where the company has one, its secret.
public struct CompanyJoinGrant: Codable, Equatable, Sendable {
    public let licenceCode: String
    /// 32 bytes, base64.
    public let companySecret: String?
    public init(licenceCode: String, companySecret: String?) { self.licenceCode = licenceCode; self.companySecret = companySecret }
    var isWellFormed: Bool {
        !licenceCode.isEmpty && licenceCode.utf8.count <= 8 * 1024
            && companySecret.map { Data(base64Encoded: $0)?.count == 32 } ?? true
    }
}

public enum CompanyJoinRefusal: String, Codable, Equatable, Sendable {
    /// The token did not pass, or this person may not use it.
    case signInRefused
    /// No company has connected this directory, or it has sign-in off.
    case notConnected
    /// The company's phones are set up from its Avenkin Office.
    case officeCompany
    case licenceLapsed
    case notSeatChecked
    case badNonce, badRequest
}

public struct CompanyJoinReply: Codable, Equatable, Sendable {
    /// A company the person may join. `company` is its profile id.
    public struct Choice: Codable, Equatable, Sendable {
        public let company: String
        public let name: String
        public init(company: String, name: String) { self.company = company; self.name = name }
    }
    public let sealed: String?
    public let choices: [Choice]?
    public let refusal: CompanyJoinRefusal?
    public init(sealed: String? = nil, choices: [Choice]? = nil, refusal: CompanyJoinRefusal? = nil) {
        self.sealed = sealed; self.choices = choices; self.refusal = refusal
    }
}

public enum CompanyJoinPolicy {
    /// One company as the service knows it.
    public struct Candidate: Equatable, Sendable {
        public let profileId: String
        public let name: String
        public let directory: CompanyDirectory
        public let isOffice: Bool
        public let seatCheck: Bool
        public let expires: Date?
        public init(profileId: String, name: String, directory: CompanyDirectory, isOffice: Bool, seatCheck: Bool, expires: Date?) {
            self.profileId = profileId; self.name = name; self.directory = directory
            self.isOffice = isOffice; self.seatCheck = seatCheck; self.expires = expires
        }
        func refusal(now: Date) -> CompanyJoinRefusal? {
            if isOffice { return .officeCompany }
            if !seatCheck { return .notSeatChecked }
            return expires.map { now >= $0 } ?? false ? .licenceLapsed : nil
        }
    }

    public enum Outcome: Equatable, Sendable {
        case join(profileId: String)
        case choose([CompanyJoinReply.Choice])
        case refuse(CompanyJoinRefusal)
    }

    /// Which company a signed-in person joins. Names are given only to someone that company admits.
    public static func join(_ person: SignedInPerson, chosen: String?, companies: [Candidate], now: Date) -> Outcome {
        let connected = companies.filter { $0.directory.directoryId == person.directoryId && $0.directory.mode != .off }
        guard !connected.isEmpty else { return .refuse(.notConnected) }
        let admitted = connected.filter { $0.directory.admits(person) }
        guard !admitted.isEmpty else { return .refuse(.signInRefused) }
        if let chosen {
            guard let company = admitted.first(where: { $0.profileId == chosen }) else { return .refuse(.notConnected) }
            return company.refusal(now: now).map(Outcome.refuse) ?? .join(profileId: company.profileId)
        }
        let open = admitted.filter { $0.refusal(now: now) == nil }.sorted { ($0.name, $0.profileId) < ($1.name, $1.profileId) }
        switch open.count {
        case 0: return .refuse(admitted[0].refusal(now: now) ?? .notConnected)
        case 1: return .join(profileId: open[0].profileId)
        default: return .choose(open.map { CompanyJoinReply.Choice(company: $0.profileId, name: $0.name) })
        }
    }
}
