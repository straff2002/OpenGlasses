import XCTest
@testable import OpenGlasses

/// The tables `watch` and its checks are entered in, and what the tool says (Plan JO).
@MainActor
final class WatchSurfacesTests: XCTestCase {

    private func tool(_ world: WatchWorld) -> WatchTool {
        var tool = WatchTool()
        tool.runner = world.runner
        return tool
    }

    // MARK: Tables

    func testItIsRegisteredAndOnlyListingAndWhyAreReads() throws {
        let registry = NativeToolRegistry(locationService: LocationService())
        XCTAssertNotNil(registry.tool(named: "watch"))
        for action in ["list", "why"] {
            XCTAssertTrue(ToolEffectClassifier.isReadAction(tool: "watch", args: ["action": action]), action)
        }
        for action in ["add", "pause", "resume", "remove"] {
            XCTAssertFalse(ToolEffectClassifier.isReadAction(tool: "watch", args: ["action": action]), action)
        }
    }

    func testWhatItReturnsIsOutsideTextAndAVaultOnlyJobSealsIt() {
        XCTAssertTrue(PromptInjectionPolicy.untrustedOutputTools.contains("watch"), "'why' quotes a headline or an entry")
        XCTAssertTrue(VaultOnlyPolicy.isSealed(tool: "watch"))
        XCTAssertEqual(PrivateToolRule.kinds["watch"], .wearerDirected)
        XCTAssertEqual(OfflineToolPolicy.availability(of: "watch"), .degraded)
    }

    /// `AppState` may never exist in a background wake.
    func testItJoinsTheWakeInTheLaunchCallback() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("OpenGlasses/Sources/App/OpenGlassesApp.swift"), encoding: .utf8)
        let launch = try XCTUnwrap(app.range(of: "didFinishLaunchingWithOptions"))
        XCTAssertTrue(app[launch.upperBound...].prefix(2_500).contains("WatchRunner.shared.backgroundParticipant()"))
    }

    // MARK: What it says

    func testMedicalComplianceRefusesNewsAndStillWaitsForAThing() async throws {
        let world = WatchWorld()
        world.conditions.medical = true
        let refusal = try await tool(world).execute(args: ["action": "add", "topic": "ferry strike"])
        XCTAssertTrue(refusal.hasPrefix("Not set."))
        XCTAssertTrue(world.store.watchers.isEmpty)
        _ = try await tool(world).execute(args: ["action": "add", "waiting_for": "council letter"])
        XCTAssertEqual(world.store.watchers.map(\.kind), [.expectation])
        XCTAssertTrue(world.searches.isEmpty)
    }

    /// A headline reaches a model only when the wearer asks why they were told.
    func testTheListNeverHoldsAHeadlineAndWhyDoes() async throws {
        let world = WatchWorld()
        world.watch("ferry")
        world.publish("Ferry back", about: "ferry")
        await world.runner.runDue()
        let list = try await tool(world).execute(args: ["action": "list"])
        XCTAssertTrue(list.contains("Last told"), list)
        XCTAssertFalse(list.contains("Ferry back"), list)
        let why = try await tool(world).execute(args: ["action": "why"])
        XCTAssertTrue(why.contains("\"Ferry back\"") && why.contains("The Post"), why)
    }

    func testAnUnreadableListIsNotCalledEmptyAndIsLeftAsItIs() async throws {
        let world = WatchWorld()
        try FileManager.default.createDirectory(at: world.folder, withIntermediateDirectories: true)
        let file = world.folder.appendingPathComponent("watchers.json")
        // A folder in the file's place can't be read, as a file can't before the first unlock.
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        world.relaunch()
        for action in ["list", "add"] {
            let said = try await tool(world).execute(args: ["action": action, "topic": "ferry"])
            XCTAssertEqual(said, WatchTool.unreadable)
        }
    }

    // MARK: The evening check-in and the digest

    func testAFindingNobodyHeardWaitsUntilItHasBeenSeen() async throws {
        let world = WatchWorld()
        world.watch("ferry")
        world.publish("Ferry back", about: "ferry")
        await world.runner.runDue()
        let loops = OpenLoopWatchers.loops(world.store.watchers, now: world.now)
        XCTAssertEqual(loops.map(\.title), ["ferry"], "named by the wearer's words, never the headline")
        let finding = try XCTUnwrap(world.store.watchers[0].findings.last)
        world.runner.markSeen([WatchRunner.identifier(finding)])
        XCTAssertTrue(OpenLoopWatchers.loops(world.store.watchers, now: world.now).isEmpty)
    }

    func testTheDigestSaysWhenItHasShownOne() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("WatchSurfacesTests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let digest = NotificationDigestService(storageURL: file)
        var seen: Set<String> = []
        digest.watcherItemsSeen = { seen.formUnion($0) }
        digest.ingest(id: "watch-1", source: .watcher, title: "Ferry back", priority: .medium, isOutsideText: true)
        XCTAssertFalse(NotificationDigestService.mayReachModel(Digest(items: digest.items, overflowCount: 0)))
        digest.dismissItem(id: "watch-1")
        XCTAssertEqual(seen, ["watch-1"])
    }

    // MARK: The screen

    func testARowSaysWhyItIsNotChecked() {
        var watcher = Watcher(kind: .topic, words: "ferry", createdAt: WatchMatcherTests.at(1, 9))
        func row(_ conditions: WatchPlanner.Conditions = .init()) -> WatcherRow {
            WatcherRow(watcher, conditions: conditions, now: WatchMatcherTests.at(2, 9), calendar: WatchMatcherTests.calendar)
        }
        XCTAssertEqual(row().status, "Not checked yet")
        var medical = WatchPlanner.Conditions()
        medical.medical = true
        XCTAssertEqual(row(medical).status, "Not checked in Medical Compliance mode")
        watcher.isPaused = true
        XCTAssertEqual(row(medical).status, "Paused")
    }
}
