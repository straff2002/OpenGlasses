import XCTest
@testable import OpenGlasses

/// The apps a notification came from: each one's switch and how its last one went. Never the words.
@MainActor
final class NotificationReadoutAppsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private let start = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() {
        super.setUp()
        suiteName = "NotificationReadoutAppsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    /// A new one each time, so every read comes from what was stored.
    private var store: NotificationReadoutApps { NotificationReadoutApps(defaults: defaults) }

    func testAnAppIsOnUntilItIsSwitchedOff() throws {
        XCTAssertTrue(store.isOn("Doorbell"), "never heard from")
        store.record(.said, for: "Doorbell", at: start)
        XCTAssertTrue(store.isOn("Doorbell"))

        store.setOn(false, for: try XCTUnwrap(store.all.first))
        XCTAssertFalse(store.isOn("Doorbell"))
        XCTAssertTrue(store.isOn("Mail"))

        store.setOn(true, for: try XCTUnwrap(store.all.first))
        XCTAssertTrue(store.isOn("Doorbell"))
    }

    func testTheLastResultIsTheOneKept() {
        store.record(.asleep, for: "Doorbell", at: start)
        store.record(.said, for: "Doorbell", at: start.addingTimeInterval(60))
        XCTAssertEqual(store.all, [NotificationReadoutApp(name: "Doorbell", lastAt: start.addingTimeInterval(60),
                                                          lastResult: .said)])
    }

    func testNothingIsRecordedForAnAppThatIsOff() throws {
        store.record(.said, for: "Doorbell", at: start)
        store.setOn(false, for: try XCTUnwrap(store.all.first))
        store.record(.busy, for: "Doorbell", at: start.addingTimeInterval(60))
        XCTAssertEqual(store.all.first?.lastResult, .said)
        XCTAssertEqual(store.all.first?.lastAt, start)
    }

    func testTheOneHeardFromLongestAgoIsDropped() {
        for index in 0..<NotificationReadoutApps.limit {
            store.record(.said, for: "App \(index)", at: start.addingTimeInterval(Double(index)))
        }
        store.record(.said, for: "App 0", at: start.addingTimeInterval(1_000))
        XCTAssertEqual(store.all.count, NotificationReadoutApps.limit)

        store.record(.said, for: "One more", at: start.addingTimeInterval(1_001))
        let names = store.all.map(\.name)
        XCTAssertEqual(names.count, NotificationReadoutApps.limit)
        XCTAssertTrue(names.contains("One more"))
        XCTAssertTrue(names.contains("App 0"), "heard from again since")
        XCTAssertFalse(names.contains("App 1"))
    }

    /// Dropping it would have its notifications said again.
    func testAnAppThatIsOffIsNotDropped() throws {
        store.record(.said, for: "Off", at: start)
        store.setOn(false, for: try XCTUnwrap(store.all.first))
        for index in 0..<NotificationReadoutApps.limit {
            store.record(.said, for: "App \(index)", at: start.addingTimeInterval(Double(index + 1)))
        }
        XCTAssertEqual(store.all.count, NotificationReadoutApps.limit)
        XCTAssertFalse(store.isOn("Off"))
        XCTAssertFalse(store.all.contains { $0.name == "App 0" })
    }

    func testOneAppHoweverItsNameIsWritten() throws {
        store.record(.asleep, for: " eufy\n Security ", at: start)
        store.record(.said, for: "EUFY security", at: start.addingTimeInterval(1))
        XCTAssertEqual(store.all.map(\.name), ["eufy Security"])
        XCTAssertEqual(store.all.first?.lastResult, .said)
        store.setOn(false, for: try XCTUnwrap(store.all.first))
        XCTAssertFalse(store.isOn("Eufy Security\t"))
    }

    func testALongNameIsCut() {
        let long = String(repeating: "a", count: 200)
        store.record(.said, for: long, at: start)
        store.record(.busy, for: long, at: start)
        XCTAssertEqual(store.all.map(\.name), [String(repeating: "a", count: NotificationReadoutApps.maxNameCharacters)])
    }

    func testWithoutANameNothingIsRecorded() {
        for missing in [nil, "", " \n\t "] as [String?] {
            store.record(.said, for: missing, at: start)
            XCTAssertTrue(store.isOn(missing))
        }
        XCTAssertTrue(store.all.isEmpty)
        XCTAssertNil(defaults.data(forKey: NotificationReadoutApps.key))
    }

    func testAForgottenAppIsGoneAndOnAgain() throws {
        store.record(.said, for: "Doorbell", at: start)
        store.record(.said, for: "Mail", at: start)
        let doorbell = try XCTUnwrap(store.all.first { $0.name == "Doorbell" })
        store.setOn(false, for: doorbell)
        store.forget(doorbell)
        XCTAssertEqual(store.all.map(\.name), ["Mail"])
        XCTAssertTrue(store.isOn("Doorbell"))
    }

    func testDeleteAllLeavesNothing() {
        store.record(.said, for: "Doorbell", at: start)
        store.deleteAll()
        XCTAssertTrue(store.all.isEmpty)
        XCTAssertNil(defaults.data(forKey: NotificationReadoutApps.key))
    }

    /// The store takes no text but the name. What it writes is four fields, none of them the words'.
    func testOnlyTheNameTheSwitchTheTimeAndTheResultAreStored() throws {
        store.record(.said, for: "Doorbell", at: start)
        let data = try XCTUnwrap(defaults.data(forKey: NotificationReadoutApps.key))
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(Set(try XCTUnwrap(rows.first).keys), ["name", "isOn", "lastAt", "lastResult"])
    }

    func testEveryResultHasALineWithItsTime() {
        let time = start.formatted(date: .omitted, time: .shortened)
        let lines = NotificationReadoutResult.allCases.map {
            NotificationReadoutApp(name: "Doorbell", lastAt: start, lastResult: $0).lastResultLine
        }
        XCTAssertEqual(Set(lines).count, NotificationReadoutResult.allCases.count, "each says something of its own")
        for line in lines { XCTAssertTrue(line.contains(time), line) }
    }

    func testTheStoreIsRegistered() {
        let record = SensitiveStore.notificationReadoutApps.record
        XCTAssertEqual(record.owner, "NotificationReadoutApps")
        XCTAssertEqual(record.deleteSubject, .notSubjectLinked)
        XCTAssertTrue(record.location.contains(NotificationReadoutApps.key))
    }
}
