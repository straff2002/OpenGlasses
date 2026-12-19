import Foundation

/// Why the wearer can't be reached, in one word the agent hears (Plan OB, "Why the wearer can't be
/// reached"). `mailbox_status()` and `request_status(id)` carry it.
///
/// Fixed words only: `quiet_hours`, `glasses_off`, `phone_locked`, `needs_first_run`,
/// `not_checked_in_since <ISO-8601 time>`, and `not_now` when the address's reasons switch is off.
/// Nothing finer: no place, no activity.
///
/// When several apply, one is said, in this order:
/// 1. `not_checked_in_since`: the phone has not picked up what is waiting, so everything else it
///    last reported is stale.
/// 2. `quiet_hours`: the wearer's own choice, and it holds whatever else changes.
/// 3. `needs_first_run`: only the wearer, in person, can do it.
/// 4. `glasses_off`.
/// 5. `phone_locked`.
enum AgentReachabilityReason: Equatable, Sendable {
    case notCheckedInSince(Date)
    case quietHours
    case needsFirstRun
    case glassesOff
    case phoneLocked
    /// Every reason, when the wearer turned reasons off for this address.
    case notNow

    struct Facts: Equatable, Sendable {
        let inQuietHours: Bool
        /// `GlassesConnectionService.isWorn`: nil (not connected, not known) counts as off.
        let glassesWorn: Bool?
        let phoneLocked: Bool
        /// The tool or Shortcut asked about still owes its first run (`AgentGrant.hasRun`).
        let needsFirstRun: Bool
        /// The phone's last check-in with this mailbox; making the mailbox counts as one.
        let lastCheckIn: Date
        /// The oldest message or request the phone has not picked up; nil when nothing waits.
        let oldestWaitingSince: Date?
    }

    /// The reason, or nil when nothing stands in the way.
    /// - Parameter reasonsEnabled: the address's switch; off says `not_now` for every reason.
    static func reason(_ facts: Facts, reasonsEnabled: Bool) -> AgentReachabilityReason? {
        guard let reason = rawReason(facts) else { return nil }
        return reasonsEnabled ? reason : .notNow
    }

    /// The fixed text sent to the agent.
    var wireText: String {
        switch self {
        case .notCheckedInSince(let date):
            // UTC, to the second (cut, not rounded): nothing finer than the time of the check-in.
            let whole = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
            return "not_checked_in_since \(whole.formatted(.iso8601))"
        case .quietHours: return "quiet_hours"
        case .needsFirstRun: return "needs_first_run"
        case .glassesOff: return "glasses_off"
        case .phoneLocked: return "phone_locked"
        case .notNow: return "not_now"
        }
    }

    private static func rawReason(_ facts: Facts) -> AgentReachabilityReason? {
        if let waiting = facts.oldestWaitingSince, facts.lastCheckIn < waiting {
            return .notCheckedInSince(facts.lastCheckIn)
        }
        if facts.inQuietHours { return .quietHours }
        if facts.needsFirstRun { return .needsFirstRun }
        if facts.glassesWorn != true { return .glassesOff }
        if facts.phoneLocked { return .phoneLocked }
        return nil
    }
}
