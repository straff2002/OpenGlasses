import Foundation

/// Where a gesture comes from (Plan OF §1).
///
/// The longer name is on purpose: Meta's Inputs module has a type by the shorter one, and an app type
/// of that name would shadow it in the flagged build's `MetaInputsSource`.
enum InputBindingSource: String, CaseIterable, Sendable {
    case templeTaps
    case ring
    case controller
    case captureButton
    case band
}

/// A gesture of one source, with a stable persisted form ("controller.press.buttonA").
enum InputGesture: Hashable, Sendable {
    case templeTap(TempleGesture)
    case ring(RingClenchClassifier.Clench)
    case controller(ControllerGesture)
    case captureButton(CaptureButtonGesture)
    case band(LensBandNav)

    var source: InputBindingSource {
        switch self {
        case .templeTap: return .templeTaps
        case .ring: return .ring
        case .controller: return .controller
        case .captureButton: return .captureButton
        case .band: return .band
        }
    }

    /// Stable: it goes in the support report, and a controller's part of it is a settings key.
    var persisted: String { "\(source.rawValue).\(name)" }

    private var name: String {
        switch self {
        case .templeTap(let gesture): return "tap\(gesture.tapCount)"
        case .ring(.single): return "clench"
        case .ring(.double): return "doubleClench"
        case .controller(let gesture): return gesture.persisted
        case .captureButton(.shortPress): return "short"
        case .captureButton(.doublePress): return "double"
        case .band(let nav): return nav.rawValue
        }
    }

    /// Every gesture whose list is fixed: all but the controller's, which depend on the pad.
    static let fixed: [InputGesture] = [
        .templeTap(.one), .templeTap(.two), .templeTap(.three),
        .ring(.single), .ring(.double),
        .captureButton(.shortPress), .captureButton(.doublePress),
        .band(.left), .band(.right),
    ]

    /// Nil for anything unknown, such as a gesture from a newer build.
    init?(persisted: String) {
        let prefix = InputBindingSource.controller.rawValue + "."
        if persisted.hasPrefix(prefix) {
            guard let gesture = ControllerGesture(persisted: String(persisted.dropFirst(prefix.count))) else {
                return nil
            }
            self = .controller(gesture)
            return
        }
        guard let gesture = Self.fixed.first(where: { $0.persisted == persisted }) else { return nil }
        self = gesture
    }
}

/// Something open that has pages to turn.
enum InputPagingSurface: String, CaseIterable, Sendable {
    case answerCard
    case lensPage
    case teleprompter
}

/// What the arrows do to an open surface.
enum InputPageCommand: String, CaseIterable, Sendable {
    case previous, next
    case scrollUp, scrollDown

    var isScroll: Bool { self == .scrollUp || self == .scrollDown }
}

/// What has the arrows right now (Plan OF §3).
enum InputContext: Equatable, Sendable {
    case anywhere
    /// `scrolls`: the surface also takes up and down.
    case paging(InputPagingSurface, scrolls: Bool)
}

/// The surfaces that are open, each holding a claim on the arrows until it closes. The newest claim
/// wins, and releasing it gives them back to the one before. Pure.
struct InputContextClaims: Equatable, Sendable {

    /// Returned by `claim`, given back to `release`. Never reused, so a surface that closes late
    /// can't release its successor's claim.
    struct Claim: Hashable, Sendable {
        fileprivate let number: Int
    }

    private struct Entry: Equatable, Sendable {
        let claim: Claim
        let context: InputContext
    }

    private var entries: [Entry] = []
    private var issued = 0

    var current: InputContext { entries.last?.context ?? .anywhere }

    mutating func claim(_ surface: InputPagingSurface, scrolls: Bool = false) -> Claim {
        issued += 1
        let claim = Claim(number: issued)
        entries.append(Entry(claim: claim, context: .paging(surface, scrolls: scrolls)))
        return claim
    }

    /// Releasing twice, or out of order, is harmless.
    mutating func release(_ claim: Claim) {
        entries.removeAll { $0.claim == claim }
    }
}

/// What a gesture is bound to in a context.
enum InputBinding: Equatable, Sendable {
    case action(TempleAction)
    /// For the open surface. Not a `TempleAction`: next and previous page there mean the answer
    /// card's alone, and nothing in that list scrolls.
    case page(InputPageCommand, InputPagingSurface)
}

/// The wearer's controller assignments over the defaults.
struct ControllerBindings: Equatable, Sendable {

    /// Plan OF §4 (decision 5). The arrows do nothing here: they turn pages while something has them.
    static let defaults: [ControllerGesture: TempleAction] = [
        .press(.buttonA): .startTalking,
        .press(.space): .startTalking,
        .press(.returnKey): .startTalking,
        .hold(.buttonA): .talkAboutView,
        .press(.buttonB): .hangUp,
        .press(.buttonX): .mute,
        .press(.buttonY): .saveReplay,
        .press(.menu): .today,
    ]

    /// Only what the wearer chose, `.nothing` included.
    var chosen: [ControllerGesture: TempleAction] = [:]

    /// A hold nobody has given an action does what the press does. So a button held a moment too
    /// long still works, and a camera action given to a button is taken by holding that button.
    func action(for gesture: ControllerGesture) -> TempleAction {
        if let action = chosen[gesture] ?? Self.defaults[gesture] { return action }
        return gesture.kind == .hold ? action(for: .press(gesture.element)) : .nothing
    }
}

/// Answers what every gesture does (Plan OF §1). Pure. One view over the stores each source already
/// has; `InputBindingStore` reads and writes them.
struct InputBindingMap: Equatable, Sendable {
    var templeTaps = TempleGestureMap.defaults
    var ring = RingTriggerSetting.recommended
    var controller = ControllerBindings()
    var captureButton = CaptureButtonMap.defaults

    /// The binding in `context`: an open surface's first, then the everyday one.
    ///
    /// The ring has one action for both clenches, and which clench it needs is the engine's rule;
    /// switched off, it does nothing. The band only ever turns the page view's pages. Its flagged
    /// handling (`LensBandNavMap`) is unchanged, and this is what the screen lists.
    func binding(for gesture: InputGesture, in context: InputContext = .anywhere) -> InputBinding {
        switch gesture {
        case .templeTap(let gesture):
            return .action(templeTaps.action(for: gesture))
        case .ring:
            return .action(ring.enabled ? ring.action : .nothing)
        case .captureButton(let gesture):
            return .action(captureButton.action(for: gesture))
        case .controller(let gesture):
            if case .paging(let surface, scrolls: let scrolls) = context, let command = gesture.element.pageCommand,
               scrolls || !command.isScroll {
                return .page(command, surface)
            }
            return .action(controller.action(for: gesture))
        case .band(let nav):
            guard case .paging(.lensPage, scrolls: _) = context else { return .action(.nothing) }
            return .page(nav == .left ? .previous : .next, .lensPage)
        }
    }

    /// Whether pressing or holding a controller element would do anything in `context`.
    func binds(_ element: ControllerElement, in context: InputContext = .anywhere) -> Bool {
        ControllerGesture.Kind.allCases.contains { kind in
            binding(for: .controller(ControllerGesture(kind: kind, element: element)), in: context)
                != .action(.nothing)
        }
    }
}

/// Reads and writes the map through each source's own settings (Plan OF §1). Nothing is migrated:
/// temple taps, the ring and the capture button keep the keys they have, and only the controller
/// gets a new one, holding the wearer's choices alone so that a changed default reaches everyone
/// who never chose.
struct InputBindingStore {
    static let controllerKey = "controllerInput.bindings"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> InputBindingMap {
        InputBindingMap(templeTaps: TempleGestureMapStore(defaults: defaults).load(),
                        ring: RingTriggerSetting.load(from: defaults),
                        controller: ControllerBindings(chosen: loadController()),
                        captureButton: CaptureButtonMapStore(defaults: defaults).load())
    }

    /// Writes that gesture's assignment and touches no other. Either clench sets the ring's one
    /// action. False for the band, which can't be assigned.
    @discardableResult
    func assign(_ action: TempleAction, to gesture: InputGesture) -> Bool {
        switch gesture {
        case .templeTap(let gesture):
            defaults.set(action.rawValue, forKey: TempleGestureMapStore.key(for: gesture))
        case .ring:
            defaults.set(action.rawValue, forKey: RingTriggerSetting.actionKey)
        case .captureButton(let gesture):
            defaults.set(action.rawValue, forKey: CaptureButtonMapStore.key(for: gesture))
        case .controller(let gesture):
            // The raw entries, so one this build can't read is kept for the build that can.
            var entries = controllerEntries
            entries[gesture.persisted] = action.rawValue
            defaults.set(entries, forKey: Self.controllerKey)
        case .band:
            return false
        }
        return true
    }

    /// Back to the defaults for every controller button.
    func resetController() {
        defaults.removeObject(forKey: Self.controllerKey)
    }

    private var controllerEntries: [String: Any] {
        defaults.dictionary(forKey: Self.controllerKey) ?? [:]
    }

    /// An unknown gesture is left out. An unknown action reads as `.nothing`, never as the default
    /// or some other action.
    private func loadController() -> [ControllerGesture: TempleAction] {
        var chosen: [ControllerGesture: TempleAction] = [:]
        for (key, value) in controllerEntries {
            guard let gesture = ControllerGesture(persisted: key) else { continue }
            chosen[gesture] = (value as? String).map(TempleAction.init(rawValue:)) ?? .nothing
        }
        return chosen
    }
}
