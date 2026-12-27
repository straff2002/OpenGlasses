import XCTest
@testable import OpenGlasses

/// Only a ready entry becomes a tool, it never takes a name that is in use, and it is offered only
/// while running Shortcuts is.
@MainActor
final class ShortcutEntryRegistrationTests: XCTestCase {

    private let toolName = "shortcut_example_read"
    private let iOS26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)

    private func registry() -> NativeToolRegistry { NativeToolRegistry(locationService: LocationService()) }

    @discardableResult
    private func merge(_ entries: [ShortcutEntry], _ records: [String: ShortcutEntryRecord],
                       into registry: NativeToolRegistry,
                       isOffered: @escaping @MainActor (ShortcutEntry) -> Bool = { _ in true }) -> ShortcutEntryMergeReport {
        registry.registerShortcutEntryTools(entries, records: records, osVersion: iOS26, isOffered: isOffered)
    }

    private func customTool(named name: String) -> CustomToolWrapper {
        CustomToolWrapper(definition: CustomToolDefinition(id: "t", name: name, description: "Example", parameters: [],
                                                           actionType: .shortcut, shortcutName: "Example", urlTemplate: nil))
    }

    // MARK: - Which entries

    func testTheAppShipsWithNoEntryTools() {
        XCTAssertFalse(registry().allTools.contains { $0 is ShortcutEntryTool })
        XCTAssertFalse(registry().allTools.contains { $0.name.hasPrefix(ShortcutEntryTool.namePrefix) })
    }

    func testOnlyAReadyEntryIsRegistered() throws {
        let entries = try ["ready", "worked", "not_added", "outdated", "did_not_run"].map {
            try ShortcutEntryFixtures.entry(id: "example_\($0)", version: ShortcutEntryFixtures.laterVersion)
        }
        let records = [
            "example_ready": ShortcutEntryFixtures.added(ShortcutEntryFixtures.laterVersion),
            "example_worked": ShortcutEntryFixtures.added(ShortcutEntryFixtures.laterVersion, run: .finished),
            "example_outdated": ShortcutEntryFixtures.added(),
            "example_did_not_run": ShortcutEntryFixtures.added(ShortcutEntryFixtures.laterVersion, run: .failed)
        ]
        let registry = registry()
        let report = merge(entries, records, into: registry)
        XCTAssertEqual(report, ShortcutEntryMergeReport(
            registered: ["shortcut_example_ready", "shortcut_example_worked"],
            notReady: ["example_not_added", "example_outdated", "example_did_not_run"]))
        XCTAssertEqual(registry.toolNames.filter { $0.hasPrefix("shortcut_") }.sorted(),
                       ["shortcut_example_ready", "shortcut_example_worked"])
        for (name, finished) in [("shortcut_example_ready", false), ("shortcut_example_worked", true)] {
            XCTAssertEqual((registry.tool(named: name) as? ShortcutEntryTool)?.hasFinishedBefore, finished, name)
        }
    }

    func testAnEntryThatNeedsANewerSystemIsLeftOut() throws {
        let registry = registry()
        let report = merge([try ShortcutEntryFixtures.entry(minimumOS: "26.1")],
                           ["example_read": ShortcutEntryFixtures.added()], into: registry)
        XCTAssertEqual(report, ShortcutEntryMergeReport(unsupported: ["example_read"]))
        XCTAssertFalse(registry.hasTool(named: toolName))
    }

    func testTheToolIsWhatTheManifestSays() throws {
        let registry = registry()
        let entry = try ShortcutEntryFixtures.entry(inputs: [ShortcutEntryFixtures.personInput])
        merge([entry], ["example_read": ShortcutEntryFixtures.added()], into: registry)
        let tool = try XCTUnwrap(registry.tool(named: toolName))
        XCTAssertTrue(tool.description.hasPrefix(entry.description))
        XCTAssertEqual(tool.parametersSchema as NSDictionary, entry.parametersSchema as NSDictionary)
        XCTAssertEqual(tool.parametersSchema["required"] as? [String], ["who"])
        XCTAssertTrue(registry.isKnownNativeTool(named: toolName))
    }

    func testANewMergeRemovesWhatIsNoLongerReady() throws {
        let registry = registry()
        let entry = try ShortcutEntryFixtures.entry()
        merge([entry], ["example_read": ShortcutEntryFixtures.added()], into: registry)
        XCTAssertNotNil(registry.tool(named: toolName))
        merge([entry], [:], into: registry)
        XCTAssertFalse(registry.hasTool(named: toolName))
    }

    // MARK: - Names in use

    func testANameInUseKeepsItsTool() throws {
        let registry = registry()
        registry.register(customTool(named: toolName))
        let report = merge([try ShortcutEntryFixtures.entry()], ["example_read": ShortcutEntryFixtures.added()], into: registry)
        XCTAssertEqual(report, ShortcutEntryMergeReport(collisions: [toolName]))
        XCTAssertTrue(registry.tool(named: toolName) is CustomToolWrapper)
    }

    func testACustomToolAddedLaterDoesNotReplaceAnEntry() throws {
        let saved = Config.customTools
        defer { Config.setCustomTools(saved) }
        let registry = registry()
        merge([try ShortcutEntryFixtures.entry()], ["example_read": ShortcutEntryFixtures.added()], into: registry)
        Config.setCustomTools([customTool(named: toolName).definition, customTool(named: "example_custom").definition])
        registry.registerCustomTools()
        XCTAssertTrue(registry.tool(named: toolName) is ShortcutEntryTool)
        XCTAssertTrue(registry.tool(named: "example_custom") is CustomToolWrapper)
    }

    // MARK: - When it is offered

    func testAWithheldEntryIsNeitherListedNorVended() throws {
        var offered = true
        let registry = registry()
        merge([try ShortcutEntryFixtures.entry()], ["example_read": ShortcutEntryFixtures.added()], into: registry,
              isOffered: { _ in offered })
        XCTAssertTrue(registry.toolNames.contains(toolName))
        offered = false
        XCTAssertFalse(registry.toolNames.contains(toolName))
        XCTAssertNil(registry.tool(named: toolName))
    }

    func testTheLiveRuleFollowsAgentModeTheBuildRunShortcutAndMedicalCompliance() throws {
        let disabled = Config.disabledTools
        let medical = Config.hipaaMode
        let agentMode = Config.agentModeEnabled
        Config.setAgentModeEnabled(true)
        ExperimentalFeaturePolicy.includedForTesting = true
        defer {
            Config.setAgentModeEnabled(agentMode)
            ExperimentalFeaturePolicy.includedForTesting = nil
            Config.setDisabledTools(disabled)
            Config.hipaaMode = medical
        }
        let read = try ShortcutEntryFixtures.entry()
        let send = try ShortcutEntryFixtures.entry(effect: "sends")
        Config.hipaaMode = false
        Config.setToolEnabled("run_shortcut", enabled: true)
        XCTAssertTrue(ShortcutEntryTool.liveOffer(read))
        XCTAssertTrue(ShortcutEntryTool.liveOffer(send))
        Config.setAgentModeEnabled(false)
        XCTAssertFalse(ShortcutEntryTool.liveOffer(read), "its screen is hidden")
        Config.setAgentModeEnabled(true)
        ExperimentalFeaturePolicy.includedForTesting = false
        XCTAssertFalse(ShortcutEntryTool.liveOffer(read), "its screen is not in the build")
        ExperimentalFeaturePolicy.includedForTesting = true
        Config.hipaaMode = true
        XCTAssertTrue(ShortcutEntryTool.liveOffer(read))
        XCTAssertFalse(ShortcutEntryTool.liveOffer(send))
        Config.hipaaMode = false
        Config.setToolEnabled("run_shortcut", enabled: false)
        XCTAssertFalse(ShortcutEntryTool.liveOffer(read))
    }

    // MARK: - The router

    func testTheRouterUsesTheManifestsClassOnTheNativeSeam() throws {
        for (effect, expected) in [("readsPrivateText", ToolEffectClass.readOnly), ("changes", .write), ("sends", .messaging)] {
            let registry = registry()
            merge([try ShortcutEntryFixtures.entry(effect: effect)], ["example_read": ShortcutEntryFixtures.added()],
                  into: registry)
            let profile = NativeToolRouter(registry: registry).dispatchProfile(for: .root(name: toolName, origin: .model))
            XCTAssertEqual(profile.seam, .native, effect)
            XCTAssertEqual(profile.effectClass, expected, effect)
            XCTAssertFalse(profile.definitionDigest.isEmpty, effect)
        }
    }

    /// A withheld entry is not an unknown tool: its arguments never go on to a server or the gateway.
    func testAWithheldEntryGoesNowhereElse() async throws {
        let registry = registry()
        merge([try ShortcutEntryFixtures.entry(effect: "sends")], ["example_read": ShortcutEntryFixtures.added()],
              into: registry, isOffered: { _ in false })
        let router = NativeToolRouter(registry: registry)
        let call = ResolvedToolCall.root(name: toolName, origin: .model)
        XCTAssertEqual(router.dispatchProfile(for: call), .unrouted)
        let outcome = await router.execute(call)
        XCTAssertEqual(outcome, .failedBeforeExecution(reason: "That Shortcut isn't available right now."))
    }
}
