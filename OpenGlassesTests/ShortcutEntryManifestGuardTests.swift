import XCTest
@testable import OpenGlasses

/// Every entry the app ships has a description, an effect it may carry and a version that is a date.
final class ShortcutEntryManifestGuardTests: XCTestCase {

    /// The entries as written, before the reader leaves any out, so this check stands on its own.
    private struct Written: Decodable { let entries: [ShortcutEntry] }

    private func complaints(about data: Data) throws -> [String] {
        try JSONDecoder().decode(Written.self, from: data).entries.flatMap { entry -> [String] in
            var found: [String] = []
            if entry.description.allSatisfy(\.isWhitespace) { found.append("\(entry.id): no description") }
            if !entry.effect.isCarried { found.append("\(entry.id): effect not carried") }
            if !ShortcutEntryVersion.isDate(entry.version) { found.append("\(entry.id): version is not a date") }
            return found
        }
    }

    func testTheBundledManifestHasNoProblems() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/Resources/ShortcutEntries.json")
        let data = try Data(contentsOf: file)
        XCTAssertEqual(ShortcutEntryManifestReader.read(data).problems, [])
        XCTAssertEqual(try complaints(about: data), [])
    }

    func testAVersionIsARealDayAndReadsAsOne() {
        for version in [20261226, 20280229, 20260101] { XCTAssertTrue(ShortcutEntryVersion.isDate(version), "\(version)") }
        for version in [0, 1, 3, -20261226, 20261232, 20261300, 20270229, 2026122, 202612260] {
            XCTAssertFalse(ShortcutEntryVersion.isDate(version), "\(version)")
        }
        XCTAssertEqual(ShortcutEntryVersion.text(20261226), "2026.12.26")
        XCTAssertEqual(ShortcutEntryVersion.text(20260105), "2026.01.05")
    }

    func testTheGuardCatchesEachFault() throws {
        func entry(_ id: String, description: String = "Example.", effect: String = "changes",
                   version: Int = 20260101) -> String {
            """
            {"id": "\(id)", "shortcutName": "Avenkin \(id)", "title": "Example", "description": "\(description)",
             "group": "switches", "inputs": [], "effect": "\(effect)", "touches": "Example.",
             "version": \(version), "minimumOS": "26", "source": {"file": "Example.shortcut"}, "runsLocked": false}
            """
        }
        let entries = [entry("example_blank", description: ""), entry("example_deletes", effect: "deletes"),
                       entry("example_version", version: 3), entry("example_fine")]
        let data = Data("{\"formatVersion\": 1, \"entries\": [\(entries.joined(separator: ","))]}".utf8)

        XCTAssertEqual(try complaints(about: data), ["example_blank: no description",
                                                     "example_deletes: effect not carried",
                                                     "example_version: version is not a date"])
        let loaded = ShortcutEntryManifestReader.read(data)
        XCTAssertEqual(loaded.entries.map(\.id), ["example_fine"])
        XCTAssertEqual(loaded.problems.map(\.kind), [.emptyDescription, .deletes, .badVersion])
    }
}
