import XCTest
@testable import OpenGlasses

/// The ready-made Shortcuts screen: what it lists, what its buttons do, and that everything the app
/// ships has its words and its file.
@MainActor
final class ShortcutCatalogueTests: XCTestCase {

    private typealias Fixtures = ShortcutEntryFixtures
    private let iOS26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)

    private func library(_ entries: [String], reply: String = "Avenkin Example Read 1",
                         ending: ShortcutRunner.Ending = .finished) -> ShortcutEntryLibrary {
        ShortcutEntryLibrary(
            manifest: Data("{\"formatVersion\": 1, \"entries\": [\(entries.joined(separator: ", "))]}".utf8),
            records: InMemoryShortcutEntryRecords(), run: { _, _ in (reply, ending) })
    }

    private func model(_ library: ShortcutEntryLibrary) -> ShortcutCatalogueModel {
        ShortcutCatalogueModel(library: library, osVersion: iOS26)
    }

    // MARK: - The list

    func testEntriesAreGroupedInTheManifestsOrderWithoutTheOnesThisPhoneCantUse() {
        func entry(_ id: String, _ group: String, minimumOS: String = "26") -> String {
            Fixtures.json(id: id, name: "Avenkin \(id)", minimumOS: minimumOS)
                .replacingOccurrences(of: "\"group\": \"messages\"", with: "\"group\": \"\(group)\"")
        }
        let model = model(library([entry("one_a", "focus"), entry("two_a", "battery"), entry("one_b", "focus"),
                                   entry("later", "notes", minimumOS: "27")]))
        XCTAssertEqual(model.groups.map(\.id), ["focus", "battery"])
        XCTAssertEqual(model.groups.map { $0.rows.map(\.id) }, [["one_a", "one_b"], ["two_a"]])
        XCTAssertNil(model.row("later"))
    }

    func testSearchKeepsTheEntriesThatHoldEveryWord() throws {
        let model = model(.shared)
        XCTAssertEqual(model.groups(matching: "  "), model.groups)
        let title = try XCTUnwrap(ShortcutEntryWording.own("stopwatch")).title
        XCTAssertEqual(model.groups(matching: title.lowercased()).flatMap(\.rows).map(\.id), ["stopwatch"])
        let group = try XCTUnwrap(ShortcutEntryWording.ownGroupTitle("messages"))
        XCTAssertTrue(model.groups(matching: group).flatMap(\.rows).map(\.id).contains("mark_conversation"))
        XCTAssertEqual(model.groups(matching: title + " zzzz"), [])
    }

    func testAnEntryIsAddedCheckedAndForgotten() async throws {
        let model = model(library([Fixtures.json(id: "example_read")]))
        let entry = try XCTUnwrap(model.row("example_read")?.entry)
        XCTAssertEqual(model.row(entry.id)?.state, .notAdded)
        model.noteAddOpened(entry)
        XCTAssertEqual(model.row(entry.id)?.state, .addedNotChecked)
        XCTAssertEqual(model.readyCount, 0)
        await model.check(entry)
        XCTAssertEqual(model.row(entry.id)?.state, .ready(installed: 1))
        XCTAssertEqual(model.readyCount, 1)
        XCTAssertNil(model.checking)
        XCTAssertNil(model.unanswered)
        model.forget(entry)
        XCTAssertEqual(model.row(entry.id)?.state, .notAdded)
    }

    func testACheckThatNeverAnsweredSaysSoAndChangesNothing() async throws {
        for ending in [ShortcutRunner.Ending.noReply, .cancelled, .notRun] {
            let model = model(library([Fixtures.json(id: "example_read")], ending: ending))
            let entry = try XCTUnwrap(model.row("example_read")?.entry)
            model.noteAddOpened(entry)
            await model.check(entry)
            XCTAssertEqual(model.row(entry.id)?.state, .addedNotChecked, "\(ending)")
            XCTAssertEqual(model.unanswered, entry.id, "\(ending)")
            model.noteAddOpened(entry)
            XCTAssertNil(model.unanswered)
        }
        let wrong = model(library([Fixtures.json(id: "example_read")], reply: "something else"))
        let entry = try XCTUnwrap(wrong.row("example_read")?.entry)
        await wrong.check(entry)
        XCTAssertEqual(wrong.row(entry.id)?.state, .notFound)
        XCTAssertNil(wrong.unanswered, "it did answer, just not as ours does")
    }

    func testAddOpensALinkOrAFileThatIsThere() throws {
        let file = try Fixtures.entry()
        XCTAssertNil(ShortcutCatalogueModel.addTarget(for: file), "Example.shortcut is not in the app")
        let linked = Fixtures.json(id: "example_read")
            .replacingOccurrences(of: #"{"file": "Example.shortcut"}"#, with: #"{"link": "https://example.com/a"}"#)
        let entry = try XCTUnwrap(library([linked]).entries.first)
        XCTAssertEqual(ShortcutCatalogueModel.addTarget(for: entry),
                       .link(try XCTUnwrap(URL(string: "https://example.com/a"))))
    }

    // MARK: - What the app ships

    func testEveryShippedEntryHasItsWordsAndASignedFileUnderItsOwnName() throws {
        let entries = ShortcutEntryLibrary.shared.entries
        XCTAssertFalse(entries.isEmpty)
        for entry in entries {
            XCTAssertNotNil(ShortcutEntryWording.own(entry.id), entry.id)
            XCTAssertNotNil(ShortcutEntryWording.ownGroupTitle(entry.group), entry.group)
            guard case .file(let name) = entry.source else { continue }
            // Shortcuts names an imported Shortcut after its file, and it is run by that name.
            XCTAssertEqual(name, entry.shortcutName + ".shortcut")
            guard case .file(let url)? = ShortcutCatalogueModel.addTarget(for: entry) else {
                XCTFail("\(name) is not in the app"); continue
            }
            XCTAssertEqual(try Data(contentsOf: url).prefix(4), Data("AEA1".utf8), "\(name) is not signed")
        }
    }

    func testNoFileIsShippedWithoutAnEntryAndEachEntryHasItsSteps() throws {
        let folder = SourceTree.repoRoot.appendingPathComponent("OpenGlasses/Sources/Resources/Shortcuts")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }
        let named = ShortcutEntryLibrary.shared.entries.compactMap { entry -> String? in
            if case .file(let name) = entry.source { return name }
            return nil
        }
        XCTAssertEqual(Set(files), Set(named))
        let script = try String(contentsOf: SourceTree.repoRoot.appendingPathComponent("Scripts/make-shortcut-entries.py"),
                                encoding: .utf8)
        for entry in ShortcutEntryLibrary.shared.entries {
            XCTAssertTrue(script.contains("\"\(entry.id)\": \(entry.id)"), "\(entry.id) has no steps in the script")
        }
    }

    // MARK: - Where it is shown

    /// The screen has a place of its own in Agentic Features, and is not among the unfinished
    /// features. Search finds it by its own words only.
    func testTheScreenIsNotListedAsExperimental() throws {
        XCTAssertFalse(ExperimentalFeature.allCases.map(\.indexID).contains("ready-made-shortcuts"))
        let entry = try XCTUnwrap(SettingsIndex.entry("ready-made-shortcuts"))
        XCTAssertEqual(entry.title, ShortcutEntryWording.screenTitle)
        let conditions = SettingsSearchConditions(agentMode: true, experimental: true)
        XCTAssertFalse(SettingsSearch.results(for: "experimental", in: conditions).map(\.id).contains(entry.id))
        XCTAssertTrue(SettingsSearch.results(for: entry.title, in: conditions).map(\.id).contains(entry.id))
        let source = try XCTUnwrap(SourceTree.appSource("App/Views/AgenticFeaturesView.swift"))
        let oneLine = source.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(oneLine.contains("ExperimentalOnly { Section { ShortcutCatalogueLink() }"))
    }
}
