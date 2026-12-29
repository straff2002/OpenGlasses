import Foundation

/// Whether the wake listener or a live conversation has the microphone (Plan OU §2). Pure.
///
/// A conversation has it from the moment it is asked for until it has ended, a dropped connection it
/// is still getting back included. The rest of the time the listener runs as it does in ordinary
/// voice, whichever mode is selected, or a wearer who says goodbye could not start another.
enum LiveListenerPolicy {

    /// What the live side is doing.
    struct Live: Equatable {
        /// A session is up. True through a reconnect, which is not an ending.
        var sessionActive = false
        /// A session is coming up, or one was asked for and the turn it was asked in is closing.
        var startInFlight = false
    }

    /// Whether a conversation has, or is about to have, the microphone. Nothing starts the listener
    /// while this holds: `WakeWordService` asks before every start.
    static func liveHoldsMicrophone(_ live: Live) -> Bool {
        live.sessionActive || live.startInFlight
    }

    enum Restore: Equatable {
        /// Start it: nothing else will.
        case start
        /// A conversation has the microphone. Its own end comes back here.
        case leaveToLive
        /// An ordinary turn is open, and re-arms the listener when it closes.
        case leaveToTurn
        /// The mode is changing, and the end of that comes back here.
        case leaveToSwitch
        /// Already up, or the wearer's settings keep it shut (`WakeAutoRestartPolicy`).
        case nothingToDo
    }

    /// What to do once a conversation has ended, or failed to start.
    static func restore(live: Live, turnOpen: Bool, switching: Bool, mayListen: Bool) -> Restore {
        if liveHoldsMicrophone(live) { return .leaveToLive }
        if switching { return .leaveToSwitch }
        if turnOpen { return .leaveToTurn }
        return mayListen ? .start : .nothingToDo
    }
}
