import XCTest
@testable import OpenGlasses

/// Asking about a notification that was just said: what is held, for how long, and who gets it.
@MainActor
final class SpokenNotificationsTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_000_000)
    private var allowed = true
    private var hipaa = false
    private var answers = false

    override func setUp() {
        super.setUp()
        hipaa = Config.hipaaMode
        answers = Config.answerAboutNotifications
        SpokenNotifications.shared.deleteAll()
    }

    override func tearDown() {
        SpokenNotifications.shared.deleteAll()
        Config.hipaaMode = hipaa
        Config.answerAboutNotifications = answers
        super.tearDown()
    }

    private func store() -> SpokenNotifications {
        SpokenNotifications(isAllowed: { self.allowed }, clock: { self.now })
    }

    // MARK: - What is held

    func testNothingIsHeldUntilTheWearerChoosesIt() {
        allowed = false
        let store = store()
        XCTAssertNil(store.add("Messages: running late", app: "Messages"))
        XCTAssertEqual(store.recent, [])
    }

    func testItIsGoneAfterFiveMinutes() {
        let store = store()
        XCTAssertNotNil(store.add("Messages: running late", app: "Messages"))
        now += SpokenNotifications.lifetime - 1
        XCTAssertEqual(store.recent.map(\.words), ["Messages: running late"])
        now += 1
        XCTAssertEqual(store.recent, [])
    }

    func testSwitchingItOffEmptiesIt() {
        let store = store()
        _ = store.add("Messages: running late", app: "Messages")
        allowed = false
        XCTAssertEqual(store.recent, [])
        allowed = true
        XCTAssertEqual(store.recent, [], "switching it on again brings nothing back")
    }

    func testOnlyTheLastFewAreHeldNewestFirst() {
        let store = store()
        for index in 0...SpokenNotifications.limit { _ = store.add("Line \(index)", app: nil) }
        XCTAssertEqual(store.recent.count, SpokenNotifications.limit)
        XCTAssertEqual(store.recent.first?.words, "Line \(SpokenNotifications.limit)")
        XCTAssertFalse(store.recent.contains { $0.words == "Line 0" })
    }

    func testOneThatWasNotSaidIsTakenOut() throws {
        let store = store()
        _ = store.add("Heard", app: nil)
        store.remove(try XCTUnwrap(store.add("Not heard", app: nil)))
        XCTAssertEqual(store.recent.map(\.words), ["Heard"])
    }

    func testAnAppSwitchedOffOrRemovedTakesItsWordsWithIt() throws {
        Config.hipaaMode = false
        Config.answerAboutNotifications = true
        let suite = "SpokenNotificationsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let apps = NotificationReadoutApps(defaults: defaults)
        apps.record(.said, for: "Messages")
        let app = try XCTUnwrap(apps.all.first)
        let shared = SpokenNotifications.shared

        _ = shared.add("Messages: one", app: "messages")
        _ = shared.add("Mail: two", app: "Mail")
        apps.setOn(false, for: app)
        XCTAssertEqual(shared.recent.map(\.words), ["Mail: two"])

        _ = shared.add("Messages: three", app: "Messages")
        apps.forget(app)
        XCTAssertFalse(shared.recent.contains { $0.words == "Messages: three" })

        _ = shared.add("Mail: four", app: "Mail")
        apps.deleteAll()
        XCTAssertEqual(shared.recent, [])
    }

    func testItIsOffToBeginWithAndUnderMedicalCompliance() {
        UserDefaults.standard.removeObject(forKey: "answerAboutNotifications")
        Config.hipaaMode = false
        XCTAssertFalse(SpokenNotifications.isSwitchedOn)
        Config.answerAboutNotifications = true
        XCTAssertTrue(SpokenNotifications.isSwitchedOn)
        Config.hipaaMode = true
        XCTAssertFalse(SpokenNotifications.isSwitchedOn)
    }

    // MARK: - The tool

    func testTheToolIsThereOnlyWhileThereIsSomethingToAskAbout() async throws {
        let store = store()
        let tool = SpokenNotificationTool(notifications: store, clock: { self.now })
        XCTAssertFalse(tool.isOfferedNow)
        _ = store.add("Messages: running late", app: "Messages")
        XCTAssertTrue(tool.isOfferedNow)
        XCTAssertFalse(tool.description.contains("running late"), "the words wait for the question")
        XCTAssertFalse(tool.description.contains("Messages"))

        now += 130
        let answer = try await tool.execute(args: [:])
        XCTAssertTrue(answer.contains("- 2 minutes ago: Messages: running late"), answer)

        now += SpokenNotifications.lifetime
        XCTAssertFalse(tool.isOfferedNow)
        let late = try await tool.execute(args: [:])
        XCTAssertEqual(late, SpokenNotificationTool.nothingRecent)
    }

    func testTheRegistryOffersItOnlyThen() {
        Config.hipaaMode = false
        Config.answerAboutNotifications = true
        let registry = NativeToolRegistry(locationService: LocationService())
        XCTAssertFalse(registry.toolNames.contains(SpokenNotificationTool.toolName))
        _ = SpokenNotifications.shared.add("Messages: running late", app: "Messages")
        XCTAssertTrue(registry.toolNames.contains(SpokenNotificationTool.toolName))
        Config.hipaaMode = true
        XCTAssertFalse(registry.toolNames.contains(SpokenNotificationTool.toolName))
    }

    /// Run out between being offered and being called, it must not be passed to a server or the gateway.
    func testALateCallGoesNowhereElse() async {
        let router = NativeToolRouter(registry: NativeToolRegistry(locationService: LocationService()))
        let call = ResolvedToolCall.root(name: SpokenNotificationTool.toolName, origin: .model)
        XCTAssertEqual(router.dispatchProfile(for: call), .unrouted)
        let outcome = await router.execute(call)
        XCTAssertEqual(outcome, .failedBeforeExecution(reason: SpokenNotificationTool.nothingRecent))
    }

    func testWhatItReturnsIsSomebodyElsesAndPrivate() {
        let name = SpokenNotificationTool.toolName
        XCTAssertTrue(PromptInjectionPolicy.untrustedOutputTools.contains(name))
        XCTAssertEqual(PrivateSpanCheck.privateOutputTools[name], .notifications)
        XCTAssertTrue(VaultOnlyPolicy.isSealed(tool: name))
        XCTAssertEqual(OfflineToolPolicy.availability(of: name), .local)
    }

    // MARK: - The run

    /// Held before the voice starts, so a question that cuts in finds it; taken out if it was never heard.
    func testTheRunHoldsTheLineItSays() throws {
        let run = try XCTUnwrap(SourceTree.appSource("App/Intents/ReadNotificationRun.swift")).text
        let held = try XCTUnwrap(run.range(of: "SpokenNotifications.shared.add(line, app: name)"))
        let said = try XCTUnwrap(run.range(of: "await say(line, app: app"))
        XCTAssertLessThan(held.lowerBound, said.lowerBound)
        XCTAssertTrue(run.contains("result != .said, result != .cutShort { SpokenNotifications.shared.remove(kept) }"))
    }

    /// In memory only: nothing that stores or logs is named beside the words.
    func testTheWordsAreNeverStoredOrLogged() throws {
        let source = try XCTUnwrap(SourceTree.appSource("Services/Notifications/SpokenNotifications.swift")).text
        for word in ["UserDefaults", "FileManager", "PrivacyLog", "Codable", "write(to"] {
            XCTAssertFalse(source.contains(word), word)
        }
    }
}
