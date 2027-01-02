import Foundation

/// What the Field Assist settings screen shows about the entitlement — derived from a decision and
/// a clock, nothing else, so every state renders in a test without StoreKit or a stored code.
struct FieldAssistEntitlementStatus: Equatable {

    enum Warning: Equatable {
        /// The granted tier lapses within `threshold` days (30 or 7); `daysRemaining` is the
        /// whole-day count left, never negative.
        case expiring(daysRemaining: Int, threshold: Int)
        /// An App Store subscription whose renewal was turned off ends within `threshold` days.
        case subscriptionEnding(daysRemaining: Int, threshold: Int)
    }

    struct Grant: Equatable {
        let tier: FieldAssistTier
        let source: FieldAssistEntitlementDecision.Source
        let expiresAt: Date?
        /// Whether the App Store subscription that grants will renew; nil when the grant is not a
        /// subscription (a licence code).
        let renews: Bool?
        let warning: Warning?

        /// What the date row is called: a subscription's expiry is only the end of its current
        /// period, so one that renews says so rather than "Expires".
        var expiryLabel: String {
            switch renews {
            case true?: return String(localized: "Renews")
            case false?: return String(localized: "Access ends")
            case nil: return String(localized: "Expires")
            }
        }

        var sourceLabel: String {
            switch source {
            // Every store product that can grant is a subscription (`isRecognised`).
            case .storeProduct: return String(localized: "App Store subscription")
            case .organizationLicense: return String(localized: "Organisation licence")
            #if DEBUG
            case .internalDeveloper: return String(localized: "Internal build")
            #endif
            }
        }
    }

    enum State: Equatable {
        case none
        case unverifiableLicense
        case expired(Date)
        /// A seat-checked licence with no live seat on this phone (Plan JS P2).
        case seatUnavailable(DeviceSeatHold)
        case granted(Grant)
    }

    /// Days before expiry at which the screen starts warning. Thirty gives an administrator time to
    /// renew before technicians lose access in the field; seven is the last call.
    static let warningThresholdsDays = [30, 7]

    /// `nonRenewingProductIDs` names the App Store subscriptions whose renewal is turned off. Any
    /// other subscription is taken to renew, as StoreKit does until its renewal info says otherwise.
    static func make(decision: FieldAssistEntitlementDecision, now: Date = Date(),
                     nonRenewingProductIDs: Set<String> = []) -> State {
        guard decision.isGranted, let tier = decision.tier, let source = decision.source else {
            switch decision.denial {
            case .expired(let date): return .expired(date)
            case .unverifiableLicense: return .unverifiableLicense
            case .seatUnavailable(let hold): return .seatUnavailable(hold)
            case .noEvidence, nil: return .none
            }
        }
        var renews: Bool?
        if case .storeProduct(let productID) = source, decision.expiresAt != nil {
            renews = !nonRenewingProductIDs.contains(productID)
        }
        var warning: Warning?
        // A subscription that renews has nothing to warn about: its expiry is the end of the
        // current period, a month away at most, and would otherwise warn from the day it is bought.
        if let expiresAt = decision.expiresAt, renews != true {
            let seconds = expiresAt.timeIntervalSince(now)
            let days = max(0, Int(seconds / 86_400))
            if let threshold = warningThresholdsDays.sorted().first(where: { days <= $0 }) {
                warning = renews == false
                    ? .subscriptionEnding(daysRemaining: days, threshold: threshold)
                    : .expiring(daysRemaining: days, threshold: threshold)
            }
        }
        return .granted(Grant(tier: tier, source: source, expiresAt: decision.expiresAt, renews: renews, warning: warning))
    }
}

/// Every sentence the paywall and licence surfaces show, in one place so a test can assert none of
/// them steers a consumer to buy outside the App Store. App Store Review Guideline 3.1.3(c) allows
/// an organisation-sold licence to unlock access; it does not allow the app to advertise that path
/// as a way around in-app purchase. The copy therefore describes licence *entry*, never licence
/// *purchase*.
enum FieldAssistPaywallCopy {
    /// How the professional tier is named wherever it is sold or licensed (Plan FY P2): the tier's
    /// own name first, the product it runs in second.
    static let poweredBy = String(localized: "Field Assist, powered by Avenkin")
    static let locked = String(localized: "Field Assist is locked")
    static let lockedDetail = String(localized: "Unlock the solo tier with a subscription, or enter the licence code your organisation issued.")
    static let licenseHeader = String(localized: "Organisation Licence")
    static let licenseFooter = String(localized: "Enter the activation key or licence code your organisation issued. Licence codes are signed and checked on the phone; an activation key needs the internet once, to look it up.")
    static let purchaseHeader = String(localized: "Solo — In-App Purchase")
    static let purchaseFooter = String(localized: "Subscription on this Apple ID. It covers starter vaults you make your own, with your manuals indexed on this phone, plus the reference vaults, guided procedures, domain calculators, session log, and expert escalation.")
    /// For someone holding a solo-tier licence code, the one entitlement without vaults of your own:
    /// what the licence covers, and where the rest comes from. They bought nothing, so it never
    /// says "purchase" or "upgrade".
    static let bundledVaultsOnly = String(localized: "Your licence covers the reference vaults. Choose which to show under Settings → Field Assist. Starter vaults and vaults of your own, with your manuals indexed on this phone, come with a Field Assist subscription or a team licence.")
    /// A lapsed subscription is not a locked app: the vaults already installed stay readable, and a
    /// manual can still be taken off the phone. Only new manuals stop.
    static let ownVaultsLapsed = String(localized: "Your manual access has lapsed. Files stay on this phone and you can still remove them; reading and importing manuals need an active subscription.")
    static let ownVaultsLocked = String(localized: "Vaults of your own need Field Assist — a subscription, or the licence code your organisation issued.")
    /// Team learnings (Plan FP), spoken by `team_learning` when it refuses. Licence entry, never
    /// purchase: they come with an organisation's team licence and nothing a consumer can buy.
    static let teamLearningsNotIncluded = "Nothing was filed: team learnings come with your organisation's team or enterprise licence, and the Field Assist access on this phone doesn't include them."
    static let teamLearningsLapsed = "Nothing was filed: your Field Assist access has lapsed. Enter a renewal code from your administrator to file team learnings again."
    static let teamLearningsLocked = "Nothing was filed: team learnings need the team or enterprise licence code your organisation issued."
    /// …and when a reviewer approves, edits, merges or turns one down (Plan FP P2). Published
    /// learnings stay readable whatever the licence says.
    static let teamLearningsReviewNotIncluded = "Not reviewed: reviewing team learnings comes with your organisation's team or enterprise licence, and the Field Assist access on this device doesn't include it."
    static let teamLearningsReviewLapsed = "Not reviewed: your Field Assist access has lapsed. Learnings already published stay in use; enter a renewal code from your administrator to review new ones."
    static let teamLearningsReviewLocked = "Not reviewed: reviewing team learnings needs the team or enterprise licence code your organisation issued."
    /// …and when a team-learning bundle is made or a reviewer's decisions are accepted (Plan FP
    /// P3). A retraction is accepted on any licence, so none of these is said for one.
    static let teamLearningsBundleNotIncluded = "Not exchanged: sharing team learnings comes with your organisation's team or enterprise licence, and the Field Assist access on this device doesn't include it."
    static let teamLearningsBundleLapsed = "Not exchanged: your Field Assist access has lapsed. Learnings already published stay in use, and a retraction can still be accepted; enter a renewal code from your administrator to share new ones."
    static let teamLearningsBundleLocked = "Not exchanged: sharing team learnings needs the team or enterprise licence code your organisation issued."
    static let renewLicense = String(localized: "This licence has expired. Enter a renewal code from your administrator.")
    static let unverifiable = "The stored licence code did not verify. Re-enter it, or ask your administrator for a new code."
    /// The way out of a stored code that stopped verifying or expired: without it the locked screen
    /// shows its error until a valid code is entered, even for someone who only wants to buy.
    static let removeStoredCode = String(localized: "Remove Stored Code")
    static let subscriptionLapsed = String(localized: "Your Field Assist subscription has lapsed. Manage it in your App Store subscriptions.")
    static let manageSubscription = String(localized: "Manage Subscription")
    static let seatsNote = String(localized: "Seats are recorded for your records; this device does not enforce them.")
    /// A seat-checked licence (Plan JS P2): what the phone does, and what it sends to do it.
    static let seatCheckedNote = String(localized: "This licence counts the phones that use it. This phone holds one of its seats and checks in with Avenkin's licence service about once a day, sending only its enrolment id, a key made for this phone, the app build and the profile id. Offline, it keeps working for up to 44 days.")
    /// …and one taken by signing in with a work account (Plan QB).
    static let signedInSeatNote = String(localized: "This phone holds a seat in your name. It checks in with Avenkin's licence service about once a day, sending your name, work email address and Microsoft ids with its enrolment id, a key made for this phone, the app build and the profile id. Offline, it keeps working for up to 21 days.")

    static func expiring(_ warning: FieldAssistEntitlementStatus.Warning) -> String {
        switch warning {
        case .expiring(let days, _):
            switch days {
            case 0: return String(localized: "Expires today. Renew now to keep Field Assist available in the field.")
            case 1: return String(localized: "Expires tomorrow. Renew now to keep Field Assist available in the field.")
            default: return String(localized: "Expires in \(days) days. Renew before then to keep Field Assist available in the field.")
            }
        case .subscriptionEnding(let days, _):
            let when = days == 0 ? String(localized: "today") : days == 1 ? String(localized: "tomorrow") : String(localized: "in \(days) days")
            return String(localized: "Your subscription ends \(when) and won't renew. Turn renewal back on in your App Store subscriptions to keep access.")
        }
    }

    /// Every static string, for the copy guard test.
    static var all: [String] {
        [poweredBy, locked, lockedDetail, licenseHeader, licenseFooter, purchaseHeader, purchaseFooter,
         bundledVaultsOnly, ownVaultsLapsed, ownVaultsLocked,
         teamLearningsNotIncluded, teamLearningsLapsed, teamLearningsLocked,
         teamLearningsReviewNotIncluded, teamLearningsReviewLapsed, teamLearningsReviewLocked,
         teamLearningsBundleNotIncluded, teamLearningsBundleLapsed, teamLearningsBundleLocked,
         renewLicense, unverifiable, removeStoredCode, subscriptionLapsed, manageSubscription, seatsNote,
         expiring(.expiring(daysRemaining: 0, threshold: 7)),
         expiring(.expiring(daysRemaining: 1, threshold: 7)),
         expiring(.expiring(daysRemaining: 12, threshold: 30)),
         expiring(.subscriptionEnding(daysRemaining: 1, threshold: 7))]
    }
}
