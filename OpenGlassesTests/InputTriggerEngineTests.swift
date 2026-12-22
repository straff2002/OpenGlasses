import XCTest
@testable import OpenGlasses

/// Plan OF P0 — the shared trigger engine under each source's policy. The ring's own behaviour is
/// `RingTriggerTests`, which passes unchanged over this engine.
final class InputTriggerEngineTests: XCTestCase {

    private let cameraActions: [TempleAction] = [
        .photoDescribe, .photoToCameraRoll, .toggleRecording, .talkAboutView,
    ]

    func testACameraActionOnAControllerNeedsAHold() {
        for action in cameraActions {
            var engine = InputTriggerEngine(policy: .controller)
            XCTAssertEqual(engine.handle(action, deliberate: false, at: 0, activity: .standby),
                           .ignored(.needsHold), action.rawValue)
            XCTAssertEqual(engine.handle(action, deliberate: true, at: 1, activity: .standby),
                           .fire(action), action.rawValue)
        }
    }

    func testOnlyCameraActionsNeedADeliberateGesture() {
        let all = TempleAction.builtIns + [.quickAction("q")]
        XCTAssertEqual(all.filter(InputTriggerPolicy.needsDeliberateGesture).map(\.rawValue).sorted(),
                       cameraActions.map(\.rawValue).sorted())
    }

    func testAControllerPressActsDuringAConversationAndTheRingDoesNot() {
        for activity in [TempleContext.Activity.listening, .speaking, .liveSession] {
            var controller = InputTriggerEngine(policy: .controller)
            XCTAssertEqual(controller.handle(.hangUp, deliberate: false, at: 0, activity: activity), .fire(.hangUp))
            var ring = InputTriggerEngine(policy: .ring)
            XCTAssertEqual(ring.handle(.hangUp, deliberate: false, at: 0, activity: activity), .ignored(.suppressed))
        }
    }

    func testTheRingWaitsTwoSecondsAndAControllerDoesNot() {
        var ring = InputTriggerEngine(policy: .ring)
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 10, activity: .standby), .fire(.mute))
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 11.9, activity: .standby), .ignored(.debounced))
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 12, activity: .standby), .fire(.mute))

        var controller = InputTriggerEngine(policy: .controller)
        XCTAssertEqual(controller.handle(.mute, deliberate: false, at: 10, activity: .standby), .fire(.mute))
        XCTAssertEqual(controller.handle(.mute, deliberate: false, at: 10.2, activity: .standby), .fire(.mute))
    }

    func testAnIgnoredGestureDoesNotStartTheDebounce() {
        var ring = InputTriggerEngine(policy: .ring)
        XCTAssertEqual(ring.handle(.photoDescribe, deliberate: false, at: 0, activity: .standby),
                       .ignored(.awaitingDouble))
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 0.1, activity: .speaking), .ignored(.suppressed))
        XCTAssertEqual(ring.handle(.photoDescribe, deliberate: true, at: 0.5, activity: .standby),
                       .fire(.photoDescribe))
    }

    func testAnUnassignedKeyIsSilentAndAnUnassignedClenchStillReachesTheResolver() {
        var controller = InputTriggerEngine(policy: .controller)
        XCTAssertEqual(controller.handle(.nothing, deliberate: false, at: 0, activity: .standby),
                       .ignored(.unassigned))
        var ring = InputTriggerEngine(policy: .ring)
        XCTAssertEqual(ring.handle(.nothing, deliberate: false, at: 0, activity: .standby), .fire(.nothing),
                       "as before: the resolver turns it down with the refusal tone")
    }

    func testResetForgetsTheDebounce() {
        var ring = InputTriggerEngine(policy: .ring)
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 0, activity: .standby), .fire(.mute))
        ring.reset()
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 0.1, activity: .standby), .fire(.mute))
    }
}
