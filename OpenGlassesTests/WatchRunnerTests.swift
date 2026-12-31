import UserNotifications
import XCTest
@testable import OpenGlasses

/// A fake clock, news and calendar around a real runner and store.
@MainActor
final class WatchWorld {
    var now = WatchMatcherTests.at(2, 9)
    var conditions = WatchPlanner.Conditions()
    var headlines: [String: [WatchHeadline]] = [:]
    var entries: [WatchSource: [WatchEntry]] = [.calendar: [], .reminders: []]
    var readable: Set<WatchSource> = [.calendar, .reminders]
    var newsIsDown = false
    var isQuiet = false
    var canBeHeard = true
    var searches: [String] = []
    var onSearch: (() async -> Void)?
    var posted: [UNNotificationRequest] = []
    var said: [String] = []
    var filed: [WatchFinding] = []
    var recorded: [Bool] = []
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WatchRunnerTests-\(UUID().uuidString)")
    private(set) var store: WatcherStore
    private(set) lazy var runner = makeRunner()

    init() { store = WatcherStore(directory: folder, backupDirectory: folder) }

    private func makeRunner() -> WatchRunner {
        WatchRunner(store: store, seams: .init(
            conditions: { self.conditions },
            news: { @MainActor topic in
                self.searches.append(topic)
                await self.onSearch?()
                if self.newsIsDown { throw URLError(.notConnectedToInternet) }
                return self.headlines[topic] ?? []
            },
            entries: { self.entries },
            askAccess: { self.readable },
            mayNotify: { true },
            post: { self.posted.append($0) },
            isQuiet: { self.isQuiet },
            record: { said, _ in self.recorded.append(said) },
            now: { self.now },
            calendar: { WatchMatcherTests.calendar }))
    }

    /// `AppState` is up. The first pass is made here, so that nothing runs behind the test.
    func openTheApp() async {
        runner.start(host: .init(
            canBeHeard: { self.canBeHeard }, isEngaged: { false },
            say: { line, _ in self.said.append(line); return true },
            file: { finding, _, _ in self.filed.append(finding) }))
        await runner.runDue()
    }

    /// A topic whose first check is behind it, due now.
    func watch(_ words: String) {
        var watcher = Watcher(kind: .topic, words: words, createdAt: now.addingTimeInterval(-86_400))
        watcher.started = [.news]
        store.replace(with: store.watchers + [watcher])
    }

    func publish(_ title: String, about topic: String, minutesAgo: Double = 10) {
        headlines[topic, default: []].append(.init(title: title, publisher: "The Post", published: now.addingTimeInterval(-minutesAgo * 60)))
    }

    func relaunch() {
        store = WatcherStore(directory: folder, backupDirectory: folder)
        runner = makeRunner()
    }
}

/// A pass over the watchers (Plan JO): what is checked, what is kept, and who is told, with a fake
/// clock, news and calendar.
@MainActor
final class WatchRunnerTests: XCTestCase {

    // MARK: Telling

    /// A wake with no app behind it: a notification now, and the digest when the app is next up.
    func testFoundWithNobodyThereItIsOneNotificationAndIsFiledLater() async {
        let world = WatchWorld()
        world.watch("ferry")
        world.publish("Ferry back", about: "ferry")
        let pass = await world.runner.runDue(deadline: world.now.addingTimeInterval(25))
        XCTAssertEqual(pass, .checked(watchers: 1, found: 1, unreachable: 0))
        XCTAssertEqual(world.posted.map(\.content.body), ["Ferry back (The Post)"])
        XCTAssertNotNil(world.posted.first?.content.sound)
        XCTAssertEqual(world.recorded, [false])
        await world.openTheApp()
        XCTAssertEqual(world.filed.map(\.text), ["Ferry back"])
        await world.openTheApp()
        XCTAssertEqual(world.filed.count, 1)
        XCTAssertEqual(world.posted.count, 1)
    }

    func testSaidWhenItCanBeHeardAndThenNeitherNotifiedNorFiled() async {
        let world = WatchWorld()
        await world.openTheApp()
        world.watch("ferry")
        world.publish("Ferry back", about: "ferry")
        await world.runner.runDue()
        XCTAssertEqual(world.said.count, 1)
        XCTAssertTrue(world.posted.isEmpty && world.filed.isEmpty)
        XCTAssertEqual(world.store.watchers[0].findings.map(\.wasHeard), [true])
    }

    func testInQuietHoursItIsSilentAndFiled() async {
        let world = WatchWorld()
        await world.openTheApp()
        world.isQuiet = true
        world.watch("ferry")
        world.publish("Ferry back", about: "ferry")
        await world.runner.runDue()
        XCTAssertTrue(world.said.isEmpty)
        XCTAssertEqual(world.posted.count, 1)
        XCTAssertNil(world.posted[0].content.sound)
        XCTAssertEqual(world.filed.count, 1)
    }

    // MARK: A pass cut short, and one in flight

    func testAPassWithNoTimeLeftStopsAndTheRestAreCheckedNextTimeAndNoneTwice() async {
        let world = WatchWorld()
        ["ferry", "council", "cricket"].forEach(world.watch)
        world.onSearch = { world.now += 8 }
        let deadline = world.now.addingTimeInterval(20)
        let first = await world.runner.runDue(deadline: deadline)
        XCTAssertEqual(first, .cutShort(watchers: 2, found: 0))
        XCTAssertEqual(WatchRunner.outcome(of: first), .didWork)
        XCTAssertNotNil(world.runner.nextBackgroundWake(now: world.now))
        let second = await world.runner.runDue()
        XCTAssertEqual(second, .checked(watchers: 1, found: 0, unreachable: 0))
        XCTAssertEqual(world.searches.sorted(), ["council", "cricket", "ferry"])
    }

    func testASearchTheWakeEndedLeavesItsWatcherDue() async {
        let world = WatchWorld()
        world.watch("ferry")
        world.newsIsDown = true
        var pass: Task<WatchRunner.Pass, Never>?
        world.onSearch = { pass?.cancel() }
        pass = Task { await world.runner.runDue() }
        let result = await pass?.value
        XCTAssertEqual(result, .cutShort(watchers: 0, found: 0))
        XCTAssertNil(world.store.watchers[0].nextCheck)
    }

    func testAPassInFlightIsLeftAlone() async {
        let world = WatchWorld()
        world.watch("ferry")
        var during: WatchRunner.Pass?
        world.onSearch = { during = await world.runner.runDue() }
        let outer = await world.runner.runDue()
        XCTAssertEqual(during, .busy)
        XCTAssertEqual(outer, .checked(watchers: 1, found: 0, unreachable: 0))
        XCTAssertEqual(world.searches, ["ferry"])
    }

    func testNewsThatCannotBeReachedIsTriedAgainInHalfAnHour() async {
        let world = WatchWorld()
        world.watch("ferry")
        world.newsIsDown = true
        let pass = await world.runner.runDue()
        XCTAssertEqual(pass, .checked(watchers: 0, found: 0, unreachable: 1))
        XCTAssertEqual(WatchRunner.outcome(of: pass), .deferred)
        XCTAssertNil(world.store.watchers[0].lastChecked)
        XCTAssertEqual(world.store.watchers[0].nextCheck, world.now.addingTimeInterval(1_800))
    }

    func testOneStoppedWhileItIsBeingCheckedIsNotToldOrBroughtBack() async {
        let world = WatchWorld()
        world.watch("ferry")
        world.publish("Ferry back", about: "ferry")
        world.onSearch = { world.runner.remove(world.store.watchers[0].id) }
        await world.runner.runDue()
        XCTAssertTrue(world.store.watchers.isEmpty)
        XCTAssertTrue(world.posted.isEmpty)
    }

    // MARK: Changing the list

    func testAnExpectationStartsFromWhatIsThereWhenItIsMade() async {
        let world = WatchWorld()
        world.entries[.calendar] = [WatchEntry(title: "Council letter")]
        guard case .added(let watcher, let readable, _) = await world.runner.add(.expectation, "council letter") else { return XCTFail("not added") }
        XCTAssertEqual(readable, [.calendar, .reminders])
        XCTAssertEqual(watcher.started, [.calendar, .reminders])
        await world.runner.runDue()
        XCTAssertTrue(world.posted.isEmpty)
        world.entries[.reminders] = [WatchEntry(title: "Council letter came")]
        world.now += 3_700
        await world.runner.runDue()
        XCTAssertEqual(world.posted.count, 1)
    }

    func testWithNeitherSourceReadableNoExpectationIsMade() async {
        let world = WatchWorld()
        world.readable = []
        let result = await world.runner.add(.expectation, "council letter")
        XCTAssertEqual(result, .noAccess)
        XCTAssertTrue(world.store.watchers.isEmpty)
    }

    func testTheSameWordsAreOneWatcherAndAskingAgainEndsAPause() async {
        let world = WatchWorld()
        world.watch("Fat Freddy's Drop")
        let id = world.store.watchers[0].id
        world.runner.setPaused(true, id)
        guard case .alreadyThere = await world.runner.add(.topic, "fat freddy’s drop") else { return XCTFail("added twice") }
        XCTAssertEqual(world.store.watchers.map(\.isPaused), [false])
        XCTAssertEqual(world.store.watchers[0].toldThrough, world.now, "what came out during the pause is not news")
    }

    // MARK: The file

    func testAFileThatCannotBeReadIsNeverWrittenOver() async throws {
        let world = WatchWorld()
        world.watch("ferry")
        let file = world.folder.appendingPathComponent("watchers.json")
        try Data("[{\"id\": 1}]".utf8).write(to: file)
        world.relaunch()
        XCTAssertTrue(world.store.isUnreadable)
        let pass = await world.runner.runDue()
        XCTAssertEqual(pass, .unreadable)
        XCTAssertEqual(WatchRunner.outcome(of: pass), .deferred)
        let added = await world.runner.add(.topic, "council")
        XCTAssertEqual(added, .notSaved)
        XCTAssertEqual(try Data(contentsOf: file), Data("[{\"id\": 1}]".utf8))
        world.store.deleteAll()
        XCTAssertFalse(world.store.isUnreadable)
    }

    func testForgettingAPersonDropsTheirWatchersAndWhatWasFoundAboutThem() async {
        let world = WatchWorld()
        world.watch("Sam Reid")
        world.watch("ferry")
        world.publish("Ferry captain Sam Reid retires", about: "ferry")
        await world.runner.runDue()
        XCTAssertEqual(world.store.watchers[1].findings.count, 1)
        XCTAssertEqual(world.store.forget(matching: "sam reid"), 2)
        world.relaunch()
        XCTAssertEqual(world.store.watchers.map(\.words), ["ferry"])
        XCTAssertTrue(world.store.watchers[0].findings.isEmpty)
    }
}
