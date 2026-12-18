import XCTest
@testable import OpenGlasses

/// Plan NZ P0 — the pasted memory list (§ The inputs, A): structure only, no model.
final class PastedMemoryParserTests: XCTestCase {

    func testThePastedFixtureReadsIntoItsLines() throws {
        let result = PastedMemoryParser.parse(try AssistantImportFixtures.text("nz-pasted-list.txt"))
        XCTAssertEqual(result.candidates.map(\.text), [
            "Runs a two-person bike repair shop called Spoke & Pedal in Kettle Bay.",
            "Prefers invoices in NZD.",
            "Works with Ivo, who does the wheel builds.",
            "Shop hours: Tuesday to Saturday, eight till five.",
            "Likes short answers with the conclusion first.",
            "Always use metric units.",
            "Keep answers short.",
            "Allergic to penicillin.",
            "Rides a steel touring bike to work most days.",
            "Is learning to build wheels from Ivo.",
        ])
        XCTAssertEqual(result.candidates.map(\.category), [
            "Work", "Work", "Work", "Work", "Preferences", "Preferences", "Preferences", "Health",
            "Bikes", "Bikes",
        ])
        XCTAssertEqual(result.candidates.map(\.savedOn), [
            "2026-03-02", "2026-05-11", nil, nil, nil, "2026-06-20", nil, "2026-04-01", nil, nil,
        ], "[unknown] reads as no date")
        XCTAssertEqual(result.candidates.map(\.lineNumber), [5, 6, 7, 8, 11, 12, 13, 16, 19, 19],
                       "a prose line's sentences share its line number")
        XCTAssertEqual(result.duplicates, 1, "the repeated first fact is read once")
        XCTAssertEqual(result.leftOut, 0)
        XCTAssertEqual(result.cut, 0)
        XCTAssertTrue(result.candidates.allSatisfy { $0.source == .pasted && !$0.wasCut })
    }

    func testHeadingsInEveryShape() {
        let text = """
        # Work
        - Runs a shop.
        **Home**
        - Lives near the coast.
        Bikes:
        - Rides a steel tourer.
        """
        let result = PastedMemoryParser.parse(text)
        XCTAssertEqual(result.candidates.map(\.text), [
            "Runs a shop.", "Lives near the coast.", "Rides a steel tourer.",
        ])
        XCTAssertEqual(result.candidates.map(\.category), ["Work", "Home", "Bikes"])
    }

    func testListMarkersAndDatesAreStripped() {
        let text = """
        - Dash item.
        * Star item.
        • Bullet item.
        2) Paren item.
        (3) Bracketed item.
        - [x] Checked item.
        [2026-03-02] - Dated item.
        [Unknown] Undated item.
        2026-05-11 - Bare dated item.
        - [Work] Not a date.
        - [2026-13-40] Not a real day.
        """
        let result = PastedMemoryParser.parse(text)
        XCTAssertEqual(result.candidates.map(\.text), [
            "Dash item.", "Star item.", "Bullet item.", "Paren item.", "Bracketed item.",
            "Checked item.", "Dated item.", "Undated item.", "Bare dated item.",
            "[Work] Not a date.", "[2026-13-40] Not a real day.",
        ])
        XCTAssertEqual(result.candidates.map(\.savedOn), [
            nil, nil, nil, nil, nil, nil, "2026-03-02", nil, "2026-05-11", nil, nil,
        ])
    }

    func testFencesRulesAndBlankLinesAreNotLines() {
        let text = "```\n\n- One.\n---\n   \n~~~\n- Two.\n```"
        XCTAssertEqual(PastedMemoryParser.parse(text).candidates.map(\.text), ["One.", "Two."])
    }

    func testPunctuationOnlyLinesAreSkipped() {
        XCTAssertEqual(PastedMemoryParser.parse("- ...\n* -\n- Real.").candidates.map(\.text), ["Real."])
    }

    func testProseWithoutLinesIsSplitIntoSentences() {
        let result = PastedMemoryParser.parse("Runs a shop. Likes tea. Rides a bike to work.")
        XCTAssertEqual(result.candidates.map(\.text), ["Runs a shop.", "Likes tea.", "Rides a bike to work."])
    }

    func testAListItemIsOneFactHoweverManySentences() {
        let result = PastedMemoryParser.parse("- Runs a shop. Opens at eight.")
        XCTAssertEqual(result.candidates.map(\.text), ["Runs a shop. Opens at eight."])
    }

    func testWindowsLineEndingsKeepTheLineNumbers() {
        let result = PastedMemoryParser.parse("## A\r\n- One.\r\n- Two.")
        XCTAssertEqual(result.candidates.map(\.lineNumber), [2, 3])
    }

    func testDuplicatesIgnoreCaseAndPunctuation() {
        let result = PastedMemoryParser.parse("- Likes tea.\n* likes TEA\n- Likes coffee.")
        XCTAssertEqual(result.candidates.map(\.text), ["Likes tea.", "Likes coffee."])
        XCTAssertEqual(result.duplicates, 1)
    }

    func testALongLineIsCutTo300Characters() throws {
        let long = Array(repeating: "spoke", count: 90).joined(separator: " ")
        let result = PastedMemoryParser.parse("- \(long)")
        let candidate = try XCTUnwrap(result.candidates.first)
        XCTAssertLessThanOrEqual(candidate.text.count, ImportCandidate.maximumCharacters)
        XCTAssertTrue(candidate.text.hasSuffix("…"))
        XCTAssertTrue(candidate.wasCut)
        XCTAssertEqual(result.cut, 1)
        XCTAssertEqual(ImportCandidate.maximumCharacters, 300)
    }

    func testOnly200CandidatesAndTheRestCounted() {
        let text = (1...250).map { "- Fact number \($0) about the shop." }.joined(separator: "\n")
        let result = PastedMemoryParser.parse(text)
        XCTAssertEqual(ImportCandidate.maximumPerImport, 200)
        XCTAssertEqual(result.candidates.count, 200)
        XCTAssertEqual(result.leftOut, 50)
        XCTAssertEqual(result.candidates.last?.text, "Fact number 200 about the shop.")
    }

    func testSeveralPiecesAreOneImport() {
        let result = PastedMemoryParser.parse([
            .init(text: "- Likes tea.", source: .claudeMemory),
            .init(text: "Likes tea.\nRides a bike.", source: .claudeMemory, category: "profile"),
        ])
        XCTAssertEqual(result.candidates.map(\.text), ["Likes tea.", "Rides a bike."])
        XCTAssertEqual(result.candidates.map(\.category), [nil, "profile"])
        XCTAssertEqual(result.duplicates, 1)
    }

    func testEmptyTextHasNoCandidates() {
        XCTAssertEqual(PastedMemoryParser.parse("").candidates, [])
        XCTAssertEqual(PastedMemoryParser.parse("\n\n```\n```\n").candidates, [])
    }
}
