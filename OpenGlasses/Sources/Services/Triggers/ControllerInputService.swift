import Combine
import Foundation

/// A Bluetooth controller's buttons, from the hardware to something happening (Plan OF §4).
///
/// Every decision is made by the pure pieces: `ControllerGestureDecoder` (press or hold),
/// `MediaKeyDeduplicator` (one press, two paths), `InputBindingMap` (what it is bound to, with an
/// open answer, page or teleprompter first), `InputTriggerEngine` (the rules) and
/// `TempleActionResolver` (what the action means now). This holds their state, runs the hold timer
/// and carries the result out as a temple tap would be.
///
/// Nothing is read while the app is not in front, and nothing carries over: the first press after
/// it comes back is a fresh one.
@MainActor
final class ControllerInputService: ObservableObject {

    static let keepScreenOnKey = "controllerInput.keepScreenOn"

    /// A button as test mode heard it.
    struct Detection: Equatable {
        var gesture: ControllerGesture
        var binding: InputBinding
    }

    @Published private(set) var controllers: [ConnectedController] = []
    /// Name each button instead of acting on it. Transient: the settings screen switches it on, and
    /// off when it closes.
    @Published var testMode = false
    @Published private(set) var lastDetection: Detection?
    /// Keys pressed in test mode since launch, so the screen can offer them. A keyboard has too many
    /// to list. In memory only.
    @Published private(set) var seenKeys: [ControllerElement] = []
    /// Plan OF decision 2: off until the wearer asks.
    @Published var keepScreenOn: Bool {
        didSet {
            defaults.set(keepScreenOn, forKey: Self.keepScreenOnKey)
            refreshScreenHold()
        }
    }

    weak var performer: TempleActionPerforming?
    /// Turn the open surface's page. False when there was nowhere to go.
    var turnPage: (InputPageCommand, InputPagingSurface) -> Bool = { _, _ in false }
    /// The wearer did something: whatever counts idle time starts again.
    var noteInteraction: () -> Void = {}
    /// Whether a text field has the keyboard.
    var textEntryActive: () -> Bool = { false }
    var keepScreenAwake: (Bool) -> Void = { _ in }
    /// The subscriptions behind the paging claims and the app's comings and goings.
    var watches: Set<AnyCancellable> = []

    let ledger = ControllerInputLedger()

    private let defaults: UserDefaults
    private let clock: () -> TimeInterval
    private let sleep: (TimeInterval) async -> Void
    private let quickActions: () -> [QuickAction]
    private var source: ControllerInputProviding?
    private var decoder = ControllerGestureDecoder()
    private var deduplicator = MediaKeyDeduplicator()
    private var engine = InputTriggerEngine(policy: .controller)
    private var claims = InputContextClaims()
    private var open: [InputPagingSurface: InputContextClaims.Claim] = [:]
    private var holdTimer: Task<Void, Never>?
    private var inFront = false
    private var holdingScreen = false
    /// The last action under way, for tests to wait on.
    private(set) var carryingOut: Task<Void, Never>?

    /// - Parameters:
    ///   - clock: seconds, the one the source and `MediaTriggerService` use.
    ///   - sleep: the wait behind a hold (a test drives it).
    ///   - quickActions: the wearer's Quick Actions; one that takes a picture needs a hold.
    init(defaults: UserDefaults = .standard,
         clock: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
         sleep: @escaping (TimeInterval) async -> Void = { seconds in
             try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
         },
         quickActions: @escaping () -> [QuickAction] = { Config.quickActions }) {
        self.defaults = defaults
        self.clock = clock
        self.sleep = sleep
        self.quickActions = quickActions
        keepScreenOn = defaults.bool(forKey: Self.keepScreenOnKey)
    }

    // MARK: - What it is told

    func start(_ source: ControllerInputProviding) {
        guard self.source == nil else { return }
        self.source = source
        source.onPress = { [weak self] press in self?.handle(press) }
        source.onControllersChanged = { [weak self] controllers in self?.controllersChanged(controllers) }
        source.start()
    }

    /// The app came to the front or left it.
    func appIsInFront(_ inFront: Bool) {
        guard inFront != self.inFront else { return }
        self.inFront = inFront
        forgetPresses()
        refreshScreenHold()
    }

    /// Something with pages opened or closed (Plan OF §3). The newest open one has the arrows.
    func surface(_ surface: InputPagingSurface, isOpen: Bool, scrolls: Bool = false) {
        if isOpen {
            guard open[surface] == nil else { return }
            open[surface] = claims.claim(surface, scrolls: scrolls)
        } else if let claim = open.removeValue(forKey: surface) {
            claims.release(claim)
        }
    }

    var context: InputContext { claims.current }

    /// A media key decoded to a tap. False when the same press has just come from a controller.
    func admitMediaCommand(at now: TimeInterval) -> Bool {
        deduplicator.admitMedia(at: now)
    }

    private func controllersChanged(_ connected: [ConnectedController]) {
        guard connected != controllers else { return }
        let before = controllers.count
        controllers = connected
        // A button held on the one that left will never come up.
        forgetPresses()
        refreshScreenHold()
        if connected.count != before {
            PrivacyLog.device(.controller, connected.count > before ? .connected : .disconnected,
                              count: connected.count)
        }
    }

    // MARK: - A press

    func handle(_ press: ControllerPress) {
        guard inFront else { return }
        let typing = press.element.isKeyboardKey && textEntryActive()
        if press.phase == .down, !typing {
            if testMode { noteSeen(press.element) }
            if testMode || InputBindingStore(defaults: defaults).load().binds(press.element, in: context),
               !deduplicator.admitPress(at: press.at), !testMode {
                ledger.note(ControllerGesture.press(press.element), "ignored.mediaKeyActed")
                return
            }
        }
        if let event = decoder.handle(press, textEntryActive: typing) { act(on: event) }
        armHoldTimer()
    }

    /// Wakes at the threshold of the button pressed first, so a hold acts while it is still down.
    private func armHoldTimer() {
        holdTimer?.cancel()
        holdTimer = nil
        guard let deadline = decoder.nextHoldDeadline else { return }
        let sleep = self.sleep, wait = deadline - clock()
        holdTimer = Task { [weak self] in
            await sleep(wait)
            guard !Task.isCancelled, let self else { return }
            // The clock can read a hair before the deadline it slept to.
            for event in self.decoder.advance(to: max(self.clock(), deadline), textEntryActive: self.textEntryActive()) {
                self.act(on: event)
            }
            self.armHoldTimer()
        }
    }

    private func act(on event: ControllerGestureDecoder.Event) {
        guard let performer else { return }
        let gesture = event.gesture
        let binding = InputBindingStore(defaults: defaults).load().binding(for: .controller(gesture), in: context)

        if testMode {
            lastDetection = Detection(gesture: gesture, binding: binding)
            performer.playTempleEarcon(.accepted)
            let line = InputGestureCopy.testLine(gesture, binding: binding, names: elementNames)
            carryingOut = Task { await performer.announceTempleLine(line) }
            return
        }

        switch binding {
        case .page(let command, let surface):
            noteInteraction()
            let turned = turnPage(command, surface)
            // The teleprompter is read aloud to people: no tone while it moves.
            if surface != .teleprompter { performer.playTempleEarcon(turned ? .accepted : .refused) }
            record(gesture, "\(turned ? "page" : "noPage").\(command.rawValue).\(surface.rawValue)")
        case .action(let action):
            switch engine.handle(action, deliberate: gesture.kind == .hold, at: event.pressedAt,
                                 activity: performer.templeContext().activity, quickActions: quickActions()) {
            case .ignored(.unassigned):
                // Most keys of a keyboard: not logged or kept, so what is typed never is either.
                return
            case .ignored(let reason):
                performer.playTempleEarcon(.refused)
                record(gesture, "ignored.\(reason.rawValue)")
            case .fire(let action):
                noteInteraction()
                let outcome = TempleActionResolver.resolve(action: action, context: performer.templeContext())
                record(gesture, TempleGestureDispatcher.logToken(outcome))
                carryingOut = Task { await TempleGestureDispatcher.carryOut(outcome, with: performer) }
            }
        }
    }

    private func record(_ gesture: ControllerGesture, _ outcome: String) {
        ledger.note(gesture, outcome)
        PrivacyLog.device(.controller, .commandHandled, state: PrivacyToken(outcome),
                          command: PrivacyToken(gesture.persisted))
    }

    private func noteSeen(_ element: ControllerElement) {
        guard element.isKeyboardKey, !seenKeys.contains(element) else { return }
        seenKeys.append(element)
    }

    private func forgetPresses() {
        holdTimer?.cancel()
        holdTimer = nil
        decoder.reset()
    }

    private func refreshScreenHold() {
        let wanted = keepScreenOn && inFront && !controllers.isEmpty
        guard wanted != holdingScreen else { return }
        holdingScreen = wanted
        keepScreenAwake(wanted)
    }

    // MARK: - For the screen and the report

    /// The connected controllers' own names for their buttons, the first one's winning.
    var elementNames: [ControllerElement: String] {
        controllers.reduce(into: [:]) { names, controller in
            names.merge(controller.elementNames) { first, _ in first }
        }
    }

    var reportLines: [String] {
        ControllerInputReport.lines(controllers: controllers, keepScreenOn: keepScreenOn,
                                    bindings: InputBindingStore(defaults: defaults).load().controller,
                                    decisions: ledger.decisions)
    }
}

/// The last few things a controller's buttons did, or why they did nothing. In memory only. A key
/// with no action is never here.
@MainActor
final class ControllerInputLedger {

    struct Decision: Equatable {
        var at: Date
        var gesture: ControllerGesture
        /// A fixed token: the effect, the page turned, or the reason nothing happened.
        var outcome: String
    }

    static let kept = 10

    private(set) var decisions: [Decision] = []
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    func note(_ gesture: ControllerGesture, _ outcome: String) {
        decisions.append(Decision(at: now(), gesture: gesture, outcome: outcome))
        if decisions.count > Self.kept { decisions.removeFirst(decisions.count - Self.kept) }
    }
}

/// The support report's lines about controllers (Plan OF §7). Never a device identifier, and never
/// a keyboard's name, which is often its owner's.
enum ControllerInputReport {

    static func lines(controllers: [ConnectedController], keepScreenOn: Bool, bindings: ControllerBindings,
                      decisions: [ControllerInputLedger.Decision], timeZone: TimeZone? = nil) -> [String] {
        var lines = ["Controllers: \(controllers.isEmpty ? "none" : String(controllers.count)) connected"
            + " · keep screen on \(keepScreenOn ? "on" : "off")"]
        lines += controllers.map { controller in
            let name = controller.isKeyboard ? "keyboard" : controller.name ?? "unnamed"
            return "  \(name), category \(controller.category), \(controller.elementCount) elements"
        }
        // The default ones are in the plan; what the wearer changed is what a report needs.
        let changed = bindings.chosen
            .map { "\($0.key.persisted) \($0.value.reportToken)" }
            .sorted()
        lines.append("Controller buttons: " + (changed.isEmpty ? "all default" : "changed " + changed.joined(separator: ", ")))
        guard !decisions.isEmpty else { return lines }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        if let timeZone { clock.timeZone = timeZone }
        clock.dateFormat = "HH:mm:ss"
        lines.append("Controller presses: " + decisions.map {
            "\(clock.string(from: $0.at)) \($0.gesture.persisted) → \($0.outcome)"
        }.joined(separator: ", "))
        return lines
    }
}
