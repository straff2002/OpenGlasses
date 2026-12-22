import Foundation

// Plan OF §4: a small Bluetooth controller's buttons, as gestures. Pure: nothing here imports
// GameController. The source that reads the hardware (P1) turns its elements into these.

/// A button by its role, not its device, so one set of bindings fits any pad. A pad in keyboard
/// mode sends keys, held by their USB HID usage (what `GCKeyCode` carries).
enum ControllerElement: Hashable, Sendable {
    case buttonA, buttonB, buttonX, buttonY
    case dpadUp, dpadDown, dpadLeft, dpadRight
    case leftShoulder, rightShoulder
    case menu, options
    case key(Int)

    static let returnKey = ControllerElement.key(0x28)
    static let space = ControllerElement.key(0x2C)
    static let pageUp = ControllerElement.key(0x4B)
    static let pageDown = ControllerElement.key(0x4E)
    static let rightArrow = ControllerElement.key(0x4F)
    static let leftArrow = ControllerElement.key(0x50)
    static let downArrow = ControllerElement.key(0x51)
    static let upArrow = ControllerElement.key(0x52)

    /// Every element that is a gamepad's own.
    static let gamepadElements: [ControllerElement] = [
        .buttonA, .buttonB, .buttonX, .buttonY, .dpadUp, .dpadDown, .dpadLeft, .dpadRight,
        .leftShoulder, .rightShoulder, .menu, .options,
    ]

    private static let keyPrefix = "key."

    /// Persisted form. Stable: never rename a case's value.
    var persisted: String {
        switch self {
        case .buttonA: return "buttonA"
        case .buttonB: return "buttonB"
        case .buttonX: return "buttonX"
        case .buttonY: return "buttonY"
        case .dpadUp: return "dpadUp"
        case .dpadDown: return "dpadDown"
        case .dpadLeft: return "dpadLeft"
        case .dpadRight: return "dpadRight"
        case .leftShoulder: return "leftShoulder"
        case .rightShoulder: return "rightShoulder"
        case .menu: return "menu"
        case .options: return "options"
        case .key(let code): return Self.keyPrefix + String(code)
        }
    }

    init?(persisted: String) {
        if persisted.hasPrefix(Self.keyPrefix) {
            guard let code = Int(persisted.dropFirst(Self.keyPrefix.count)), code >= 0 else { return nil }
            self = .key(code)
            return
        }
        guard let element = Self.gamepadElements.first(where: { $0.persisted == persisted }) else { return nil }
        self = element
    }

    var isKeyboardKey: Bool {
        if case .key = self { return true }
        return false
    }

    /// What the element does while something with pages is open.
    var pageCommand: InputPageCommand? {
        switch self {
        case .dpadLeft, .leftArrow, .pageUp: return .previous
        case .dpadRight, .rightArrow, .pageDown: return .next
        case .dpadUp, .upArrow: return .scrollUp
        case .dpadDown, .downArrow: return .scrollDown
        default: return nil
        }
    }
}

/// A press or a hold of one element.
struct ControllerGesture: Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case press
        case hold
    }

    var kind: Kind
    var element: ControllerElement

    static func press(_ element: ControllerElement) -> ControllerGesture { .init(kind: .press, element: element) }
    static func hold(_ element: ControllerElement) -> ControllerGesture { .init(kind: .hold, element: element) }

    /// "press.buttonA", "hold.key.44". Stable.
    var persisted: String { "\(kind.rawValue).\(element.persisted)" }

    init(kind: Kind, element: ControllerElement) {
        self.kind = kind
        self.element = element
    }

    init?(persisted: String) {
        let parts = persisted.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, let kind = Kind(rawValue: parts[0]),
              let element = ControllerElement(persisted: parts[1]) else { return nil }
        self.init(kind: kind, element: element)
    }
}

/// One raw change of a button, as the hardware reports it.
struct ControllerPress: Equatable, Sendable {
    enum Phase: Equatable, Sendable { case down, up }

    var element: ControllerElement
    var phase: Phase
    /// Seconds, on the caller's clock.
    var at: TimeInterval
}

/// Turns raw button changes into presses and holds (Plan OF §4). Pure: the caller owns the timer,
/// waking at `nextHoldDeadline` to call `advance(to:)`.
///
/// A press is a release before `holdThreshold`. A hold fires at the threshold, while the button is
/// still down, and its release then does nothing. Each element is followed on its own, so one held
/// button doesn't swallow another.
///
/// **A keyboard key is not read while a text field has the keyboard**: neither the press nor a
/// hold already under way, so a pad in keyboard mode never acts while the wearer is typing. A key
/// that went down in the field and came up after it closed (return, say) has no press to finish.
struct ControllerGestureDecoder: Equatable, Sendable {

    struct Event: Equatable, Sendable {
        var gesture: ControllerGesture
        /// When the button went down, for `MediaKeyDeduplicator`.
        var pressedAt: TimeInterval
    }

    static let holdThreshold: TimeInterval = 0.5
    /// A second press of the same element this soon after the first is the switch bouncing.
    static let bounceWindow: TimeInterval = 0.15

    private struct Down: Equatable, Sendable {
        var at: TimeInterval
        var holdFired = false
        var deadline: TimeInterval { at + ControllerGestureDecoder.holdThreshold }
    }

    private var down: [ControllerElement: Down] = [:]
    private var lastPress: [ControllerElement: TimeInterval] = [:]

    /// When the next hold is due, if a button is down that hasn't become one yet.
    var nextHoldDeadline: TimeInterval? {
        down.values.filter { !$0.holdFired }.map(\.deadline).min()
    }

    mutating func handle(_ press: ControllerPress, textEntryActive: Bool = false) -> Event? {
        let element = press.element
        if textEntryActive, element.isKeyboardKey {
            down[element] = nil
            return nil
        }
        switch press.phase {
        case .down:
            // Already down: the keyboard repeating the key.
            guard down[element] == nil else { return nil }
            if let last = lastPress[element], press.at >= last, press.at - last < Self.bounceWindow { return nil }
            lastPress[element] = press.at
            down[element] = Down(at: press.at)
            return nil
        case .up:
            guard let started = down.removeValue(forKey: element), !started.holdFired else { return nil }
            // The timer can run late: a release past the threshold is still a hold.
            let kind: ControllerGesture.Kind = press.at >= started.deadline ? .hold : .press
            return Event(gesture: ControllerGesture(kind: kind, element: element), pressedAt: started.at)
        }
    }

    /// The holds due by `now`, the button pressed first coming first.
    mutating func advance(to now: TimeInterval, textEntryActive: Bool = false) -> [Event] {
        if textEntryActive {
            down = down.filter { !$0.key.isKeyboardKey }
        }
        let due = down.filter { !$0.value.holdFired && now >= $0.value.deadline }
        for element in due.keys { down[element]?.holdFired = true }
        return due.sorted { ($0.value.at, $0.key.persisted) < ($1.value.at, $1.key.persisted) }
            .map { Event(gesture: .hold($0.key), pressedAt: $0.value.at) }
    }

    /// The controller went away or the app left the screen: nothing carries over, so the first
    /// press afterwards is read afresh and a release from before does nothing.
    mutating func reset() {
        down = [:]
        lastPress = [:]
    }
}

/// Keeps one press of a pad that also sends a media key from acting twice (Plan OF §4). Pure.
///
/// The controller path wins: a media command within `window` of a controller press is dropped. When
/// the media command got there first it has already acted, so the press that follows it is dropped
/// instead. Both paths must pass times from the same clock.
struct MediaKeyDeduplicator: Equatable, Sendable {

    static let window: TimeInterval = 0.3

    private var lastPress: TimeInterval?
    private var lastMedia: TimeInterval?

    /// A controller button went down. Whether to follow it: false when the same press has just
    /// acted as a media command. Call it only for an element that has something to do
    /// (`InputBindingMap.binds`), or an unassigned button would silence its own media key.
    mutating func admitPress(at now: TimeInterval) -> Bool {
        if Self.isClose(now, to: lastMedia) { return false }
        lastPress = now
        return true
    }

    /// A media command arrived. Whether to act on it.
    mutating func admitMedia(at now: TimeInterval) -> Bool {
        if Self.isClose(now, to: lastPress) { return false }
        lastMedia = now
        return true
    }

    private static func isClose(_ now: TimeInterval, to earlier: TimeInterval?) -> Bool {
        guard let earlier, now >= earlier else { return false }
        return now - earlier < window
    }
}
