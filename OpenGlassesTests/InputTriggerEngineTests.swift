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
            XCTAssertEqual(engine.handle(action, deliberate: false, at: 0, activity: .standby, quickActions: []),
                           .ignored(.needsHold), action.rawValue)
            XCTAssertEqual(engine.handle(action, deliberate: true, at: 1, activity: .standby, quickActions: []),
                           .fire(action), action.rawValue)
        }
    }

    func testOnlyCameraActionsNeedADeliberateGesture() {
        let needing = TempleAction.builtIns.filter {
            InputTriggerPolicy.needsDeliberateGesture($0, quickActions: [])
        }
        XCTAssertEqual(needing.map(\.rawValue).sorted(), cameraActions.map(\.rawValue).sorted())
    }

    func testAQuickActionThatTakesAPictureOrRecordsNeedsADeliberateGesture() {
        let saved = QuickAction.ActionType.allCases.map {
            QuickAction(id: $0.rawValue, label: "Invented", icon: "star", type: $0)
        }
        let needing = saved.filter {
            InputTriggerPolicy.needsDeliberateGesture(.quickAction($0.id), quickActions: saved)
        }
        XCTAssertEqual(needing.map(\.type), [.photo, .photoThenPrompt, .toggleRecording])
        XCTAssertFalse(InputTriggerPolicy.needsDeliberateGesture(.quickAction("removed"), quickActions: saved),
                       "it runs nothing")

        for type in [QuickAction.ActionType.photo, .photoThenPrompt, .toggleRecording] {
            let action = TempleAction.quickAction(type.rawValue)
            var controller = InputTriggerEngine(policy: .controller)
            XCTAssertEqual(controller.handle(action, deliberate: false, at: 0, activity: .standby, quickActions: saved),
                           .ignored(.needsHold), type.rawValue)
            XCTAssertEqual(controller.handle(action, deliberate: true, at: 1, activity: .standby, quickActions: saved),
                           .fire(action), type.rawValue)
            var ring = InputTriggerEngine(policy: .ring)
            XCTAssertEqual(ring.handle(action, deliberate: false, at: 0, activity: .standby, quickActions: saved),
                           .ignored(.awaitingDouble), type.rawValue)
        }
    }

    func testTheBuiltInQuickActionsThatUseTheCamera() {
        func needing(_ actions: [QuickAction]) -> [String] {
            actions.filter(\.takesPictureOrRecords).map(\.id)
        }
        XCTAssertEqual(needing(QuickAction.defaults), ["describe", "record-meeting", "travel-translate-sign-menu"])
        XCTAssertEqual(Set(needing(QuickAction.fieldAssistManagedActions)), Set(PhoneCapturePolicy.preCaptureTiles.keys),
                       "a job tile whose tool takes the photo")
        XCTAssertFalse(QuickAction.myManuals.takesPictureOrRecords)
    }

    func testAControllerPressActsDuringAConversationAndTheRingDoesNot() {
        for activity in [TempleContext.Activity.listening, .speaking, .liveSession] {
            var controller = InputTriggerEngine(policy: .controller)
            XCTAssertEqual(controller.handle(.hangUp, deliberate: false, at: 0, activity: activity, quickActions: []), .fire(.hangUp))
            var ring = InputTriggerEngine(policy: .ring)
            XCTAssertEqual(ring.handle(.hangUp, deliberate: false, at: 0, activity: activity, quickActions: []), .ignored(.suppressed))
        }
    }

    func testTheRingWaitsTwoSecondsAndAControllerDoesNot() {
        var ring = InputTriggerEngine(policy: .ring)
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 10, activity: .standby, quickActions: []), .fire(.mute))
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 11.9, activity: .standby, quickActions: []), .ignored(.debounced))
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 12, activity: .standby, quickActions: []), .fire(.mute))

        var controller = InputTriggerEngine(policy: .controller)
        XCTAssertEqual(controller.handle(.mute, deliberate: false, at: 10, activity: .standby, quickActions: []), .fire(.mute))
        XCTAssertEqual(controller.handle(.mute, deliberate: false, at: 10.2, activity: .standby, quickActions: []), .fire(.mute))
    }

    func testAnIgnoredGestureDoesNotStartTheDebounce() {
        var ring = InputTriggerEngine(policy: .ring)
        XCTAssertEqual(ring.handle(.photoDescribe, deliberate: false, at: 0, activity: .standby, quickActions: []),
                       .ignored(.awaitingDouble))
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 0.1, activity: .speaking, quickActions: []), .ignored(.suppressed))
        XCTAssertEqual(ring.handle(.photoDescribe, deliberate: true, at: 0.5, activity: .standby, quickActions: []),
                       .fire(.photoDescribe))
    }

    func testAnUnassignedKeyIsSilentAndAnUnassignedClenchStillReachesTheResolver() {
        var controller = InputTriggerEngine(policy: .controller)
        XCTAssertEqual(controller.handle(.nothing, deliberate: false, at: 0, activity: .standby, quickActions: []),
                       .ignored(.unassigned))
        var ring = InputTriggerEngine(policy: .ring)
        XCTAssertEqual(ring.handle(.nothing, deliberate: false, at: 0, activity: .standby, quickActions: []), .fire(.nothing),
                       "as before: the resolver turns it down with the refusal tone")
    }

    func testResetForgetsTheDebounce() {
        var ring = InputTriggerEngine(policy: .ring)
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 0, activity: .standby, quickActions: []), .fire(.mute))
        ring.reset()
        XCTAssertEqual(ring.handle(.mute, deliberate: false, at: 0.1, activity: .standby, quickActions: []), .fire(.mute))
    }
}
