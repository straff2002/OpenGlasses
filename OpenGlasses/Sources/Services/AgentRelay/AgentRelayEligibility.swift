import Foundation

/// Who gets an address, and what happens when the subscription stops (Plan OB, "Who gets an address").
///
/// Pure: it takes facts already verified elsewhere (StoreKit's signed transaction by the relay and
/// `StoreKitService`; the licence code's signature by `LicenseService`) and a clock. Any active store
/// subscription counts, as does a valid team licence.
///
/// - Covered by either: **eligible**.
/// - Neither covers now, but one did: **paused** from the lapse (the latest end among the proofs
///   given). No new messages; waiting ones can still be read. **Deleted** once
///   `AgentRelayLimits.lapsedMailboxDeletionDelay` has passed since the lapse, unless cover returns.
/// - No proof at all: **not eligible** (an address cannot be made).
/// - Whatever the cover, a mailbox the phone has not checked in with for
///   `AgentRelayLimits.idleMailboxLifetime` is **deleted** as idle.
enum AgentRelayEligibility {

    /// A store subscription, from its verified transaction.
    struct StoreSubscription: Equatable, Sendable {
        /// The relay keeps only this and the expiry: the cap on mailboxes counts per original transaction.
        let originalTransactionID: String
        let expiresAt: Date
        /// Refunded or revoked: the subscription stopped then, whatever the expiry says.
        let revokedAt: Date?

        func isActive(at now: Date) -> Bool { revokedAt == nil && expiresAt > now }
        /// When it stopped covering, or will.
        var endsAt: Date { revokedAt.map { min($0, expiresAt) } ?? expiresAt }
    }

    /// A team licence whose signature has been verified.
    struct TeamLicence: Equatable, Sendable {
        /// nil: perpetual.
        let expiresAt: Date?

        func isValid(at now: Date) -> Bool { expiresAt.map { $0 > now } ?? true }
    }

    enum Standing: Equatable, Sendable {
        case eligible
        /// No new messages since `since`; deleted at `deleteAt` unless cover returns.
        case paused(since: Date, deleteAt: Date)
        case deleted(DeletionReason)
        /// Never covered: no address can be made.
        case notEligible
    }

    enum DeletionReason: Equatable, Sendable {
        case lapsed
        case idle
    }

    /// The mailbox's standing now.
    /// - Parameter lastCheckIn: the phone's last check-in with this mailbox; making it counts as one.
    ///   nil for a mailbox not made yet.
    static func standing(store: StoreSubscription?, licence: TeamLicence?,
                         lastCheckIn: Date?, now: Date) -> Standing {
        if let lastCheckIn, now >= idleDeletionDate(lastCheckIn: lastCheckIn) { return .deleted(.idle) }
        if store?.isActive(at: now) == true || licence?.isValid(at: now) == true { return .eligible }

        let ends = [store?.endsAt, licence?.expiresAt].compactMap { $0 }
        guard let lapse = ends.max() else { return .notEligible }
        let deleteAt = lapse.addingTimeInterval(AgentRelayLimits.lapsedMailboxDeletionDelay)
        return now >= deleteAt ? .deleted(.lapsed) : .paused(since: lapse, deleteAt: deleteAt)
    }

    /// When an idle mailbox goes.
    static func idleDeletionDate(lastCheckIn: Date) -> Date {
        lastCheckIn.addingTimeInterval(AgentRelayLimits.idleMailboxLifetime)
    }

    /// Whether another mailbox may be made: eligible, and under the cap for this subscription (or
    /// licence). Paused, deleted and never-covered all say no.
    static func canMakeMailbox(standing: Standing, existingMailboxes: Int) -> Bool {
        standing == .eligible && existingMailboxes < AgentRelayLimits.mailboxesPerSubscription
    }

    /// Whether the phone should send its proof with this check-in: never sent, or sent a
    /// `proofResendInterval` or more ago.
    static func proofResendDue(lastSent: Date?, now: Date) -> Bool {
        guard let lastSent else { return true }
        return now.timeIntervalSince(lastSent) >= AgentRelayLimits.proofResendInterval
    }

    /// New messages are taken only while eligible.
    static func acceptsNewMessages(_ standing: Standing) -> Bool { standing == .eligible }

    /// Waiting messages stay readable while eligible or paused.
    static func waitingMessagesReadable(_ standing: Standing) -> Bool {
        switch standing {
        case .eligible, .paused: return true
        case .deleted, .notEligible: return false
        }
    }
}
