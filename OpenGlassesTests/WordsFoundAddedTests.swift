import XCTest
@testable import OpenGlasses

/// Plan MA §1, P4, P7 — words found and words added: how much of a page a reading got, and how
/// much it wrote that isn't there, counted with multiplicity and no reading order. Invented words.
final class WordsFoundAddedTests: XCTestCase {

    func testIdenticalReadingsFindEverythingAndAddNothing() {
        let measure = WordsFoundAdded(reference: "Close the zentor valve slowly", test: "Close the zentor valve slowly")
        XCTAssertEqual(measure.found, 1)
        XCTAssertEqual(measure.added, 0)
        XCTAssertEqual(measure.referenceWords, 5)
    }

    func testOrderDoesNotMatter() {
        let measure = WordsFoundAdded(reference: "lift the plinth clip", test: "clip plinth the lift")
        XCTAssertEqual(measure.found, 1)
        XCTAssertEqual(measure.added, 0)
    }

    func testADroppedWordLowersFoundOnly() {
        let measure = WordsFoundAdded(reference: "wipe the vane gently", test: "wipe the vane")
        XCTAssertEqual(measure.found, 0.75, accuracy: 1e-9)
        XCTAssertEqual(measure.added, 0)
    }

    func testAnInventedWordRaisesAddedOnly() {
        let measure = WordsFoundAdded(reference: "wipe the vane", test: "wipe the blue vane")
        XCTAssertEqual(measure.found, 1)
        XCTAssertEqual(measure.added, 0.25, accuracy: 1e-9)
        XCTAssertEqual(measure.addedWords, 1)
    }

    func testRepeatedWordsAreCountedWithMultiplicity() {
        // "turn" printed three times, read once; "left" printed once, read twice.
        let measure = WordsFoundAdded(reference: "turn turn turn left", test: "turn left left")
        XCTAssertEqual(measure.foundWords, 2)
        XCTAssertEqual(measure.found, 0.5, accuracy: 1e-9)
        XCTAssertEqual(measure.addedWords, 1)
        XCTAssertEqual(measure.added, 1.0 / 3.0, accuracy: 1e-9)
    }

    func testCaseAndEdgePunctuationAreIgnoredButInnerMarksKept() {
        let measure = WordsFoundAdded(reference: "Close the Valve. Fuse 3.15 A", test: "close, the valve fuse (3.15) a")
        XCTAssertEqual(measure.found, 1)
        XCTAssertEqual(measure.added, 0)
        let misread = WordsFoundAdded(reference: "Fuse 3.15", test: "Fuse 315")
        XCTAssertEqual(misread.found, 0.5, accuracy: 1e-9, "a dropped decimal point is a different word")
        XCTAssertEqual(WordsFoundAdded.words(in: "Valve — R-410A,"), ["valve", "r-410a"],
                       "a dash alone is no word; an inner hyphen stays")
    }

    func testEmptyReadingsAreDefined() {
        let both = WordsFoundAdded(reference: "", test: "  ")
        XCTAssertEqual(both.found, 1, "nothing to find")
        XCTAssertEqual(both.added, 0, "nothing written")
        let nothingRead = WordsFoundAdded(reference: "wipe the vane", test: "")
        XCTAssertEqual(nothingRead.found, 0)
        XCTAssertEqual(nothingRead.added, 0)
        let blankPage = WordsFoundAdded(reference: "", test: "speckle")
        XCTAssertEqual(blankPage.found, 1)
        XCTAssertEqual(blankPage.added, 1)
    }
}
