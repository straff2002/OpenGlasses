import Foundation

/// What the model is told when its view changes. Removing the video track stops new frames but
/// leaves the old ones in the conversation, so without a note it would describe the past.
struct GPTLiveCameraNotes {
    enum View: Equatable, Sendable {
        case on, off
        /// Held on one frame.
        case pinned
        /// The blur can't run on a locked phone, so nothing is sent.
        case withheld

        /// Told to the model, so never localized.
        var note: String {
            switch self {
            case .off:
                return "The camera is off. Anything you saw earlier is history. If asked what is visible now, say you "
                    + "have no live view. Don't announce this change."
            case .on:
                return "The camera is on again. Use new frames for the current view. Don't announce this change."
            case .pinned:
                return "The view is held on one frame until the wearer releases it. Don't announce this change."
            case .withheld:
                return "The camera view is paused while the phone is locked. Anything you saw earlier is history. "
                    + "Don't announce this change."
            }
        }
    }

    private(set) var view: View

    /// `view` is what the session's instructions already say.
    init(view: View) { self.view = view }

    mutating func changed(to view: View) -> String? {
        guard view != self.view else { return nil }
        self.view = view
        return view.note
    }

    /// After standby the first frame can be one from before the pause, so the view is said again.
    func sessionResumed() -> String { view.note }
}
