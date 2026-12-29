import Foundation

/// When an agent's message is said (Plan OB, "On the phone").
///
/// - A duplicate (an id already delivered) and a message older than `AgentRelayLimits.messageLifetime`
///   are dropped: old news is not read out, and nothing is said twice.
/// - Quiet hours are kept: nothing is spoken, the message goes to the notification list.
/// - Only into glasses known to be worn. Taken off, or a reading we don't have (`nil`: not connected,
///   or no wear sensor), means the notification list.
/// - Worn, but the sound would come out of the phone's own speaker: a notification, whatever the
///   urgency, unless Speaker Mode is on (`AgentSpeechRoute`).
/// - Worn, in a pause: said now, whatever the urgency.
/// - Worn, the conversation busy: `now` waits for the next pause however long it takes; `soon` waits
///   up to `AgentRelayLimits.soonWaitForPause` from when the phone received it, then falls back to the
///   notification list; `whenever` does not wait.
///
/// The caller asks again when anything changes (a pause, the glasses going on or off, quiet hours
/// ending); a message waiting for a pause is held, not delivered.
enum AgentRelayDeliveryPolicy {

    enum Decision: Equatable, Sendable {
        case speakNow
        case waitForPause
        case notificationList
        /// On the list, and posted as a notification too.
        case notification
        case drop(DropReason)
    }

    enum DropReason: Equatable, Sendable {
        case duplicate
        case expired
    }

    struct Context: Equatable, Sendable {
        let messageID: String
        let urgency: AgentRelayMessage.Urgency
        /// When the relay took the call (`AgentRelayMessage.createdAt`); the message's life runs from here.
        let createdAt: Date
        /// When the phone opened it; `soon`'s wait for a pause runs from here.
        let receivedAt: Date
        /// `GlassesConnectionService.isWorn`: nil when not connected or not known.
        let glassesWorn: Bool?
        let inQuietHours: Bool
        /// `AgentSpeechRoute`: false when it would be said through the phone's own speaker.
        let routeAllowsSpeech: Bool
        /// Someone is speaking or the assistant is mid-reply; false is a pause.
        let conversationBusy: Bool
        /// Ids already said or listed.
        let deliveredIDs: Set<String>
        let now: Date
    }

    static func decide(_ context: Context) -> Decision {
        if context.deliveredIDs.contains(context.messageID) { return .drop(.duplicate) }
        if isExpired(createdAt: context.createdAt, now: context.now) { return .drop(.expired) }
        if context.inQuietHours { return .notificationList }
        guard context.glassesWorn == true else { return .notificationList }
        guard context.routeAllowsSpeech else { return .notification }
        guard context.conversationBusy else { return .speakNow }

        switch context.urgency {
        case .now:
            return .waitForPause
        case .soon:
            let waited = max(0, context.now.timeIntervalSince(context.receivedAt))
            return waited < AgentRelayLimits.soonWaitForPause ? .waitForPause : .notificationList
        case .whenever:
            return .notificationList
        }
    }

    /// Older than the message life. A creation time in the future (a skewed clock) counts as new.
    static func isExpired(createdAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(createdAt) >= AgentRelayLimits.messageLifetime
    }
}
