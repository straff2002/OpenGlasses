import XCTest
@testable import OpenGlasses

/// The entries on offer, what a check does to an entry's state, and where that is kept.
@MainActor
final class ShortcutEntryLibraryTests: XCTestCase {

    private var asked: [String] = []

    private func library(version: Int = 2, records: any ShortcutEntryRecordStoring = InMemoryShortcutEntryRecords(),
                         reply: String = "", ending: ShortcutRunner.Ending = .finished) -> ShortcutEntryLibrary {
        ShortcutEntryLibrary(
            manifest: ShortcutEntryFixtures.manifest(ShortcutEntryFixtures.json(id: "example_read", version: version)),
            records: records,
            run: { [weak self] name, input in
                self?.asked.append("\(name)|\(input)")
                return (reply, ending)
            },
            now: { Date(timeIntervalSince1970: 0) })
    }

    // MARK: - The manifest

    func testTheShippedLibraryHasNoProblems() {
        XCTAssertNotNil(ShortcutEntryLibrary.bundledManifest(), "the manifest is in the app")
        XCTAssertEqual(ShortcutEntryLibrary.shared.entries.map(\.id), [
            "read_messages", "mark_conversation", "find_mail", "current_focus", "set_focus", "low_power", "hotspot", "network",
            "background_sounds", "silent_mode", "volume", "announce_notifications", "silence_unknown_callers", "clock_alarm",
            "clock_alarms", "new_clock_alarm", "clock_timer", "stopwatch", "find_notes", "add_to_note", "tick_item", "make_note",
            "pin_note", "screen", "accessibility", "app_time", "journal_entry", "add_to_file", "reading_list",
        ])
        XCTAssertEqual(ShortcutEntryLibrary.shared.problems, [])
    }

    func testOnlyMessagesAndMailAreOrderedAndEveryReadOfOthersWordsIsMarkedAsOne() {
        let entries = ShortcutEntryLibrary.shared.entries
        XCTAssertEqual(entries.filter { $0.newestFirst == true }.map(\.id), ["read_messages", "find_mail"])
        XCTAssertEqual(entries.filter(\.effect.returnsOthersWords).map(\.id),
                       ["read_messages", "find_mail", "find_notes", "app_time", "reading_list"])
        XCTAssertEqual(entries.filter { $0.effect == .sends }.map(\.id), [])
    }

    func testAMissingManifestIsAnEmptyOneAndABadEntryIsAProblem() {
        let missing = ShortcutEntryLibrary(manifest: nil, records: InMemoryShortcutEntryRecords())
        XCTAssertEqual(missing.entries, [])
        XCTAssertEqual(missing.problems, [])
        let bad = ShortcutEntryLibrary(
            manifest: ShortcutEntryFixtures.manifest(ShortcutEntryFixtures.json(id: "example_read", effect: "deletes")),
            records: InMemoryShortcutEntryRecords())
        XCTAssertEqual(bad.entries, [])
        XCTAssertEqual(bad.problems.map(\.kind), [.deletes])
    }

    // MARK: - Checks

    func testACheckMovesTheEntryByHowItEnded() async throws {
        let table: [(String, ShortcutRunner.Ending, ShortcutEntryState)] = [
            ("Avenkin Example Read 2", .finished, .ready(installed: 2)),
            ("Avenkin Example Read 1", .finished, .updateAvailable(installed: 1, offered: 2)),
            ("Avenkin Another 2", .finished, .notFound),
            ("Milk and bread", .finished, .notFound),
            ("words", .failed, .notFound),
            ("words", .cancelled, .addedNotChecked),
            ("words", .noReply, .addedNotChecked),
            ("words", .notRun, .addedNotChecked)
        ]
        for (reply, ending, expected) in table {
            asked = []
            let library = library(reply: reply, ending: ending)
            let entry = try XCTUnwrap(library.entries.first)
            XCTAssertEqual(library.state(of: entry), .notAdded)
            library.noteAddOpened(entry)
            XCTAssertEqual(library.state(of: entry), .addedNotChecked)
            let state = await library.check(entry)
            XCTAssertEqual(state, expected, "\(reply), \(ending)")
            XCTAssertEqual(library.state(of: entry), expected, "\(reply), \(ending)")
            XCTAssertEqual(asked, ["Avenkin Example Read|avenkin-test"])
        }
    }

    func testOnChangeFiresOnlyWhenARecordChanged() async throws {
        var changes = 0
        let learned = library(reply: "Avenkin Example Read 2")
        learned.onChange = { changes += 1 }
        let entry = try XCTUnwrap(learned.entries.first)
        learned.remove(entry)
        XCTAssertEqual(changes, 0, "there was nothing to forget")
        learned.noteAddOpened(entry)
        XCTAssertEqual(changes, 1)
        _ = await learned.check(entry)
        XCTAssertEqual(changes, 2)
        learned.remove(entry)
        XCTAssertEqual(changes, 3)
        XCTAssertEqual(learned.state(of: entry), .notAdded)

        let silent = library(ending: .noReply)
        silent.onChange = { changes += 1 }
        _ = await silent.check(entry)
        XCTAssertEqual(changes, 3, "a check that learned nothing changes nothing")
    }

    func testAnEntryBecomesAToolOnceItAnswersAndStopsWhenRemoved() async throws {
        let registry = NativeToolRegistry(locationService: LocationService())
        let library = library(reply: "Avenkin Example Read 2")
        library.onChange = { [weak library] in library?.registerTools(in: registry) }
        let entry = try XCTUnwrap(library.entries.first)
        library.noteAddOpened(entry)
        XCTAssertFalse(registry.hasTool(named: "shortcut_example_read"))
        _ = await library.check(entry)
        XCTAssertTrue(registry.hasTool(named: "shortcut_example_read"))
        library.remove(entry)
        XCTAssertFalse(registry.hasTool(named: "shortcut_example_read"))
    }

    // MARK: - The store

    func testRecordsAreKeptAndForgotten() throws {
        let suite = "ShortcutEntryLibraryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(ShortcutEntryRecordStore(defaults: defaults).records(), [:])
        let answered = ShortcutEntryFixtures.answered(3)
        let opened = ShortcutEntryRecord(added: true, lastCheck: nil)
        ShortcutEntryRecordStore(defaults: defaults).setRecord(answered, for: "example_read")
        ShortcutEntryRecordStore(defaults: defaults).setRecord(opened, for: "example_send")
        XCTAssertEqual(ShortcutEntryRecordStore(defaults: defaults).records(),
                       ["example_read": answered, "example_send": opened])

        let store = ShortcutEntryRecordStore(defaults: defaults)
        store.setRecord(nil, for: "example_read")
        store.setRecord(nil, for: "example_send")
        XCTAssertNil(defaults.data(forKey: ShortcutEntryRecordStore.key), "nothing is left behind")

        defaults.set(Data("not records".utf8), forKey: ShortcutEntryRecordStore.key)
        XCTAssertEqual(store.records(), [:])
    }
}
