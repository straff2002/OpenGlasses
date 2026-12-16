import Foundation

/// What the wearer hears when the conversation moves onto the phone and back (Plan GE P0).
///
/// One line on the way out, one on the way back, nothing on flapping. A second announcement within
/// ``suppressionWindow`` of the last one is held back; a return that was held back is owed, and is
/// said at the next quiet moment once the window has passed
/// (``owedLine(now:onCloud:someoneListening:)``), so the wearer is never left believing they are
/// still offline.
///
/// Nothing is said when nobody is there to hear it (`someoneListening`, from ``HandoffAudience``),
/// and a line that was not said is never recorded as said:
/// * A loss nobody heard is said once if someone comes back while it is still on
///   (``owedLossLine(now:canThinkOnPhone:queuedItems:someoneListening:)``). If it ends first, it
///   is forgotten, and no return is announced for it.
/// * A return that was not said stays owed for ``owedReturnLifetime``, then is forgotten too.
///   After that it is old news, and the next outage is announced as a new one.
///
/// It also absorbs the old unconditional offline line: the "your work is saved" sentence is only
/// said when the offline queue actually holds something.
///
/// Pure: the clock comes in as `now`; the caller speaks what comes back.
struct HandoffAnnouncer: Equatable {

    /// A second announcement within this long of the last one is suppressed.
    var suppressionWindow: TimeInterval = 120
    /// How long a return that was not said is still worth saying.
    var owedReturnLifetime: TimeInterval = 300

    /// When the last line was actually said.
    private(set) var lastSpokenAt: Date?
    /// The wearer has been told the signal is gone and not yet told it is back.
    private(set) var wearerBelievesOffline = false
    /// The outage that is on now began with nobody there to hear about it.
    private(set) var lossUnheard = false
    /// When the connection came back for a wearer who believes they are offline and has not been
    /// told otherwise. Nil when no return is owed.
    private(set) var returnOwedSince: Date?

    init(suppressionWindow: TimeInterval = 120) {
        self.suppressionWindow = suppressionWindow
    }

    // MARK: - Copy

    /// Entering the phone with an on-device brain available.
    static let lostSignalLine = String(localized: "I've lost signal. I'm running on the phone now, so I can do a bit less.")
    /// Entering the phone with no way to think on it (handoff off, or nothing installed).
    static let lostSignalPlainLine = String(localized: "I've lost signal.")
    /// Back on the cloud.
    static let backOnlineLine = String(localized: "Back online.")
    /// Added only when queued work is waiting for the connection.
    static let workSavedSentence = String(localized: "Your work is saved and will sync when you're back online.")

    /// The first time a question is held because nothing on the phone can think it through.
    static let heldFirstLine = String(localized: "I can't think that through without signal while the phone is locked. I'll answer when we're back online.")
    /// The first time a question is held because the on-device model couldn't answer it.
    static let heldAfterMissLine = String(localized: "I couldn't answer that on the phone. I'll answer it when we're back online.")
    /// A later question in the same episode replaces the held one.
    static let heldReplacedLine = String(localized: "Got it. I'll answer that one instead when we're back online.")
    /// A held question older than its time-to-live is dropped on return with one line.
    static let heldExpiredLine = String(localized: "I didn't get to the question you asked while we were offline. It's been over half an hour, so ask again if you still need it.")

    /// The notification body when a held question expires while still offline. Deliberately
    /// carries no question text: it lands on a lock screen.
    static let heldExpiredNotificationTitle = String(localized: "Question not answered")
    static let heldExpiredNotificationBody = String(localized: "A question you asked while offline wasn't answered. Ask again when you're back online.")

    /// A live session lost its connection for good and the conversation moved to the phone.
    static let liveHandoffLine = String(localized: "The live session lost its connection. I'll carry on here on the phone and reconnect when the signal's back.")

    /// The HUD status chip while on the phone.
    static let phoneStatusChip = String(localized: "Offline — running on the phone")
    /// The HUD status chip while offline with the handoff off.
    static let offlineStatusChip = String(localized: "Offline")

    // MARK: - Decisions

    /// The line for moving onto the phone, or nil when it should not be said (already told, within
    /// the suppression window of the last line, or nobody there to hear it).
    mutating func lineForEnteringPhone(now: Date, canThinkOnPhone: Bool, queuedItems: Int,
                                       someoneListening: Bool) -> String? {
        beginOutage(now: now)
        guard !wearerBelievesOffline, !isSuppressed(now: now) else { return nil }
        guard someoneListening else {
            lossUnheard = true
            return nil
        }
        return sayLoss(now: now, canThinkOnPhone: canThinkOnPhone, queuedItems: queuedItems)
    }

    /// The line for an outage that began unheard and is still on, now that someone is there. Said
    /// once, as things stand now.
    mutating func owedLossLine(now: Date, canThinkOnPhone: Bool, queuedItems: Int,
                               someoneListening: Bool) -> String? {
        guard lossUnheard, someoneListening else { return nil }
        return sayLoss(now: now, canThinkOnPhone: canThinkOnPhone, queuedItems: queuedItems)
    }

    /// The reply to a held question says there is no signal, so an outage that began unheard needs
    /// no line of its own, and its return does.
    mutating func noteHeldReply() {
        guard lossUnheard else { return }
        lossUnheard = false
        wearerBelievesOffline = true
    }

    /// The line for a live session handed to the phone. Said even inside the suppression window —
    /// the session just ended under the wearer, and silence would read as a dead line — but only
    /// once per episode.
    mutating func lineForLiveHandoff(now: Date, someoneListening: Bool) -> String? {
        dropStaleReturn(now: now)
        guard !wearerBelievesOffline, someoneListening else { return nil }
        lastSpokenAt = now
        wearerBelievesOffline = true
        lossUnheard = false
        return Self.liveHandoffLine
    }

    /// The line for moving back to the cloud, or nil when the wearer was never told they were
    /// offline, or it cannot be said yet: too soon after the last line, or nobody there to hear it
    /// (then it is owed — see ``owedLine(now:onCloud:someoneListening:)``).
    mutating func lineForReturn(now: Date, someoneListening: Bool) -> String? {
        // The outage is over. If nobody heard it begin, there is nothing to say about it.
        lossUnheard = false
        dropStaleReturn(now: now)
        guard wearerBelievesOffline else { return nil }
        guard !isSuppressed(now: now), someoneListening else {
            if returnOwedSince == nil { returnOwedSince = now }
            return nil
        }
        noteSpokenReturn(now: now)
        return Self.backOnlineLine
    }

    /// A return line held back by the suppression window, or because nobody was there, released
    /// once neither holds and dropped after ``owedReturnLifetime``. `onCloud` is whether the
    /// conversation is actually back on the cloud right now.
    mutating func owedLine(now: Date, onCloud: Bool, someoneListening: Bool) -> String? {
        guard onCloud else { return nil }
        return lineForReturn(now: now, someoneListening: someoneListening)
    }

    /// The offline-queue sync line to say on a rising path edge, or nil. It opens with "Back
    /// online", so it is a return announcement: it is only for someone who was told of the outage
    /// and is there to hear it, and once said it counts as the return.
    mutating func lineForSync(now: Date, queuedItems: Int, someoneListening: Bool) -> String? {
        dropStaleReturn(now: now)
        guard wearerBelievesOffline, someoneListening,
              let line = Self.syncLine(queuedItems: queuedItems) else { return nil }
        noteSpokenReturn(now: now)
        return line
    }

    /// The wording of the sync line, or nil when nothing is queued — it is only ever about work
    /// that is actually waiting. Whether to say it is
    /// ``lineForSync(now:queuedItems:someoneListening:)``.
    static func syncLine(queuedItems: Int) -> String? {
        guard queuedItems > 0 else { return nil }
        return queuedItems == 1
            ? String(localized: "Back online. Syncing 1 item.")
            : String(localized: "Back online. Syncing \(queuedItems) items.")
    }

    private mutating func sayLoss(now: Date, canThinkOnPhone: Bool, queuedItems: Int) -> String {
        lastSpokenAt = now
        wearerBelievesOffline = true
        lossUnheard = false
        let lead = canThinkOnPhone ? Self.lostSignalLine : Self.lostSignalPlainLine
        return queuedItems > 0 ? lead + " " + Self.workSavedSentence : lead
    }

    private mutating func noteSpokenReturn(now: Date) {
        lastSpokenAt = now
        wearerBelievesOffline = false
        returnOwedSince = nil
    }

    /// Offline again: a return still owed is no longer true, and one past its time is forgotten so
    /// this outage is announced as a new one.
    private mutating func beginOutage(now: Date) {
        dropStaleReturn(now: now)
        returnOwedSince = nil
        lossUnheard = false
    }

    /// Forget a return nobody was told about in time. Nothing was said, so ``lastSpokenAt`` stays.
    private mutating func dropStaleReturn(now: Date) {
        guard let returnOwedSince, now.timeIntervalSince(returnOwedSince) >= owedReturnLifetime else { return }
        self.returnOwedSince = nil
        wearerBelievesOffline = false
    }

    /// Within the suppression window of the last line that was said.
    func isSuppressed(now: Date) -> Bool {
        guard let lastSpokenAt else { return false }
        return now.timeIntervalSince(lastSpokenAt) < suppressionWindow
    }
}
