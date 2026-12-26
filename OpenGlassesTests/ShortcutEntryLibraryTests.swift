import XCTest
@testable import OpenGlasses

/// The entries on offer, what adding and running do to an entry's state, and where that is kept.
@MainActor
final class ShortcutEntryLibraryTests: XCTestCase {

    private func library() -> ShortcutEntryLibrary {
        ShortcutEntryLibrary(
            manifest: ShortcutEntryFixtures.manifest(ShortcutEntryFixtures.json(id: "example_read", version: 2)),
            records: InMemoryShortcutEntryRecords())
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

    // MARK: - Adding and running

    func testOnChangeFiresOnlyWhenARecordChanged() throws {
        var changes = 0
        let library = library()
        library.onChange = { changes += 1 }
        let entry = try XCTUnwrap(library.entries.first)
        library.remove(entry)
        library.noteRun(entry, ending: .finished)
        XCTAssertEqual(changes, 0, "there was nothing to change")
        library.noteAddOpened(entry)
        XCTAssertEqual(changes, 1)
        library.noteRun(entry, ending: .noReply)
        XCTAssertEqual(changes, 1, "a run that said nothing changes nothing")
        library.noteRun(entry, ending: .finished)
        library.noteRun(entry, ending: .finished)
        library.noteRun(entry, ending: .failed)
        XCTAssertEqual(changes, 2, "only the first run to finish is news")
        library.remove(entry)
        XCTAssertEqual(changes, 3)
        XCTAssertEqual(library.state(of: entry), .notAdded)
    }

    /// Adding makes an entry a tool, a first run that fails takes it away, and the wearer can give
    /// it back or stop it.
    func testAnEntryIsAToolFromBeingAddedUntilItsFirstRunFailsOrItIsRemoved() throws {
        let registry = NativeToolRegistry(locationService: LocationService())
        let library = library()
        library.onChange = { [weak library] in library?.registerTools(in: registry) }
        let entry = try XCTUnwrap(library.entries.first)
        func isATool() -> Bool { registry.hasTool(named: "shortcut_example_read") }
        XCTAssertFalse(isATool())
        library.noteAddOpened(entry)
        XCTAssertTrue(isATool())
        library.noteRun(entry, ending: .failed)
        XCTAssertFalse(isATool())
        XCTAssertEqual(library.state(of: entry), .didNotRun)
        library.useAgain(entry)
        XCTAssertTrue(isATool())
        library.noteRun(entry, ending: .finished)
        library.noteRun(entry, ending: .failed)
        XCTAssertTrue(isATool(), "it has worked, so a later error is that run's own")
        library.remove(entry)
        XCTAssertFalse(isATool())
    }

    // MARK: - The store

    func testRecordsAreKeptAndForgotten() throws {
        let suite = "ShortcutEntryLibraryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(ShortcutEntryRecordStore(defaults: defaults).records(), [:])
        let worked = ShortcutEntryFixtures.added(3, run: .finished)
        let opened = ShortcutEntryFixtures.added(3)
        ShortcutEntryRecordStore(defaults: defaults).setRecord(worked, for: "example_read")
        ShortcutEntryRecordStore(defaults: defaults).setRecord(opened, for: "example_send")
        XCTAssertEqual(ShortcutEntryRecordStore(defaults: defaults).records(),
                       ["example_read": worked, "example_send": opened])

        let store = ShortcutEntryRecordStore(defaults: defaults)
        store.setRecord(nil, for: "example_read")
        store.setRecord(nil, for: "example_send")
        XCTAssertNil(defaults.data(forKey: ShortcutEntryRecordStore.key), "nothing is left behind")

        defaults.set(Data("not records".utf8), forKey: ShortcutEntryRecordStore.key)
        XCTAssertEqual(store.records(), [:])
    }
}
