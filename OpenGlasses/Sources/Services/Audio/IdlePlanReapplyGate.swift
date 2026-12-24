import Foundation

/// Plan GU §1 — when a change of shared-tap consumers may move the idle session to a new plan.
///
/// Build 858's log of 20 Dec shows the idle session re-tuned about once a second for over a minute
/// while captions and meeting notes rode the wake tap: two configures started together each time,
/// both onto the same glasses mic, and the plan they applied never changed. Every re-tune is a
/// category change, a preferred-input change and an engine rebuild, and the Music app froze the app
/// at the end of it. Which change set each round off is not in the log; this caps the loop
/// whatever it was.
///
/// So a change is not acted on at once. One re-apply is scheduled at a time; when it is due, the
/// plan is compared again, and nothing happens if it no longer differs (a consumer that left and
/// came straight back). Real changes are capped at `maxInWindow` per `window`; one past the cap is
/// checked again when the window has room, so the session still ends on the right plan.
/// Pure: the caller supplies the clock and whether the plan still differs.
struct IdlePlanReapplyGate: Equatable {
    /// How long a consumer change settles before the plan is compared again.
    static let settle: TimeInterval = 0.4
    static let window: TimeInterval = 10
    static let maxInWindow = 3

    enum Request: Equatable {
        /// Wait `settle`, then call `due(stillChanged:at:)`.
        case schedule
        /// A re-apply is already waiting; it will read the plan as it is then.
        case alreadyScheduled
    }

    enum Outcome: Equatable {
        /// Re-tune the session now.
        case reapply
        /// The plan matches what is applied: nothing to do.
        case unchanged
        /// Too many re-tunes lately: request again after this many seconds.
        case deferred(retryAfter: TimeInterval)
    }

    private(set) var scheduled = false
    private(set) var recent: [Date] = []

    mutating func request() -> Request {
        if scheduled { return .alreadyScheduled }
        scheduled = true
        return .schedule
    }

    mutating func due(stillChanged: Bool, at now: Date) -> Outcome {
        scheduled = false
        guard stillChanged else { return .unchanged }
        recent.removeAll { now.timeIntervalSince($0) >= Self.window }
        if recent.count >= Self.maxInWindow, let oldest = recent.min() {
            return .deferred(retryAfter: max(Self.settle, Self.window - now.timeIntervalSince(oldest)))
        }
        recent.append(now)
        return .reapply
    }
}
