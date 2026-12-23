import XCTest
@testable import OpenGlasses

/// Plan OF P1 — a controller's buttons from the press to the effect, through fakes for the hardware,
/// the app and the clock. The decoder, map and engine have their own tests; these are about what
/// the service does with their answers. Fresh instances and a throwaway defaults suite throughout.
@MainActor
final class ControllerInputServiceTests: XCTestCase {

    private final class FakeSource: ControllerInputProviding {
        var onPress: ((ControllerPress) -> Void)?
        var onControllersChanged: (([ConnectedController]) -> Void)?
        func start() {}
    }

    private final class FakeApp: TempleActionPerforming {
        var context = TempleContext(activity: .standby, glassesCameraReady: true)
        var effects: [TempleEffect] = []
        var earcons: [TempleEarcon] = []
        var lines: [String] = []

        func templeContext() -> TempleContext { context }
        func performTempleEffect(_ effect: TempleEffect) async { effects.append(effect) }
        func playTempleEarcon(_ earcon: TempleEarcon) { earcons.append(earcon) }
        func announceTempleLine(_ line: String) async { lines.append(line) }
    }

    /// Each sleep waits until the test wakes it.
    @MainActor
    private final class ManualSleeper {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func sleep() async { await withCheckedContinuation { waiting.append($0) } }
        func wakeAll() {
            let woken = waiting
            waiting = []
            woken.forEach { $0.resume() }
        }
    }

    private let suite = "ControllerInputServiceTests"
    private var defaults: UserDefaults!
    private var source: FakeSource!
    private var app: FakeApp!
    private var sleeper: ManualSleeper!
    private var service: ControllerInputService!
    private var now: TimeInterval = 1_000
    private var turned: [String] = []
    private var pageTurns = true
    private var typing = false
    private var awake: [Bool] = []
    private var quickActions: [QuickAction] = []

    private static let pad = ConnectedController(id: 1, name: "Invented Pad", category: "Invented Gamepad",
                                                 elementCount: 20, elements: ControllerElement.gamepadElements,
                                                 elementNames: [.buttonA: "Cross Button"])
    private static let keyboard = ConnectedController(id: 2, isKeyboard: true, name: "Somebody's Keyboard",
                                                      category: "Keyboard", elementCount: 100)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        source = FakeSource()
        app = FakeApp()
        sleeper = ManualSleeper()
        service = makeService()
        service.appIsInFront(true)
    }

    override func tearDown() async throws {
        sleeper.wakeAll()
        service = nil
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeService() -> ControllerInputService {
        let sleeper = self.sleeper!
        let service = ControllerInputService(defaults: defaults, clock: { [unowned self] in self.now },
                                             sleep: { _ in await sleeper.sleep() },
                                             quickActions: { [unowned self] in self.quickActions })
        service.performer = app
        service.turnPage = { [unowned self] command, surface in
            self.turned.append("\(command.rawValue).\(surface.rawValue)")
            return self.pageTurns
        }
        service.textEntryActive = { [unowned self] in self.typing }
        service.keepScreenAwake = { [unowned self] in self.awake.append($0) }
        service.start(source)
        return service
    }

    private func down(_ element: ControllerElement) {
        source.onPress?(ControllerPress(element: element, phase: .down, at: now))
    }

    private func up(_ element: ControllerElement) async {
        source.onPress?(ControllerPress(element: element, phase: .up, at: now))
        await service.carryingOut?.value
    }

    /// Down, a tenth of a second, up; then long enough for the next.
    private func press(_ element: ControllerElement) async {
        down(element)
        now += 0.1
        await up(element)
        now += 1
    }

    /// Let every timer started so far fall asleep, move to the threshold and wake them. Earlier
    /// presses leave cancelled ones behind, so one asleep isn't enough to go on.
    private func holdTimerFires() async {
        for _ in 0..<50 { await Task.yield() }
        now += ControllerGestureDecoder.holdThreshold
        sleeper.wakeAll()
        for _ in 0..<20 { await Task.yield() }
        await service.carryingOut?.value
    }

    private var outcomes: [String] { service.ledger.decisions.map(\.outcome) }

    // MARK: - Actions

    func testAPressDoesWhatATempleTapWithThatActionDoes() async {
        await press(.buttonA)
        XCTAssertEqual(app.effects, [.startListening])
        app.context.activity = .speaking
        await press(.buttonA)
        XCTAssertEqual(app.effects, [.startListening, .interruptAndListen], "not held back during a reply")
        XCTAssertEqual(outcomes, ["startListening", "interruptAndListen"])
    }

    func testAHoldActsWhileTheButtonIsStillDownAndItsReleaseDoesNothing() async {
        down(.buttonA)
        await holdTimerFires()
        XCTAssertEqual(app.effects, [.talkAboutView(interrupting: false)])
        await up(.buttonA)
        XCTAssertEqual(app.effects.count, 1)
    }

    func testACameraActionOnAPressIsRefusedAndRunsOnAHold() async {
        InputBindingStore(defaults: defaults).assign(.photoDescribe, to: .controller(.press(.buttonX)))
        await press(.buttonX)
        XCTAssertTrue(app.effects.isEmpty)
        XCTAssertEqual(app.earcons, [.refused])
        XCTAssertEqual(outcomes, ["ignored.needsHold"])

        down(.buttonX)
        await holdTimerFires()
        XCTAssertEqual(app.effects, [.photoDescribe])
    }

    func testAQuickActionThatTakesAPictureNeedsAHoldAndOthersRunOnAPress() async {
        quickActions = [QuickAction(id: "look", label: "Invented", icon: "eye", type: .photoThenPrompt),
                        QuickAction(id: "ask", label: "Invented", icon: "text.bubble", type: .prompt)]
        app.context.quickActionIDs = ["look", "ask"]
        let store = InputBindingStore(defaults: defaults)
        store.assign(.quickAction("look"), to: .controller(.press(.leftShoulder)))
        store.assign(.quickAction("ask"), to: .controller(.press(.rightShoulder)))
        await press(.leftShoulder)
        XCTAssertTrue(app.effects.isEmpty)
        XCTAssertEqual(outcomes, ["ignored.needsHold"])
        await press(.rightShoulder)
        XCTAssertEqual(app.effects, [.quickAction("ask")])

        down(.leftShoulder)
        await holdTimerFires()
        XCTAssertEqual(app.effects, [.quickAction("ask"), .quickAction("look")])
    }

    func testAKeyWithNoActionIsSilentAndLeavesNoTrace() async {
        await press(.key(0x04))
        XCTAssertTrue(app.effects.isEmpty)
        XCTAssertTrue(app.earcons.isEmpty)
        XCTAssertTrue(service.ledger.decisions.isEmpty)
        XCTAssertTrue(service.seenKeys.isEmpty)
    }

    func testNothingActsWhileTheWearerIsTyping() async {
        typing = true
        await press(.returnKey)
        await press(.space)
        XCTAssertTrue(app.effects.isEmpty)
        await press(.buttonA)
        XCTAssertEqual(app.effects, [.startListening], "a gamepad's button isn't typing")
    }

    // MARK: - In front

    func testNothingIsReadBehindOtherAppsAndTheFirstPressBackIsFresh() async {
        service.appIsInFront(false)
        await press(.buttonA)
        XCTAssertTrue(app.effects.isEmpty)

        service.appIsInFront(true)
        down(.buttonA)
        service.appIsInFront(false)
        service.appIsInFront(true)
        await up(.buttonA)
        XCTAssertTrue(app.effects.isEmpty, "a press begun before leaving is not finished after")
        now += 1
        await press(.buttonA)
        XCTAssertEqual(app.effects, [.startListening])
    }

    func testAButtonHeldOnAControllerThatDisconnectsDoesNothing() async {
        source.onControllersChanged?([Self.pad])
        down(.buttonA)
        source.onControllersChanged?([])
        await holdTimerFires()
        XCTAssertTrue(app.effects.isEmpty)
    }

    // MARK: - Pages

    func testAnOpenSurfaceTakesTheArrowsAndTheOtherButtonsKeepTheirActions() async {
        await press(.dpadRight)
        XCTAssertTrue(turned.isEmpty, "nothing open, nothing to turn")

        service.surface(.answerCard, isOpen: true)
        await press(.dpadRight)
        await press(.leftArrow)
        await press(.dpadDown)
        XCTAssertEqual(turned, ["next.answerCard", "previous.answerCard"], "an answer card doesn't scroll")
        XCTAssertEqual(app.earcons, [.accepted, .accepted])
        await press(.buttonA)
        XCTAssertEqual(app.effects, [.startListening])

        service.surface(.answerCard, isOpen: false)
        await press(.dpadRight)
        XCTAssertEqual(turned.count, 2)
    }

    func testTheNewestSurfaceHasTheArrowsAndGivesThemBack() async {
        service.surface(.answerCard, isOpen: true)
        service.surface(.lensPage, isOpen: true, scrolls: true)
        service.surface(.lensPage, isOpen: true, scrolls: true)
        await press(.dpadDown)
        service.surface(.lensPage, isOpen: false)
        await press(.dpadRight)
        XCTAssertEqual(turned, ["scrollDown.lensPage", "next.answerCard"])
    }

    func testAPageWithNowhereToGoIsRefusedAndTheTeleprompterMakesNoSound() async {
        pageTurns = false
        service.surface(.lensPage, isOpen: true, scrolls: true)
        await press(.dpadRight)
        XCTAssertEqual(app.earcons, [.refused])
        XCTAssertEqual(outcomes, ["noPage.next.lensPage"])

        app.earcons = []
        pageTurns = true
        service.surface(.teleprompter, isOpen: true, scrolls: true)
        await press(.dpadRight)
        XCTAssertEqual(turned.last, "next.teleprompter")
        XCTAssertTrue(app.earcons.isEmpty)
    }

    // MARK: - A press that is also a media key

    func testOnePressOnBothPathsActsOnce() async {
        down(.buttonA)
        XCTAssertFalse(service.admitMediaCommand(at: now + 0.05), "the button is acting")
        now += 0.1
        await up(.buttonA)
        XCTAssertEqual(app.effects.count, 1)
        now += 1
        XCTAssertTrue(service.admitMediaCommand(at: now), "a tap on its own")
        now += 0.05
        await press(.buttonA)
        XCTAssertEqual(app.effects.count, 1, "the media key got there first")
        XCTAssertEqual(outcomes.last, "ignored.mediaKeyActed")
    }

    func testAButtonWithNoActionLeavesItsMediaKeyAlone() {
        down(.rightShoulder)
        XCTAssertTrue(service.admitMediaCommand(at: now + 0.05))
    }

    // MARK: - Test mode

    func testTestModeNamesTheButtonAndRunsNothing() async {
        source.onControllersChanged?([Self.pad, Self.keyboard])
        service.testMode = true
        await press(.buttonA)
        XCTAssertTrue(app.effects.isEmpty)
        XCTAssertEqual(service.lastDetection, .init(gesture: .press(.buttonA), binding: .action(.startTalking)))
        XCTAssertEqual(app.lines, ["Cross Button. Assigned to Start talking."])

        await press(.key(0x05))
        XCTAssertEqual(app.lines.last, "Key B. Not assigned.")
        XCTAssertEqual(service.seenKeys, [.key(0x05)], "so the screen can offer it")

        service.surface(.answerCard, isOpen: true)
        await press(.dpadRight)
        XCTAssertTrue(turned.isEmpty)
        XCTAssertEqual(app.lines.last, "Right on the direction pad. Assigned to Next page.")
        XCTAssertTrue(service.ledger.decisions.isEmpty)
    }

    // MARK: - The screen

    func testTheScreenStaysOnOnlyWithTheSwitchAControllerAndTheAppInFront() {
        source.onControllersChanged?([Self.pad])
        XCTAssertTrue(awake.isEmpty, "off until asked")
        service.keepScreenOn = true
        XCTAssertEqual(awake, [true])
        service.appIsInFront(false)
        XCTAssertEqual(awake, [true, false])
        service.appIsInFront(true)
        source.onControllersChanged?([])
        XCTAssertEqual(awake, [true, false, true, false])
        XCTAssertTrue(makeService().keepScreenOn, "remembered")
    }

    // MARK: - The report

    func testTheReportNamesControllersChangesAndTheLastTenPresses() async throws {
        source.onControllersChanged?([Self.pad, Self.keyboard])
        InputBindingStore(defaults: defaults).assign(.quickAction("invented-id"), to: .controller(.press(.buttonY)))
        for _ in 0..<12 { await press(.buttonA) }
        let lines = service.reportLines
        XCTAssertEqual(lines[0], "Controllers: 2 connected · keep screen on off")
        XCTAssertEqual(lines[1], "  Invented Pad, category Invented Gamepad, 20 elements")
        XCTAssertEqual(lines[2], "  keyboard, category Keyboard, 100 elements")
        XCTAssertEqual(lines[3], "Controller buttons: changed press.buttonY quickAction")
        XCTAssertEqual(lines[4].components(separatedBy: "press.buttonA → startListening").count - 1, 10)
        XCTAssertFalse(lines.joined().contains("Somebody"), "a keyboard can be named after its owner")
        XCTAssertFalse(lines.joined().contains("invented-id"))
    }

    func testAReportWithNoControllerIsTwoLines() {
        XCTAssertEqual(service.reportLines,
                       ["Controllers: none connected · keep screen on off", "Controller buttons: all default"])
    }
}

/// Plan OF §7 — what the screen calls each button, the rule each row states and which rows there are.
final class InputGestureCopyTests: XCTestCase {

    func testEveryButtonHasANameOfItsOwn() {
        let elements = ControllerElement.gamepadElements + (0x04...0x65).map(ControllerElement.key)
        let names = elements.map { InputGestureCopy.name(of: $0) }
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(InputGestureCopy.name(of: .key(0x1D)), "Key Z")
        XCTAssertEqual(InputGestureCopy.name(of: .key(0x27)), "Key 0")
        XCTAssertEqual(InputGestureCopy.name(of: .key(0x3A)), "Key 58")
        XCTAssertEqual(InputGestureCopy.name(of: .buttonB, names: [.buttonB: "Circle Button"]), "Circle Button")
        XCTAssertEqual(InputGestureCopy.name(of: .hold(.buttonA)), "Hold: A button")
    }

    func testRules() throws {
        let saved = [QuickAction(id: "look", label: "Invented", icon: "eye", type: .photo),
                     QuickAction(id: "ask", label: "Invented", icon: "text.bubble", type: .prompt)]
        var bindings = ControllerBindings()
        XCTAssertNil(InputGestureCopy.rule(for: .press(.buttonA), in: bindings, quickActions: saved))
        XCTAssertNil(InputGestureCopy.rule(for: .hold(.buttonA), in: bindings, quickActions: saved), "it has an action of its own")
        XCTAssertNotNil(InputGestureCopy.rule(for: .hold(.buttonB), in: bindings, quickActions: saved), "it follows the press")
        XCTAssertNil(InputGestureCopy.rule(for: .hold(.options), in: bindings, quickActions: saved), "nothing to follow")
        XCTAssertTrue(try XCTUnwrap(InputGestureCopy.rule(for: .press(.dpadLeft), in: bindings, quickActions: saved)).contains("page"))
        bindings.chosen = [.press(.buttonB): .toggleRecording, .hold(.buttonB): .nothing]
        XCTAssertTrue(try XCTUnwrap(InputGestureCopy.rule(for: .press(.buttonB), in: bindings, quickActions: saved)).contains("hold"))
        XCTAssertNil(InputGestureCopy.rule(for: .hold(.buttonB), in: bindings, quickActions: saved), "chosen")
        bindings.chosen = [.press(.leftShoulder): .quickAction("look"), .press(.rightShoulder): .quickAction("ask")]
        XCTAssertTrue(try XCTUnwrap(InputGestureCopy.rule(for: .press(.leftShoulder), in: bindings, quickActions: saved))
            .contains("hold"))
        XCTAssertNil(InputGestureCopy.rule(for: .press(.rightShoulder), in: bindings, quickActions: saved))

        let rules = [RingTriggerSetting(enabled: false, action: .startTalking),
                     RingTriggerSetting(enabled: true, action: .photoDescribe),
                     RingTriggerSetting(enabled: true, action: .startTalking)]
            .map { InputGestureCopy.ringRule($0, quickActions: saved) }
        XCTAssertEqual(Set(rules).count, 3)
        XCTAssertEqual(InputGestureCopy.ringRule(RingTriggerSetting(enabled: true, action: .quickAction("look")),
                                                 quickActions: saved), rules[1])
        XCTAssertNotEqual(InputGestureCopy.bandAction(.left), InputGestureCopy.bandAction(.right))
    }

    func testTheMetaRowsAreListedOnlyForMetaGlasses() {
        for family in GlassesFamily.allCases {
            XCTAssertEqual(InputGestureCopy.listsMetaRows(family: family, captureButtonRuns: true, bandSwipesRun: true),
                           family == .meta, family.rawValue)
        }
        XCTAssertTrue(InputGestureCopy.listsMetaRows(family: .meta, captureButtonRuns: false, bandSwipesRun: true))
        XCTAssertFalse(InputGestureCopy.listsMetaRows(family: .meta, captureButtonRuns: false, bandSwipesRun: false))
    }

    func testTheRowsAreWhatIsConnectedThenWhatTheWearerChose() {
        func rows(_ controllers: [ConnectedController], seen: [ControllerElement] = [],
                  chosen: [ControllerGesture: TempleAction] = [:]) -> [ControllerElement] {
            InputGestureCopy.elements(controllers: controllers, seenKeys: seen,
                                      bindings: ControllerBindings(chosen: chosen))
        }
        let pad = ConnectedController(id: 1, category: "Invented", elementCount: 2, elements: [.menu, .buttonA])
        let keyboard = ConnectedController(id: 2, isKeyboard: true, category: "Keyboard", elementCount: 100)
        XCTAssertEqual(rows([]), [])
        XCTAssertEqual(rows([pad]), [.buttonA, .menu])
        XCTAssertEqual(rows([keyboard], seen: [.key(0x04), .space]), [.key(0x04), .returnKey, .space])
        XCTAssertEqual(rows([], chosen: [.hold(.buttonX): .mute, .press(.buttonX): .hangUp]), [.buttonX],
                       "one row a button, and changeable with the controller away")
    }
}

/// The pieces around the service: the typing guard, the screen holds and the media path's gate.
@MainActor
final class ControllerInputEdgesTests: XCTestCase {

    func testAFieldThatHasJustClosedStillCountsAsTyping() {
        var now: TimeInterval = 100
        var field = true
        let monitor = TextEntryMonitor(clock: { now }, fieldHasKeyboard: { field })
        XCTAssertTrue(monitor.isActive)
        field = false
        XCTAssertFalse(monitor.isActive)
        NotificationCenter.default.post(name: UITextField.textDidEndEditingNotification, object: nil)
        XCTAssertTrue(monitor.isActive, "the Return that closed it may still be on its way")
        now += TextEntryMonitor.grace
        XCTAssertFalse(monitor.isActive)
    }

    func testTheScreenLocksAgainOnlyWhenTheLastHoldGoes() {
        var applied: [Bool] = []
        let holds = ScreenAwakeHolds { applied.append($0) }
        holds.set(.captions, awake: false)
        XCTAssertTrue(applied.isEmpty, "a release with no hold changes nothing")
        holds.set(.controller, awake: true)
        holds.set(.captions, awake: true)
        holds.set(.controller, awake: false)
        XCTAssertEqual(applied.last, true)
        holds.set(.captions, awake: false)
        XCTAssertEqual(applied.last, false)
    }

    /// One place decides whether the screen may lock, or two features undo each other.
    func testOnlyTheHoldsSetTheIdleTimer() {
        let setters = SourceTree.appSources(under: "").filter { $0.text.contains("isIdleTimerDisabled =") }
        XCTAssertEqual(setters.map(\.name), ["ScreenAwakeHolds.swift"])
    }
}
