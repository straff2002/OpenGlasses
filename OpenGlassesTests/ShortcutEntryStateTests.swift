import XCTest
@testable import OpenGlasses

/// An entry's state comes only from what the wearer did and what a check learned.
final class ShortcutEntryStateTests: XCTestCase {

    private typealias States = ShortcutEntryStates

    private let entry = ShortcutEntryStateTests.entry(version: 3)
    private let earlier = Date(timeIntervalSince1970: 1_000)
    private let now = Date(timeIntervalSince1970: 2_000)

    private static func entry(version: Int) -> ShortcutEntry {
        ShortcutEntry(id: "example_read", shortcutName: "Avenkin Example Read", title: "Example",
                      description: "Example", group: "messages", inputs: [], effect: .readsPrivateText,
                      touches: "Example", version: version, minimumOS: "26", source: .file("Example.shortcut"),
                      runsLocked: true)
    }

    private func answered(_ version: Int, added: Bool = true) -> ShortcutEntryRecord {
        ShortcutEntryRecord(added: added, lastCheck: .init(result: .answered, version: version, at: earlier))
    }

    private var missing: ShortcutEntryRecord {
        ShortcutEntryRecord(added: true, lastCheck: .init(result: .notFound, version: nil, at: earlier))
    }

    private let justAdded = ShortcutEntryRecord(added: true, lastCheck: nil)

    private func state(after event: States.Event, from record: ShortcutEntryRecord?) -> ShortcutEntryState {
        States.state(of: States.applying(event, to: record, entry: entry), entry: entry)
    }

    private func right(_ version: Int) -> States.Event {
        .checked(.answered(name: "Avenkin Example Read", version: version), at: now)
    }

    // MARK: - The transition table

    func testTheStartingRecordsAreInTheStatesTheyAreNamedFor() {
        XCTAssertEqual(States.state(of: nil, entry: entry), .notAdded)
        XCTAssertEqual(States.state(of: .init(added: false, lastCheck: nil), entry: entry), .notAdded)
        XCTAssertEqual(States.state(of: justAdded, entry: entry), .addedNotChecked)
        XCTAssertEqual(States.state(of: answered(3), entry: entry), .ready(installed: 3))
        XCTAssertEqual(States.state(of: answered(4), entry: entry), .ready(installed: 4))
        XCTAssertEqual(States.state(of: answered(2), entry: entry), .updateAvailable(installed: 2, offered: 3))
        XCTAssertEqual(States.state(of: missing, entry: entry), .notFound)
    }

    func testFromNotAdded() {
        XCTAssertEqual(state(after: .addOpened, from: nil), .addedNotChecked)
        XCTAssertEqual(state(after: right(3), from: nil), .ready(installed: 3))
        XCTAssertEqual(state(after: right(2), from: nil), .updateAvailable(installed: 2, offered: 3))
        XCTAssertEqual(state(after: .checked(.wrongAnswer, at: now), from: nil), .notFound)
        XCTAssertEqual(state(after: .checked(.failed, at: now), from: nil), .notFound)
        XCTAssertEqual(state(after: .removed, from: nil), .notAdded)
    }

    func testFromAddedAndNotChecked() {
        XCTAssertEqual(state(after: .addOpened, from: justAdded), .addedNotChecked)
        XCTAssertEqual(state(after: right(3), from: justAdded), .ready(installed: 3))
        XCTAssertEqual(state(after: right(2), from: justAdded), .updateAvailable(installed: 2, offered: 3))
        XCTAssertEqual(state(after: .checked(.wrongAnswer, at: now), from: justAdded), .notFound)
        XCTAssertEqual(state(after: .checked(.failed, at: now), from: justAdded), .notFound)
        XCTAssertEqual(state(after: .removed, from: justAdded), .notAdded)
    }

    func testFromReady() {
        XCTAssertEqual(state(after: .addOpened, from: answered(3)), .ready(installed: 3))
        XCTAssertEqual(state(after: right(4), from: answered(3)), .ready(installed: 4))
        XCTAssertEqual(state(after: right(2), from: answered(3)), .updateAvailable(installed: 2, offered: 3))
        XCTAssertEqual(state(after: .checked(.wrongAnswer, at: now), from: answered(3)), .notFound)
        XCTAssertEqual(state(after: .checked(.failed, at: now), from: answered(3)), .notFound)
        XCTAssertEqual(state(after: .removed, from: answered(3)), .notAdded)
    }

    func testFromUpdateAvailable() {
        XCTAssertEqual(state(after: .addOpened, from: answered(2)), .updateAvailable(installed: 2, offered: 3))
        XCTAssertEqual(state(after: right(3), from: answered(2)), .ready(installed: 3))
        XCTAssertEqual(state(after: right(1), from: answered(2)), .updateAvailable(installed: 1, offered: 3))
        XCTAssertEqual(state(after: .checked(.wrongAnswer, at: now), from: answered(2)), .notFound)
        XCTAssertEqual(state(after: .checked(.failed, at: now), from: answered(2)), .notFound)
        XCTAssertEqual(state(after: .removed, from: answered(2)), .notAdded)
    }

    func testFromNotFound() {
        XCTAssertEqual(state(after: .addOpened, from: missing), .addedNotChecked)
        XCTAssertEqual(state(after: right(3), from: missing), .ready(installed: 3))
        XCTAssertEqual(state(after: right(2), from: missing), .updateAvailable(installed: 2, offered: 3))
        XCTAssertEqual(state(after: .checked(.wrongAnswer, at: now), from: missing), .notFound)
        XCTAssertEqual(state(after: .checked(.failed, at: now), from: missing), .notFound)
        XCTAssertEqual(state(after: .removed, from: missing), .notAdded)
    }

    func testACheckThatLearnedNothingChangesNothing() {
        let records: [ShortcutEntryRecord?] = [nil, .init(added: false, lastCheck: nil), justAdded,
                                               answered(3), answered(2), missing]
        for record in records {
            for outcome in [ShortcutEntryCheckOutcome.cancelled, .noReply, .notRun] {
                XCTAssertEqual(States.applying(.checked(outcome, at: now), to: record, entry: entry), record)
            }
        }
    }

    func testAHigherVersionInTheManifestMakesAnUpdateAvailableWithNoEvent() {
        XCTAssertEqual(States.state(of: answered(3), entry: Self.entry(version: 4)),
                       .updateAvailable(installed: 3, offered: 4))
    }

    // MARK: - What is recorded

    func testARightAnswerIsRecordedAsAddedWithItsVersionAndTime() {
        XCTAssertEqual(States.applying(right(3), to: nil, entry: entry),
                       ShortcutEntryRecord(added: true, lastCheck: .init(result: .answered, version: 3, at: now)))
    }

    func testTheNameIsComparedWithoutCaseOrExtraSpaces() {
        let event = States.Event.checked(.answered(name: " avenkin  EXAMPLE\nread ", version: 3), at: now)
        XCTAssertEqual(state(after: event, from: justAdded), .ready(installed: 3))
    }

    func testARightLookingAnswerWithAnotherNameIsNotFound() {
        let event = States.Event.checked(.answered(name: "Avenkin Example Switch", version: 3), at: now)
        XCTAssertEqual(States.applying(event, to: justAdded, entry: entry),
                       States.applying(.checked(.wrongAnswer, at: now), to: justAdded, entry: entry))
        XCTAssertEqual(state(after: event, from: justAdded), .notFound)
    }

    func testAnAnswerStoredWithoutItsVersionCountsAsNotChecked() {
        var record = answered(3)
        record.lastCheck?.version = nil
        XCTAssertEqual(States.state(of: record, entry: entry), .addedNotChecked)
    }

    // MARK: - Tools and storage

    func testOnlyAReadyEntryBecomesATool() {
        XCTAssertTrue(States.becomesTool(.ready(installed: 3)))
        for state in [ShortcutEntryState.notAdded, .addedNotChecked, .updateAvailable(installed: 2, offered: 3),
                      .notFound] {
            XCTAssertFalse(States.becomesTool(state), "\(state)")
        }
    }

    func testRecordsAreHeldByIDAndForgotten() {
        let store = InMemoryShortcutEntryRecords()
        store.setRecord(justAdded, for: "example_read")
        store.setRecord(missing, for: "example_switch")
        store.setRecord(nil, for: "example_switch")
        XCTAssertEqual(store.records(), ["example_read": justAdded])
    }
}
