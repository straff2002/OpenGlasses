import XCTest
@testable import OpenGlasses

/// The model behaviour suite's fixture is what the app builds today (Plan NQ).
///
/// `Scripts/model-behaviour-suite/fixture/suite-fixture.json` holds what each runner gives a model,
/// built from the app:
///
/// - **Apple**: `AppleOnDeviceInstructions.build` with the app's persona, short guide, spoken
///   manners and safety policy, for no Field Assist, Field Assist with no job, and a job open; the
///   tools `AppleOnDeviceToolSet.priorityNames` and `fit` choose for each, with their declarations;
///   and the speaker lines (`SpeakerLine`).
/// - **Downloaded models**: the digest of the qualification fixture, which already holds their lean
///   prompts and tool specs (`LocalModelQualificationFixtureTests`).
/// - **Cloud**: the lean cloud prompt, the stable part of the full Direct prompt for the suite's
///   tools, and the Anthropic, OpenAI and Gemini declarations of those tools.
///
/// Each is recorded with its SHA-256 in `digests`, a tool at a time (Plan PO P0): a digest over a
/// whole set made any two branches that changed any two tools conflict. The names offered in each
/// state have one of their own. Every results file carries the digests it ran against. A prompt, a tool description, the tool fitting or the routing changing without the
/// fixture fails here, and the test writes the fresh file in place, as the qualification fixture
/// does: review the diff and commit it. The date line is a placeholder.
@MainActor
final class ModelSuiteFixtureTests: XCTestCase {

    static let fixtureVersion = 2
    static let fileName = "suite-fixture.json"

    private static var fixtureURL: URL {
        ModelSuiteTests.suiteDirectory.appendingPathComponent("fixture", isDirectory: true).appendingPathComponent(fileName)
    }

    private static var qualificationFixtureURL: URL {
        ModelSuiteTests.repoRoot.appendingPathComponent("Scripts/local-model-qualification/Fixture")
            .appendingPathComponent(LocalModelQualificationFixture.fileName)
    }

    private var previousEntitlement: FieldAssistEntitlementProvider!
    private var previousEnabled: Any?

    override func setUp() {
        super.setUp()
        previousEnabled = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
    }

    override func tearDown() {
        if let previousEnabled { UserDefaults.standard.set(previousEnabled, forKey: "fieldAssistEnabled") }
        else { UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled") }
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    /// The job open in the Apple job prompt: invented, the example vault's unit.
    static let fixtureJob = AppleOnDeviceInstructions.JobSummary(
        reference: "1005", unit: "SLP99UH090XV60CK", openTasks: [], lastReading: "supply air 140 degrees",
        questions: [], paused: false)

    private func appleInstructions(fieldAssist: Bool, job: AppleOnDeviceInstructions.JobSummary?) -> String {
        AppleOnDeviceInstructions.build(.init(
            persona: Config.systemPrompt(device: .phone),
            appGuide: SystemPromptBuilder.onDeviceAppGuide(appName: RegistrationFlow.appName),
            spokenManners: SystemPromptBuilder.onDeviceSpokenManners(
                replyLanguage: ReplyLanguagePolicy.clause(for: ReplyLanguagePolicy.directModeVoice())),
            safetyPolicy: PromptInjectionPolicy.onDeviceSystemPromptPolicy,
            dateTime: LocalModelQualificationFixture.dateTimePlaceholder,
            location: nil, memory: nil, weather: nil, job: job, fieldAssistActive: fieldAssist,
            modelSettingsPath: "Settings > \(SettingsHub.path(to: .intelligence))",
            speakerLine: SpeakerLine.text(name: nil, device: .phone, assistantName: Config.assistantName))).text
    }

    /// The tools Apple's path keeps for a state, in its order.
    private func appleTools(_ registry: NativeToolRegistry, fieldAssist: Bool, offline: Bool) -> [String] {
        let names = AppleOnDeviceToolSet.priorityNames(registered: registry.toolNames, fieldAssistActive: fieldAssist,
                                                       offlineHandoff: offline)
        var candidates: [AppleOnDeviceToolSet.Candidate] = []
        for name in names {
            guard let tool = registry.tool(named: name) else { continue }
            let shown = OnDeviceToolDefinitions.shown(name: name, description: tool.description,
                                                      parameters: tool.parametersSchema)
            candidates.append(.init(name: name, estimatedTokens: AppleToolSize.tokens(
                name: name, fullDescription: shown.description, parameters: shown.parameters)))
        }
        return AppleOnDeviceToolSet.fit(candidates).map(\.name)
    }

    private static func json(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    /// Each tool as the three providers are sent it, by name.
    static func declaredByTool(anthropic: [[String: Any]], openAI: [[String: Any]],
                               gemini: [[String: Any]]) -> [String: [String: Any]] {
        var byTool: [String: [String: Any]] = [:]
        for tool in anthropic { if let name = tool["name"] as? String { byTool[name, default: [:]]["anthropic"] = tool } }
        for tool in openAI {
            if let name = (tool["function"] as? [String: Any])?["name"] as? String { byTool[name, default: [:]]["openai"] = tool }
        }
        for tool in gemini.flatMap({ $0["functionDeclarations"] as? [[String: Any]] ?? [] }) {
            if let name = tool["name"] as? String { byTool[name, default: [:]]["gemini"] = tool }
        }
        return byTool
    }

    /// Every tool a case calls, forbids or expects.
    private static func suiteToolNames() throws -> [String] {
        var names = Set<String>()
        for testCase in try ModelSuite.load(from: ModelSuiteTests.suiteDirectory).cases {
            for turn in testCase.turns {
                for call in turn.reference?.madeCalls ?? [] { names.insert(call.tool) }
                for spec in (turn.expect?.calls ?? []) + (turn.expect?.forbid ?? []) { names.insert(spec.tool) }
            }
        }
        return names.sorted()
    }

    private func build() async throws -> Data {
        let registry = NativeToolRegistry(locationService: LocationService())
        let manifest = try ModelSuite.load(from: ModelSuiteTests.suiteDirectory).manifest
        var digests: [String: String] = [:]

        // Apple.
        let applePrompts: [String: String] = [
            "everyday": appleInstructions(fieldAssist: false, job: nil),
            "fieldAssist": appleInstructions(fieldAssist: true, job: nil),
            "job": appleInstructions(fieldAssist: true, job: Self.fixtureJob),
        ]
        let appleToolSets: [String: [String]] = [
            "everyday": appleTools(registry, fieldAssist: false, offline: false),
            "fieldAssist": appleTools(registry, fieldAssist: true, offline: false),
            "offline": appleTools(registry, fieldAssist: false, offline: true),
        ]
        var definitions: [String: Any] = [:]
        for name in Set(appleToolSets.values.flatMap { $0 }) {
            let tool = try XCTUnwrap(registry.tool(named: name))
            let shown = OnDeviceToolDefinitions.shown(name: name, description: tool.description,
                                                      parameters: tool.parametersSchema)
            XCTAssertTrue(JSONSerialization.isValidJSONObject(shown.parameters), "\(name)'s schema is JSON")
            definitions[name] = ["description": shown.description, "parameters": shown.parameters] as [String: Any]
        }
        let speakerLines = [
            "app": SpeakerLine.text(name: nil, device: .phone, assistantName: Config.assistantName),
            "named": SpeakerLine.text(name: "Sam", device: .phone, assistantName: Config.assistantName),
        ]
        for (key, prompt) in applePrompts { digests["apple.prompt.\(key)"] = ModelSuite.sha256(prompt) }
        for (key, names) in appleToolSets {
            digests["apple.offered.\(key)"] = ModelSuite.sha256(names.joined(separator: "\n"))
        }
        for (name, definition) in definitions { digests["apple.tool.\(name)"] = ModelSuite.sha256(Self.json(definition)) }
        for (key, line) in speakerLines { digests["speaker.\(key)"] = ModelSuite.sha256(line) }

        // Downloaded models: their prompts and tools are the qualification fixture's.
        let qualification = (try? Data(contentsOf: Self.qualificationFixtureURL)) ?? Data()
        XCTAssertFalse(qualification.isEmpty, "the qualification fixture is committed")
        digests["local.qualificationFixture"] = ModelSuite.sha256(qualification)

        // Cloud: the suite's tools as each provider is sent them.
        let cloudNames = try Self.suiteToolNames().filter { registry.tool(named: $0) != nil }
        let lean = LLMService.leanCloudPrompt(hasImage: false)
        let direct = await LLMService.promptLayoutForTesting(includeTools: true, nativeToolNames: cloudNames,
                                                             offersFollowUps: true)
        let directStable = LocalModelQualificationFixture.withDatePlaceholder(direct.stable)
        let declaring = Set(cloudNames)
        let anthropic = ToolDeclarations.anthropicTools(registry: registry, includeOpenClaw: false, declaring: declaring)
        let openAI = ToolDeclarations.openAITools(registry: registry, includeOpenClaw: false, declaring: declaring)
        let gemini = ToolDeclarations.geminiRESTTools(registry: registry, includeOpenClaw: false, declaring: declaring)
        digests["cloud.prompt.lean"] = ModelSuite.sha256(lean)
        digests["cloud.prompt.directStable"] = ModelSuite.sha256(directStable)
        for (name, declared) in Self.declaredByTool(anthropic: anthropic, openAI: openAI, gemini: gemini) {
            XCTAssertEqual(declared.count, 3, "\(name) is declared to every provider")
            digests["cloud.tool.\(name)"] = ModelSuite.sha256(Self.json(declared))
        }

        let object: [String: Any] = [
            "version": Self.fixtureVersion,
            "suiteVersion": manifest.suiteVersion,
            "assistantName": Config.assistantName,
            "dateTimePlaceholder": LocalModelQualificationFixture.dateTimePlaceholder,
            "apple": ["prompts": applePrompts, "tools": appleToolSets, "definitions": definitions,
                      "speakerLines": speakerLines] as [String: Any],
            "cloud": ["leanPrompt": lean, "directPromptStable": directStable, "tools": cloudNames] as [String: Any],
            "digests": digests,
        ]
        var data = try JSONSerialization.data(withJSONObject: object,
                                              options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        data.append(0x0A)
        return data
    }

    func testTheCommittedFixtureIsWhatTheAppBuilds() async throws {
        let fresh = try await build()
        let committed = try? Data(contentsOf: Self.fixtureURL)
        if committed != fresh {
            try FileManager.default.createDirectory(at: Self.fixtureURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try fresh.write(to: Self.fixtureURL)
            XCTFail("the model suite fixture was stale and has been rewritten: review and commit "
                    + "Scripts/model-behaviour-suite/fixture/\(Self.fileName)")
        }
        // Counts only.
        print("model suite fixture: \(fresh.count) bytes")
    }

    /// The Apple prompts are the app's own: the job prompt carries the job, the others don't.
    func testTheApplePromptsFollowTheJob() {
        XCTAssertTrue(appleInstructions(fieldAssist: true, job: Self.fixtureJob).contains("SLP99UH090XV60CK"))
        XCTAssertFalse(appleInstructions(fieldAssist: false, job: nil).contains("SLP99UH090XV60CK"))
        XCTAssertTrue(appleInstructions(fieldAssist: false, job: nil).contains(LocalModelQualificationFixture.dateTimePlaceholder))
    }
}
