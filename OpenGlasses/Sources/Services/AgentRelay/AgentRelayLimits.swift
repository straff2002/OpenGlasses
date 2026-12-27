import Foundation

/// Every number in Plan OB, in one place (P1, the headless core).
///
/// The relay keeps the same numbers on its side; the phone uses them to decide what to say, what to
/// drop and when a mailbox is paused or deleted. Change one here and in the relay together.
enum AgentRelayLimits {

    // MARK: Messages ("Small on purpose")

    /// One message's text, in UTF-8 bytes: something said in the ear, not a document.
    static let maxMessageTextBytes = 2_048
    /// Messages waiting in one mailbox; the relay drops the oldest beyond this, and the wearer is told.
    static let maxWaitingMessages = 100
    /// A message older than this is not read out: old news.
    static let messageLifetime: TimeInterval = 7 * day

    // MARK: Mailboxes

    /// A mailbox the phone has not checked in with for this long is deleted.
    static let idleMailboxLifetime: TimeInterval = 60 * day
    /// Tool calls one address may make in an hour, so an agent in a loop cannot flood the glasses.
    static let callsPerHour = 60
    /// Mailboxes one subscription (one original transaction, or one team licence) may hold.
    static let mailboxesPerSubscription = 5
    /// After the subscription lapses the mailbox is paused, then deleted this long after the lapse.
    static let lapsedMailboxDeletionDelay: TimeInterval = 30 * day
    /// The phone re-sends its subscription proof at check-in at least this often.
    static let proofResendInterval: TimeInterval = 7 * day

    // MARK: Pictures

    /// One sealed picture, in bytes. One waits per mailbox, and a newer one takes its place.
    static let maxSealedPictureBytes = 1_400_000
    /// How long the relay keeps it.
    static let pictureLifetime: TimeInterval = 1 * day

    // MARK: Signing in (P2b)

    /// The one-time code's characters.
    static let pairingCodeLength = 8
    /// How long a code can be used: from when it was made on the phone, from when it arrived at the relay.
    static let pairingCodeLifetime: TimeInterval = 10 * minute
    /// Wrong codes that end one sign-in.
    static let wrongCodesPerSignIn = 5
    /// The name an agent registered under, in characters. It is the agent's own claim.
    static let maxClaimedNameLength = 80

    // MARK: Requests (P5 Shortcut runs)

    /// Requests waiting for the wearer's answer, per address; a new one beyond this is refused.
    static let maxWaitingRequests = 10
    /// An unanswered request expires after this; the agent hears "no answer", never "allowed".
    static let requestLifetime: TimeInterval = 1 * hour
    /// A Shortcut's result handed back to the agent, in UTF-8 bytes.
    static let maxShortcutResultBytes = 2_048

    // MARK: Delivery (P1 choice; not a number the plan states)

    /// How long a `soon` message waits for a pause in the conversation before it falls back to the
    /// notification list. `now` waits for the pause however long it takes; `whenever` never waits.
    static let soonWaitForPause: TimeInterval = 15 * minute

    // MARK: Names

    /// The wearer's name for an address ("Claude", "desk"), in characters.
    static let maxDisplayNameLength = 40

    // MARK: Units

    static let minute: TimeInterval = 60
    static let hour: TimeInterval = 60 * minute
    static let day: TimeInterval = 24 * hour
}
