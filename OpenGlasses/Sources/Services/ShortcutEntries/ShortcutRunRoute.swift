import Foundation

/// How far the relay Shortcut has been set up. The wearer's own automation starts the relay, so a
/// run through it brings nothing to the front.
enum ShortcutRelayStanding: String, Equatable, Sendable { case notSetUp, setUpNotTested, ready }

/// How a Shortcut is started.
enum ShortcutRunRoute: Equatable, Sendable {
    case relay
    /// Opens the Shortcuts app and comes back. iOS allows it only while Avenkin is in front.
    case appSwitch
    case unavailable
}

/// How a run handed to the relay ended.
enum ShortcutRelayResult: Equatable, Sendable {
    /// The relay ran it and handed a result back.
    case answered
    /// The relay never collected the request; it has been withdrawn and nothing ran.
    case notTaken
    /// The relay collected it and no result came in time: it may be running.
    case takenNoAnswer
}

/// What to do once the relay has had its turn.
enum ShortcutAfterRelay: Equatable, Sendable { case useAnswer, fallBackToAppSwitch, notRun, outcomeUnknown }

enum ShortcutRunRouting {
    /// The relay once it has answered its test, whether or not Avenkin is in front. Otherwise the
    /// app switch, which needs Avenkin in front.
    static func route(relay: ShortcutRelayStanding, appIsActive: Bool) -> ShortcutRunRoute {
        if relay == .ready { return .relay }
        return appIsActive ? .appSwitch : .unavailable
    }

    /// Falls back to the app switch when the relay gives no answer, with one deliberate exception.
    ///
    /// A request the relay never collected did not run, so running it another way is safe. One it
    /// did collect may still be running or may have finished without its result getting back, and
    /// falling back would then make a change or send a message twice. So that falls back only when
    /// a second run is harmless (`safeToRepeat`, a read); otherwise the outcome is unknown and is
    /// reported as such.
    static func afterRelay(_ result: ShortcutRelayResult, safeToRepeat: Bool,
                           appIsActive: Bool) -> ShortcutAfterRelay {
        switch result {
        case .answered: return .useAnswer
        case .notTaken: return appIsActive ? .fallBackToAppSwitch : .notRun
        case .takenNoAnswer: return safeToRepeat && appIsActive ? .fallBackToAppSwitch : .outcomeUnknown
        }
    }
}
