import XCTest
@testable import OpenGlasses

/// Every entry the app ships has a description, an effect it may carry and a version.
final class ShortcutEntryManifestGuardTests: XCTestCase {

    /// The entries as written, before the reader leaves any out, so this check stands on its own.
    private struct Written: Decodable { let entries: [ShortcutEntry] }

    private func complaints(about data: Data) throws -> [String] {
        try JSONDecoder().decode(Written.self, from: data).entries.flatMap { entry -> [String] in
            var found: [String] = []
            if entry.description.allSatisfy(\.isWhitespace) { found.append("\(entry.id): no description") }
            if !entry.effect.isCarried { found.append("\(entry.id): effect not carried") }
            if entry.version < 1 { found.append("\(entry.id): no version") }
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

    func testTheGuardCatchesEachFault() throws {
        func entry(_ id: String, description: String = "Example.", effect: String = "changes",
                   version: Int = 1) -> String {
            """
            {"id": "\(id)", "shortcutName": "Avenkin \(id)", "title": "Example", "description": "\(description)",
             "group": "switches", "inputs": [], "effect": "\(effect)", "touches": "Example.",
             "version": \(version), "minimumOS": "26", "source": {"file": "Example.shortcut"}, "runsLocked": false}
            """
        }
        let entries = [entry("example_blank", description: ""), entry("example_deletes", effect: "deletes"),
                       entry("example_version", version: 0), entry("example_fine")]
        let data = Data("{\"formatVersion\": 1, \"entries\": [\(entries.joined(separator: ","))]}".utf8)

        XCTAssertEqual(try complaints(about: data), ["example_blank: no description",
                                                     "example_deletes: effect not carried",
                                                     "example_version: no version"])
        let loaded = ShortcutEntryManifestReader.read(data)
        XCTAssertEqual(loaded.entries.map(\.id), ["example_fine"])
        XCTAssertEqual(loaded.problems.map(\.kind), [.emptyDescription, .deletes, .badVersion])
    }
}
