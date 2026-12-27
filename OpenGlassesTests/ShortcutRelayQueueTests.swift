import XCTest
@testable import OpenGlasses

/// The runs waiting for the relay: each handed out once, and withdrawn for good when nobody came.
final class ShortcutRelayQueueTests: XCTestCase {

    private func request(_ id: String, name: String = "Avenkin Example Read", input: String? = nil)
        -> ShortcutRelayQueue.Request {
        .init(id: id, shortcutName: name, input: input)
    }

    func testRunsAreHandedOutOldestFirstAndOnce() {
        var queue = ShortcutRelayQueue()
        XCTAssertNil(queue.handOut())
        queue.add(request("a"))
        queue.add(request("b"))
        XCTAssertEqual(queue.handOut()?.id, "a")
        XCTAssertEqual(queue.handOut()?.id, "b")
        XCTAssertNil(queue.handOut())
    }

    func testAWithdrawnRunIsNeverHandedOut() {
        var queue = ShortcutRelayQueue()
        queue.add(request("a"))
        XCTAssertTrue(queue.isWaiting(id: "a"))
        XCTAssertEqual(queue.close(id: "a"), .notTaken)
        XCTAssertFalse(queue.isWaiting(id: "a"))
        XCTAssertNil(queue.handOut())
    }

    func testARunThatIsOutIsNeverCalledNotTaken() {
        var queue = ShortcutRelayQueue()
        queue.add(request("a"))
        _ = queue.handOut()
        XCTAssertFalse(queue.isWaiting(id: "a"))
        XCTAssertEqual(queue.close(id: "a"), .takenNoAnswer)
    }

    func testAResultIsTakenOnlyForARunThatIsOutAndOnlyOnce() {
        var queue = ShortcutRelayQueue()
        queue.add(request("a"))
        XCTAssertFalse(queue.answer(id: "a", with: "too early"), "it was never handed out")
        _ = queue.handOut()
        XCTAssertFalse(queue.answer(id: "b", with: "someone else's"))
        XCTAssertTrue(queue.answer(id: "a", with: "first"))
        XCTAssertFalse(queue.answer(id: "a", with: "second"))
        XCTAssertEqual(queue.result(id: "a"), "first")
        XCTAssertEqual(queue.close(id: "a"), .answered)
        XCTAssertFalse(queue.answer(id: "a", with: "too late"))
        XCTAssertNil(queue.result(id: "a"))
    }

    // MARK: - How a run is written

    func testTheHandoutIsReadableJSONWhateverIsInIt() throws {
        let awkward = "He said \"yes\"\n{\"id\": \"x\"} é 😀"
        let text = ShortcutRelayHandout.text(for: request("a", name: "My \"own\" one", input: awkward))
        let read = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: String])
        XCTAssertEqual(read, ["id": "a", "name": "My \"own\" one", "input": awkward])
    }

    /// The relay looks for a name: nothing to do has none, and is still a dictionary.
    func testNothingToDoIsADictionaryWithoutAName() throws {
        let read = try JSONSerialization.jsonObject(with: Data(ShortcutRelayHandout.text(for: nil).utf8))
        XCTAssertEqual(read as? [String: String], [:])
        let without = ShortcutRelayHandout.text(for: request("a"))
        XCTAssertFalse(without.contains("input"))
    }

    // MARK: - What is known about the relay

    private func after(_ events: ShortcutRelayStandings.Event...) -> ShortcutRelayRecord? {
        events.reduce(nil) { ShortcutRelayStandings.applying($1, to: $0) }
    }

    func testOnlyAPassedTestMakesItReady() {
        let now = Date(timeIntervalSince1970: 0)
        let table: [(ShortcutRelayRecord?, ShortcutRelayStanding)] = [
            (nil, .notSetUp),
            (after(.addOpened), .setUpNotTested),
            (after(.addOpened, .asked(version: 1, at: now)), .setUpNotTested),
            (after(.addOpened, .passedTest(version: 1)), .ready),
            (after(.passedTest(version: 1), .failedTest), .setUpNotTested),
            (after(.passedTest(version: 1), .addOpened), .setUpNotTested),
            (after(.passedTest(version: ShortcutRelayStandings.oldestServed - 1)), .setUpNotTested),
            (after(.passedTest(version: 1), .removed), .notSetUp)
        ]
        for (record, standing) in table {
            XCTAssertEqual(ShortcutRelayStandings.standing(of: record), standing, "\(String(describing: record))")
        }
    }

    func testAQuietRelayStopsBeingWaitedForUntilItIsTestedAgain() {
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(ShortcutRelayStandings.missesAllowed, 2)
        XCTAssertEqual(ShortcutRelayStandings.standing(of: after(.passedTest(version: 1), .missed)), .ready)
        XCTAssertEqual(ShortcutRelayStandings.standing(of: after(.passedTest(version: 1), .missed, .missed)), .setUpNotTested)
        XCTAssertEqual(ShortcutRelayStandings.standing(
            of: after(.passedTest(version: 1), .missed, .asked(version: 1, at: now), .missed)), .ready, "it came in between")
        XCTAssertEqual(ShortcutRelayStandings.standing(
            of: after(.passedTest(version: 1), .missed, .missed, .passedTest(version: 1))), .ready)
        XCTAssertNil(after(.missed), "a miss is no sign that it was ever set up")
    }

    func testANewVersionIsOfferedToAnOlderRelay() {
        let now = Date(timeIntervalSince1970: 0)
        let current = ShortcutRelayStandings.currentVersion
        XCTAssertFalse(ShortcutRelayStandings.updateAvailable(nil))
        XCTAssertFalse(ShortcutRelayStandings.updateAvailable(after(.asked(version: current, at: now))))
        XCTAssertTrue(ShortcutRelayStandings.updateAvailable(after(.asked(version: current - 1, at: now))))
    }

    @MainActor
    func testTheRecordIsKeptAndHoldsNothingAboutARun() throws {
        let suite = "ShortcutRelayQueueTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutRelayRecordStore(defaults: defaults)
        XCTAssertNil(store.record)
        store.record = ShortcutRelayRecord(testedVersion: 1, lastVersion: 1, lastAsked: Date(timeIntervalSince1970: 5), missed: 1)
        XCTAssertEqual(ShortcutRelayRecordStore(defaults: defaults).record, store.record)
        let data = try XCTUnwrap(defaults.data(forKey: ShortcutRelayRecordStore.key))
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["testedVersion", "lastVersion", "lastAsked", "missed"])
        defaults.set(Data("not a record".utf8), forKey: ShortcutRelayRecordStore.key)
        XCTAssertNil(store.record)
        store.record = nil
        XCTAssertNil(defaults.data(forKey: ShortcutRelayRecordStore.key))
    }
}
