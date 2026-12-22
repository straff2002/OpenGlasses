import GameController
import XCTest
@testable import OpenGlasses

/// Plan OF P0 — a controller's raw button changes read as presses and holds, the text field guard,
/// and one press that also sends a media key acting once.
final class ControllerGestureTests: XCTestCase {

    private typealias Event = ControllerGestureDecoder.Event

    private func down(_ element: ControllerElement, _ at: TimeInterval) -> ControllerPress {
        ControllerPress(element: element, phase: .down, at: at)
    }

    private func up(_ element: ControllerElement, _ at: TimeInterval) -> ControllerPress {
        ControllerPress(element: element, phase: .up, at: at)
    }

    // MARK: - Press and hold

    func testAReleaseBeforeTheThresholdIsAPress() {
        var decoder = ControllerGestureDecoder()
        XCTAssertNil(decoder.handle(down(.buttonA, 10)))
        XCTAssertEqual(decoder.advance(to: 10.4), [])
        XCTAssertEqual(decoder.handle(up(.buttonA, 10.49)), Event(gesture: .press(.buttonA), pressedAt: 10))
        XCTAssertNil(decoder.nextHoldDeadline)
    }

    func testAHoldFiresAtTheThresholdAndItsReleaseDoesNothing() {
        var decoder = ControllerGestureDecoder()
        XCTAssertNil(decoder.handle(down(.buttonA, 10)))
        XCTAssertEqual(decoder.nextHoldDeadline, 10.5)
        XCTAssertEqual(decoder.advance(to: 10.5), [Event(gesture: .hold(.buttonA), pressedAt: 10)])
        XCTAssertNil(decoder.nextHoldDeadline)
        XCTAssertEqual(decoder.advance(to: 11), [], "once per hold")
        XCTAssertNil(decoder.handle(up(.buttonA, 12)))
    }

    func testALateTimerStillMakesAHoldAtTheRelease() {
        var decoder = ControllerGestureDecoder()
        XCTAssertNil(decoder.handle(down(.buttonA, 10)))
        XCTAssertEqual(decoder.handle(up(.buttonA, 10.5)), Event(gesture: .hold(.buttonA), pressedAt: 10))
        XCTAssertEqual(decoder.advance(to: 11), [])
    }

    func testAReleaseWithNoPressIsDropped() {
        var decoder = ControllerGestureDecoder()
        XCTAssertNil(decoder.handle(up(.buttonB, 1)))
    }

    func testARepeatingKeyIsOnePressTimedFromItsStart() {
        var decoder = ControllerGestureDecoder()
        for at in [10, 10.2, 10.3, 10.4] { XCTAssertNil(decoder.handle(down(.space, at))) }
        XCTAssertEqual(decoder.advance(to: 10.5), [Event(gesture: .hold(.space), pressedAt: 10)])
        XCTAssertNil(decoder.handle(down(.space, 10.6)))
        XCTAssertEqual(decoder.advance(to: 11.2), [], "a repeat never starts a second hold")
        XCTAssertNil(decoder.handle(up(.space, 11.3)))
    }

    func testABounceIsDroppedAndAQuickSecondPressIsNot() {
        var decoder = ControllerGestureDecoder()
        XCTAssertNil(decoder.handle(down(.dpadRight, 10)))
        XCTAssertNotNil(decoder.handle(up(.dpadRight, 10.03)))
        XCTAssertNil(decoder.handle(down(.dpadRight, 10.1)))
        XCTAssertNil(decoder.handle(up(.dpadRight, 10.12)), "bounced")
        XCTAssertNil(decoder.handle(down(.dpadRight, 10.2)))
        XCTAssertEqual(decoder.handle(up(.dpadRight, 10.25)), Event(gesture: .press(.dpadRight), pressedAt: 10.2))
    }

    func testButtonsAreFollowedOnTheirOwn() {
        var decoder = ControllerGestureDecoder()
        XCTAssertNil(decoder.handle(down(.buttonA, 10)))
        XCTAssertNil(decoder.handle(down(.buttonB, 10.05)), "another button isn't a bounce")
        XCTAssertEqual(decoder.handle(up(.buttonB, 10.2)), Event(gesture: .press(.buttonB), pressedAt: 10.05))
        XCTAssertNil(decoder.handle(down(.buttonX, 10.3)))
        XCTAssertEqual(decoder.nextHoldDeadline, 10.5)
        XCTAssertEqual(decoder.advance(to: 11).map(\.gesture), [.hold(.buttonA), .hold(.buttonX)])
    }

    func testNothingCarriesOverAReset() {
        var decoder = ControllerGestureDecoder()
        XCTAssertNil(decoder.handle(down(.buttonA, 10)))
        decoder.reset()
        XCTAssertEqual(decoder.advance(to: 11), [])
        XCTAssertNil(decoder.handle(up(.buttonA, 11)))
        XCTAssertNil(decoder.handle(down(.buttonA, 11.05)))
        XCTAssertEqual(decoder.handle(up(.buttonA, 11.1))?.gesture, .press(.buttonA),
                       "the first press back on screen is acted on")
    }

    // MARK: - Typing

    func testKeysAreNotReadWhileATextFieldHasTheKeyboard() {
        var decoder = ControllerGestureDecoder()
        XCTAssertNil(decoder.handle(down(.space, 10), textEntryActive: true))
        XCTAssertEqual(decoder.advance(to: 11, textEntryActive: true), [])
        XCTAssertNil(decoder.handle(up(.space, 11), textEntryActive: true))

        XCTAssertNil(decoder.handle(down(.buttonA, 12), textEntryActive: true))
        XCTAssertEqual(decoder.handle(up(.buttonA, 12.1), textEntryActive: true)?.gesture, .press(.buttonA),
                       "a gamepad button types nothing")
    }

    func testAKeyAcrossAFieldOpeningOrClosingDoesNothing() {
        var closing = ControllerGestureDecoder()
        XCTAssertNil(closing.handle(down(.returnKey, 10), textEntryActive: true))
        XCTAssertNil(closing.handle(up(.returnKey, 10.1)), "return closed the field")

        var opening = ControllerGestureDecoder()
        XCTAssertNil(opening.handle(down(.space, 10)))
        XCTAssertEqual(opening.advance(to: 10.6, textEntryActive: true), [], "no hold into a field")
        XCTAssertNil(opening.handle(up(.space, 10.7)))
    }

    // MARK: - Media keys

    func testAMediaKeyFromTheSamePressIsDropped() {
        var both = MediaKeyDeduplicator()
        XCTAssertTrue(both.admitPress(at: 10))
        XCTAssertFalse(both.admitMedia(at: 10.05))
        XCTAssertFalse(both.admitMedia(at: 10.29))
        XCTAssertTrue(both.admitMedia(at: 10.31), "a tap of its own")
    }

    func testAPressBehindItsOwnMediaKeyIsDropped() {
        var both = MediaKeyDeduplicator()
        XCTAssertTrue(both.admitMedia(at: 10))
        XCTAssertFalse(both.admitPress(at: 10.1))
        XCTAssertTrue(both.admitMedia(at: 10.2), "a dropped press silences nothing")
        XCTAssertTrue(both.admitPress(at: 10.6))
    }

    // MARK: - Elements

    func testTheNamedKeysAreTheOnesTheSystemSends() {
        let pairs: [(ControllerElement, GCKeyCode)] = [
            (.returnKey, .returnOrEnter), (.space, .spacebar), (.pageUp, .pageUp), (.pageDown, .pageDown),
            (.leftArrow, .leftArrow), (.rightArrow, .rightArrow), (.upArrow, .upArrow), (.downArrow, .downArrow),
        ]
        for (element, code) in pairs {
            XCTAssertEqual(element, .key(code.rawValue), element.persisted)
        }
    }

    func testGesturesSurviveBeingPersistedAndUnknownOnesAreNil() {
        for element in ControllerElement.gamepadElements + [.space, .key(4)] {
            for kind in ControllerGesture.Kind.allCases {
                let gesture = ControllerGesture(kind: kind, element: element)
                XCTAssertEqual(ControllerGesture(persisted: gesture.persisted), gesture)
            }
        }
        XCTAssertEqual(ControllerGesture.press(.buttonA).persisted, "press.buttonA")
        XCTAssertEqual(ControllerGesture.hold(.space).persisted, "hold.key.44")
        for unknown in ["", "press", "press.", "tap.buttonA", "press.buttonZ", "press.key.", "press.key.x", "press.key.-1"] {
            XCTAssertNil(ControllerGesture(persisted: unknown), unknown)
        }
    }
}
