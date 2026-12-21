import Foundation

/// Where a signed tour came from (Plan NV, locked tours). A tour a guide or an office issues is
/// theirs: it can be used and read while it is valid, and nothing else. Its signature was checked
/// when it arrived (`SignedTourVerification`); this is what the phone keeps of that.
struct TourProvenance: Codable, Equatable {
    /// Who issued it, as the signer named itself: a guide, an office.
    var issuer: String
    /// The issuer's id for the tour, so a re-issue replaces this copy rather than adding another.
    var tourId: String
    /// Rises with every re-issue. An older revision never replaces a newer one.
    var revision: Int
    /// How long the tour may be used from the day it arrived, in seconds. Nil never expires.
    var validForSeconds: TimeInterval?
    /// The day it arrived on this phone. The term counts from here, whichever day that was.
    var activatedAt: Date
    /// The latest time this phone has seen. A clock set back cannot revive an expired tour.
    var lastSeenAt: Date
}

/// What a tour's provenance allows. Pure.
enum TourLock {

    enum State: Equatable {
        /// Made on this phone: editable, sendable, never expires.
        case own
        /// Signed and in term. `remaining` is nil for one that never expires.
        case active(remaining: TimeInterval?)
        /// Signed and past its term: not usable or readable, only removable.
        case expired(on: Date)
    }

    /// The moment the phone treats as now: the clock, but never earlier than the latest it has seen.
    static func effectiveNow(_ now: Date, for provenance: TourProvenance) -> Date {
        max(now, provenance.lastSeenAt)
    }

    static func state(of plan: TourPlan, now: Date = Date()) -> State {
        guard let provenance = plan.provenance else { return .own }
        guard let term = provenance.validForSeconds else { return .active(remaining: nil) }
        let end = provenance.activatedAt.addingTimeInterval(term)
        let current = effectiveNow(now, for: provenance)
        return current < end ? .active(remaining: end.timeIntervalSince(current)) : .expired(on: end)
    }

    static func isSigned(_ plan: TourPlan?) -> Bool { plan?.provenance != nil }
    /// Stops, documents, the persona's tour data and the documents' text are the issuer's to change.
    static func canEdit(_ plan: TourPlan?) -> Bool { plan?.provenance == nil }
    /// A signed tour is never exported, whoever asks. Sharing one is the issuer's route.
    static func canExport(_ plan: TourPlan?) -> Bool { plan?.provenance == nil }
    /// A tour can be answered from and stepped through unless it has expired.
    static func isUsable(_ plan: TourPlan?, now: Date = Date()) -> Bool {
        guard let plan else { return false }
        if case .expired = state(of: plan, now: now) { return false }
        return true
    }

    /// "5 days left", "Expires today", "Expired 3 Jan", or nil for a tour with no term.
    static func summary(of plan: TourPlan, now: Date = Date()) -> String? {
        switch state(of: plan, now: now) {
        case .own: return nil
        case .active(let remaining):
            guard let remaining else { return nil }
            let days = Int(ceil(remaining / 86_400))
            if days <= 1 { return String(localized: "Expires today") }
            return String(localized: "\(days) days left")
        case .expired(let on):
            return String(localized: "Expired \(on.formatted(date: .abbreviated, time: .omitted))")
        }
    }
}

extension TourPlan {
    /// The same tour with the phone's clock noted, at most once an hour so a screen opening many
    /// times does not rewrite it. A tour with no provenance is returned as it is.
    func advancingClock(to now: Date) -> TourPlan {
        guard var provenance, now.timeIntervalSince(provenance.lastSeenAt) > 3_600 else { return self }
        provenance.lastSeenAt = now
        var copy = self
        copy.provenance = provenance
        return copy
    }

    /// Whether `other` holds the same stops, documents and provenance. The current stop and the
    /// hand-moved day are state, not content: a signed tour may change those.
    func sameContent(as other: TourPlan) -> Bool {
        stops == other.stops && spokenLanguage == other.spokenLanguage
            && provenance?.issuer == other.provenance?.issuer
            && provenance?.tourId == other.provenance?.tourId
            && provenance?.revision == other.provenance?.revision
            && provenance?.validForSeconds == other.provenance?.validForSeconds
            && provenance?.activatedAt == other.provenance?.activatedAt
    }
}
