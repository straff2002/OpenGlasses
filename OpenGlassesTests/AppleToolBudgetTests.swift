import XCTest
@testable import OpenGlasses

/// Plan PO P0 — running out of room for tools on Apple's on-device model is a failed test with the
/// tool's name in it, not a tool that quietly stops being offered.
///
/// `states` says, by hand, what each state offers and what it leaves out. A longer description, a
/// new parameter or a new tool that pushes one off the list fails here and names it. What is under
/// `leftOut` is still offered when the turn's words name it (`AppleEverydayAction.hintedTools`).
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
                        "calculate", "flashlight", "brightness", "music_control", "step_count", "health_summary",
                        "device_info", "activity", "remember_scene", "memory_search", "size_check", "keep_asking",
                        "web_search"],
              leftOut: []),
        State(name: "Field Assist", fieldAssist: true,
              offered: ["field_session", "deliver_report", "table_lookup", "get_datetime", "get_weather",
                        "where_am_i", "calendar", "reminder", "set_timer", "set_alarm", "calculate", "flashlight",
                        "brightness", "music_control", "step_count", "health_summary", "device_info", "activity",
                        "remember_scene", "memory_search"],
              leftOut: ["size_check", "keep_asking", "web_search"]),
        State(name: "offline", offline: true,
              offered: ["get_datetime", "where_am_i", "calendar", "reminder", "set_timer", "set_alarm", "calculate",
                        "flashlight", "brightness", "music_control", "step_count", "health_summary", "device_info",
                        "activity", "remember_scene", "memory_search", "size_check", "keep_asking"],
              leftOut: []),
        State(name: "Field Assist, offline", fieldAssist: true, offline: true,
              offered: ["field_session", "table_lookup", "get_datetime", "where_am_i", "calendar", "reminder",
                        "set_timer", "set_alarm", "calculate", "flashlight", "brightness", "music_control",
                        "step_count", "health_summary", "device_info", "activity", "remember_scene", "memory_search",
                        "size_check"],
              leftOut: ["keep_asking"]),
        State(name: "My Manuals", manuals: true,
              offered: ["table_lookup", "manual_figure", "show_source", "get_datetime", "get_weather", "where_am_i",
                        "calendar", "reminder", "set_timer", "set_alarm", "calculate", "flashlight", "brightness",
                        "music_control", "step_count", "health_summary", "device_info", "activity", "remember_scene",
                        "memory_search", "web_search"],
              leftOut: ["size_check", "keep_asking"]),
        State(name: "Field Assist with My Manuals", fieldAssist: true, manuals: true,
              offered: ["field_session", "deliver_report", "table_lookup", "manual_figure", "show_source",
                        "get_datetime", "get_weather", "where_am_i", "calendar", "reminder", "set_timer", "set_alarm",
                        "calculate", "flashlight", "brightness", "music_control", "step_count", "health_summary",
                        "device_info", "activity"],
              leftOut: ["remember_scene", "memory_search", "size_check", "keep_asking", "web_search"]),
        State(name: "My Manuals, offline", offline: true, manuals: true,
              offered: ["table_lookup", "manual_figure", "show_source", "get_datetime", "where_am_i", "calendar",
                        "reminder", "set_timer", "set_alarm", "calculate", "flashlight", "brightness",
                        "music_control", "step_count", "health_summary", "device_info", "activity", "remember_scene",
                        "memory_search", "keep_asking"],
              leftOut: ["size_check"]),
    ]

    /// The most any state's list may take: the limit, with room kept for the next two or three tools.
    private static let mostTokens = AppleOnDeviceToolSet.limitTokens - AppleOnDeviceToolSet.reserveTokens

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
                .init(name: name, estimatedTokens: tokens(tool))
            }
        }).map(\.name)
    }

    private func size(_ names: [String], _ tools: [String: any NativeTool]) -> Int {
        AppleToolSize.total(names.compactMap { tools[$0] }.map(tokens))
    }

    private func tokens(_ tool: any NativeTool) -> Int {
        let shown = OnDeviceToolDefinitions.shown(name: tool.name, description: tool.description,
                                                  parameters: tool.parametersSchema)
        return AppleToolSize.tokens(name: tool.name, fullDescription: shown.description, parameters: shown.parameters)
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

    func testEveryStateKeepsTheReserveFree() {
        let tools = allTools()
        for state in Self.states {
            let offered = kept(names(state, registered: Array(tools.keys)), tools)
            let tokens = size(offered, tools)
            XCTAssertLessThanOrEqual(tokens, Self.mostTokens,
                                     "\(state.name): \(tokens) tokens for \(offered.count) tools. Shorten one.")
        }
    }

    /// Every tool is offered with no words pointing at it, on a phone with no Field Assist and no
    /// manuals. Running out of room there is what this plan was for.
    func testNothingEverydayIsLeftOut() {
        let tools = allTools()
        for state in Self.states where !state.fieldAssist && !state.manuals {
            XCTAssertEqual(state.leftOut, [], state.name)
            let listed = names(state, registered: Array(tools.keys))
            XCTAssertEqual(kept(listed, tools), listed, state.name)
        }
    }

    /// What a state leaves out is offered when the turn's words name it, and takes nothing the owner
    /// said is always offered with Field Assist on (2026-12-31).
    func testTheRestIsOfferedWhenTheTurnAsksForIt() {
        let turns = ["size_check": "Will it fit in the gap?", "keep_asking": "Keep asking me until I say it's done",
                     "web_search": "What's in the news?", "remember_scene": "Remember what I'm looking at",
                     "memory_search": "What did I tell you about the cafe?", "activity": "What have you done for me today?"]
        let always = ["get_datetime", "get_weather", "where_am_i", "calendar", "reminder", "set_timer", "set_alarm"]
        let tools = allTools()
        for state in Self.states {
            for name in state.leftOut {
                guard let turn = turns[name] else { XCTFail("\(name) is left out and no words bring it back"); continue }
                let hinted = AppleEverydayAction.hintedTools(turn: turn)
                let listed = names(state, registered: Array(tools.keys), hinted: hinted)
                let offered = kept(listed, tools)
                XCTAssertTrue(offered.contains(name), "\(name), asked for: \(state.name)")
                XCTAssertEqual(always.filter { listed.contains($0) && !offered.contains($0) }, [], "\(state.name): \(turn)")
            }
        }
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
