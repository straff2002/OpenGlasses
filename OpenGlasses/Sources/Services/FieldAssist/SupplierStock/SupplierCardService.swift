import Foundation
import CryptoKit
import CoreLocation

// Plan NS P5 — reading a supplier's in-store card (§8, decisions 12 and 13): where it is fetched,
// how it is verified, what a refresh does with what came back, and the review a scan or a link
// raises. Nothing about the person is sent: the card is fetched by its id alone, with a GET that
// carries no cookie, account, seat or identifier of this phone.

// MARK: - Where the card is

enum SupplierCardAddress {
    /// The licence host's name, from the one place the app writes it.
    static var host: String { LicenceHost.baseURL.host ?? "" }

    /// The card id a scanned code or a pasted address names: the printed code's page on the licence
    /// host, or the app's own `avenkin://add-supplier?card=…`. Nil for anything else.
    static func cardId(from text: String) -> String? {
        SupplierCardContract.cardId(from: text, host: host)
    }

    /// Where the signed card is read.
    static func cardURL(_ cardId: String) -> URL? {
        SupplierCardContract.cardURL(host: host, cardId: cardId)
    }
}

// MARK: - Fetching

/// What the licence host said about a card.
enum SupplierCardFetch: Equatable, Sendable {
    /// A 2xx: a served document, still to be verified.
    case document(Data)
    /// 404 or 410: no such card, or it was withdrawn.
    case gone
    /// No answer, a timeout, a 5xx, or a reply that is never a card.
    case unreachable
    /// Medical Compliance keeps this phone local-only.
    case blockedLocalOnly
}

protocol SupplierCardFetching: Sendable {
    func fetch(cardId: String) async -> SupplierCardFetch
}

/// The `supplierCard` route: one GET to the licence host through the hardened client, under a
/// profile sized for one small JSON document, no redirects. The client sends no cookie and a fixed
/// user agent, and this sends nothing else: the card's id is the whole request. The medical guard is
/// asked first.
struct BoundedSupplierCardFetcher: SupplierCardFetching {
    typealias Get = @Sendable (URL) async throws -> (status: Int, body: Data)

    var get: Get = { url in
        let (body, response) = try await BoundedHTTPClient().fetchData(url, profile: .supplierCard)
        return (response.statusCode, body)
    }

    func fetch(cardId: String) async -> SupplierCardFetch {
        do {
            try MedicalEgressGuard.check(.supplierCard)
        } catch {
            return .blockedLocalOnly
        }
        guard let url = SupplierCardAddress.cardURL(cardId) else { return .gone }
        do {
            let reply = try await get(url)
            switch reply.status {
            case 200...299: return .document(reply.body)
            case 404, 410: return .gone
            default: return .unreachable
            }
        } catch {
            return .unreachable
        }
    }
}

// MARK: - Verifying

enum SupplierCardVerifier {
    /// The card a served document holds, verified against the profile-signing keys this app pins
    /// (`ProfileVerification.productionKeys`), under the card's own domain.
    static func open(_ document: Data, expectedCardId: String,
                     keys: [String: String] = ProfileVerification.productionKeys) -> Result<SupplierCard, SupplierCardWire.Failure> {
        SupplierCardWire.open(document, expectedCardId: expectedCardId) { keyId in
            guard let base64 = keys[keyId], let raw = Data(base64Encoded: base64),
                  let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return nil }
            return { message, signature in key.isValidSignature(signature, for: message) }
        }
    }

    /// A reason for a log line: the failure's name, never a link or a name from the card.
    static func reason(_ failure: SupplierCardWire.Failure) -> String {
        switch failure {
        case .tooLarge: return "tooLarge"
        case .malformed: return "malformed"
        case .unsupportedVersion: return "unsupportedVersion"
        case .unknownKey: return "unknownKey"
        case .badSignature: return "badSignature"
        case .wrongCard: return "wrongCard"
        case .invalid: return "invalid"
        }
    }

    /// What the person is told when a card can't be added.
    static func refusal(_ failure: SupplierCardWire.Failure) -> String {
        switch failure {
        case .unsupportedVersion, .unknownKey:
            return String(localized: "This supplier's card needs a newer version of the app. Update the app and scan it again.",
                          comment: "Supplier card review: the card is newer than this app.")
        default:
            return String(localized: "This supplier's card didn't pass the app's check, so it wasn't added. Ask the supplier for a new code.",
                          comment: "Supplier card review: the card failed verification and is refused.")
        }
    }
}

// MARK: - Refreshing an added card

/// What a refresh does with what the licence host said (§8): pure, so every case is tested.
enum SupplierCardRefresh: Equatable, Sendable {
    /// A verified, newer card: it replaces the one held (links re-saved).
    case replace(SupplierCard)
    /// The same card again: only the check time moves.
    case unchanged
    /// Withdrawn, or gone (404/410): the supplier and its copies go, and the phone says so once.
    case remove
    /// It wouldn't verify, or is older than the one held: the old one stays, nothing new is said,
    /// and the reason is logged without the link.
    case keep(reason: String)
    /// No answer: try again at the next launch or foreground.
    case retryLater

    static func decide(_ fetched: SupplierCardFetch, held: CardSupplier,
                       keys: [String: String] = ProfileVerification.productionKeys) -> SupplierCardRefresh {
        switch fetched {
        case .unreachable, .blockedLocalOnly:
            return .retryLater
        case .gone:
            return .remove
        case .document(let data):
            switch SupplierCardVerifier.open(data, expectedCardId: held.cardId, keys: keys) {
            case .failure(let failure):
                return .keep(reason: SupplierCardVerifier.reason(failure))
            case .success(let card):
                if card.withdrawn { return .remove }
                if card.issuedAt < held.issuedAt { return .keep(reason: "older") }
                if card.issuedAt == held.issuedAt { return .unchanged }
                return .replace(card)
            }
        }
    }

    /// A card is checked at most once a day, on launch or foreground (never in the background).
    static let interval: TimeInterval = 86_400

    static func isDue(_ supplier: CardSupplier, now: Date) -> Bool {
        guard let checked = supplier.checkedAt else { return true }
        return now.timeIntervalSince(checked) >= interval || checked > now.addingTimeInterval(300)
    }

    /// A sheet read that failed in a way a changed card could mend: its link, sharing or layout.
    /// Not the network, Google's limits or the medical guard, which a new card would not change.
    static func refetchesCard(after failure: SupplierStockReadFailure) -> Bool {
        switch failure {
        case .noLink, .badLink, .notShared, .refused, .notFound, .redirected, .notASheet, .noColumns, .noLines, .tooLarge:
            return true
        case .unreachable, .slow, .rateLimited, .blockedLocalOnly, .noToken, .noSeat:
            return false
        }
    }

    /// What is said once, the next time the tool or Settings is used.
    static func withdrawnSentence(_ name: String) -> String {
        String(localized: "\(name)'s stock list was withdrawn by its publisher and removed from this phone.",
               comment: "Said once after a supplier added from its in-store code is withdrawn. The argument is the supplier's name.")
    }
}

// MARK: - The review a scan or a link raises

/// One review at a time, raised by a scanned code, a pasted address or the app's link: the card is
/// fetched by its id, verified, and shown; nothing is kept until the person presses Add. A card that
/// fails verification is refused outright: it is never added, under its claimed name or any other.
@MainActor
final class SupplierCardIntake: ObservableObject {

    enum Stage: Equatable {
        case idle
        case fetching
        case review(Review)
        case refused(String)
        case added(String)
    }

    struct Review: Equatable {
        let card: SupplierCard
        /// The card's branches, nearest first where their places and the phone's location are known.
        let branches: [SupplierContract.Branch]
        /// Already on this phone: the button updates it instead.
        let alreadyAdded: Bool
    }

    static let shared = SupplierCardIntake()

    @Published private(set) var stage: Stage = .idle
    /// The branches chosen, by name; every branch to start with.
    @Published var chosen: Set<String> = []

    private let service: () -> SupplierStockService
    private var fetchTask: Task<Void, Never>?

    init(service: @escaping () -> SupplierStockService = { .shared }) {
        self.service = service
    }

    /// Whether this phone may add a supplier from a card at all.
    var isAllowed: Bool { service().cardsAllowedHere }

    /// A scanned code, a pasted address or the app's link. Anything that isn't a card's address is
    /// left alone (false), so the caller can try it as a plain sheet link.
    @discardableResult
    func open(_ text: String) -> Bool {
        guard let cardId = SupplierCardAddress.cardId(from: text) else { return false }
        start(cardId)
        return true
    }

    func start(_ cardId: String) {
        fetchTask?.cancel()
        guard isAllowed else {
            stage = .refused(String(localized: "Your company doesn't allow adding suppliers on this phone.",
                                    comment: "Supplier card review: the company profile turned off adding suppliers from their codes."))
            return
        }
        stage = .fetching
        fetchTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.service().fetchCardForReview(cardId)
            guard !Task.isCancelled else { return }
            switch outcome {
            case .success(let review):
                self.chosen = Set(review.card.branches.map(\.name))
                self.stage = .review(review)
            case .failure(let message):
                self.stage = .refused(message.text)
            }
        }
    }

    /// Add (or update) the supplier with the branches chosen.
    func add() {
        guard case .review(let review) = stage else { return }
        let names = review.card.branches.map(\.name).filter { chosen.contains($0) }
        guard review.card.branches.isEmpty || !names.isEmpty else { return }
        do {
            try service().addCard(review.card, chosenBranches: names.count == review.card.branches.count ? nil : names)
            stage = .added(review.card.name)
        } catch let error as SupplierCardAddError {
            stage = .refused(error.message)
        } catch {
            stage = .refused(SupplierCardAddError.notSaved.message)
        }
    }

    func dismiss() {
        fetchTask?.cancel()
        fetchTask = nil
        stage = .idle
        chosen = []
    }
}

/// Why a card review could not be shown.
struct SupplierCardReviewFailure: Error, Equatable {
    let text: String
}

enum SupplierCardAddError: Error, Equatable {
    case notAllowed
    case tooMany
    case withdrawn
    case notSaved

    var message: String {
        switch self {
        case .notAllowed:
            return String(localized: "Your company doesn't allow adding suppliers on this phone.",
                          comment: "Supplier card review: the company profile turned off adding suppliers from their codes.")
        case .tooMany:
            return String(localized: "This phone already reads ten suppliers' lists. Remove one in Supplier stock first.",
                          comment: "Supplier card review: the ten-supplier limit is reached.")
        case .withdrawn:
            return String(localized: "The supplier has withdrawn this card, so there is nothing to add.",
                          comment: "Supplier card review: the card was withdrawn by its publisher.")
        case .notSaved:
            return String(localized: "The supplier couldn't be saved on this phone.",
                          comment: "Supplier card review: the Keychain or the file refused the save.")
        }
    }
}

/// The review's order (decision 12: nearest first). Branches with a known place go first by
/// straight-line distance from `here`; the rest keep the card's order. Pure.
enum SupplierCardBranchOrder {
    static func nearestFirst(_ branches: [SupplierContract.Branch], here: CLLocation?,
                             place: (String) -> CLLocation?) -> [SupplierContract.Branch] {
        guard let here else { return branches }
        let measured = branches.enumerated().map { index, branch -> (Int, SupplierContract.Branch, CLLocationDistance?) in
            (index, branch, branch.address.flatMap(place).map { here.distance(from: $0) })
        }
        return measured.sorted { lhs, rhs in
            switch (lhs.2, rhs.2) {
            case let (l?, r?): return l == r ? lhs.0 < rhs.0 : l < r
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return lhs.0 < rhs.0
            }
        }.map(\.1)
    }

    struct RegionGroup: Equatable, Identifiable {
        let region: String
        let country: String?
        var names: [String]
        var id: String { SupplierContract.branchKey(region) + "|" + (country ?? "") }
    }

    /// The card's regions, in the order their first branch comes in `branches`, each with its branches.
    static func regions(_ branches: [SupplierContract.Branch]) -> [RegionGroup] {
        var groups: [RegionGroup] = []
        for branch in branches {
            let group = RegionGroup(region: branch.region, country: branch.country, names: [branch.name])
            if let index = groups.firstIndex(where: { $0.id == group.id }) {
                groups[index].names.append(branch.name)
            } else {
                groups.append(group)
            }
        }
        return groups
    }
}
