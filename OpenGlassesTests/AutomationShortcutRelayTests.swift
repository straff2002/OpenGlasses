import XCTest
@testable import OpenGlasses

/// The relay itself: a run goes out once, waits, and is withdrawn when nobody comes for it.
@MainActor
final class AutomationShortcutRelayTests: XCTestCase {

    private final class Records: ShortcutRelayRecordStoring {
        var record: ShortcutRelayRecord?
        init(_ record: ShortcutRelayRecord? = nil) { self.record = record }
    }

    /// Waits that end when the test says so. A sleeper is named by its length.
    private actor Clock {
        private var due: Set<TimeInterval> = []
        private var sleepers: [TimeInterval: [CheckedContinuation<Void, Never>]] = [:]

        func sleep(_ seconds: TimeInterval) async {
            if due.contains(seconds) { return }
            await withCheckedContinuation { sleepers[seconds, default: []].append($0) }
        }

        func pass(_ seconds: TimeInterval) {
            due.insert(seconds)
            sleepers.removeValue(forKey: seconds)?.forEach { $0.resume() }
        }

        func passEverything() {
            for seconds in Array(sleepers.keys) { pass(seconds) }
        }
    }

    private let ready = ShortcutRelayRecord(testedVersion: 1)
    private var clock = Clock()
    private var posted: [String] = []
    private var cleared: [String] = []
    private var ids = 0

    override func setUp() async throws {
        clock = Clock()
        posted = []
        cleared = []
        ids = 0
    }

    /// Lets go of whatever still sleeps, so no continuation is left hanging.
    override func tearDown() async throws {
        await clock.passEverything()
    }

    private func relay(_ records: Records, allowed: Bool = true, posts: Bool = true) -> AutomationShortcutRelay {
        let clock = clock
        var around = AutomationShortcutRelay.Surroundings()
        around.isAllowed = { allowed }
        around.post = { [weak self] id in
            self?.posted.append(id)
            return posts
        }
        around.clear = { [weak self] id in self?.cleared.append(id) }
        around.sleep = { await clock.sleep($0) }
        around.now = { Date(timeIntervalSince1970: 100) }
        around.newID = { [weak self] in
            self?.ids += 1
            return "run-\(self?.ids ?? 0)"
        }
        return AutomationShortcutRelay(records: records, surroundings: around)
    }

    private func start(_ relay: AutomationShortcutRelay, _ name: String = "Avenkin Example Read",
                       input: String? = "{}") async -> Task<ShortcutRelayAnswer, Never> {
        let before = posted.count
        let run = Task { await relay.run(shortcutName: name, input: input, timeout: 20) }
        await until { self.posted.count > before }
        return run
    }

    private func until(_ met: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<10_000 where !met() { await Task.yield() }
        XCTAssertTrue(met(), "never happened", file: file, line: line)
    }

    private func handedOut(_ text: String) throws -> [String: String] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: String])
    }

    // MARK: - A run

    func testARunGoesOutOnceAndItsResultComesBack() async throws {
        let relay = relay(Records(ready))
        let run = await start(relay, input: "words")
        let out = try handedOut(relay.next(forRelayVersion: 1))
        XCTAssertEqual(out, ["id": "run-1", "name": "Avenkin Example Read", "input": "words"])
        XCTAssertEqual(relay.next(forRelayVersion: 1), ShortcutRelayHandout.nothing, "handed out once")
        relay.handBack(requestID: "run-1", result: "found it")
        let answer = await run.value
        XCTAssertEqual(answer, .answered(.init(text: "found it", ending: .finished)))
        XCTAssertEqual(posted, ["run-1"])
        XCTAssertEqual(cleared, ["run-1"], "the notification goes with the run")
    }

    func testAShortcutThatReturnedNothingStillFinished() async {
        let relay = relay(Records(ready))
        let run = await start(relay)
        _ = relay.next(forRelayVersion: 1)
        relay.handBack(requestID: "run-1", result: "")
        let answer = await run.value
        XCTAssertEqual(answer, .answered(.init(text: ShortcutCallbackManager.finishedWithoutOutput, ending: .finished)))
    }

    func testARunNobodyCameForIsWithdrawnBeforeItIsReported() async {
        let records = Records(ready)
        let relay = relay(records)
        let run = await start(relay)
        await clock.pass(AutomationShortcutRelay.collectTimeout)
        let answer = await run.value
        XCTAssertEqual(answer, .notTaken)
        XCTAssertEqual(relay.next(forRelayVersion: 1), ShortcutRelayHandout.nothing, "it may be running another way by now")
        XCTAssertEqual(cleared, ["run-1"])
    }

    func testARunThatWasCollectedIsWaitedForAndThenItsOutcomeIsUnknown() async {
        let relay = relay(Records(ready))
        let run = await start(relay)
        _ = relay.next(forRelayVersion: 1)
        await clock.pass(AutomationShortcutRelay.collectTimeout)
        for _ in 0..<200 { await Task.yield() }
        XCTAssertEqual(cleared, [], "collected in time, so still waiting")
        await clock.pass(20)
        let answer = await run.value
        XCTAssertEqual(answer, .takenNoAnswer)
        relay.handBack(requestID: "run-1", result: "late")
        XCTAssertEqual(relay.next(forRelayVersion: 1), ShortcutRelayHandout.nothing)
    }

    func testAResultForAnotherRunDoesNotEndThisOne() async {
        let relay = relay(Records(ready))
        let first = await start(relay, "First")
        let second = await start(relay, "Second")
        _ = relay.next(forRelayVersion: 1)
        relay.handBack(requestID: "run-2", result: "not out yet")
        relay.handBack(requestID: "made-up", result: "nobody's")
        _ = relay.next(forRelayVersion: 1)
        relay.handBack(requestID: "run-2", result: "second")
        relay.handBack(requestID: "run-1", result: "first")
        let answers = await [first.value, second.value]
        XCTAssertEqual(answers, [.answered(.init(text: "first", ending: .finished)),
                                 .answered(.init(text: "second", ending: .finished))])
    }

    func testWithoutNotificationsNothingWaits() async {
        let records = Records(ready)
        let relay = relay(records, posts: false)
        let answer = await relay.run(shortcutName: "Avenkin Example Read", input: nil, timeout: 20)
        XCTAssertEqual(answer, .notTaken)
        XCTAssertEqual(relay.next(forRelayVersion: 1), ShortcutRelayHandout.nothing)
        XCTAssertEqual(records.record?.missed, 0, "the relay had no chance to come")
    }

    func testACancelledRunIsWithdrawn() async {
        let relay = relay(Records(ready))
        let run = await start(relay)
        run.cancel()
        let answer = await run.value
        XCTAssertEqual(answer, .notTaken)
        XCTAssertEqual(relay.next(forRelayVersion: 1), ShortcutRelayHandout.nothing)
    }

    // MARK: - Its standing

    func testTwoRunsNobodyCameForStopTheWaiting() async {
        let records = Records(ready)
        let relay = relay(records)
        await clock.pass(AutomationShortcutRelay.collectTimeout)
        for expected in [ShortcutRelayStanding.ready, .setUpNotTested] {
            let answer = await relay.run(shortcutName: "Avenkin Example Read", input: nil, timeout: 20)
            XCTAssertEqual(answer, .notTaken)
            XCTAssertEqual(relay.standing, expected)
        }
    }

    func testItIsNotSetUpWhereItsScreenIsNotShown() {
        XCTAssertEqual(relay(Records(ready)).standing, .ready)
        XCTAssertEqual(relay(Records(ready), allowed: false).standing, .notSetUp)
    }

    func testARelayTooOldIsGivenNothing() async throws {
        let records = Records(ready)
        let relay = relay(records)
        let run = await start(relay)
        XCTAssertEqual(relay.next(forRelayVersion: ShortcutRelayStandings.oldestServed - 1), ShortcutRelayHandout.nothing)
        XCTAssertEqual(records.record?.lastVersion, ShortcutRelayStandings.oldestServed - 1)
        XCTAssertEqual(try handedOut(relay.next(forRelayVersion: 1))["id"], "run-1", "still waiting for one that will do")
        XCTAssertEqual(records.record?.lastAsked, Date(timeIntervalSince1970: 100))
        relay.handBack(requestID: "run-1", result: "x")
        _ = await run.value
    }

    // MARK: - The test

    private func tested(_ relay: AutomationShortcutRelay, front: String?, ending: ShortcutRunner.Ending = .finished,
                        notifications: Bool = true, byItself: String?, collects: Bool = true) async -> ShortcutRelayTestOutcome {
        await ShortcutRelayTest(
            relay: relay,
            runInFront: {
                if let front { self.serve(relay, front) }
                return ending
            },
            notificationsAllowed: { notifications },
            post: { _ in
                if let byItself {
                    self.serve(relay, byItself)
                } else if collects {
                    _ = relay.next(forRelayVersion: 1)
                }
                return true
            }).run()
    }

    /// What the relay Shortcut does with one run: here the run is the relay itself, which asks too.
    private func serve(_ relay: AutomationShortcutRelay, _ result: String) {
        let out = (try? handedOut(relay.next(forRelayVersion: 1))) ?? [:]
        XCTAssertEqual(out["name"], AutomationShortcutRelay.shortcutName)
        XCTAssertEqual(relay.next(forRelayVersion: 1), ShortcutRelayHandout.nothing, "nothing for the one inside")
        relay.handBack(requestID: out["id"] ?? "", result: result)
    }

    func testTheTestPassesOnlyWhenBothStepsAnswer() async {
        let records = Records()
        let relay = relay(records)
        let outcome = await tested(relay, front: AutomationShortcutRelay.idleReply, byItself: AutomationShortcutRelay.idleReply + "\n")
        XCTAssertEqual(outcome, .passed(version: 1))
        XCTAssertEqual(relay.standing, .ready)
    }

    func testTheTestSaysWhichStepFailed() async {
        await clock.pass(AutomationShortcutRelay.collectTimeout)
        await clock.pass(ShortcutRunner.relayAnswerTimeout)
        let good = AutomationShortcutRelay.idleReply
        let table: [(ShortcutRelayTestOutcome, front: String?, ending: ShortcutRunner.Ending, notifications: Bool,
                     byItself: String?, collects: Bool)] = [
            (.notificationsOff, good, .finished, false, good, true),
            (.notFound, nil, .failed, true, good, true),
            (.notFound, "Something Else", .finished, true, good, true),
            (.unfinished, nil, .noReply, true, good, true),
            (.unfinished, nil, .cancelled, true, good, true),
            (.notStarted, good, .finished, true, nil, false),
            (.startedNoAnswer, good, .finished, true, nil, true)
        ]
        for row in table {
            let records = Records(ready)
            let relay = relay(records)
            let outcome = await tested(relay, front: row.front, ending: row.ending, notifications: row.notifications,
                                       byItself: row.byItself, collects: row.collects)
            XCTAssertEqual(outcome, row.0)
            XCTAssertNotEqual(relay.standing, .ready, "\(row.0)")
            XCTAssertFalse(ShortcutRelayWording.outcome(outcome).isEmpty)
        }
    }

    func testTheScreenFollowsAddTestAndStop() async {
        let relay = relay(Records())
        let test = ShortcutRelayTest(
            relay: relay,
            runInFront: { self.serve(relay, AutomationShortcutRelay.idleReply); return .finished },
            notificationsAllowed: { true },
            post: { _ in self.serve(relay, AutomationShortcutRelay.idleReply); return true })
        let model = ShortcutRelaySetupModel(relay: relay, test: test)
        XCTAssertEqual(model.standing, .notSetUp)
        model.noteAddOpened()
        XCTAssertEqual(model.standing, .setUpNotTested)
        await model.runTest()
        XCTAssertEqual(model.outcome, .passed(version: 1))
        XCTAssertEqual(model.standing, .ready)
        XCTAssertFalse(model.isTesting)
        model.stopUsing()
        XCTAssertEqual(model.standing, .notSetUp)
        XCTAssertNil(model.outcome)
    }

    // MARK: - The notification

    func testTheNotificationIsQuietAndSaysNothingAboutTheRun() {
        let content = ShortcutRelayNotification.content()
        XCTAssertEqual(content.title, "Avenkin Relay", "written into the Shortcut wearers added: never change it")
        XCTAssertNil(content.sound)
        XCTAssertEqual(content.interruptionLevel, .passive)
        XCTAssertTrue(content.userInfo.isEmpty)
        XCTAssertEqual(JobSendNotificationRouter.presentation(identifier: ShortcutRelayNotification.identifier(for: "a")), [.list])
    }

    /// The wearer's automation looks for a title that contains this one, so a second notification
    /// with it would start the relay for nothing.
    func testNoOtherSourceUsesTheTitle() throws {
        let using = SourceTree.appSources().filter { $0.text.contains("\"\(ShortcutRelayNotification.title)\"") }
            .map(\.path)
        XCTAssertEqual(Set(using), ["Services/ShortcutEntries/ShortcutRelayNotification.swift",
                                    "Services/ShortcutEntries/ShortcutRelay.swift"])
    }

    // MARK: - The Shortcut in the app

    func testTheSignedFileIsInTheAppUnderItsOwnName() throws {
        let url = try XCTUnwrap(ShortcutRelaySetupModel.file())
        XCTAssertEqual(url.lastPathComponent, AutomationShortcutRelay.shortcutName + ".shortcut")
        XCTAssertEqual(try Data(contentsOf: url).prefix(4), Data("AEA1".utf8), "not signed")
    }

    func testTheScriptAndTheAppAgree() throws {
        let script = try String(contentsOf: SourceTree.repoRoot.appendingPathComponent("Scripts/make-shortcut-relay.py"),
                                encoding: .utf8)
        XCTAssertTrue(script.contains("NAME, VERSION, RUNS = \"\(AutomationShortcutRelay.shortcutName)\", "
            + "\(ShortcutRelayStandings.currentVersion), "))
        XCTAssertTrue(script.contains("TITLE = \"\(ShortcutRelayNotification.title)\""))
        XCTAssertTrue(script.contains("IDLE = \"\(AutomationShortcutRelay.idleReply)\""))
        // The owner's rule (2026-12-26): no Shortcut has a step for the app to test it.
        XCTAssertFalse(script.contains("TEST_INPUT"))
        // The steps name our actions and their parameters: renaming either breaks a relay already added.
        for name in [String(describing: GetNextShortcutRunIntent.self), String(describing: HandBackShortcutResultIntent.self)] {
            XCTAssertTrue(script.contains("\"\(name)\""), name)
        }
        let intents = try XCTUnwrap(SourceTree.appSource("App/Intents/ShortcutRelayIntents.swift")).text
        for parameter in ["var relayVersion: Int", "var run: String", "var result: String?"] {
            XCTAssertTrue(intents.contains(parameter), parameter)
        }
        XCTAssertTrue(script.contains("relayVersion=VERSION"))
        XCTAssertTrue(script.contains("run=text(run), result=text(result)"))
    }

    func testTheActionsRunInTheBackgroundWithThePhoneLocked() {
        XCTAssertFalse(GetNextShortcutRunIntent.openAppWhenRun)
        XCTAssertFalse(HandBackShortcutResultIntent.openAppWhenRun)
        XCTAssertEqual(GetNextShortcutRunIntent.authenticationPolicy, .alwaysAllowed)
        XCTAssertEqual(HandBackShortcutResultIntent.authenticationPolicy, .alwaysAllowed)
    }
}
