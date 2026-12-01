import XCTest

/// No search box sets its own prompt.
///
/// iOS keeps a search prompt on one line and shrinks one that doesn't fit, so a longer prompt, or a
/// longer translation of it, is drawn smaller than the text size the person chose. iOS's own
/// translated "Search" fits at every size. A screen that needs to say what its search looks through
/// uses `SearchHelpLine`, which wraps. Source scrapes, because a prompt is only measured by the
/// accessibility audit, and only on screens an audit opens.
final class SearchPromptGuardTests: XCTestCase {

    private static var sources: URL {
        URL(fileURLWithPath: #filePath)   // <repo>/OpenGlassesTests/<thisfile>.swift
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
    }

    func testNoSearchBoxSetsAPrompt() throws {
        var found = 0
        var offences: [String] = []
        let files = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            for call in Self.searchableCalls(in: try String(contentsOf: file, encoding: .utf8)) {
                found += 1
                if call.contains("prompt:") { offences.append("\(file.lastPathComponent): .searchable\(call)") }
            }
        }
        // 13 when this was written. A scrape that finds far fewer has stopped reading the calls.
        XCTAssertGreaterThanOrEqual(found, 10, "the scrape no longer finds the app's search boxes")
        XCTAssertEqual(offences, [], "Leave out the prompt; say what the search looks through with SearchHelpLine.")
    }

    func testTheScrapeReadsACallOverSeveralLinesAndWithBracketsInside() {
        let source = """
        // .searchable(text: $a, prompt: "in a comment")
        list.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Text("Search things"))
        list.searchable(text: $query)
        """
        let calls = Self.searchableCalls(in: source)
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls.map { $0.contains("prompt:") }, [true, false])
    }

    /// The bracketed arguments of every `.searchable(…)` call outside a comment line.
    private static func searchableCalls(in source: String) -> [String] {
        let code = source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.drop(while: \.isWhitespace).hasPrefix("//") }
            .joined(separator: "\n")
        return code.components(separatedBy: ".searchable").dropFirst().compactMap { rest in
            guard rest.hasPrefix("(") else { return nil }
            var depth = 0
            for index in rest.indices {
                if rest[index] == "(" { depth += 1 }
                if rest[index] == ")" { depth -= 1 }
                if depth == 0 { return String(rest[...index]) }
            }
            return nil
        }
    }
}
