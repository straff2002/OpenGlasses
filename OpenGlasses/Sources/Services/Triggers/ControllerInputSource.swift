import Foundation
import GameController

/// A controller iOS has connected, as the screens and the support report need it (Plan OF §4). The
/// device's own identifier is never read; `id` tells rows apart for as long as it is connected.
struct ConnectedController: Equatable, Identifiable, Sendable {
    let id: Int
    /// A keyboard, or a controller in keyboard mode: iOS can't tell them apart, and joins every
    /// connected one into a single keyboard.
    var isKeyboard = false
    /// The product's name, where it gives one.
    var name: String?
    /// iOS's name for the kind of controller.
    var category: String
    var elementCount: Int
    /// The buttons it has that Avenkin reads. Empty for a keyboard, whose keys are found by pressing them.
    var elements: [ControllerElement] = []
    /// The controller's own names for its buttons ("Cross Button"), where it gives them.
    var elementNames: [ControllerElement: String] = [:]
}

/// What `ControllerInputService` needs from the hardware. `ControllerInputSource` in the app, a
/// fake in tests.
@MainActor
protocol ControllerInputProviding: AnyObject {
    var onPress: ((ControllerPress) -> Void)? { get set }
    /// Every connected controller, each time one comes or goes.
    var onControllersChanged: (([ConnectedController]) -> Void)? { get set }
    func start()
}

/// Bluetooth controllers and keyboards through Apple's GameController framework (Plan OF §4): the
/// buttons, the d-pad and the keys. Sticks and triggers are not read. iOS sends input only to the
/// app on screen.
@MainActor
final class ControllerInputSource: ControllerInputProviding {

    var onPress: ((ControllerPress) -> Void)?
    var onControllersChanged: (([ConnectedController]) -> Void)?

    private let clock: () -> TimeInterval
    private var observers: [NSObjectProtocol] = []

    /// - Parameter clock: the one `MediaTriggerService` uses, so a press and a media key can be
    ///   compared (`MediaKeyDeduplicator`).
    init(clock: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate }) {
        self.clock = clock
    }

    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [.GCControllerDidConnect, .GCControllerDidDisconnect,
                                          .GCKeyboardDidConnect, .GCKeyboardDidDisconnect]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                // One that is going away may still be in the framework's list.
                let gone = name == .GCControllerDidDisconnect || name == .GCKeyboardDidDisconnect
                    ? note.object.map { ObjectIdentifier($0 as AnyObject) } : nil
                MainActor.assumeIsolated { self?.refresh(without: gone) }
            }
        }
        refresh(without: nil)
    }

    private func refresh(without gone: ObjectIdentifier?) {
        var connected = GCController.controllers()
            .filter { ObjectIdentifier($0) != gone }
            .map { follow($0) }
        if let keyboard = GCKeyboard.coalesced, ObjectIdentifier(keyboard) != gone,
           let input = keyboard.keyboardInput {
            connected.append(follow(keyboard, input))
        }
        onControllersChanged?(connected)
    }

    private func follow(_ controller: GCController) -> ConnectedController {
        controller.handlerQueue = .main
        let profile = controller.physicalInputProfile
        var elements: [ControllerElement] = []
        var names: [ControllerElement: String] = [:]
        for (element, button) in Self.buttons(of: profile) {
            elements.append(element)
            names[element] = button.localizedName
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                MainActor.assumeIsolated { self?.changed(element, pressed: pressed) }
            }
        }
        return ConnectedController(id: ObjectIdentifier(controller).hashValue, name: controller.vendorName,
                                   category: controller.productCategory, elementCount: profile.elements.count,
                                   elements: elements, elementNames: names)
    }

    private func follow(_ keyboard: GCKeyboard, _ input: GCKeyboardInput) -> ConnectedController {
        keyboard.handlerQueue = .main
        input.keyChangedHandler = { [weak self] _, _, keyCode, pressed in
            let element = ControllerElement.key(keyCode.rawValue)
            MainActor.assumeIsolated { self?.changed(element, pressed: pressed) }
        }
        // No name: a keyboard is often named after its owner.
        return ConnectedController(id: ObjectIdentifier(keyboard).hashValue, isKeyboard: true,
                                   category: keyboard.productCategory, elementCount: input.elements.count)
    }

    private func changed(_ element: ControllerElement, pressed: Bool) {
        onPress?(ControllerPress(element: element, phase: pressed ? .down : .up, at: clock()))
    }

    private static func buttons(of profile: GCPhysicalInputProfile) -> [(ControllerElement, GCControllerButtonInput)] {
        let dpad = profile.dpads[GCInputDirectionPad]
        let known: [(ControllerElement, GCControllerButtonInput?)] = [
            (.buttonA, profile.buttons[GCInputButtonA]),
            (.buttonB, profile.buttons[GCInputButtonB]),
            (.buttonX, profile.buttons[GCInputButtonX]),
            (.buttonY, profile.buttons[GCInputButtonY]),
            (.dpadUp, dpad?.up),
            (.dpadDown, dpad?.down),
            (.dpadLeft, dpad?.left),
            (.dpadRight, dpad?.right),
            (.leftShoulder, profile.buttons[GCInputLeftShoulder]),
            (.rightShoulder, profile.buttons[GCInputRightShoulder]),
            (.menu, profile.buttons[GCInputButtonMenu]),
            (.options, profile.buttons[GCInputButtonOptions]),
        ]
        var found: [(ControllerElement, GCControllerButtonInput)] = []
        for (element, button) in known {
            if let button { found.append((element, button)) }
        }
        return found
    }
}
