import XCTest
@testable import OpenGlasses

/// The revision printed on a manual (Plan NY P4 item 1), read conservatively from its first pages
/// and running footer. Synthetic strings only.
final class PrintedRevisionTests: XCTestCase {

    // MARK: - Reading what a manual prints

    /// A manual indexed before its revision was read is read from its stored chunks. A chunk is a
    /// part of a page: the footer still repeats, chunk after chunk, with its line breaks kept.
    func testStoredChunksAreReadByTheirRepeatingFooter() {
        let chunks = (1...12).map { n in
            // The body names nothing a front page would read as a revision line: joined into one
            // run, a body line and the footer after it share a line.
            "Body text of part \(n), which prints nothing else of note.\nMarch 2024 © 2024 Invented Standards Body \(100 + n)"
        }
        let read = PrintedRevision.read(chunks: ["Invented Code Book\n26th Edition"] + chunks)
        XCTAssertEqual(read.year, 2024)
        XCTAssertEqual(read.month, 3)
        XCTAssertEqual(read.number, 26)
        XCTAssertEqual(read.label, "Edition 26, March 2024")
        // Read as one run of text, the footer repeats on no line and only the front is seen.
        XCTAssertNil(PrintedRevision.read(pages: [(["Invented Code Book\n26th Edition"] + chunks).joined(separator: " ")]).year)
        XCTAssertEqual(PrintedRevision.read(chunks: []), PrintedRevision())
    }

    func testAFrontPageRevisionDateAndPartNumberAreRead() {
        let read = PrintedRevision.read(pages: [
            "Invented Boiler X200\nInstallation Manual\nPart No. 900123-02\nRev C · Issued 03/2021",
            "1 Safety\nRead every warning before installing.",
        ])
        XCTAssertEqual(read.letter, "C")
        XCTAssertEqual(read.year, 2021)
        XCTAssertEqual(read.month, 3)
        XCTAssertEqual(read.partNumber, "900123-02")
        XCTAssertEqual(read.label, "Rev C, March 2021")
        XCTAssertTrue(read.hasRevision)
    }

    func testARunningFooterIsPreferredToTheFrontPage() {
        let pages = ["Alpha", "Bravo", "Charlie", "Delta"].enumerated().map { n, word in
            "\(word) body text.\n900123-03 Rev D 08/2023 Page \(n + 1)"
        }
        let read = PrintedRevision.read(pages: ["Front page\nRevised 01/2019"] + pages)
        XCTAssertEqual(read.letter, "D")
        XCTAssertEqual(read.year, 2023)
        XCTAssertEqual(read.month, 8)
        XCTAssertEqual(read.partNumber, "900123-03", "the token before the footer's revision is its part number")
    }

    func testNumbersThatAreNotARevisionAreNotRead() {
        let read = PrintedRevision.read(pages: [
            """
            Model 80V-120 Service Guide
            Call 1-800-555-0199 for help.
            Complies with CSA C22.2 No. 236.
            Installed 05/2018 at the test site.
            Rev the motor to 3000 rpm and listen.
            See page 12 for the wiring.
            Revision History
            """,
        ])
        XCTAssertFalse(read.hasRevision, "\(read)")
        XCTAssertNil(read.partNumber)
        XCTAssertNil(read.supersedes)
    }

    func testADateInTheBodyIsNotTheManualsRevision() {
        let read = PrintedRevision.read(pages: ["Service Manual\nOverview", "Replaced the board 06/2020.", "Page three text"])
        XCTAssertNil(read.year)
        XCTAssertFalse(read.hasRevision)
    }

    func testRevNoIsANumberNotALetter() {
        XCTAssertNil(PrintedRevision.letter(in: "REV. NO. 3"))
        XCTAssertEqual(PrintedRevision.number(in: "REV. NO. 3")?.number, 3)
        XCTAssertNil(PrintedRevision.letter(in: "Revision History"))
        XCTAssertNil(PrintedRevision.letter(in: "rev the engine"))
        XCTAssertEqual(PrintedRevision.letter(in: "Revision: AA"), "AA")
        XCTAssertNil(PrintedRevision.number(in: "Rev 03/2021"), "a date, not a revision number")
        XCTAssertNil(PrintedRevision.number(in: "rev 3000 rpm"))
        XCTAssertEqual(PrintedRevision.number(in: "3rd Edition")?.word, "Edition")
        XCTAssertEqual(PrintedRevision.number(in: "Issue 2")?.word, "Issue")
    }

    func testACopyrightYearCountsOnlyInARepeatingFooter() {
        let footer = (1...3).map { "Page \($0) text\n© 2019-2021 Invented Heating Ltd" }
        let read = PrintedRevision.read(pages: footer)
        XCTAssertEqual(read.year, 2021)
        XCTAssertEqual(read.copyrightOnly, true)

        let once = PrintedRevision.read(pages: ["© 2021 Invented Heating Ltd\nFront page", "Body"])
        XCTAssertNil(once.year, "a copyright line on the front page alone is not a revision")
    }

    func testSupersedesIsReadAndReplacesOnlyInAFooter() {
        let read = PrintedRevision.read(pages: [
            "Part No. 1234-5678-03\nSupersedes 1234-5678-02 and 1234-5678-01\nThis kit replaces part 55555-01.",
        ])
        XCTAssertEqual(read.partNumber, "1234-5678-03")
        XCTAssertEqual(read.supersedes, ["1234-5678-02", "1234-5678-01"])
    }

    func testNothingPrintedReadsAsAnEmptyValue() {
        let read = PrintedRevision.read(pages: [])
        XCTAssertEqual(read, PrintedRevision())
        XCTAssertNil(read.label)
        XCTAssertEqual(PrintedRevision.read(pages: ["Just a heading"]), PrintedRevision())
    }

    func testALongSinglePageIsReadOnlyAtItsStart() {
        let body = String(repeating: "Filler words about nothing in particular. ", count: 200)
        let read = PrintedRevision.read(pages: ["Guide\n" + body + "\nRevised 04/2022"])
        XCTAssertNil(read.year, "a revision past the first pages' worth of text is in the body")
    }

    // MARK: - A typed label

    func testATypedLabelIsReadLeniently() {
        XCTAssertEqual(PrintedRevision.parse(label: "Rev C")?.letter, "C")
        XCTAssertEqual(PrintedRevision.parse(label: "2024")?.year, 2024)
        XCTAssertEqual(PrintedRevision.parse(label: "March 2021")?.month, 3)
        XCTAssertEqual(PrintedRevision.parse(label: "3rd edition")?.number, 3)
        XCTAssertEqual(PrintedRevision.parse(label: "4")?.numberWord, "Edition")
        XCTAssertNil(PrintedRevision.parse(label: ""))
        XCTAssertNil(PrintedRevision.parse(label: "Edition"))
    }

    func testSpokenForms() {
        let revision = PrintedRevision(letter: "C", year: 2021, month: 3)
        XCTAssertTrue(revision.spokenForms.contains("rev c"))
        XCTAssertTrue(revision.spokenForms.contains("revision c"))
        XCTAssertTrue(revision.spokenForms.contains("march 2021"))
        XCTAssertTrue(revision.spokenForms.contains("2021"))
        XCTAssertTrue(PrintedRevision(number: 3, numberWord: "Edition").spokenForms.contains("3rd edition"))
    }

    // MARK: - Ordering

    func testTheComparisonRule() {
        typealias R = PrintedRevision
        // Dates decide when both printed one.
        XCTAssertEqual(R.compare(R(letter: "D", year: 2020), R(letter: "A", year: 2022)), .orderedAscending)
        XCTAssertEqual(R.compare(R(year: 2021, month: 3), R(year: 2021, month: 9)), .orderedAscending)
        // The same year and no month apart: the letters decide.
        XCTAssertEqual(R.compare(R(letter: "B", year: 2021), R(letter: "C", year: 2021, month: 5)), .orderedAscending)
        // Letters: A < Z < AA.
        XCTAssertEqual(R.compare(R(letter: "Z"), R(letter: "AA")), .orderedAscending)
        // Numbers only under the same word.
        XCTAssertEqual(R.compare(R(number: 2, numberWord: "Issue"), R(number: 3, numberWord: "Issue")), .orderedAscending)
        XCTAssertNil(R.compare(R(number: 2, numberWord: "Issue"), R(number: 3, numberWord: "Rev")))
        // Different kinds of thing printed: not ordered.
        XCTAssertNil(R.compare(R(letter: "C"), R(year: 2021)))
        // The same revision.
        XCTAssertEqual(R.compare(R(letter: "C", year: 2021), R(letter: "C", year: 2021)), .orderedSame)
        // Nothing printed: not ordered.
        XCTAssertNil(R.compare(R(), R(letter: "A")))
    }

    func testSamePart() {
        XCTAssertTrue(PrintedRevision.samePart("900123-01", "900123-02"))
        XCTAssertTrue(PrintedRevision.samePart("p/n 900123", "P/N900123"))
        XCTAssertFalse(PrintedRevision.samePart("ABC-12", "ABC-13"), "too short a base to be one document")
        XCTAssertFalse(PrintedRevision.samePart("1234-5678", "1234-5679"))
        XCTAssertFalse(PrintedRevision.samePart("", "900123"))
    }

    func testCodableRoundTrip() throws {
        let revision = PrintedRevision(letter: "C", year: 2021, month: 3, partNumber: "900123-02", supersedes: ["900123-01"])
        let data = try JSONEncoder().encode(revision)
        XCTAssertEqual(try JSONDecoder().decode(PrintedRevision.self, from: data), revision)
        let empty = try JSONEncoder().encode(PrintedRevision())
        XCTAssertEqual(String(decoding: empty, as: UTF8.self), "{}", "nothing printed stores as an empty object")
    }
}
