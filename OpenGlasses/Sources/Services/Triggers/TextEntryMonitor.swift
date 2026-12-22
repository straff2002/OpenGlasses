import UIKit

/// Whether a text field has the keyboard, so a controller in keyboard mode never acts while the
/// wearer is typing (Plan OF §4).
///
/// Asked at each key rather than tracked: the first responder is the truth whichever screen put it
/// there. A field that has just closed still counts for `grace`, because the Return that closed it
/// can be reported to us after the field has gone.
@MainActor
final class TextEntryMonitor {

    static let grace: TimeInterval = 0.4

    private let clock: () -> TimeInterval
    private let fieldHasKeyboard: @MainActor () -> Bool
    private var endedAt: TimeInterval?
    private var observers: [NSObjectProtocol] = []

    init(clock: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
         fieldHasKeyboard: @escaping @MainActor () -> Bool = { TextEntryMonitor.firstResponderTakesText() }) {
        self.clock = clock
        self.fieldHasKeyboard = fieldHasKeyboard
        observers = [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fieldClosed() }
            }
        }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    var isActive: Bool {
        if fieldHasKeyboard() { return true }
        guard let endedAt else { return false }
        let since = clock() - endedAt
        return since >= 0 && since < Self.grace
    }

    private func fieldClosed() {
        endedAt = clock()
    }

    // MARK: - The first responder

    fileprivate static weak var reported: UIResponder?

    /// An action sent to nobody in particular goes to the first responder.
    static func firstResponderTakesText() -> Bool {
        reported = nil
        UIApplication.shared.sendAction(#selector(UIResponder.reportAsFirstResponder(_:)), to: nil, from: nil, for: nil)
        return reported is UITextInput
    }
}

private extension UIResponder {
    @objc func reportAsFirstResponder(_ sender: Any?) {
        TextEntryMonitor.reported = self
    }
}
