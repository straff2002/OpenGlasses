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

    static let quietly = "Don't announce this change."

    /// The paragraph of the live session manager's instruction that says whether there are pictures.
    /// It describes the moment, so it is compared with the last one sent and not with everything told.
    /// The first one only: a vault or a carried conversation may hold a paragraph that looks alike.
    static func statement(in paragraphs: [String]) -> String? {
        paragraphs.first { $0.hasPrefix("VISION:\nYou ") }
    }

    /// `statement` for a running session. The manager doesn't know when the track is held or withheld,
    /// so what the track is doing has the last word.
    static func update(_ statement: String, view: View) -> String {
        statement + "\n" + (view == .on ? quietly : view.note)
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
