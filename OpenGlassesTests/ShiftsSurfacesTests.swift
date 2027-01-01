import XCTest
@testable import OpenGlasses

/// The tables `shifts` is entered in (Plan PS P2). It says when the wearer is away from home.
@MainActor
final class ShiftsSurfacesTests: XCTestCase {

    func testTheToolIsRegisteredAndKnowsItsReads() throws {
        let tool = try XCTUnwrap(NativeToolRegistry(locationService: LocationService()).tool(named: "shifts"))
        XCTAssertNotEqual(ToolEffectClassifier.nativeClass(name: "shifts", args: ["action": "set"],
                                                           semantics: tool.executionSemantics), .readOnly)
        for action in ShiftsTool.reads {
            XCTAssertTrue(ToolEffectClassifier.isReadAction(tool: "shifts", args: ["action": action]), action)
            XCTAssertNil(ActivityTitler.title(tool: "shifts", actionKey: action, effectClass: .write), action)
        }
        for action in ["set", "change", "swap", "clear"] {
            XCTAssertFalse(ToolEffectClassifier.isReadAction(tool: "shifts", args: ["action": action]), action)
        }
    }

    /// The router must not give up on it while the wearer is still being asked.
    func testTheRouterWaitsLongerThanTheQuestion() {
        XCTAssertGreaterThan(ShiftsTool().executionSemantics.timeout.resolved(default: 0), ShiftsTool.answerWithin)
    }

    func testItIsGatedAsTheCalendarIs() {
        XCTAssertEqual(VaultOnlyPolicy.isSealed(tool: "shifts"), VaultOnlyPolicy.isSealed(tool: "calendar"))
        XCTAssertEqual(FieldToolProfile.names.contains("shifts"), FieldToolProfile.names.contains("calendar"))
        XCTAssertEqual(PrivateSpanCheck.privateOutputTools["shifts"], .calendar)
        XCTAssertEqual(PrivateToolRule.kinds["shifts"], .wearerDirected)
        XCTAssertEqual(OfflineToolPolicy.availability(of: "shifts"), .local)
        XCTAssertFalse(Config.internetRequiringTools.contains("shifts"))
        XCTAssertFalse(LLMService.localSafeTools.contains("shifts"), "not until there is room on the smaller models")
    }

    /// "I've changed Friday" is kept when this tool made it true, and a refusal backs nothing.
    func testARefusalIsNotTakenForASavedChange() {
        for refusal in [ShiftsTool.locked, ShiftsTool.damaged, ShiftsTool.none, ShiftsTool.notSaved,
                        ConfirmationOutcome.busyToolResult, "Nothing was changed. Which day?",
                        "Nothing needed changing. Friday, January 8: off."] {
            XCTAssertTrue(CloudActionClaim.isRefusal(.init(name: "shifts", ran: true, resultText: refusal)), refusal)
        }
        XCTAssertFalse(CloudActionClaim.isRefusal(.init(name: "shifts", ran: true, resultText: "Saved. Next shift: …")))
    }

    /// Nothing is saved without a question, so the app has to give the tool a way to ask.
    func testTheAppWiresTheQuestion() throws {
        let app = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/App/OpenGlassesApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains("shiftsTool.confirm = {"))
    }
}
