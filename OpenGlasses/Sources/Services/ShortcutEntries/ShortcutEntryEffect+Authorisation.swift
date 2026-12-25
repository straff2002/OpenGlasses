import Foundation

/// How an entry's effect is read by the rules every tool already follows. This adds no rules of its
/// own: a read runs when asked, a change follows the app's rule for tools that change the wearer's
/// own things, and a send needs a yes to that very call, whatever the mode
/// (`ToolEffectClass.requiresBoundApproval(on:)`).
extension ShortcutEntryEffect {
    var toolEffectClass: ToolEffectClass {
        switch self {
        case .readsPhoneState, .readsPrivateText: return .readOnly
        case .changes: return .write
        case .sends: return .messaging
        // The manifest reader refuses it, so it is never registered. The strictest class if it were.
        case .deletes: return .unknown
        }
    }

    /// Stopping the wait does not stop a Shortcut that has started, so cancelling is best effort.
    @MainActor var executionSemantics: ToolExecutionSemantics {
        let timeout = ToolTimeoutPolicy.seconds(Self.runTimeout)
        switch self {
        case .readsPhoneState, .readsPrivateText: return .read(.bestEffort, timeout: timeout)
        case .changes: return .local(.bestEffort, timeout: timeout)
        case .sends: return .external(.bestEffort, timeout: timeout)
        case .deletes: return .conservativeDefault
        }
    }

    /// The relay's turn, then the app switch's, and a little over, so that the run's own ending is
    /// what gets reported rather than the router's timeout.
    @MainActor static var runTimeout: TimeInterval {
        ShortcutRunner.relayAnswerTimeout + ShortcutRunner.callbackTimeout + 5
    }
}
