import XCTest
@testable import OpenGlasses

/// A document put back together from its chunks says what it said: nothing dropped, nothing twice.
final class DocumentTextRebuildTests: XCTestCase {

    private func words(_ text: String) -> [Substring] { text.split(whereSeparator: \.isWhitespace) }

    /// Cut into chunks as the store cuts it, and put back.
    private func trip(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let chunker = DocumentChunker()
        let sized = chunker.sized(for: DocumentLanguageProfile.detect(text), text: text)
        let chunks = sized.chunk(text)
        XCTAssertGreaterThan(chunks.count, 1, "there is an overlap to drop", file: file, line: line)
        let rows = chunks.map { DocumentTextRebuild.Row(text: $0.text, page: $0.page, starts: $0.sentenceStarts) }
        return try XCTUnwrap(DocumentTextRebuild.text(of: rows, overlaps: [sized.overlapChars, chunker.overlapChars]),
                             file: file, line: line)
    }

    private func assertWhole(_ text: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let once = try trip(text, file: file, line: line)
        XCTAssertEqual(words(once), words(text), message, file: file, line: line)
        XCTAssertEqual(words(try trip(once, file: file, line: line)), words(text), "again: " + message, file: file, line: line)
    }

    func testLinesTheDocumentRepeatsAreAllKept() throws {
        try assertWhole(String(repeating: "Free time.\n", count: 200), "one line, over and over")
        try assertWhole((1...80).map { "Day \($0 % 2).\nFree time.\nLunch near by." }.joined(separator: "\n"), "a pattern")
        try assertWhole(String(repeating: "自由活动时间。\n", count: 200), "with the smaller overlap")
    }

    func testALongSentenceCarriedOverIsWrittenOnce() throws {
        let sentences = (1...12).map { "On day \($0) we " + String(repeating: "walk further along the river and ", count: 12) + "stop." }
        XCTAssertGreaterThan(sentences[0].count, 200)
        try assertWhole(sentences.joined(separator: " "), "sentences longer than the overlap")
    }

    func testTextWithNoSentencesIsWrittenOnce() throws {
        try assertWhole((1...900).map { "word\($0)" }.joined(separator: " "), "cut by length")
    }

    func testARowFromBeforeSentencesWereRecordedIsCutByItsCharacters() {
        let rows = [DocumentTextRebuild.Row(text: "One two three. Four five.", page: nil, starts: []),
                    DocumentTextRebuild.Row(text: "Four five. Six.", page: nil, starts: [])]
        XCTAssertEqual(DocumentTextRebuild.text(of: rows, overlaps: [100]), "One two three. Four five.\nSix.")
        XCTAssertNil(DocumentTextRebuild.text(of: [], overlaps: [100]))
    }

    func testAPageBreakIsWrittenWhereTheChunksMoveOn() {
        let rows = [DocumentTextRebuild.Row(text: "One.", page: 1, starts: [0]), DocumentTextRebuild.Row(text: "Two.", page: 3, starts: [0])]
        XCTAssertEqual(DocumentTextRebuild.text(of: rows, overlaps: [100]), "One.\u{0C}\u{0C}Two.")
    }
}
