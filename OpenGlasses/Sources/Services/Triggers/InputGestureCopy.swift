import Foundation

/// What the Buttons and Gestures screen and its test mode call each button, and the rule each row
/// states (Plan OF §7). Pure.
enum InputGestureCopy {

    // MARK: - Names

    /// The controller's own name for the button where it gives one, else ours.
    static func name(of element: ControllerElement, names: [ControllerElement: String] = [:]) -> String {
        if let own = names[element], !own.isEmpty { return own }
        switch element {
        case .buttonA: return String(localized: "A button")
        case .buttonB: return String(localized: "B button")
        case .buttonX: return String(localized: "X button")
        case .buttonY: return String(localized: "Y button")
        case .dpadUp: return String(localized: "Up on the direction pad")
        case .dpadDown: return String(localized: "Down on the direction pad")
        case .dpadLeft: return String(localized: "Left on the direction pad")
        case .dpadRight: return String(localized: "Right on the direction pad")
        case .leftShoulder: return String(localized: "Left shoulder button")
        case .rightShoulder: return String(localized: "Right shoulder button")
        case .menu: return String(localized: "Menu button")
        case .options: return String(localized: "Options button")
        case .returnKey: return String(localized: "Return key")
        case .space: return String(localized: "Space key")
        case .pageUp: return String(localized: "Page Up key")
        case .pageDown: return String(localized: "Page Down key")
        case .leftArrow: return String(localized: "Left arrow key")
        case .rightArrow: return String(localized: "Right arrow key")
        case .upArrow: return String(localized: "Up arrow key")
        case .downArrow: return String(localized: "Down arrow key")
        case .key(let code):
            if let character = character(forKey: code) { return String(localized: "Key \(character)") }
            return String(localized: "Key \(code)")
        }
    }

    /// Letters and digits by their USB HID usage. The key's place on a US keyboard, which is what a
    /// controller in keyboard mode sends.
    static func character(forKey code: Int) -> String? {
        switch code {
        case 0x04...0x1D: return String(UnicodeScalar(UInt8(65 + code - 0x04)))
        case 0x1E...0x26: return String(code - 0x1E + 1)
        case 0x27: return "0"
        default: return nil
        }
    }

    static func name(of gesture: ControllerGesture, names: [ControllerElement: String] = [:]) -> String {
        let element = name(of: gesture.element, names: names)
        switch gesture.kind {
        case .press: return element
        case .hold: return String(localized: "Hold: \(element)")
        }
    }

    static func name(of binding: InputBinding) -> String {
        switch binding {
        case .action(let action): return action.displayName
        case .page(let command, _):
            switch command {
            case .previous: return String(localized: "Previous page")
            case .next: return String(localized: "Next page")
            case .scrollUp: return String(localized: "Scroll up")
            case .scrollDown: return String(localized: "Scroll down")
            }
        }
    }

    /// What a band swipe does, on the one surface it works on.
    static func bandAction(_ nav: LensBandNav) -> String {
        name(of: InputBindingMap().binding(for: .band(nav), in: .paging(.lensPage, scrolls: true)))
    }

    /// What test mode says for a button: its name, then what it does.
    static func testLine(_ gesture: ControllerGesture, binding: InputBinding,
                         names: [ControllerElement: String] = [:]) -> String {
        let assigned = binding == .action(.nothing)
            ? String(localized: "Not assigned.")
            : String(localized: "Assigned to \(name(of: binding)).")
        return "\(name(of: gesture, names: names)). \(assigned)"
    }

    // MARK: - Rules

    static func rule(for gesture: ControllerGesture, in bindings: ControllerBindings,
                     quickActions: [QuickAction]) -> String? {
        let action = bindings.action(for: gesture)
        switch gesture.kind {
        case .press:
            if InputTriggerPolicy.needsDeliberateGesture(action, quickActions: quickActions) {
                return String(localized: "Needs a hold, because it takes a picture or records. A short press does nothing.")
            }
            if gesture.element.pageCommand != nil {
                return String(localized: "Turns the page while an answer, a manual page or the teleprompter is open.")
            }
            return nil
        case .hold:
            let own = bindings.chosen[gesture] ?? ControllerBindings.defaults[gesture]
            guard own == nil, action != .nothing else { return nil }
            return String(localized: "The same as a press, until you choose something else.")
        }
    }

    static func ringRule(_ setting: RingTriggerSetting, quickActions: [QuickAction]) -> String {
        guard setting.enabled else {
            return String(localized: "Off. Turn on Clench to trigger in Smart Ring to use it.")
        }
        if RingTriggerSetting.needsDoubleClench(setting.action, quickActions: quickActions) {
            return String(localized: "Needs two clenches in quick succession, because it takes a picture or records.")
        }
        return String(localized: "Nothing happens while the assistant is listening or speaking.")
    }

    // MARK: - Which buttons the screen lists

    /// Whether the capture button and Neural Band rows are listed: only for someone whose glasses
    /// are Meta's, and only while one of them runs.
    static func listsMetaRows(family: GlassesFamily, captureButtonRuns: Bool, bandSwipesRun: Bool) -> Bool {
        family.descriptor.usesMetaSDK && (captureButtonRuns || bandSwipesRun)
    }

    /// The buttons of what is connected, then any the wearer has given an action, so a choice can be
    /// changed with the controller away.
    static func elements(controllers: [ConnectedController], seenKeys: [ControllerElement],
                         bindings: ControllerBindings) -> [ControllerElement] {
        var listed: Set<ControllerElement> = Set(bindings.chosen.keys.map(\.element))
        for controller in controllers { listed.formUnion(controller.elements) }
        if controllers.contains(where: \.isKeyboard) {
            listed.formUnion([.space, .returnKey])
            listed.formUnion(seenKeys)
        }
        let gamepad = ControllerElement.gamepadElements.filter(listed.contains)
        let keys = listed.compactMap { element -> Int? in
            if case .key(let code) = element { return code }
            return nil
        }
        return gamepad + keys.sorted().map(ControllerElement.key)
    }
}
