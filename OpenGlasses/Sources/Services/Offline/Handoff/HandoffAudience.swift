import Foundation

/// Whether anyone is likely to hear a network announcement (Plan GE).
///
/// A phone charging overnight loses its signal and finds it again on its own. Speaking about that
/// reaches nobody who is using the app, only whoever is asleep beside it. Every network
/// announcement (the signal lost, back online, the queue syncing, a live session handed to the
/// phone, a held question that ran out) asks this one rule first.
///
/// Any one of these is enough:
/// * the app is in front;
/// * a conversation is open, or ended within ``recentConversationWindow``. This is what keeps a
///   conversation with the phone locked in a pocket announced;
/// * a live session is running;
/// * connected glasses say they are on a face. An unknown reading is not "worn".
///
/// The wake word listening is deliberately not an input: it runs all night.
///
/// Only speech asks. Going offline, syncing, held questions, the on-screen status and the
/// notification for an expired question never wait for a listener.
struct HandoffAudience: Equatable, Sendable {

    /// How long after a conversation the wearer still counts as there.
    static let recentConversationWindow: TimeInterval = 120

    var appInForeground = false
    var inConversation = false
    /// ``RecentConversation/lastAt``. Nil until the wearer has taken part in one.
    var lastConversationAt: Date?
    var liveSessionActive = false
    var glassesConnected = false
    /// `GlassesConnectionService.isWorn`: nil is unknown.
    var glassesWorn: Bool?

    func isSomeoneListening(at now: Date) -> Bool {
        if appInForeground || inConversation || liveSessionActive { return true }
        if glassesConnected, glassesWorn == true { return true }
        guard let lastConversationAt else { return false }
        // A time in the future means the clock was moved back: no evidence anyone is there.
        let elapsed = now.timeIntervalSince(lastConversationAt)
        return elapsed >= 0 && elapsed < Self.recentConversationWindow
    }
}

/// When the wearer last took part in a conversation, for ``HandoffAudience`` (Plan GE).
///
/// It starts as "never", so a launch in the background is not a conversation, and only the
/// wearer's own turns count. A wake word heard by mistake, or the app opening the microphone after
/// a notification, opens a conversation nobody answers; its end leaves this unchanged.
struct RecentConversation: Equatable, Sendable {

    private(set) var lastAt: Date?
    private var wearerTookPart = false

    /// A conversation opened. Nobody has spoken in it yet.
    mutating func began() { wearerTookPart = false }

    /// The wearer said something, or sent a turn whose answer is spoken.
    mutating func wearerSpoke(at now: Date) {
        lastAt = now
        wearerTookPart = true
    }

    /// The conversation closed. The window runs from here, not from the wearer's last words, so a
    /// long answer does not use it up.
    mutating func ended(at now: Date) {
        if wearerTookPart { lastAt = now }
        wearerTookPart = false
    }

    /// A live session closed. The wearer started it and was in it until now.
    mutating func liveSessionEnded(at now: Date) { lastAt = now }
}
