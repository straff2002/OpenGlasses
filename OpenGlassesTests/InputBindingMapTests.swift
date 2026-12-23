import XCTest
@testable import OpenGlasses

/// Plan OF P0 — one map over the stores each input already has, what an open surface takes from it,
/// and the claims that say which surface that is.
final class InputBindingMapTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "InputBindingMapTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func action(_ gesture: ControllerGesture, _ map: InputBindingMap = InputBindingMap()) -> InputBinding {
        map.binding(for: .controller(gesture))
    }

    // MARK: - Defaults

    func testTheControllerDefaults() {
        XCTAssertEqual(action(.press(.buttonA)), .action(.startTalking))
        XCTAssertEqual(action(.press(.space)), .action(.startTalking))
        XCTAssertEqual(action(.press(.returnKey)), .action(.startTalking))
        XCTAssertEqual(action(.press(.buttonB)), .action(.hangUp))
        XCTAssertEqual(action(.hold(.buttonA)), .action(.talkAboutView))
        XCTAssertEqual(action(.press(.buttonX)), .action(.mute))
        XCTAssertEqual(action(.press(.buttonY)), .action(.saveReplay))
        XCTAssertEqual(action(.press(.menu)), .action(.today))
        for arrow in [ControllerElement.dpadLeft, .dpadRight, .leftArrow, .rightArrow, .key(4)] {
            XCTAssertEqual(action(.press(arrow)), .action(.nothing), arrow.persisted)
        }
    }

    func testNoDefaultPressIsACameraAction() {
        for (gesture, action) in ControllerBindings.defaults where gesture.kind == .press {
            XCTAssertFalse(InputTriggerPolicy.needsDeliberateGesture(action, quickActions: []), gesture.persisted)
        }
    }

    func testAHoldWithNoActionOfItsOwnDoesWhatThePressDoes() {
        var map = InputBindingMap()
        XCTAssertEqual(action(.hold(.buttonB), map), .action(.hangUp))
        map.controller.chosen[.press(.buttonX)] = .photoDescribe
        XCTAssertEqual(action(.hold(.buttonX), map), .action(.photoDescribe), "so holding it takes the photo")
        map.controller.chosen[.hold(.buttonX)] = .nothing
        XCTAssertEqual(action(.hold(.buttonX), map), .action(.nothing), "chosen, so it stays nothing")
    }

    // MARK: - While something has pages

    func testAnOpenSurfaceTakesTheArrowsAndNothingElse() {
        let map = InputBindingMap()
        for surface in InputPagingSurface.allCases {
            let context = InputContext.paging(surface, scrolls: false)
            for left in [ControllerElement.dpadLeft, .leftArrow, .pageUp] {
                XCTAssertEqual(map.binding(for: .controller(.press(left)), in: context), .page(.previous, surface))
            }
            for right in [ControllerElement.dpadRight, .rightArrow, .pageDown] {
                XCTAssertEqual(map.binding(for: .controller(.press(right)), in: context), .page(.next, surface))
            }
            XCTAssertEqual(map.binding(for: .controller(.press(.buttonA)), in: context), .action(.startTalking))
            XCTAssertEqual(map.binding(for: .templeTap(.one), in: context), .action(.startTalking))
        }
    }

    func testAnOpenSurfaceWinsOverAnArrowTheWearerAssigned() {
        var map = InputBindingMap()
        map.controller.chosen[.press(.dpadLeft)] = .mute
        XCTAssertEqual(action(.press(.dpadLeft), map), .action(.mute))
        XCTAssertEqual(map.binding(for: .controller(.press(.dpadLeft)), in: .paging(.answerCard, scrolls: false)),
                       .page(.previous, .answerCard))
    }

    func testUpAndDownAreTakenOnlyByASurfaceThatScrolls() {
        var map = InputBindingMap()
        map.controller.chosen[.press(.dpadUp)] = .readDigest
        let up = InputGesture.controller(.press(.dpadUp)), down = InputGesture.controller(.press(.downArrow))
        XCTAssertEqual(map.binding(for: up, in: .paging(.teleprompter, scrolls: true)), .page(.scrollUp, .teleprompter))
        XCTAssertEqual(map.binding(for: down, in: .paging(.teleprompter, scrolls: true)),
                       .page(.scrollDown, .teleprompter))
        XCTAssertEqual(map.binding(for: up, in: .paging(.answerCard, scrolls: false)), .action(.readDigest))
        XCTAssertEqual(map.binding(for: down, in: .paging(.answerCard, scrolls: false)), .action(.nothing))
    }

    func testTheBandOnlyTurnsThePageViewsPages() {
        let map = InputBindingMap()
        let page = InputContext.paging(.lensPage, scrolls: false)
        XCTAssertEqual(map.binding(for: .band(.left), in: page), .page(.previous, .lensPage))
        XCTAssertEqual(map.binding(for: .band(.right), in: page), .page(.next, .lensPage))
        XCTAssertEqual(map.binding(for: .band(.left), in: .paging(.answerCard, scrolls: false)), .action(.nothing))
        XCTAssertEqual(map.binding(for: .band(.left)), .action(.nothing))
    }

    func testAnElementIsBoundOnlyWhereItDoesSomething() {
        let map = InputBindingMap()
        XCTAssertTrue(map.binds(.buttonA))
        XCTAssertFalse(map.binds(.dpadLeft))
        XCTAssertTrue(map.binds(.dpadLeft, in: .paging(.answerCard, scrolls: false)))
        XCTAssertFalse(map.binds(.key(4)))
    }

    // MARK: - Claims

    func testTheNewestClaimWinsAndClosingItGivesTheArrowsBack() {
        var claims = InputContextClaims()
        XCTAssertEqual(claims.current, .anywhere)
        let card = claims.claim(.answerCard)
        let prompter = claims.claim(.teleprompter, scrolls: true)
        XCTAssertEqual(claims.current, .paging(.teleprompter, scrolls: true))
        claims.release(prompter)
        XCTAssertEqual(claims.current, .paging(.answerCard, scrolls: false))
        claims.release(card)
        XCTAssertEqual(claims.current, .anywhere)
    }

    func testAClaimReleasedLateOrTwiceTouchesNoOther() {
        var claims = InputContextClaims()
        let first = claims.claim(.answerCard)
        let second = claims.claim(.answerCard)
        XCTAssertNotEqual(first, second)
        claims.release(first)
        claims.release(first)
        XCTAssertEqual(claims.current, .paging(.answerCard, scrolls: false), "the second card is still open")
        claims.release(second)
        XCTAssertNotEqual(claims.claim(.lensPage), second, "never reused")
    }

    // MARK: - The stores

    func testAnEmptyStoreIsTheDefaults() {
        XCTAssertEqual(InputBindingStore(defaults: defaults).load(), InputBindingMap())
    }

    func testItReadsAndWritesTheKeysEachInputAlreadyHas() {
        defaults.set("mute", forKey: "templeTap.two")
        defaults.set("readDigest", forKey: "ringTriggerAction")
        defaults.set("hangUp", forKey: "captureButton.doublePress")
        let store = InputBindingStore(defaults: defaults)
        XCTAssertEqual(store.load().binding(for: .templeTap(.two)), .action(.mute))
        XCTAssertEqual(store.load().binding(for: .ring(.single)), .action(.readDigest))
        XCTAssertEqual(store.load().binding(for: .captureButton(.doublePress)), .action(.hangUp))

        XCTAssertTrue(store.assign(.today, to: .templeTap(.two)))
        XCTAssertTrue(store.assign(.quickAction("q"), to: .ring(.double)))
        XCTAssertTrue(store.assign(.mute, to: .captureButton(.shortPress)))
        XCTAssertEqual(TempleGestureMapStore(defaults: defaults).load().two, .today)
        XCTAssertEqual(RingTriggerSetting.load(from: defaults).action, .quickAction("q"))
        XCTAssertEqual(CaptureButtonMapStore(defaults: defaults).load().shortPress, .mute)
        XCTAssertNil(defaults.object(forKey: "templeTap.one"), "no other assignment is written")
        XCTAssertNil(defaults.object(forKey: InputBindingStore.controllerKey))
    }

    func testARingSwitchedOffDoesNothingAndKeepsItsAction() {
        defaults.set(false, forKey: "ringTriggerEnabled")
        let map = InputBindingStore(defaults: defaults).load()
        XCTAssertEqual(map.binding(for: .ring(.double)), .action(.nothing))
        XCTAssertEqual(map.ring.action, .startTalking)
    }

    func testControllerChoicesAreKeptAndReset() {
        let store = InputBindingStore(defaults: defaults)
        store.assign(.readDigest, to: .controller(.press(.leftShoulder)))
        store.assign(.nothing, to: .controller(.press(.buttonA)))
        XCTAssertEqual(action(.press(.leftShoulder), store.load()), .action(.readDigest))
        XCTAssertEqual(action(.press(.buttonA), store.load()), .action(.nothing), "a choice, not the default")
        XCTAssertEqual(action(.press(.buttonB), store.load()), .action(.hangUp))
        store.resetController()
        XCTAssertEqual(store.load(), InputBindingMap())
    }

    func testAnUnknownStoredActionIsNothingAndAnUnknownGestureIsLeftAlone() {
        defaults.set(["press.buttonA": "fromANewerBuild", "press.buttonB": 7, "twist.buttonA": "mute"],
                     forKey: InputBindingStore.controllerKey)
        let store = InputBindingStore(defaults: defaults)
        XCTAssertEqual(action(.press(.buttonA), store.load()), .action(.nothing))
        XCTAssertEqual(action(.press(.buttonB), store.load()), .action(.nothing))
        XCTAssertEqual(store.load().controller.chosen.count, 2)
        store.assign(.mute, to: .controller(.press(.buttonX)))
        XCTAssertEqual(defaults.dictionary(forKey: InputBindingStore.controllerKey)?["twist.buttonA"] as? String,
                       "mute", "kept for the build that wrote it")
    }

    func testTheBandCannotBeAssigned() {
        XCTAssertFalse(InputBindingStore(defaults: defaults).assign(.mute, to: .band(.left)))
    }

    // MARK: - Persisted names

    func testEveryGestureHasAStableNameThatReadsBack() {
        XCTAssertEqual(InputGesture.fixed.map(\.persisted), [
            "templeTaps.tap1", "templeTaps.tap2", "templeTaps.tap3", "ring.clench", "ring.doubleClench",
            "captureButton.short", "captureButton.double", "band.left", "band.right",
        ])
        let controller = InputGesture.controller(.hold(.buttonA))
        XCTAssertEqual(controller.persisted, "controller.hold.buttonA")
        for gesture in InputGesture.fixed + [controller] {
            XCTAssertEqual(InputGesture(persisted: gesture.persisted), gesture)
        }
        for unknown in ["", "ring", "ring.triple", "controller.press.lever", "watch.tap"] {
            XCTAssertNil(InputGesture(persisted: unknown), unknown)
        }
    }

    func testTheFixedListMissesNoGesture() {
        let count = TempleGesture.allCases.count + CaptureButtonGesture.allCases.count + LensBandNav.allCases.count + 2
        XCTAssertEqual(InputGesture.fixed.count, count)
        XCTAssertEqual(Set(InputGesture.fixed.map(\.source)).union([.controller]), Set(InputBindingSource.allCases))
    }
}
