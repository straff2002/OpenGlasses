import XCTest
@testable import OpenGlasses

/// An entry's state comes only from what the wearer added and how its runs went.
final class ShortcutEntryStateTests: XCTestCase {

    private typealias States = ShortcutEntryStates
    private typealias Record = ShortcutEntryRecord

    private let entry = ShortcutEntryStateTests.entry(version: 3)

    private static func entry(version: Int) -> ShortcutEntry {
        ShortcutEntry(id: "example_read", shortcutName: "Avenkin Example Read", title: "Example",
                      description: "Example", group: "messages", inputs: [], effect: .readsPrivateText,
                      touches: "Example", version: version, minimumOS: "26", source: .file("Example.shortcut"),
                      runsLocked: true)
    }

    private let justAdded = Record(version: 3, run: nil)
    private let worked = Record(version: 3, run: .finished)
    private let failed = Record(version: 3, run: .failed)
    private let old = Record(version: 2, run: .finished)

    private var everyRecord: [Record?] { [nil, justAdded, worked, failed, old] }

    // MARK: - States

    func testARecordIsInTheStateItIsNamedFor() {
        XCTAssertEqual(States.state(of: nil, entry: entry), .notAdded)
        XCTAssertEqual(States.state(of: justAdded, entry: entry), .added)
        XCTAssertEqual(States.state(of: worked, entry: entry), .ready)
        XCTAssertEqual(States.state(of: failed, entry: entry), .didNotRun)
        XCTAssertEqual(States.state(of: old, entry: entry), .updateAvailable)
        XCTAssertEqual(States.state(of: Record(version: 2, run: .failed), entry: entry), .updateAvailable)
        XCTAssertEqual(States.state(of: Record(version: 4, run: .finished), entry: entry), .ready)
    }

    func testAHigherVersionInTheManifestMakesAnUpdateAvailableWithNoEvent() {
        XCTAssertEqual(States.state(of: worked, entry: Self.entry(version: 4)), .updateAvailable)
    }

    /// An earlier build kept a flag and a check's answer. Read now, the version is unknown, so the
    /// wearer is told to swap the copy they have rather than to add a second one beside it.
    func testARecordWithNoVersionCountsAsOld() throws {
        let kept = #"{"added": true, "lastCheck": {"result": "answered", "version": 3, "at": 0}}"#
        let record = try JSONDecoder().decode(Record.self, from: Data(kept.utf8))
        XCTAssertEqual(record, Record(version: nil, run: nil))
        XCTAssertEqual(States.state(of: record, entry: entry), .updateAvailable)
    }

    /// Versions were 1, 2 and 3 before they were dates.
    func testAnOldNumberIsBeforeAnyDate() {
        XCTAssertEqual(States.state(of: worked, entry: Self.entry(version: 20261226)), .updateAvailable)
    }

    func testAnEntryIsAToolOnceAddedAndNotWhenItIsOldOrDidNotRun() {
        XCTAssertTrue(States.becomesTool(.added))
        XCTAssertTrue(States.becomesTool(.ready))
        for state in [ShortcutEntryState.notAdded, .updateAvailable, .didNotRun] {
            XCTAssertFalse(States.becomesTool(state), "\(state)")
        }
    }

    // MARK: - Events

    func testAddingIsEnoughFromAnywhereAndTheNewCopyHasNotRun() {
        for record in everyRecord {
            XCTAssertEqual(States.applying(.addOpened, to: record, entry: entry), justAdded)
        }
    }

    func testAFirstRunThatFailsTakesTheEntryBackAndALaterOneDoesNot() {
        XCTAssertEqual(States.applying(.ran(.failed), to: justAdded, entry: entry), failed)
        XCTAssertEqual(States.applying(.ran(.failed), to: failed, entry: entry), failed)
        XCTAssertEqual(States.applying(.ran(.finished), to: justAdded, entry: entry), worked)
        XCTAssertEqual(States.applying(.ran(.finished), to: failed, entry: entry), worked, "set up again")
        XCTAssertEqual(States.applying(.ran(.failed), to: worked, entry: entry), worked)
    }

    func testUseAgainIsAsIfJustAdded() {
        XCTAssertEqual(States.applying(.useAgain, to: failed, entry: entry), justAdded)
    }

    func testARunThatSaysNothingChangesNothing() {
        for record in everyRecord {
            for ending in [ShortcutRunner.Ending.cancelled, .noReply, .notRun] {
                XCTAssertEqual(States.applying(.ran(ending), to: record, entry: entry), record, "\(ending)")
            }
        }
    }

    /// The wearer may stop using an entry while it runs. How the run ended does not bring it back.
    func testNothingButAddingBringsAnEntryIn() {
        for event in [States.Event.ran(.finished), .ran(.failed), .useAgain, .removed] {
            XCTAssertNil(States.applying(event, to: nil, entry: entry), "\(event)")
        }
        for record in everyRecord {
            XCTAssertNil(States.applying(.removed, to: record, entry: entry))
        }
    }

    // MARK: - Storage

    func testRecordsAreHeldByIDAndForgotten() {
        let store = InMemoryShortcutEntryRecords()
        store.setRecord(justAdded, for: "example_read")
        store.setRecord(failed, for: "example_switch")
        store.setRecord(nil, for: "example_switch")
        XCTAssertEqual(store.records(), ["example_read": justAdded])
    }
}
