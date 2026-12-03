import Foundation

// Plan NS — supplier stock from a shared sheet. A company's profile names up to three suppliers;
// each phone reads the supplier's sheet straight from Google, by the sheet's link (a sealed company
// credential) or, for a supplier the partner offers to several companies, with an hour-long read
// token the licence service mints from a service account key it alone holds (`POST
// /seats/supplier-token`, signed by the phone's seat key).
//
// **Foundation only, self-contained.** It refers to nothing else in this package, so the app
// compiles it into its own target (as it does `SeatLearning.swift`) and the service compiles it on
// Linux. The seat signature over a request is the seat channel's (`SeatWire`, in `Seats.swift`):
// this file holds the profile section's rules, the sheet link's reading, the token action's shapes
// and limits, and the seam the service mints tokens behind — never a key, and no JWT code.

// MARK: - The profile's `suppliers` section

public enum SupplierContract {
    /// Decision 4: up to three suppliers per company.
    public static let maximumSuppliers = 3
    /// The slots a supplier's sealed sheet link sits in: `supplierSheet1`…`supplierSheet3`.
    public static let slots = 1...3
    /// How a phone reaches the sheet (§1).
    public enum Access: String, Codable, CaseIterable, Sendable {
        /// The tab is shared "anyone with the link can view"; the phone reads its CSV export.
        case link
        /// The tab is shared with the supplier's service account; the phone reads
        /// `spreadsheets.values.get` with a token from the licence service.
        case serviceAccount
    }
    /// The columns a profile may name outright when the header words don't find them.
    public static let columnKeys: Set<String> = ["part", "description", "branch", "quantity"]
    public static let maximumBranches = 50
    public static let nameLimit = 60
    public static let tabLimit = 100

    /// The sealed credential that carries supplier `slot`'s sheet link. Printable, no spaces, 8–256
    /// characters like every company credential: a sheet link is about 100.
    public static func credentialName(slot: Int) -> String { "supplierSheet\(slot)" }
    public static var credentialNames: Set<String> { Set(slots.map(credentialName(slot:))) }

    /// One supplier, as the signed profile carries it. Names only: the sheet's link travels sealed
    /// in `credentials` under `credentialName(slot:)`, never here, because the profile is public.
    public struct Entry: Codable, Equatable, Sendable {
        /// Stable across edits, so the phone keeps the right saved copy: 1–40 of `a-z 0-9 - _`.
        public var id: String
        /// What every answer and screen calls the supplier: "Northside Supply".
        public var name: String
        /// Which sealed credential holds the sheet link (`credentialName(slot:)`).
        public var slot: Int
        public var access: Access
        /// The supplier's branches, as the sheet names them. Empty or absent: whatever the sheet says.
        public var branches: [String]?
        /// The company's own branch (decision 5), answered first.
        public var defaultBranch: String?
        /// The tab's title, for the Sheets API. Absent: the link's `gid`, else the first tab.
        public var tab: String?
        /// Header names to read outright, by `columnKeys`, when the header words don't find them.
        public var columns: [String: String]?

        public init(id: String, name: String, slot: Int, access: Access, branches: [String]? = nil,
                    defaultBranch: String? = nil, tab: String? = nil, columns: [String: String]? = nil) {
            self.id = id; self.name = name; self.slot = slot; self.access = access; self.branches = branches
            self.defaultBranch = defaultBranch; self.tab = tab; self.columns = columns
        }
    }

    /// 1–40 of `a-z 0-9 - _`.
    public static func isSupplierId(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 40
            && id.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }

    /// Trimmed, 1…`limit` characters, no control characters (so a name can't break a line of the
    /// tool's description).
    public static func isPlainText(_ text: String, limit: Int) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed == text && text.count <= limit
            && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// Why one entry is refused, or nil. The phone drops an entry this refuses; the portal refuses it.
    public static func entryProblem(_ entry: Entry) -> String? {
        let at = "suppliers.\(entry.id)"
        guard isSupplierId(entry.id) else { return "suppliers: \(entry.id) is not a supplier id (1–40 of a-z, 0-9, - and _)" }
        guard isPlainText(entry.name, limit: nameLimit) else { return "\(at).name must be 1–\(nameLimit) printable characters" }
        guard slots.contains(entry.slot) else { return "\(at).slot must be 1, 2 or 3" }
        let branches = entry.branches ?? []
        if branches.count > maximumBranches { return "\(at).branches names more than \(maximumBranches)" }
        var seen = Set<String>()
        for branch in branches {
            guard isPlainText(branch, limit: nameLimit) else { return "\(at).branches: each must be 1–\(nameLimit) printable characters" }
            guard seen.insert(branch.lowercased()).inserted else { return "\(at).branches names \(branch) twice" }
        }
        if let branch = entry.defaultBranch {
            guard isPlainText(branch, limit: nameLimit) else { return "\(at).defaultBranch must be 1–\(nameLimit) printable characters" }
            if !branches.isEmpty, !seen.contains(branch.lowercased()) {
                return "\(at).defaultBranch \(branch) is not one of its branches"
            }
        }
        if let tab = entry.tab, !isPlainText(tab, limit: tabLimit) { return "\(at).tab must be 1–\(tabLimit) printable characters" }
        if let columns = entry.columns {
            if columns.isEmpty { return "\(at).columns is empty (leave it out)" }
            for (key, header) in columns {
                guard columnKeys.contains(key) else {
                    return "\(at).columns names \(key), which is not one of \(columnKeys.sorted().joined(separator: ", "))"
                }
                guard isPlainText(header, limit: nameLimit) else { return "\(at).columns.\(key) must be 1–\(nameLimit) printable characters" }
            }
        }
        return nil
    }

    /// Why a profile's `suppliers`, with the names of its sealed credentials, is refused, or nil.
    /// Every supplier needs its slot's sealed link, and no supplier link is sealed for a slot no
    /// supplier uses. Whether a box opens, and to a link that reads, only a phone can tell.
    public static func problem(_ suppliers: [Entry], sealedNames: Set<String>) -> String? {
        if suppliers.isEmpty { return "suppliers is empty (leave it out)" }
        if suppliers.count > maximumSuppliers { return "suppliers names more than \(maximumSuppliers)" }
        var ids = Set<String>(), slotsUsed = Set<Int>()
        for entry in suppliers {
            if let problem = entryProblem(entry) { return problem }
            guard ids.insert(entry.id).inserted else { return "suppliers names \(entry.id) twice" }
            guard slotsUsed.insert(entry.slot).inserted else { return "suppliers: two suppliers use slot \(entry.slot)" }
            guard sealedNames.contains(credentialName(slot: entry.slot)) else {
                return "suppliers.\(entry.id) needs its sheet link sealed as credentials.\(credentialName(slot: entry.slot))"
            }
        }
        for slot in slots where sealedNames.contains(credentialName(slot: slot)) && !slotsUsed.contains(slot) {
            return "credentials.\(credentialName(slot: slot)) is sealed for no supplier"
        }
        return nil
    }

    /// A profile with no suppliers may still carry no supplier link.
    public static func strayLinkProblem(sealedNames: Set<String>) -> String? {
        sealedNames.intersection(credentialNames).sorted().first.map { "credentials.\($0) is sealed for no supplier" }
    }
}

// MARK: - The sheet link

/// A Google Sheets tab, read from the link a supplier gave. Pure, so the portal holds a pasted link
/// to exactly the reading the phone makes of it.
public struct SupplierSheetReference: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        /// `docs.google.com/spreadsheets/d/<id>/…`: the sheet itself. The CSV export and the Sheets
        /// API both read it.
        case document
        /// `docs.google.com/spreadsheets/d/e/<id>/pub…`: "Publish to the web". CSV only; the API
        /// can't name it.
        case published
    }

    public static let host = "docs.google.com"

    public let kind: Kind
    /// The spreadsheet's id, or the published document's.
    public let key: String
    /// The tab, by its number, when the link names one.
    public let gid: String?

    public init(kind: Kind, key: String, gid: String?) { self.kind = kind; self.key = key; self.gid = gid }

    /// Nil unless `link` is an `https://docs.google.com/spreadsheets/…` address with a plain id, no
    /// credentials, no port, and (if any) a tab number of digits.
    public init?(link raw: String) {
        let link = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard link.utf8.count <= 512, let components = URLComponents(string: link),
              components.scheme?.lowercased() == "https", components.host?.lowercased() == Self.host,
              components.user == nil, components.password == nil, components.port == nil else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[0] == "spreadsheets", parts[1] == "d" else { return nil }
        if parts[2] == "e" {
            guard parts.count >= 4, Self.isKey(parts[3]) else { return nil }
            kind = .published
            key = parts[3]
        } else {
            guard Self.isKey(parts[2]) else { return nil }
            kind = .document
            key = parts[2]
        }
        var gid = components.queryItems?.first(where: { $0.name == "gid" })?.value
        if gid == nil, let fragment = components.fragment {
            gid = fragment.split(separator: "&").first(where: { $0.hasPrefix("gid=") }).map { String($0.dropFirst(4)) }
        }
        if let found = gid {
            guard !found.isEmpty, found.count <= 12, found.unicodeScalars.allSatisfy({ (48...57).contains($0.value) }) else {
                return nil
            }
        }
        self.gid = gid
    }

    /// 10–120 of `A-Z a-z 0-9 - _`: what Google's sheet ids are made of.
    static func isKey(_ key: String) -> Bool {
        (10...120).contains(key.utf8.count)
            && key.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }

    /// The path and query of the tab's CSV export on `host`.
    public var csvExportPath: String {
        switch kind {
        case .document:
            return "/spreadsheets/d/\(key)/export?format=csv" + (gid.map { "&gid=\($0)" } ?? "")
        case .published:
            return "/spreadsheets/d/e/\(key)/pub?output=csv" + (gid.map { "&gid=\($0)&single=true" } ?? "")
        }
    }

    /// Whether the Sheets API can read it: only the sheet itself, never a published copy.
    public var readableByAPI: Bool { kind == .document }
}

// MARK: - The seat action: `POST /seats/supplier-token` (§2, decision 9)

public enum SeatSupplierWire {
    /// Beside `claim`, `renew`, `release` and the team-learning actions under `/seats/`. The raw value
    /// is what the request signature names, so no other seat request can be replayed as this one.
    public enum Action: String, Codable, CaseIterable, Sendable {
        case supplierToken = "supplier-token"
        public var path: String { "/seats/" + rawValue }
    }

    /// The seat channel's request domain (`SeatWire.requestDomain`): one signing rule for every seat action.
    public static let requestDomain = "openglasses.seat-request.v1\n"

    /// What the phone signs: domain, action, nonce, then the request's JSON exactly as sent — the
    /// same bytes `SeatWire.signedBytes` makes for the other seat actions.
    public static func signedBytes(action: Action, nonce: String, request: Data) -> Data {
        Data((requestDomain + action.rawValue + "\n" + nonce + "\n").utf8) + request
    }

    /// A request is a lease and a supplier id.
    public static let maximumRequestBytes = 4_096
    /// Every seat reply is at most this.
    public static let maximumReplyBytes = 8 * 1024
    /// The one scope a token is minted for: view-only, Sheets only.
    public static let scope = "https://www.googleapis.com/auth/spreadsheets.readonly"
    /// A token lasts at most this (Google's own limit for a service account's token).
    public static let tokenLifetime: TimeInterval = 3_600
    /// A phone asks at most this often per supplier, whatever the answer.
    public static let minimumRequestInterval: TimeInterval = 3_600
    /// Google's access tokens are a few hundred characters; anything longer is refused.
    public static let maximumTokenBytes = 4_096

    /// Sorted keys and unescaped slashes, so a message encodes to the same bytes on both sides.
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder { JSONDecoder() }
}

/// `POST /seats/supplier-token`: the lease the phone holds (the service finds the seat, and the key
/// that signed, by it, as for a renewal) and which of the company's suppliers it wants to read.
public struct SeatSupplierTokenRequest: Codable, Equatable, Sendable {
    public let lease: String
    public let supplierId: String
    public init(lease: String, supplierId: String) { self.lease = lease; self.supplierId = supplierId }
}

/// Why the service gave no token. Unsigned, like every seat refusal: the phone only describes why it
/// answered from its saved copy with one, and asks again no sooner than `minimumRequestInterval`.
public enum SeatSupplierTokenRefusal: String, Codable, CaseIterable, Sendable {
    /// The nonce was unknown, used or stale: ask for another and try again (once).
    case badNonce
    /// The request did not open, decode or name a supplier id.
    case badRequest
    /// The seat the lease names was freed, or its lease and grace ran out.
    case freed
    /// The profile's licence has run out.
    case licenceLapsed
    case unknownProfile
    /// The profile's licence does not count seats, so there is no seat to sign with.
    case notSeatChecked
    /// The company is not assigned this supplier (or the connection is another company's own).
    case notAssigned
    /// The supplier is read by its link; there is no account to mint for.
    case linkOnly
    /// The supplier is set up for a service account but holds no key.
    case noKey
    /// The connection's token source is not built yet (`SupplierTokenSource.impersonation`).
    case sourceUnavailable
    /// Google refused the key or the exchange (a deleted key, a disabled account).
    case googleRefused
    /// Google's token endpoint did not answer.
    case googleUnreachable
    /// The service is limiting how often it mints for this supplier.
    case tooMany
}

/// Every answer: a token and when it expires (whole seconds since 1970), or a refusal.
public struct SeatSupplierTokenReply: Codable, Equatable, Sendable {
    public let accessToken: String?
    public let expiresAt: Int64?
    public let refusal: SeatSupplierTokenRefusal?
    public init(accessToken: String? = nil, expiresAt: Int64? = nil, refusal: SeatSupplierTokenRefusal? = nil) {
        self.accessToken = accessToken; self.expiresAt = expiresAt; self.refusal = refusal
    }
}

public enum SeatSupplierTokenCheck {
    /// A bearer token as Google issues one: 1–`maximumTokenBytes` printable ASCII with no spaces.
    public static func isAcceptableToken(_ token: String) -> Bool {
        !token.isEmpty && token.utf8.count <= SeatSupplierWire.maximumTokenBytes
            && token.unicodeScalars.allSatisfy { (0x21...0x7E).contains($0.value) }
    }

    /// The token a reply grants, with its expiry, or nil: a refusal, no token, a malformed one, one
    /// already expired at `now`, or one that claims to last longer than a token can (plus a minute
    /// of clock difference), which is taken to run out at the longest a token lasts.
    public static func grant(_ reply: SeatSupplierTokenReply, now: Date) -> (token: String, expires: Date)? {
        guard reply.refusal == nil, let token = reply.accessToken, isAcceptableToken(token),
              let seconds = reply.expiresAt else { return nil }
        let expires = Date(timeIntervalSince1970: TimeInterval(seconds))
        guard expires > now else { return nil }
        return (token, min(expires, now.addingTimeInterval(SeatSupplierWire.tokenLifetime + 60)))
    }

    /// The service's side: a request it will act on, or why not.
    public static func problem(_ request: SeatSupplierTokenRequest) -> SeatSupplierTokenRefusal? {
        guard !request.lease.isEmpty, request.lease.utf8.count <= 2_048,
              SupplierContract.isSupplierId(request.supplierId) else { return .badRequest }
        return nil
    }
}

// MARK: - Where the service gets a token (decision 11)

/// Where the licence service gets a supplier's token. One seam with two sources, so a later
/// sign-in without key files changes neither phones nor the portal's assignment.
public enum SupplierTokenSource: Codable, Equatable, Sendable {
    /// A key file the partner uploaded, held encrypted at rest by the service under `keyId` (its
    /// last four characters are what the portal shows). The service signs a JWT with it (RS256,
    /// `SeatSupplierWire.scope`, `tokenLifetime`) and exchanges it at Google's token endpoint.
    case keyFile(keyId: String, clientEmail: String)
    /// Later: our own Google identity acts as the partner's service account through the IAM
    /// Credentials API. **Not built**: a minter for it refuses with `sourceUnavailable`.
    case impersonation(serviceAccount: String)
}

/// A minted token: what the reply carries.
public struct SupplierAccessToken: Equatable, Sendable {
    public let token: String
    public let expires: Date
    public init(token: String, expires: Date) { self.token = token; self.expires = expires }

    public var reply: SeatSupplierTokenReply {
        SeatSupplierTokenReply(accessToken: token, expiresAt: Int64(expires.timeIntervalSince1970.rounded(.down)))
    }
}

public enum SupplierTokenMintFailure: Error, Equatable, Sendable {
    case sourceUnavailable, noKey, googleRefused, googleUnreachable

    public var refusal: SeatSupplierTokenRefusal {
        switch self {
        case .sourceUnavailable: return .sourceUnavailable
        case .noKey: return .noKey
        case .googleRefused: return .googleRefused
        case .googleUnreachable: return .googleUnreachable
        }
    }
}

/// The service's minter, one per source. The key-file one (JWT, RS256, the token exchange) is the
/// licence service's own; this package holds only the seam and the stub that refuses.
public protocol SupplierTokenMinting: Sendable {
    func mint(_ source: SupplierTokenSource, scope: String, lifetime: TimeInterval, now: Date) async throws -> SupplierAccessToken
}

/// Decision 11's stub: a sign-in without key files is not built, so it refuses every request.
public struct ImpersonationSupplierTokenMinter: SupplierTokenMinting {
    public init() {}
    public func mint(_ source: SupplierTokenSource, scope: String, lifetime: TimeInterval,
                     now: Date) async throws -> SupplierAccessToken {
        throw SupplierTokenMintFailure.sourceUnavailable
    }
}

// MARK: - Who may have a token (§0, decisions 0 and 10)

/// A supplier connection as the service keeps it. Either a partner's supplier, offered to any number
/// of his companies (`assignedProfileIds`), or one company's own (`ownerProfileId`), never assigned
/// to another.
public struct SupplierConnectionRecord: Codable, Equatable, Sendable {
    public let supplierId: String
    public var access: SupplierContract.Access
    public var assignedProfileIds: [String]
    public var ownerProfileId: String?
    public var source: SupplierTokenSource?
    public init(supplierId: String, access: SupplierContract.Access, assignedProfileIds: [String] = [],
                ownerProfileId: String? = nil, source: SupplierTokenSource? = nil) {
        self.supplierId = supplierId; self.access = access; self.assignedProfileIds = assignedProfileIds
        self.ownerProfileId = ownerProfileId; self.source = source
    }

    /// Why the service should refuse to store this connection, or nil. A company's own connection is
    /// never assigned to another company (decision 0).
    public var problem: String? {
        guard SupplierContract.isSupplierId(supplierId) else { return "\(supplierId) is not a supplier id" }
        if let owner = ownerProfileId, assignedProfileIds.contains(where: { $0 != owner }) {
            return "\(supplierId) is \(owner)'s own connection and is assigned to no other company"
        }
        if access == .link, source != nil { return "\(supplierId) is read by its link and holds no account" }
        return nil
    }

    public func isFor(profileId: String) -> Bool {
        if let owner = ownerProfileId { return owner == profileId }
        return assignedProfileIds.contains(profileId)
    }
}

public enum SupplierTokenGrant {
    public enum Decision: Equatable, Sendable {
        case mint(SupplierTokenSource)
        case refuse(SeatSupplierTokenRefusal)
    }

    /// After the seat checks (a live, unfreed lease on a seat-checked licence in force, which map to
    /// `freed`, `licenceLapsed`, `unknownProfile` and `notSeatChecked` exactly as for a renewal):
    /// whether the seat's company may have a token for `supplierId`, and from which source.
    public static func decide(supplierId: String, profileId: String,
                              connections: [SupplierConnectionRecord]) -> Decision {
        guard let connection = connections.first(where: { $0.supplierId == supplierId }), connection.problem == nil,
              connection.isFor(profileId: profileId) else { return .refuse(.notAssigned) }
        guard connection.access == .serviceAccount else { return .refuse(.linkOnly) }
        guard let source = connection.source else { return .refuse(.noKey) }
        return .mint(source)
    }
}
