import Foundation

/// How the wearer is asked about an agent's request (Plan OB, "Asking the wearer").
///
/// - A request unanswered for `AgentRelayLimits.requestLifetime` expires; the agent hears "no answer",
///   never "allowed".
/// - Quiet hours: it waits (it may expire while waiting).
/// - Glasses known to be worn: asked by voice, through the remote-action voice consent.
/// - Otherwise (taken off, or not known): a notification with Allow and Don't allow.
///
/// A new request is refused outright while `AgentRelayLimits.maxWaitingRequests` already wait for
/// the same address.
enum AgentApprovalRoute {

    enum Route: Equatable, Sendable {
        case askByVoice
        case postNotification
        case waitForQuietHoursToEnd
        case expire
    }

    enum Admission: Equatable, Sendable {
        case accept
        case refuseTooManyWaiting
    }

    /// How a request stands, as the agent hears it through `request_status`.
    enum RequestState: String, Equatable, Sendable {
        case waiting
        /// Allowed, and the Shortcut ran (its result travels with it).
        case allowedAndRun = "allowed_and_run"
        case refused
        /// Expired unanswered. Said to the agent as "no answer".
        case noAnswer = "no_answer"
    }

    static func route(glassesWorn: Bool?, inQuietHours: Bool, requestedAt: Date, now: Date) -> Route {
        if isExpired(requestedAt: requestedAt, now: now) { return .expire }
        if inQuietHours { return .waitForQuietHoursToEnd }
        return glassesWorn == true ? .askByVoice : .postNotification
    }

    /// Whether a new request may join the queue for its address.
    static func admit(waitingRequests: Int) -> Admission {
        waitingRequests < AgentRelayLimits.maxWaitingRequests ? .accept : .refuseTooManyWaiting
    }

    /// An hour or more unanswered.
    static func isExpired(requestedAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(requestedAt) >= AgentRelayLimits.requestLifetime
    }
}
