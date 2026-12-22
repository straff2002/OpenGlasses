import Combine
import UIKit

/// The app side of a Bluetooth controller (Plan OF P1): its buttons go to the temple taps'
/// performer, whatever has pages claims the arrows while it is open, and nothing is read unless
/// Avenkin is in front. Every decision is in `ControllerInputService` and the pure types behind it.
extension AppState {

    func setUpControllerInput() {
        let input = controllerInput
        let typing = TextEntryMonitor()
        input.performer = self
        input.textEntryActive = { typing.isActive }
        input.noteInteraction = { [weak self] in self?.noteUserInteraction() }
        input.turnPage = { [weak self] command, surface in self?.turnPage(command, on: surface) ?? false }
        input.keepScreenAwake = { ScreenAwakeHolds.shared.set(.controller, awake: $0) }
        // One press of a controller that also sends a media key acts once.
        mediaTrigger.admitsTap = { [weak input] now in input?.admitMediaCommand(at: now) ?? true }
        watchPagingSurfaces(for: input)
        watchAppFront(for: input)
        input.start(ControllerInputSource())
    }

    /// Each surface holds the arrows while the wearer can see it: an answer card or a page view
    /// that another app's use of the Display hides gives them up.
    private func watchPagingSurfaces(for input: ControllerInputService) {
        // `@Published` sends the new value before it is stored, so each is read from the stream.
        glassesDisplay.$showsAnswerCard.combineLatest(glassesDisplay.$displayAvailability)
            .map { shows, availability in shows && availability != .inUse }
            .removeDuplicates()
            .sink { [weak input] in input?.surface(.answerCard, isOpen: $0) }
            .store(in: &input.watches)
        glassesDisplay.$heldPage.combineLatest(glassesDisplay.$displayAvailability)
            .map { page, availability in page == .view && availability != .inUse }
            .removeDuplicates()
            .sink { [weak input] in input?.surface(.lensPage, isOpen: $0, scrolls: true) }
            .store(in: &input.watches)
        teleprompterService.$isActive
            .removeDuplicates()
            .sink { [weak input] in input?.surface(.teleprompter, isOpen: $0, scrolls: true) }
            .store(in: &input.watches)
    }

    private func watchAppFront(for input: ControllerInputService) {
        let center = NotificationCenter.default
        center.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak input] _ in input?.appIsInFront(true) }
            .store(in: &input.watches)
        center.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak input] _ in input?.appIsInFront(false) }
            .store(in: &input.watches)
        input.appIsInFront(UIApplication.shared.applicationState == .active)
    }

    private func turnPage(_ command: InputPageCommand, on surface: InputPagingSurface) -> Bool {
        switch surface {
        case .answerCard:
            let action: HUDAnswerAction
            switch command {
            case .next: action = .next
            case .previous: action = .back
            // The lens scrolls an answer by itself.
            case .scrollUp, .scrollDown: return false
            }
            guard hudAnswerCard.canTurn(action) else { return false }
            hudAnswerCard.press(action)
            return true
        case .lensPage:
            return lensPage.handleController(command)
        case .teleprompter:
            guard teleprompterService.isActive else { return false }
            switch command {
            case .next, .scrollDown: teleprompterService.advance()
            case .previous, .scrollUp: teleprompterService.back()
            }
            return true
        }
    }
}
