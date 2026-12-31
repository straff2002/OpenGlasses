import XCTest
@testable import OpenGlasses

/// Plan IW P0 — every side-effecting registered tool has its own trail title, and reads have none.
/// A table test over the live registry, built the same way `ToolEffectClassPolicyTests` builds it,
/// so a tool added without a template fails here rather than appearing in the trail as "Used the
/// … tool".
@MainActor
final class ActivityTitlerTests: XCTestCase {

    // MARK: - The registry gate

    func testEverySideEffectingRegisteredToolHasATitleTemplate() {
        let registry = widestRegistry()
        var missing: [String] = []
        var titled = 0
        for tool in registry.allTools {
            if tool is SkillPackToolWrapper || tool is CustomToolWrapper { continue }
            let effectClass = ToolEffectClassifier.nativeClass(name: tool.name, args: [:],
                                                               semantics: tool.executionSemantics)
            guard effectClass >= .write else { continue }
            guard ActivityTitler.hasTemplate(for: tool.name),
                  let title = ActivityTitler.title(tool: tool.name, actionKey: nil, effectClass: effectClass) else {
                missing.append(tool.name)
                continue
            }
            titled += 1
            XCTAssertFalse(title.title.isEmpty, tool.name)
            XCTAssertNotEqual(title.title, ActivityTitler.genericTitle(tool: tool.name), tool.name)
            XCTAssertFalse(title.title.contains("_"), "a title is words, not a tool name: \(tool.name)")
            XCTAssertLessThanOrEqual(title.title.count, ActivityEntry.titleLength, tool.name)
        }
        XCTAssertEqual(missing.sorted(), [], "add a template to ActivityTitler.templates")
        XCTAssertGreaterThan(titled, 40, "the fixture registry must be wide, or the gate proves little")
    }

    /// Every template, registered here or not, reads as the assistant's own past-tense action.
    func testEveryTemplateIsAPastTenseSentenceFragment() {
        for (tool, template) in ActivityTitler.templates {
            for title in [template.title] + Array(template.actions.values) {
                XCTAssertFalse(title.isEmpty, tool)
                XCTAssertLessThanOrEqual(title.count, ActivityEntry.titleLength, tool)
                XCTAssertTrue(title.first?.isUppercase ?? false, "\(tool): \(title)")
                XCTAssertFalse(title.hasSuffix("."), "\(tool): \(title)")
                XCTAssertFalse(title.hasPrefix("I "), "the trail drops the 'I': \(tool): \(title)")
            }
            XCTAssertTrue(Set(template.actions.keys).isDisjoint(with: template.reads),
                          "\(tool): an action cannot be both titled and a read")
        }
    }

    // MARK: - Reads are not titled

    func testAReadIsNeverTitled() {
        XCTAssertNil(ActivityTitler.title(tool: "web_search", actionKey: nil, effectClass: .readOnly))
        XCTAssertNil(ActivityTitler.title(tool: "calendar", actionKey: "create", effectClass: .readOnly))
    }

    func testReadActionsOfAWritingToolAreNotTitled() {
        for (tool, action) in [("calendar", "today"), ("calendar", "upcoming"), ("reminder", "list"),
                               ("van_stock", "check"), ("van_stock", "top_up"), ("van_stock", "report"), ("smart_home", "list"), ("brain", "recall"),
                               ("field_session", "status"), ("manage_schedule", "list"),
                               ("play_podcast", "search")] {
            XCTAssertNil(ActivityTitler.title(tool: tool, actionKey: action, effectClass: .write), "\(tool) \(action)")
        }
    }

    // MARK: - Actions sharpen the title

    func testTheActionKeySharpensTheTitle() {
        let cases: [(String, String?, ToolEffectClass, String)] = [
            ("calendar", "create", .write, "Tried to add an event to your calendar"),
            ("calendar", " Add ", .write, "Tried to add an event to your calendar"),
            ("calendar", nil, .write, "Tried to change your calendar"),
            ("calendar", "update", .write, "Tried to change your calendar"),
            ("calendar", "reschedule", .write, "Tried to move an event on your calendar"),
            ("calendar", "cancel", .write, "Tried to delete an event from your calendar"),
            ("calendar", "undo", .write, "Tried to undo your last calendar change"),
            ("reminder", "create", .write, "Tried to set a reminder for you"),
            // Before the tool says what its call did, nothing is claimed (`VanStockTrailTests`).
            ("van_stock", "use", .write, "Tried to update your stock"),
            ("van_stock", "count", .write, "Tried to update your stock"),
            ("deliver_report", nil, .messaging, "Tried to prepare a report"),
            ("send_picture", nil, .messaging, "Tried to send a picture"),
            ("reading", "record_reading", .write, "Tried to record a reading"),
            ("reading", "correct_reading", .write, "Tried to correct a reading"),
            ("van_stock", "send_to_base", .write, "Tried to prepare your stock list for review"),
            ("smart_home", "unlock", .physicalActuation, "Tried to change something in your home"),
            ("send_message", nil, .messaging, "Tried to open a message"),
            ("parts_request", nil, .messaging, "Tried to request a part"),
            ("task", "done", .write, "Tried to change a job task"),
            ("field_session", "end", .write, "Tried to end your job session"),
        ]
        for (tool, action, effectClass, expected) in cases {
            XCTAssertEqual(ActivityTitler.title(tool: tool, actionKey: action, effectClass: effectClass)?.title,
                           expected, "\(tool) \(action ?? "-")")
        }
    }

    // MARK: - The approval line, without the wearer's words

    func testTheApprovalLineBecomesTheDetailWithoutAQuotedBody() {
        let summary = PromptInjectionPolicy.actionSummary(toolName: "send_message",
                                                          args: ["to": "Sam", "body": "running late"])
        let title = ActivityTitler.title(tool: "send_message", actionKey: nil, approvalSummary: summary,
                                         effectClass: .messaging)
        XCTAssertEqual(title, ActivityTitle(title: "Tried to open a message",
                                            detail: "You approved: Send a message to Sam"))
        XCTAssertFalse(title?.detail?.contains("running late") ?? true)

        XCTAssertEqual(ActivityTitler.approvedDetail("Call 021 555 0100"), "You approved: Call 021 555 0100")
        XCTAssertNil(ActivityTitler.approvedDetail("“only quoted”"))
        XCTAssertNil(ActivityTitler.title(tool: "calendar", actionKey: "create", effectClass: .write)?.detail)
    }

    // MARK: - Tools with no template

    func testAToolWithNoTemplateGetsAPlainTitleNamingIt() {
        XCTAssertEqual(ActivityTitler.title(tool: "notes__create_page", actionKey: nil, effectClass: .unknown)?.title,
                       "Used the notes create page tool")
        XCTAssertEqual(ActivityTitler.genericTitle(tool: "_"), "Used the unnamed tool")
    }

    func testAReadyMadeShortcutIsNamedAsOneAndNeverByItsToolName() {
        for effectClass in [ToolEffectClass.messaging, .write] {
            XCTAssertEqual(ActivityTitler.title(tool: "shortcut_send_message", actionKey: nil, effectClass: effectClass)?.title,
                           "Tried to run a Shortcut")
        }
        XCTAssertEqual(ActivityTitler.templates["run_shortcut"]?.title, "Tried to run a Shortcut")
        XCTAssertEqual(heldTitle("shortcut_send_message"), "Your OK to run a Shortcut")
        XCTAssertEqual(heldTitle("send_message"), "Your OK to use the send message tool")
        // A server's tool keeps its own name, whatever the server is called.
        XCTAssertEqual(ActivityTitler.title(tool: "shortcut_box__send", actionKey: nil, effectClass: .unknown)?.title,
                       "Used the shortcut box send tool")
        XCTAssertEqual(ToolPlainName.label(for: "shortcut_send_message"), "Run a Shortcut")
        XCTAssertEqual(ToolPlainName.label(for: "send_message"), "Send a message")
    }

    // MARK: - Helpers

    private func heldTitle(_ tool: String) -> String? {
        ActivityFeed.toolCall(tool: tool, actionKey: nil, effectClass: .messaging, gate: .held,
                              outcome: .rejected(reason: "held"), invocationOrigin: .user,
                              scheduledTask: nil, plannedStep: nil, operationID: "op", jobThreadID: nil,
                              at: Date(timeIntervalSince1970: 0))?.title
    }

    /// The widest registry this process can build headlessly — the same population the effect-class
    /// gate covers.
    private func widestRegistry() -> NativeToolRegistry {
        let savedFieldAssist = Config.fieldAssistEnabled
        let savedAccessibility = Config.accessibilityModeEnabled
        let savedEntitlement = EntitlementTestScope.grant()
        Config.setFieldAssistEnabled(true)
        Config.setAccessibilityModeEnabled(true)
        defer {
            Config.setFieldAssistEnabled(savedFieldAssist)
            Config.setAccessibilityModeEnabled(savedAccessibility)
            EntitlementTestScope.restore(savedEntitlement)
        }

        let registry = NativeToolRegistry(
            locationService: LocationService(),
            conversationStore: ConversationStore(),
            cameraService: CameraService(),
            medicalExportService: MedicalExportService())
        registry.register(MemorySearchTool())
        registry.register(AgentDiaryTool())
        registry.register(DocumentRAGTool())
        registry.register(StudyTool())
        registry.register(OpenClawSkillsTool())
        return registry
    }
}
