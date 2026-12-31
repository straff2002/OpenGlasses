import XCTest
@testable import OpenGlasses

/// Plan PO P0 — running out of room for tools on Apple's on-device model is a failed test with the
/// tool's name in it, not a tool that quietly stops being offered.
///
/// `states` says, by hand, what each state offers and what it leaves out. A longer description, a
/// new parameter or a new tool that pushes one off the list fails here and names it. The lists are
/// what the app does today, gaps included: every name under `leftOut` is a gap Plan PO P1 closes.
@MainActor
final class AppleToolBudgetTests: XCTestCase {

    private struct State {
        let name: String
        var fieldAssist = false
        var offline = false
        var manuals = false
        let offered: [String]
        let leftOut: [String]
    }

    private static let states: [State] = [
        State(name: "everyday",
              offered: ["get_datetime", "get_weather", "where_am_i", "calendar", "reminder", "set_timer", "set_alarm",
                        "calculate", "flashlight", "brightness", "music_control", "step_count"],
              leftOut: ["health_summary", "device_info", "activity", "remember_scene", "memory_search",
                        "size_check", "keep_asking", "web_search"]),
        State(name: "Field Assist", fieldAssist: true,
              offered: ["field_session", "deliver_report", "table_lookup", "get_datetime", "get_weather",
                        "where_am_i", "set_timer", "calculate"],
              leftOut: ["calendar", "reminder", "set_alarm", "flashlight", "brightness", "music_control",
                        "step_count", "health_summary", "device_info", "activity", "remember_scene",
                        "memory_search", "size_check", "keep_asking", "web_search"]),
        State(name: "offline", offline: true,
              offered: ["get_datetime", "where_am_i", "calendar", "reminder", "set_timer", "set_alarm", "calculate",
                        "flashlight", "brightness", "music_control", "step_count", "health_summary"],
              leftOut: ["device_info", "activity", "remember_scene", "memory_search", "size_check", "keep_asking"]),
        State(name: "Field Assist, offline", fieldAssist: true, offline: true,
              offered: ["field_session", "table_lookup", "get_datetime", "where_am_i", "calendar", "reminder"],
              leftOut: ["set_timer", "set_alarm", "calculate", "flashlight", "brightness", "music_control",
                        "step_count", "health_summary", "device_info", "activity", "remember_scene", "memory_search",
                        "size_check", "keep_asking"]),
        State(name: "My Manuals", manuals: true,
              offered: ["table_lookup", "manual_figure", "show_source", "get_datetime", "get_weather", "where_am_i",
                        "calendar", "reminder", "set_timer", "calculate"],
              leftOut: ["set_alarm", "flashlight", "brightness", "music_control", "step_count", "health_summary",
                        "device_info", "activity", "remember_scene", "memory_search", "size_check", "keep_asking",
                        "web_search"]),
        State(name: "Field Assist with My Manuals", fieldAssist: true, manuals: true,
              offered: ["field_session", "deliver_report", "table_lookup", "manual_figure", "get_datetime", "where_am_i"],
              leftOut: ["show_source", "get_weather", "calendar", "reminder", "set_timer", "set_alarm", "calculate",
                        "flashlight", "brightness", "music_control", "step_count", "health_summary", "device_info",
                        "activity", "remember_scene", "memory_search", "size_check", "keep_asking", "web_search"]),
        State(name: "My Manuals, offline", offline: true, manuals: true,
              offered: ["table_lookup", "manual_figure", "show_source", "get_datetime", "where_am_i", "calendar",
                        "reminder", "set_timer", "calculate", "flashlight", "brightness", "step_count"],
              leftOut: ["set_alarm", "music_control", "health_summary", "device_info", "activity", "remember_scene",
                        "memory_search", "size_check", "keep_asking"]),
    ]

    /// The most any state's list may take, by the corrected rule. Today's lists sit just under it,
    /// more than half the window. It only ever goes down: Plan PO P1 brings it to 1,850.
    private static let mostTokens = 2_260

    private var previousEntitlement: FieldAssistEntitlementProvider!
    private var previousEnabled: Any?
    private var memoryDirectory: URL!

    override func setUp() {
        super.setUp()
        previousEnabled = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        memoryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        if let previousEnabled { UserDefaults.standard.set(previousEnabled, forKey: "fieldAssistEnabled") }
        else { UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled") }
        EntitlementTestScope.restore(previousEntitlement)
        try? FileManager.default.removeItem(at: memoryDirectory)
        super.tearDown()
    }

    private final class NoCamera: FilteredStillProviding {
        func filteredStill(for scope: PrivacyFilterScope, source: FilteredStillSource) async -> FilteredStillResult {
            .unavailable(.noStill)
        }
    }

    /// Every tool the app has, the two that need the wearer's memory among them.
    private func allTools() -> [String: any NativeTool] {
        let registry = NativeToolRegistry(locationService: LocationService())
        var tools = Dictionary(uniqueKeysWithValues: registry.allTools.map { ($0.name, $0) })
        let memory = SemanticMemoryStore(directory: memoryDirectory)
        tools["memory_search"] = MemorySearchTool()
        tools["remember_scene"] = RememberSceneTool(cameraService: NoCamera(), memoryStore: memory)
        return tools
    }

    private func names(_ state: State, registered: [String], hinted: [String] = []) -> [String] {
        AppleOnDeviceToolSet.priorityNames(registered: registered, fieldAssistActive: state.fieldAssist,
                                           offlineHandoff: state.offline, libraryHasManuals: state.manuals,
                                           hinted: hinted)
    }

    private func kept(_ names: [String], _ tools: [String: any NativeTool]) -> [String] {
        AppleOnDeviceToolSet.fit(names.compactMap { name in
            tools[name].map { tool in
                .init(name: name, estimatedTokens: AppleToolSchema.estimatedTokens(
                    name: name, description: AppleToolSchema.toolDescription(tool.description),
                    root: AppleToolSchema.root(toolName: name, parameters: tool.parametersSchema)))
            }
        }).map(\.name)
    }

    private func size(_ names: [String], _ tools: [String: any NativeTool]) -> Int {
        AppleToolSize.total(names.compactMap { tools[$0] }.map {
            AppleToolSize.tokens(name: $0.name, fullDescription: $0.description, parameters: $0.parametersSchema)
        })
    }

    func testEachStateOffersWhatItSays() {
        let tools = allTools()
        for state in Self.states {
            let listed = names(state, registered: Array(tools.keys))
            let offered = kept(listed, tools)
            for name in state.offered where !offered.contains(name) {
                XCTFail("\(name) is not offered: \(state.name). The definitions ahead of it grew, or it did. "
                        + "Shorten one, or move it to leftOut on purpose.")
            }
            for name in state.leftOut where offered.contains(name) {
                XCTFail("\(name) is offered now: \(state.name). Move it out of leftOut.")
            }
            for name in listed where !state.offered.contains(name) && !state.leftOut.contains(name) {
                XCTFail("\(name) is new on the list: \(state.name). Say whether it is offered or left out.")
            }
        }
    }

    func testNoStateTakesMoreOfTheWindowThanToday() {
        let tools = allTools()
        for state in Self.states {
            let offered = kept(names(state, registered: Array(tools.keys)), tools)
            let tokens = size(offered, tools)
            XCTAssertLessThanOrEqual(tokens, Self.mostTokens,
                                     "\(state.name): \(tokens) tokens for \(offered.count) tools. Shorten one.")
        }
    }

    /// A tool left out of the everyday list is offered when the turn's words name it. These three
    /// have no such words, so Apple's model never gets them (closed by Plan PO P1).
    func testOnlyTheKnownThreeAreNeverOffered() {
        let turns = ["What's my heart rate?", "How much battery is left?", "Will it fit in the gap?",
                     "Keep asking me until I say it's done", "What's in the news?",
                     "What did you do for me today?", "Remember what I'm looking at",
                     "What did I tell you about the cafe?"]
        let tools = allTools()
        let everyday = Self.states[0]
        var reached = Set(kept(names(everyday, registered: Array(tools.keys)), tools))
        for turn in turns {
            let hinted = AppleEverydayAction.hintedTools(turn: turn)
            reached.formUnion(kept(names(everyday, registered: Array(tools.keys), hinted: hinted), tools))
        }
        let list = Set(AppleOnDeviceToolSet.everydayPriority + AppleOnDeviceToolSet.networkPriority)
        XCTAssertEqual(list.subtracting(reached), ["activity", "remember_scene", "memory_search"])
    }

    // MARK: - The rule

    /// What Apple's tokenizer counted for these on 2026-12-31 (macOS 27.4), without the shared part.
    func testTheRuleIsCloseToApplesCount() throws {
        let counted = ["get_datetime": 85, "get_weather": 185, "set_timer": 94, "device_info": 160, "size_check": 521]
        let tools = allTools()
        for (name, real) in counted {
            let tool = try XCTUnwrap(tools[name])
            let ours = AppleToolSize.tokens(name: name, fullDescription: tool.description, parameters: tool.parametersSchema)
            XCTAssertEqual(Double(ours), Double(real), accuracy: 40, "\(name): recount it if its wording changed")
        }
    }

    func testTheSharedPartIsPaidOnce() {
        XCTAssertEqual(AppleToolSize.total([]), 0)
        XCTAssertEqual(AppleToolSize.total([10]), AppleToolSize.sharedTokens + 10)
        XCTAssertEqual(AppleToolSize.total([10, 20]), AppleToolSize.sharedTokens + 30)
    }

    // MARK: - Cutting

    func testACutNeverEndsAtAnAbbreviation() {
        let text = "Set an alarm at a clock time. Pass the time as it was said, e.g. seven in the morning, and the day."
        XCTAssertEqual(AppleToolSchema.condense(text, limit: 65), "Set an alarm at a clock time. Pass the time as it was said, e.g.…")
        XCTAssertEqual(AppleToolSchema.condense(text, limit: 50), "Set an alarm at a clock time.")
    }
}
