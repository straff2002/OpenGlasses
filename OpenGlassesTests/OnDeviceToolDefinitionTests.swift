import XCTest
@testable import OpenGlasses

/// Plan PO P1 — each short definition is true to its tool: the arguments and choices it shows exist,
/// with the types the tool reads, and whatever it leaves out is left out on purpose.
///
/// A new argument or action on one of these tools fails here until someone says whether the small
/// models are shown it.
@MainActor
final class OnDeviceToolDefinitionTests: XCTestCase {

    /// The most one short definition may take (`AppleToolSize`). The calendar reads, adds and changes,
    /// and needs the day an event is on now to tell two of the same name apart.
    private static let mostTokens = 180
    private static let larger = ["calendar": 210]

    /// What each tool can do that its short definition doesn't offer: an argument, or one choice of
    /// an argument (`action.cancel_all`).
    private static let leftOut: [String: Set<String>] = [
        "get_weather": ["latitude", "longitude"],
        "where_am_i": ["show_on_watch"],
        "calendar": ["event_id", "location", "scope"],
        "reminder": ["id", "offset", "search"],
        "set_timer": ["label"],
        "set_alarm": ["label"],
        "flashlight": ["action.toggle"],
        "music_control": ["action.add_to_library", "action.devices", "action.play_album", "action.play_artist",
                          "action.play_playlist", "action.play_song", "action.play_station", "action.search",
                          "action.shuffle", "action.toggle", "action.volume_set", "device", "level", "provider"],
        "health_summary": ["metric.overview", "metric.steps"],
        "device_info": ["about"],
        "activity": ["action.deal_with_first", "action.since", "action.this_morning", "time"],
        "memory_search": ["limit", "topic"],
        "size_check": ["action", "both_units", "gap", "item", "length", "room", "space", "width"],
        "keep_asking": ["date", "days", "deadline", "except", "id"],
        "web_search": ["recency"],
        "field_session": ["action.add_upcoming_job", "action.brief_next_job", "action.escalate", "action.export",
                          "action.list", "action.next_unit", "action.recall", "action.separate_earlier_work",
                          "action.set_job_details", "action.set_job_reference", "action.vaults", "address",
                          "asset_id", "contact", "customer", "fault_report", "format", "job_reference", "mode",
                          "model", "name", "notes", "offset", "query", "reason", "section", "serial", "test_result",
                          "unit", "vault"],
        "manual_figure": ["again", "page"],
        "show_source": ["document"],
    ]

    /// Arguments the tool asks for that the short definition leaves out, because the tool works out
    /// the value when it is missing.
    private static let workedOut: [String: Set<String>] = ["size_check": ["action"]]

    private final class NoCamera: FilteredStillProviding {
        func filteredStill(for scope: PrivacyFilterScope, source: FilteredStillSource) async -> FilteredStillResult {
            .unavailable(.noStill)
        }
    }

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

    private func allTools() -> [String: any NativeTool] {
        let registry = NativeToolRegistry(locationService: LocationService())
        var tools = Dictionary(uniqueKeysWithValues: registry.allTools.map { ($0.name, $0) })
        tools["memory_search"] = MemorySearchTool()
        tools["remember_scene"] = RememberSceneTool(cameraService: NoCamera(),
                                                    memoryStore: SemanticMemoryStore(directory: memoryDirectory))
        return tools
    }

    private func properties(_ tool: any NativeTool) -> [String: [String: Any]] {
        tool.parametersSchema["properties"] as? [String: [String: Any]] ?? [:]
    }

    /// The choices an argument takes: its `enum`, or, for one that lists them in words ("'create',
    /// 'list', or 'complete'", "play, pause or next"), the words.
    private func choices(_ schema: [String: Any]) -> [String] {
        if let choices = schema["enum"] as? [String] { return choices }
        // "On 'end': 'resolved'…" names another argument's choice first.
        let text = (schema["description"] as? String ?? "")
            .replacingOccurrences(of: "^On '[a-z_]+': ", with: "", options: .regularExpression)
        func words(_ parts: [String]) -> [String] {
            parts.filter { $0.range(of: "^[a-z_]+$", options: .regularExpression) != nil }
        }
        let quoted = text.components(separatedBy: "'").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        if words(quoted).count > 1 { return words(quoted) }
        let plain = text.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: " or ", with: ", ")
        return words(plain.components(separatedBy: ",").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
                .replacingOccurrences(of: "^or ", with: "", options: .regularExpression)
        })
    }

    func testEveryOfferedToolHasOneAndNoOtherToolDoes() {
        let listed = Set(AppleOnDeviceToolSet.priorityNames(
            registered: Array(allTools().keys), fieldAssistActive: true, offlineHandoff: false, libraryHasManuals: true))
        XCTAssertEqual(Set(OnDeviceToolDefinitions.all.keys), listed)
    }

    func testEveryArgumentIsOneTheToolReads() throws {
        let tools = allTools()
        for (name, short) in OnDeviceToolDefinitions.all {
            let tool = try XCTUnwrap(tools[name], "\(name) is not a tool")
            let full = properties(tool)
            for argument in short.arguments {
                let schema = try XCTUnwrap(full[argument.name], "\(name) has no '\(argument.name)'")
                XCTAssertEqual(argument.kind.rawValue, schema["type"] as? String,
                               "\(name) reads '\(argument.name)' as another type, and ignores this one")
                for choice in argument.choices ?? [] {
                    XCTAssertTrue(choices(schema).contains(choice), "\(name) has no \(argument.name) '\(choice)'")
                }
            }
            let required = Set(tool.parametersSchema["required"] as? [String] ?? [])
            XCTAssertTrue(required.subtracting(Self.workedOut[name] ?? [])
                .isSubset(of: short.arguments.filter(\.isRequired).map(\.name)), "\(name) needs \(required)")
        }
    }

    func testWhatIsLeftOutIsLeftOutOnPurpose() throws {
        let tools = allTools()
        for (name, short) in OnDeviceToolDefinitions.all {
            var missing = Set<String>()
            for (argument, schema) in properties(try XCTUnwrap(tools[name])) {
                guard let shown = short.arguments.first(where: { $0.name == argument }) else {
                    missing.insert(argument)
                    continue
                }
                guard let offered = shown.choices else { continue }
                missing.formUnion(choices(schema).filter { !offered.contains($0) }.map { "\(argument).\($0)" })
            }
            let expected = Self.leftOut[name] ?? []
            XCTAssertEqual(missing.subtracting(expected), [], "\(name): new, so show it or list it as left out")
            XCTAssertEqual(expected.subtracting(missing), [], "\(name): no longer left out, or no longer there")
        }
    }

    func testEachIsShortAndSentWhole() {
        for (name, short) in OnDeviceToolDefinitions.all {
            let tokens = AppleToolSize.tokens(name: name, fullDescription: short.description, parameters: short.parameters)
            XCTAssertLessThanOrEqual(tokens, Self.larger[name] ?? Self.mostTokens, "\(name) takes \(tokens) tokens")
            XCTAssertEqual(OnDeviceToolSchema.toolDescription(short.description), short.description, "\(name) is cut")
            for argument in short.arguments {
                XCTAssertLessThanOrEqual(argument.description?.count ?? 0,
                                         OnDeviceToolSchema.Limits.standard.propertyDescription, "\(name).\(argument.name)")
            }
        }
    }

    /// The model copies an example into an argument it has no value for, so none is a size or a time.
    func testNoExampleCouldBeTakenForWhatTheUserSaid() {
        var examples = Set<String>()
        for (name, short) in OnDeviceToolDefinitions.all {
            for argument in short.arguments where argument.description?.contains("e.g.") == true {
                examples.insert("\(name).\(argument.name)")
            }
        }
        XCTAssertEqual(examples, ["get_datetime.timezone", "calculate.expression"],
                       "an example a model could copy as the answer: say what goes there instead")
    }

    /// The owner's decision of 2026-12-02 is held by the call's own check too; the model isn't shown
    /// a way to save to the job either.
    func testTheJobToolOnlyStartsPausesResumesAndEnds() throws {
        let session = try XCTUnwrap(OnDeviceToolDefinitions.all["field_session"])
        XCTAssertEqual(session.arguments.first { $0.name == "action" }?.choices, ["start", "pause", "resume", "end", "status"])
        XCTAssertEqual(Set(session.arguments.map(\.name)), ["action", "outcome"])
    }

    func testAToolWithNoShortDefinitionIsShownItsFullOne() {
        let shown = OnDeviceToolDefinitions.shown(name: "no_such_tool", description: "Does a thing.",
                                                  parameters: ["type": "object"])
        XCTAssertEqual(shown.description, "Does a thing.")
        XCTAssertEqual(shown.parameters["type"] as? String, "object")
    }
}
