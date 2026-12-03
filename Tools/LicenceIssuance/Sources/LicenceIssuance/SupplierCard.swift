import Foundation

// Plan NS §8 and P5 (decisions 12 and 13) — the in-store QR for a supplier's stock list.
//
// A partner presses "In-store QR" on a link-shared supplier in the portal. The code a distributor
// prints is the address of a **supplier card** on the licence host, `https://<host>/s/<cardId>`: a
// small page for a browser, with "Open in Avenkin" (`avenkin://add-supplier?card=<cardId>`) and the
// App Store link. The app reads the card itself at `https://<host>/s/<cardId>/card`: the supplier's
// name, its supplies line, its branches, and its sheets' links, signed with the vendor key that signs
// company profiles under its own domain, so a card and a profile can never be replayed as one
// another. The card id is random and fixed for the card's life, so a printed code never changes:
// the partner's edits re-sign the card at the same address, and withdrawing it signs a card with no
// sheets (or the address answers 410).
//
// **Foundation only, self-contained.** It refers to nothing outside this file and `SupplierStock.swift`,
// so the app compiles it into its own target (as it does `SupplierStock.swift`) and the service on
// Linux. No key or curve code: the service signs with its own `ByteSigner`, the phone verifies with
// CryptoKit against the profile keys it pins, and both meet in `SupplierCardWire.signedBytes`.

// MARK: - The card

/// One supplier as an in-store code carries it. Link-shared sheets only: a service-account supplier
/// never has a card (its sheets are read with a token only a company's seat can get).
public struct SupplierCard: Codable, Equatable, Sendable {

    /// One of the supplier's sheets: its link (as `SupplierSheetReference` reads it, shared "anyone
    /// with the link can view"), its tab, and which branches it covers (absent: all).
    public struct Sheet: Codable, Equatable, Sendable {
        public var link: String
        public var tab: String?
        public var branches: [String]?
        public init(link: String, tab: String? = nil, branches: [String]? = nil) {
            self.link = link; self.tab = tab; self.branches = branches
        }

        enum CodingKeys: String, CodingKey, CaseIterable { case link, tab, branches }

        public init(from decoder: Decoder) throws {
            try SupplierCardWire.refuseUnknownKeys(decoder, known: CodingKeys.allCases.map(\.rawValue))
            let container = try decoder.container(keyedBy: CodingKeys.self)
            link = try container.decode(String.self, forKey: .link)
            tab = try container.decodeIfPresent(String.self, forKey: .tab)
            branches = try container.decodeIfPresent([String].self, forKey: .branches)
        }
    }

    /// `SupplierCardContract.format`.
    public var format: String
    /// `SupplierCardContract.version`; a phone refuses a newer one.
    public var version: Int
    /// The profile-signing key's id (`og-profile-…`). Read before the signature only to pick the key.
    public var keyId: String
    /// Random, URL-safe and fixed for the card's life: `SupplierCardContract.isCardId`.
    public var cardId: String
    /// What every answer and screen calls the supplier: "Northside Supply".
    public var name: String
    /// The partner's short line of what it supplies ("Furnaces and furnace parts").
    public var supplies: String?
    /// The supplier's branches, as `SupplierContract.Branch` (same fields, same rules). Empty: the
    /// sheets have no branch column, and every row is kept.
    public var branches: [SupplierContract.Branch]
    /// The supplier's sheets, 1–`maximumSheets`; none when withdrawn.
    public var sheets: [Sheet]
    /// Header names to read outright, by `SupplierContract.columnKeys`.
    public var columns: [String: String]?
    /// When this version of the card was signed, whole seconds since 1970. A phone never replaces a
    /// card it holds with an older one.
    public var issuedAt: Int64
    /// The partner withdrew the card: phones that added it remove the supplier and its copies, and
    /// say so once. A withdrawn card carries no sheets.
    public var withdrawn: Bool

    public init(keyId: String, cardId: String, name: String, supplies: String? = nil,
                branches: [SupplierContract.Branch] = [], sheets: [Sheet], columns: [String: String]? = nil,
                issuedAt: Int64, withdrawn: Bool = false) {
        self.format = SupplierCardContract.format; self.version = SupplierCardContract.version
        self.keyId = keyId; self.cardId = cardId; self.name = name; self.supplies = supplies
        self.branches = branches; self.sheets = sheets; self.columns = columns
        self.issuedAt = issuedAt; self.withdrawn = withdrawn
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case format, version, keyId, cardId, name, supplies, branches, sheets, columns, issuedAt, withdrawn
    }

    /// Strict: an unknown field is refused, so a card can't carry anything a phone would ignore.
    public init(from decoder: Decoder) throws {
        try SupplierCardWire.refuseUnknownKeys(decoder, known: CodingKeys.allCases.map(\.rawValue))
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(String.self, forKey: .format)
        version = try container.decode(Int.self, forKey: .version)
        keyId = try container.decode(String.self, forKey: .keyId)
        cardId = try container.decode(String.self, forKey: .cardId)
        name = try container.decode(String.self, forKey: .name)
        supplies = try container.decodeIfPresent(String.self, forKey: .supplies)
        branches = try container.decode([SupplierContract.Branch].self, forKey: .branches)
        sheets = try container.decode([Sheet].self, forKey: .sheets)
        columns = try container.decodeIfPresent([String: String].self, forKey: .columns)
        issuedAt = try container.decode(Int64.self, forKey: .issuedAt)
        withdrawn = try container.decode(Bool.self, forKey: .withdrawn)
    }

    /// Why this card is refused, or nil. The service refuses to sign one; the phone refuses to add,
    /// or replace a card with, one.
    public var problem: String? {
        guard format == SupplierCardContract.format else { return "format must be \(SupplierCardContract.format)" }
        guard version == SupplierCardContract.version else { return "version must be \(SupplierCardContract.version)" }
        guard SupplierCardContract.isKeyId(keyId) else { return "keyId must be 1–64 of a-z, 0-9, - and _" }
        guard SupplierCardContract.isCardId(cardId) else { return "cardId is not a card id" }
        guard SupplierContract.isPlainText(name, limit: SupplierContract.nameLimit) else {
            return "name must be 1–\(SupplierContract.nameLimit) printable characters"
        }
        if let supplies, !SupplierContract.isLinkFree(supplies, limit: SupplierContract.suppliesLimit) {
            return "supplies must be 1–\(SupplierContract.suppliesLimit) printable characters with no link"
        }
        guard issuedAt > 0 else { return "issuedAt must be a time" }
        guard branches.count <= SupplierContract.maximumBranches else {
            return "branches names more than \(SupplierContract.maximumBranches)"
        }
        var names = Set<String>()
        for branch in branches {
            if let problem = SupplierContract.branchProblem(branch, at: "card") { return problem }
            guard names.insert(SupplierContract.branchKey(branch.name)).inserted else { return "branches names \(branch.name) twice" }
        }
        if withdrawn {
            return sheets.isEmpty ? nil : "a withdrawn card carries no sheets"
        }
        guard (1...SupplierCardContract.maximumSheets).contains(sheets.count) else {
            return "sheets must name 1 to \(SupplierCardContract.maximumSheets) sheets"
        }
        for sheet in sheets {
            guard SupplierCardContract.isSheetLink(sheet.link) else {
                return "sheets: a link must be a Google Sheets link of at most \(SupplierCardContract.linkLimit) printable characters"
            }
            if let tab = sheet.tab, !SupplierContract.isPlainText(tab, limit: SupplierContract.tabLimit) {
                return "sheets: a tab must be 1–\(SupplierContract.tabLimit) printable characters"
            }
            if let covered = sheet.branches {
                if covered.isEmpty { return "sheets: an empty branch list (leave it out for all)" }
                for name in covered {
                    guard SupplierContract.isPlainText(name, limit: SupplierContract.nameLimit) else {
                        return "sheets: a branch name must be 1–\(SupplierContract.nameLimit) printable characters"
                    }
                    if !branches.isEmpty, !names.contains(SupplierContract.branchKey(name)) {
                        return "sheets: \(name) is not one of the card's branches"
                    }
                }
            }
        }
        if let columns {
            if columns.isEmpty { return "columns is empty (leave it out)" }
            for (key, header) in columns {
                guard SupplierContract.columnKeys.contains(key) else { return "columns names \(key)" }
                guard SupplierContract.isPlainText(header, limit: SupplierContract.nameLimit) else {
                    return "columns.\(key) must be 1–\(SupplierContract.nameLimit) printable characters"
                }
            }
        }
        return nil
    }
}

// MARK: - Identifiers, limits and addresses

public enum SupplierCardContract {
    /// The payload's `format`. **Signed identifier, not a product name: never change it.**
    public static let format = "openglasses.supplier-card"
    /// The newest card `version` this contract describes.
    public static let version = 1
    /// **Signing domain.** The profile-signing key signs these bytes, then the exact payload bytes.
    /// A profile is signed under `openglasses.org-profile.v1\n` and a revocation under
    /// `openglasses.org-revocation.v1\n`, so no card verifies as either, nor either as a card.
    /// **Never change this value:** every card already printed stops verifying.
    public static let signingDomain = "openglasses.supplier-card.v1\n"

    /// A card id: exactly 26 characters of lower-case RFC 4648 base32 (`a-z`, `2-7`), 130 random bits.
    public static let cardIdLength = 26
    /// At most this many sheets on one card (each a link the phone keeps in its Keychain).
    public static let maximumSheets = SupplierContract.maximumSealedLinks
    /// A sheet link on a card: the company credential's bound, printable and with no spaces.
    public static let linkLimit = 256
    /// The served document, before it is parsed. A card of 50 branches and 20 links is well under.
    public static let maximumDocumentBytes = 64 * 1024

    /// The path a printed code names (a page for a browser).
    public static let pagePathPrefix = "/s/"
    /// The path under the page the signed card is served at.
    public static let cardPathSuffix = "/card"
    /// The app's link the page's "Open in Avenkin" button uses: `avenkin://add-supplier?card=<id>`.
    public static let deepLinkScheme = "avenkin"
    /// Every scheme the app answers to (the app still makes links as `openglasses`).
    public static let deepLinkSchemes: Set<String> = ["avenkin", "openglasses"]
    public static let deepLinkHost = "add-supplier"
    public static let deepLinkParameter = "card"

    private static let base32 = Set("abcdefghijklmnopqrstuvwxyz234567".unicodeScalars)

    public static func isCardId(_ id: String) -> Bool {
        id.unicodeScalars.count == cardIdLength && id.unicodeScalars.allSatisfy(base32.contains)
    }

    /// A new card id: 130 bits from the system's random source. The service's, when it makes a card.
    public static func newCardId() -> String {
        var generator = SystemRandomNumberGenerator()
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        return String((0..<cardIdLength).map { _ in alphabet[Int.random(in: 0..<32, using: &generator)] })
    }

    /// 1–64 of `a-z 0-9 - _`.
    public static func isKeyId(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 64
            && id.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }

    /// A link a card may carry: printable ASCII with no spaces, at most `linkLimit`, and one
    /// `SupplierSheetReference` reads.
    public static func isSheetLink(_ link: String) -> Bool {
        !link.isEmpty && link.utf8.count <= linkLimit
            && link.unicodeScalars.allSatisfy { (0x21...0x7E).contains($0.value) }
            && SupplierSheetReference(link: link) != nil
    }

    /// `https://<host>/s/<cardId>`: what the printed code says.
    public static func pageURL(host: String, cardId: String) -> URL? {
        guard isCardId(cardId), isPlainHost(host) else { return nil }
        return URL(string: "https://\(host)\(pagePathPrefix)\(cardId)")
    }

    /// `https://<host>/s/<cardId>/card`: where the app reads the signed card.
    public static func cardURL(host: String, cardId: String) -> URL? {
        guard isCardId(cardId), isPlainHost(host) else { return nil }
        return URL(string: "https://\(host)\(pagePathPrefix)\(cardId)\(cardPathSuffix)")
    }

    /// `avenkin://add-supplier?card=<cardId>`: the page's "Open in Avenkin".
    public static func deepLink(cardId: String) -> URL? {
        guard isCardId(cardId) else { return nil }
        return URL(string: "\(deepLinkScheme)://\(deepLinkHost)?\(deepLinkParameter)=\(cardId)")
    }

    /// The card id a printed code names, or nil: HTTPS to exactly `host`, no credentials or port,
    /// the path `/s/<cardId>` (a trailing slash allowed), and no query or fragment.
    public static func cardId(fromPage text: String, host: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= 512, let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https", components.host?.lowercased() == host.lowercased(),
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil, components.fragment == nil else { return nil }
        var path = components.path
        if path.hasSuffix("/") { path.removeLast() }
        guard path.hasPrefix(pagePathPrefix) else { return nil }
        let id = String(path.dropFirst(pagePathPrefix.count))
        return isCardId(id) ? id : nil
    }

    /// The card id the app's link names, or nil: `avenkin://` (or `openglasses://`)
    /// `add-supplier`, no path, exactly one `card` parameter holding a card id, nothing else.
    public static func cardId(fromDeepLink text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= 512, let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), deepLinkSchemes.contains(scheme),
              components.host?.lowercased() == deepLinkHost, components.path.isEmpty || components.path == "/",
              components.user == nil, components.password == nil, components.port == nil, components.fragment == nil,
              let items = components.queryItems, items.count == 1, items[0].name == deepLinkParameter,
              let id = items[0].value, isCardId(id) else { return nil }
        return id
    }

    /// Either of the two: the printed code's address, or the app's link.
    public static func cardId(from text: String, host: String) -> String? {
        cardId(fromPage: text, host: host) ?? cardId(fromDeepLink: text)
    }

    /// Where the licence host serves its apple-app-site-association (no redirect, `application/json`).
    public static let appSiteAssociationPath = "/.well-known/apple-app-site-association"

    /// The apple-app-site-association the licence host serves, so the iPhone Camera opens a printed
    /// code in the app in one tap (a universal link): `appIDs` are "<team id>.<bundle id>", and only
    /// `/s/<card>` is claimed — never the signed card's `/s/<card>/card`, never any other path.
    public static func appSiteAssociation(appIDs: [String]) -> Data {
        let object: [String: Any] = [
            "applinks": [
                "details": [[
                    "appIDs": appIDs,
                    "components": [
                        ["/": "/s/*/card", "exclude": true, "comment": "The signed card is for the app to read, not to open"],
                        ["/": "/s/*", "comment": "A supplier's in-store code"],
                    ],
                ]],
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    /// A host name as the app pins one: lower-case letters, digits, dots and hyphens.
    static func isPlainHost(_ host: String) -> Bool {
        !host.isEmpty && host.utf8.count <= 253 && !host.hasPrefix(".") && !host.hasSuffix(".")
            && host.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46 }
    }
}

// MARK: - Signing and reading the served document

/// The served document at `…/s/<cardId>/card` is JSON, `Content-Type: application/json`:
///
///     {"payload":"<base64 of the card's JSON>","signature":"<base64 of 64 bytes>"}
///
/// The signature is Ed25519 (Curve25519) by the profile-signing key named in the card's `keyId`, over
/// `UTF-8(signingDomain) + payload bytes`, exactly as sent. Nothing outside the payload is trusted.
public enum SupplierCardWire {

    public struct Envelope: Codable, Equatable, Sendable {
        public let payload: String
        public let signature: String
        public init(payload: String, signature: String) { self.payload = payload; self.signature = signature }

        enum CodingKeys: String, CodingKey, CaseIterable { case payload, signature }

        public init(from decoder: Decoder) throws {
            try SupplierCardWire.refuseUnknownKeys(decoder, known: CodingKeys.allCases.map(\.rawValue))
            let container = try decoder.container(keyedBy: CodingKeys.self)
            payload = try container.decode(String.self, forKey: .payload)
            signature = try container.decode(String.self, forKey: .signature)
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        /// Larger than `maximumDocumentBytes`.
        case tooLarge
        /// Not an envelope, not base64, or the payload isn't a card (an unknown field included).
        case malformed
        /// A card of a newer version than this contract.
        case unsupportedVersion(Int)
        /// The key it names is one this side doesn't hold.
        case unknownKey
        /// The signature does not verify.
        case badSignature
        /// Signed, but another card's id than the address it was read at.
        case wrongCard
        /// Signed, but against the rules (`SupplierCard.problem`).
        case invalid(String)
    }

    /// What is signed: the domain, then the payload bytes exactly as sent.
    public static func signedBytes(payload: Data) -> Data {
        Data(SupplierCardContract.signingDomain.utf8) + payload
    }

    /// Sorted keys and unescaped slashes, so a card encodes to the same bytes on both sides.
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// The service's side: the served document for `card`, signed by `signer` over
    /// `signedBytes(payload:)`. Refuses a card against the rules and a signature that isn't 64 bytes.
    public static func document(_ card: SupplierCard, signer: (Data) throws -> Data) throws -> Data {
        if let problem = card.problem { throw Failure.invalid(problem) }
        let payload = try encoder().encode(card)
        let signature = try signer(signedBytes(payload: payload))
        guard signature.count == 64 else { throw Failure.badSignature }
        let document = try encoder().encode(Envelope(payload: payload.base64EncodedString(),
                                                     signature: signature.base64EncodedString()))
        guard document.count <= SupplierCardContract.maximumDocumentBytes else { throw Failure.tooLarge }
        return document
    }

    /// The phone's side: the card a served document holds, read at the address of `expectedCardId`,
    /// or why not. `verifier` answers for a key id with a check of (message, signature), or nil for a
    /// key it doesn't hold. Only `keyId` is read before the signature, to pick the key.
    public static func open(_ document: Data, expectedCardId: String,
                            verifier: (String) -> ((Data, Data) -> Bool)?) -> Result<SupplierCard, Failure> {
        guard document.count <= SupplierCardContract.maximumDocumentBytes else { return .failure(.tooLarge) }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: document),
              let payload = Data(base64Encoded: envelope.payload), !payload.isEmpty,
              let signature = Data(base64Encoded: envelope.signature), signature.count == 64,
              let header = try? JSONDecoder().decode(Header.self, from: payload) else { return .failure(.malformed) }
        guard let check = verifier(header.keyId) else { return .failure(.unknownKey) }
        guard check(signedBytes(payload: payload), signature) else { return .failure(.badSignature) }
        guard header.format == SupplierCardContract.format else { return .failure(.malformed) }
        if let version = header.version, version > SupplierCardContract.version { return .failure(.unsupportedVersion(version)) }
        guard let card = try? JSONDecoder().decode(SupplierCard.self, from: payload) else { return .failure(.malformed) }
        guard card.cardId == expectedCardId else { return .failure(.wrongCard) }
        if let problem = card.problem { return .failure(.invalid(problem)) }
        return .success(card)
    }

    /// The fields read before the signature is checked: which key, and what the payload says it is.
    private struct Header: Decodable {
        let format: String
        let keyId: String
        let version: Int?
    }

    /// Throws when the decoder's object has a key outside `known`.
    static func refuseUnknownKeys(_ decoder: Decoder, known: [String]) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        let allowed = Set(known)
        if let stray = container.allKeys.first(where: { !allowed.contains($0.stringValue) }) {
            throw DecodingError.dataCorruptedError(forKey: stray, in: container, debugDescription: "unknown field")
        }
    }

    struct AnyKey: CodingKey {
        let stringValue: String
        let intValue: Int?
        init?(stringValue: String) { self.stringValue = stringValue; intValue = nil }
        init?(intValue: Int) { stringValue = String(intValue); self.intValue = intValue }
    }
}

// MARK: - What the licence host serves, and what it keeps (decision 13)

public enum SupplierCardEndpoint {
    /// `GET /s/<cardId>/card`: the signed document (200, `application/json`, `Cache-Control:
    /// no-store`), also for a withdrawn card (a signed `withdrawn: true` with no sheets); 410 for a card
    /// withdrawn and no longer signed; 404 for an id that names no card; never a redirect. A phone that
    /// added the card removes the supplier on a withdrawn card, a 404 or a 410.
    public enum Status: Int, Sendable {
        case card = 200
        case unknown = 404
        case gone = 410
    }

    /// A phone sends no cookie, account, seat or identifier, so the host has nothing to keep about
    /// it. The one thing it keeps (decision 13): an anonymous count of fetches per card per UTC day.
    /// Never an address, a device or user agent, a time finer than the day, or a request log line.
    public struct DailyCount: Codable, Equatable, Sendable {
        public let cardId: String
        /// `YYYY-MM-DD`, UTC.
        public let day: String
        public var fetches: Int
        public init(cardId: String, day: String, fetches: Int) { self.cardId = cardId; self.day = day; self.fetches = fetches }
    }

    /// The UTC day a fetch counts under.
    public static func day(of date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// `counts` with one more fetch of `cardId` on `date`'s day. Pure.
    public static func counting(_ counts: [DailyCount], cardId: String, at date: Date) -> [DailyCount] {
        let today = day(of: date)
        var counts = counts
        if let index = counts.firstIndex(where: { $0.cardId == cardId && $0.day == today }) {
            counts[index].fetches += 1
        } else {
            counts.append(DailyCount(cardId: cardId, day: today, fetches: 1))
        }
        return counts
    }
}
