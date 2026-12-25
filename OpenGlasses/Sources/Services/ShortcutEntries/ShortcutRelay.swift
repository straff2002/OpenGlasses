import Foundation

/// A way to run a Shortcut without bringing Shortcuts to the front. Not built yet.
@MainActor
protocol ShortcutRelay {
    var standing: ShortcutRelayStanding { get }
    /// Hands one run to the relay and waits up to `timeout` for its result. A request that comes
    /// back `.notTaken` must have been withdrawn first: the caller may then run it another way.
    func run(shortcutName: String, input: String?, timeout: TimeInterval) async -> ShortcutRelayAnswer
}

/// What came of handing a run to the relay.
enum ShortcutRelayAnswer: Equatable, Sendable {
    case answered(ShortcutCallbackManager.Reply)
    /// Never collected, and withdrawn. Nothing ran.
    case notTaken
    /// Collected, and no result came in time. It may be running.
    case takenNoAnswer

    /// The answer without its reply, for `ShortcutRunRouting`.
    var result: ShortcutRelayResult {
        switch self {
        case .answered: return .answered
        case .notTaken: return .notTaken
        case .takenNoAnswer: return .takenNoAnswer
        }
    }
}

/// The relay that does not exist yet: never set up, takes nothing.
struct UnbuiltShortcutRelay: ShortcutRelay {
    var standing: ShortcutRelayStanding { .notSetUp }

    func run(shortcutName: String, input: String?, timeout: TimeInterval) async -> ShortcutRelayAnswer {
        .notTaken
    }
}
