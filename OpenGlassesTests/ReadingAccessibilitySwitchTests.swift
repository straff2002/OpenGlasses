import XCTest
@testable import OpenGlasses

/// Settings › Accessibility › Enable Reading Accessibility works from the next turn. The registry is
/// built once, at launch, so these flip the setting under one registry and read what each way into a
/// model offers, without building another.
@MainActor
final class ReadingAccessibilitySwitchTests: XCTestCase {

    private let keys = ["accessibilityModeEnabled", "disabledTools", "audioOnlyMode", "fieldAssistEnabled", "hipaaMode"]
    private var saved: [String: Any] = [:]
    private var camera: CameraService!
    private var registry: NativeToolRegistry!

    /// The glasses-only tool is not in the phone-only build.
    private var tierTools: Set<String> {
        #if AVENKIN_PHONE_ONLY
        return ToolExposureCore.accessibility.subtracting(["navigation_assist"])
        #else
        return ToolExposureCore.accessibility
        #endif
    }

    override func setUp() {
        super.setUp()
        for key in keys {
            if let value = UserDefaults.standard.object(forKey: key) { saved[key] = value }
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.set(false, forKey: "fieldAssistEnabled")
        // Off when the registry is made, as on a phone where the switch has never been on.
        camera = CameraService()
        registry = NativeToolRegistry(locationService: LocationService(), cameraService: camera)
    }

    override func tearDown() {
        for key in keys {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        saved = [:]
        registry = nil
        camera = nil
        super.tearDown()
    }

    /// What the settings screen's `@AppStorage` switch does: it writes the key, and nothing else.
    private func flip(_ on: Bool) { UserDefaults.standard.set(on, forKey: "accessibilityModeEnabled") }

    private func names(_ declarations: [[String: Any]]) -> Set<String> {
        Set(declarations.compactMap { $0["name"] as? String })
    }

    /// The tier's tools each surface offers now, by surface.
    private func offered() -> [String: Set<String>] {
        let tier = ToolExposureCore.accessibility
        return [
            "the prompt's tool list": Set(registry.toolNames).intersection(tier),
            "the prompt's descriptions": Set(registry.toolDescriptions(for: tier.sorted()).map(\.name)),
            "the declarations": names(ToolDeclarations.nativeToolDeclarations(registry: registry)).intersection(tier),
            "a turn's available tools": Set(ToolDeclarations.availableToolSet(registry: registry, mcpClient: nil).names)
                .intersection(tier),
            "the lookup that runs a call": tier.filter { registry.tool(named: $0) != nil },
            "the Tools screen": Set(registry.listedTools.map(\.name)).intersection(tier),
        ]
    }

    private func assertOffered(_ expected: Set<String>, _ when: String, line: UInt = #line) {
        for (surface, found) in offered() {
            XCTAssertEqual(found, expected, "\(surface), \(when)", line: line)
        }
    }

    func testTheSwitchOffersAndWithdrawsTheToolsOnOneRegistry() {
        assertOffered([], "before the switch goes on")
        flip(true)
        assertOffered(tierTools, "once it is on")
        flip(false)
        assertOffered([], "once it is off again")
        flip(true)
        assertOffered(tierTools, "on a second time")
    }

    /// A live session declares a short list of its own; the next one opened follows the switch.
    func testTheNextLiveSessionFollowsTheSwitch() {
        let sight: Set<String> = ["reading_assist", "identify_color"]
        func declared() -> Set<String> {
            names(OpenAIShapeLiveTools.declarations(registry: registry, takesCamera: true)).intersection(sight)
        }
        XCTAssertEqual(declared(), [])
        flip(true)
        XCTAssertEqual(declared(), sight)
        flip(false)
        XCTAssertEqual(declared(), [])
    }

    /// A model can still name a tool it used earlier in the conversation, or one a live session
    /// declared. That call is refused by name; it is not passed on as an unknown tool.
    func testACallMadeAfterTheSwitchGoesOffIsRefusedByName() async {
        let router = NativeToolRouter(registry: registry)
        for name in tierTools.sorted() {
            let outcome = await router.executeRoot(name: name, args: ["mode": "read", "action": "status"])
            XCTAssertFalse(outcome.isCompleted, name)
            XCTAssertTrue(outcome.text.contains("Reading Accessibility is off"), "\(name): \(outcome.text)")
        }
    }

    /// With a gateway connected, an unknown name goes to it. A withheld tool's does not.
    func testAWithheldToolIsNotSentToTheGateway() {
        let agentMode = Config.agentModeEnabled
        let gatewayOn = Config.openClawEnabled
        let token = Config.openClawGatewayToken
        defer {
            Config.setAgentModeEnabled(agentMode)
            Config.setOpenClawEnabled(gatewayOn)
            Config.setOpenClawGatewayToken(token)
        }
        Config.setAgentModeEnabled(true)
        Config.setOpenClawEnabled(true)
        Config.setOpenClawGatewayToken("test-token")
        let router = NativeToolRouter(registry: registry)
        router.openClawBridge = OpenClawBridge()

        XCTAssertEqual(router.dispatchProfile(for: .root(name: "no_such_tool", origin: .model)).seam, .gateway,
                       "the gateway must be reachable for the rest to mean anything")
        for name in tierTools {
            XCTAssertEqual(router.dispatchProfile(for: .root(name: name, origin: .model)), .unrouted, name)
        }
    }

    /// Without a camera there is nothing to read with, whatever the switch says.
    func testWithoutACameraNothingIsOffered() {
        registry = NativeToolRegistry(locationService: LocationService())
        flip(true)
        assertOffered([], "with no camera")
    }

    /// A wearer's own tool of the same name is theirs, and the switch does not hide it.
    func testACustomToolOfTheSameNameIsNotWithheld() {
        struct Own: NativeTool {
            let name = "identify_color"
            let description = "Mine."
            var parametersSchema: [String: Any] { ["type": "object", "properties": [String: Any]()] }
            func execute(args: [String: Any]) async throws -> String { "ok" }
        }
        registry.register(Own())
        XCTAssertFalse(registry.isWithheldAccessibilityTool(named: "identify_color"))
        XCTAssertTrue(registry.toolNames.contains("identify_color"))
    }
}
