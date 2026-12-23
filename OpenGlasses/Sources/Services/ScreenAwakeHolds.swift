import UIKit

/// Everything that keeps the screen from locking, each with a hold of its own. The screen may lock
/// again only when the last hold goes, so one feature ending can't undo another's.
@MainActor
final class ScreenAwakeHolds {

    enum Holder: Hashable {
        case captions
        case modelDownload
        case recordingBlur
        /// Plan OF decision 2: a controller is connected and the wearer asked for it.
        case controller
    }

    static let shared = ScreenAwakeHolds { UIApplication.shared.isIdleTimerDisabled = $0 }

    private let apply: @MainActor (Bool) -> Void
    private var holders: Set<Holder> = []

    init(apply: @escaping @MainActor (Bool) -> Void) {
        self.apply = apply
    }

    func set(_ holder: Holder, awake: Bool) {
        let changed = awake ? holders.insert(holder).inserted : holders.remove(holder) != nil
        guard changed else { return }
        apply(!holders.isEmpty)
    }
}
