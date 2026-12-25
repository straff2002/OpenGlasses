import XCTest
@testable import OpenGlasses

/// What an OpenAI-shape live session declares, and that its prompt names exactly that.
///
/// The prompt used to list every built-in tool to a session that had been handed three, so the
/// model promised a sharp photo it had no way to take.
@MainActor
final class LiveSightToolsTests: XCTestCase {

    private final class FakeTool: NativeTool, @unchecked Sendable {
        let name: String
        let description: String
        var parametersSchema: [String: Any] { ["type": "object", "properties": [String: Any]()] }

        init(_ name: String, description: String = "Test fixture.") {
            self.name = name
            self.description = description
        }

        func execute(args: [String: Any]) async throws -> String { "ok" }
    }

    private let keys = ["disabledTools", "audioOnlyMode", "fieldAssistEnabled"]
    private var saved: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for key in keys {
            if let value = UserDefaults.standard.object(forKey: key) { saved[key] = value }
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.set(false, forKey: "fieldAssistEnabled")
        Config.setAudioOnlyMode(false)
    }

    override func tearDown() {
        for key in keys {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        saved = [:]
        super.tearDown()
    }

    private func model(_ profile: RealtimeProtocolProfile) -> RealtimeModelConfig {
        RealtimeModelConfig(id: "test", name: "Test", providerID: "openai", profileID: profile.rawValue,
                            endpoint: "wss://gateway.example/realtime", apiKey: "k", model: "m", voice: "v")
    }

    private func makeRouter() -> NativeToolRouter {
        let registry = NativeToolRegistry(locationService: LocationService())
        registry.register(LookCloselyTool(
            captureSharpStill: { _ in throw CancellationError() },
            injectorProvider: { nil },
            cameraSession: { 0 }))
        for name in ["reading_assist", "identify_color", "scan_document", "identify_money", "navigation_assist"] {
            registry.register(FakeTool(name))
        }
        return NativeToolRouter(registry: registry)
    }

    private func makeManager(_ profile: RealtimeProtocolProfile?) -> RealtimeSessionManager {
        let manager = RealtimeSessionManager()
        manager.nativeToolRouter = makeRouter()
        manager.useModelForTesting(profile.map { model($0) })
        return manager
    }

    private func declaredNames(_ manager: RealtimeSessionManager) -> Set<String> {
        Set(manager.toolDeclarationsForTesting().compactMap { $0["name"] as? String })
            .subtracting([LiveVoiceEndPolicy.toolName])
    }

    /// The names on the prompt's "Built-in tools:" line; empty when there is no such line.
    private func listedNames(_ prompt: String) -> Set<String> {
        guard let line = prompt.components(separatedBy: "\n").first(where: { $0.hasPrefix("Built-in tools: ") })
        else { return [] }
        let names = line.dropFirst("Built-in tools: ".count).split(separator: ",")
        return Set(names.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .")) })
    }

    // MARK: - The set

    func testTheSightSet() {
        XCTAssertEqual(LiveSightTools.names, ["look_closely", "reading_assist", "identify_color"])
        XCTAssertTrue(LiveSightTools.names.isDisjoint(with: LiveJobContract.jobToolNames))
    }

    func testTheSetIsAskedForOnlyWithTheCamera() {
        XCTAssertEqual(OpenAIShapeLiveTools.requestedNames(takesCamera: false), LiveJobContract.jobToolNames)
        XCTAssertEqual(OpenAIShapeLiveTools.requestedNames(takesCamera: true),
                       LiveJobContract.jobToolNames.union(LiveSightTools.names))
    }

    // MARK: - Declarations and prompt agree

    func testWithTheCameraTheSightToolsAreDeclaredAndListed() {
        for profile in [RealtimeProtocolProfile.openAIRealtimeV1, .openAIBetaV1] {
            let manager = makeManager(profile)
            XCTAssertEqual(declaredNames(manager), LiveSightTools.names)
            XCTAssertEqual(listedNames(manager.systemInstructionForTesting()), LiveSightTools.names)
        }
    }

    func testThePromptNamesNoToolItWasNotGiven() throws {
        let manager = makeManager(.openAIRealtimeV1)
        let registry = try XCTUnwrap(manager.nativeToolRouter?.registry)
        let undeclared = Set(registry.allTools.map(\.name)).union(FieldToolProfile.names)
            .subtracting(declaredNames(manager))
            .filter { $0.contains("_") }
        let words = Set(manager.systemInstructionForTesting()
            .split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init))
        XCTAssertEqual(words.intersection(undeclared).sorted(), [])
    }

    func testAudioOnlyModeDeclaresAndNamesNoSightTool() {
        Config.setAudioOnlyMode(true)
        let manager = makeManager(.openAIRealtimeV1)
        XCTAssertEqual(declaredNames(manager), [])
        let prompt = manager.systemInstructionForTesting()
        XCTAssertFalse(prompt.contains("TOOLS:\n"), "nothing declared, so no section")
        for name in LiveSightTools.names { XCTAssertFalse(prompt.contains(name), name) }
    }

    func testAToolSwitchedOffIsNeitherDeclaredNorNamed() {
        Config.setToolEnabled("look_closely", enabled: false)
        let manager = makeManager(.openAIRealtimeV1)
        XCTAssertEqual(declaredNames(manager), ["reading_assist", "identify_color"])
        XCTAssertFalse(manager.systemInstructionForTesting().contains("look_closely"))
    }

    /// The short list goes through the same filter as the full one, so medical mode's refusals hold.
    func testAToolRefusedInMedicalModeIsNotDeclarable() {
        let names = ToolDeclarations.declarableNames(
            Array(LiveSightTools.names), isEnabled: { _ in true }, hipaaMode: true, hipaaDisabled: ["look_closely"])
        XCTAssertEqual(names, ["identify_color", "reading_assist"])
    }

    func testASuspendedToolIsLeftOut() {
        let declared = OpenAIShapeLiveTools.declarations(registry: makeRouter().registry, takesCamera: true,
                                                         suspended: ["look_closely"])
        XCTAssertEqual(Set(declared.compactMap { $0["name"] as? String }), ["reading_assist", "identify_color"])
    }

    // MARK: - Wording

    func testASentenceAboutAnUndeclaredToolIsDropped() {
        let text = "Take a photo. A manual is read with manual_lookup, not the camera."
        XCTAssertEqual(OpenAIShapeLiveTools.description(text, without: ["manual_lookup"]), "Take a photo.")
        XCTAssertEqual(OpenAIShapeLiveTools.description(text, without: ["other_tool"]), text)
        XCTAssertEqual(OpenAIShapeLiveTools.description("Set a task. Done.", without: ["task"]), "Set a task. Done.",
                       "a one-word name is an ordinary word too")
    }

    func testLookCloselyKeepsItsInstructionsWithoutTheManualTools() throws {
        let declared = OpenAIShapeLiveTools.declarations(registry: makeRouter().registry, takesCamera: true)
        let look = try XCTUnwrap(declared.first { $0["name"] as? String == "look_closely" })
        let description = try XCTUnwrap(look["description"] as? String)
        XCTAssertTrue(description.contains("ALWAYS use it before reading text"))
        XCTAssertFalse(description.contains("manual_lookup"))
    }

    // MARK: - Gemini Live is as it was

    func testGeminiStillDeclaresAndListsTheWholeRegistry() {
        for profile in [nil, RealtimeProtocolProfile.geminiLiveV1] {
            let manager = makeManager(profile)
            let all = Set(ToolDeclarations.nativeToolDeclarations(registry: manager.nativeToolRouter?.registry)
                .compactMap { $0["name"] as? String })
            XCTAssertTrue(all.isSuperset(of: ["look_closely", "scan_document", "identify_money", "navigation_assist"]))
            XCTAssertTrue(declaredNames(manager).isSuperset(of: all))
            let prompt = manager.systemInstructionForTesting()
            XCTAssertEqual(listedNames(prompt), all)
            XCTAssertTrue(prompt.contains("MULTI-STEP CHAINS"))
            XCTAssertTrue(prompt.contains("A manual page the app has open on the phone"))
        }
    }
}
