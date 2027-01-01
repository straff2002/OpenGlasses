import XCTest
@testable import OpenGlasses

/// Plan NC §1: which asks open the lens's approval card on Deny.
final class ApprovalReversibilityTests: XCTestCase {

    private func assert(_ expected: ApprovalReversibility, _ tool: String, _ args: [String: Any] = [:],
                        line: UInt = #line) {
        XCTAssertEqual(ApprovalReversibility.classify(toolName: tool, args: args), expected,
                       "\(tool) \(args)", line: line)
    }

    func testWhatLeavesThePhoneIsIrreversible() {
        assert(.irreversible, "send_message", ["to": "Sam", "body": "hi"])
        assert(.irreversible, "send_via", ["channel": "email"])
        assert(.irreversible, "send_picture", ["to": "Sam"])
        assert(.irreversible, "phone_call", ["to": "Sam"])
        assert(.irreversible, "medical_export", ["action": "share"])
        assert(.irreversible, "deliver_report", ["channel": "email"])
        assert(.irreversible, "escalate_to_expert", ["action": "call"])
    }

    func testEveryToolThatAlwaysAsksIsIrreversibleWithoutArguments() {
        for tool in PromptInjectionPolicy.highImpactTools { assert(.irreversible, tool) }
    }

    func testCommandsAndShortcutsAreIrreversible() {
        assert(.irreversible, "execute", ["task": "tidy up"])
        assert(.irreversible, "run_shortcut", ["shortcut_name": "Log Water"])
        assert(.irreversible, "code_agent", ["action": "start"])
        assert(.irreversible, ToolConfirmationCoordinator.planToolName)
    }

    func testSecurityActuationIsIrreversible() {
        for action in ["unlock", "lock", "open", "close", "disarm", "arm", "scene"] {
            assert(.irreversible, "smart_home", ["action": action, "device": "front door"])
        }
        assert(.irreversible, "smart_home", ["action": "on", "device": "Garage switch"])
        assert(.irreversible, "home_assistant", ["action": "call_service", "entity_id": "lock.front", "service": "unlock"])
        assert(.irreversible, "home_assistant", ["action": "call_service", "entity_id": "cover.garage", "service": "open_cover"])
        assert(.irreversible, "home_assistant", ["action": "toggle", "entity_id": "switch.pump"])
        assert(.irreversible, "home_assistant", ["action": "run_automation", "entity_id": "automation.night"])
        assert(.irreversible, "home_assistant", ["action": "converse", "text": "turn on the lights"])
        assert(.irreversible, "home_assistant", ["action": "toggle", "entity_id": "light"])
    }

    func testDeletingIsIrreversible() {
        assert(.irreversible, "my_memory", ["action": "forget"])
        assert(.irreversible, "contextual_note", ["action": "delete"])
        for action in ["set", "clear"] { assert(.irreversible, "shifts", ["action": action]) }
        assert(.irreversible, "project_note", ["action": "clear"])
        for action in ["delete", "cancel", "move", "update", "undo"] {
            assert(.irreversible, "calendar", ["action": action, "search": "review"])
        }
    }

    func testLightsMediaTheThermostatNotesAndRemindersAreReversible() {
        assert(.reversible, "smart_home", ["action": "on", "device": "living room lights"])
        assert(.reversible, "smart_home", ["action": " Brightness ", "value": "40"])
        assert(.reversible, "smart_home", ["action": "temperature", "value": "20"])
        assert(.reversible, "home_assistant", ["action": "toggle", "entity_id": "light.kitchen"])
        assert(.reversible, "home_assistant", ["action": "call_service", "entity_id": "climate.hall", "service": "set_temperature"])
        assert(.reversible, "home_assistant", ["action": "call_service", "entity_id": "media_player.den", "service": "media_pause"])
        assert(.reversible, "music_control", ["action": "pause"])
        assert(.reversible, "save_note", ["content": "filter 20x25"])
        assert(.reversible, "contextual_note", ["action": "save"])
        for action in ["change", "swap"] { assert(.reversible, "shifts", ["action": action]) }
        assert(.reversible, "reminder", ["action": "create"])
        assert(.reversible, "calendar", ["action": "create"])
        assert(.reversible, "keep_asking", ["action": "add"])
        assert(.irreversible, "keep_asking", ["action": "remove"])
        assert(.reversible, "watch", ["action": "add"])
        assert(.irreversible, "watch", ["action": "remove"])
    }

    func testAnythingUnnamedIsIrreversible() {
        assert(.irreversible, "a_tool_added_tomorrow")
        assert(.irreversible, "server__do_something", ["action": "on"])
        assert(.irreversible, "music_control", ["action": "add_to_library"])
        assert(.irreversible, "smart_home", ["action": 3])
    }
}
