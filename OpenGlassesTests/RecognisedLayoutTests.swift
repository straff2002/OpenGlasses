import CoreGraphics
import XCTest
@testable import OpenGlasses

/// Plan MA §5, P7 — a recognised page read layout first: its regions put in reading order, and
/// written in the grammar `DocumentChunker` reads. Hand-built layouts, invented words.
final class RecognisedLayoutTests: XCTestCase {

    private typealias F = RecognisedLayoutFixtures
    private typealias Block = RecognisedLayout.Block

    // MARK: - Reading order

    func testReadingOrderFollowsTheParagraphsNotTheirHeights() {
        // Two columns: the right column's first paragraph sits higher than the left's second.
        let leftOne = F.paragraph("Left one closes the zentor valve.", x: 100, y: 200)
        let leftTwo = F.paragraph("Left two lifts the plinth clips.", x: 100, y: 300)
        let rightOne = F.paragraph("Right one wipes the vane.", x: 900, y: 200)
        let layout = RecognisedLayout(title: nil, paragraphs: [leftOne, leftTwo, rightOne])
        XCTAssertEqual(layout.blocks.map(\.text), [leftOne.text, leftTwo.text, rightOne.text],
                       "the recogniser's column order is kept, never re-sorted by top")
    }

    func testATableTakesThePlaceOfItsFirstCellAndItsCellsAreNotRepeated() {
        let before = F.paragraph("Set the drift before the flow.", y: 100)
        let cells = [F.paragraph("Setting", x: 110, y: 210), F.paragraph("Low", x: 310, y: 210),
                     F.paragraph("Drift", x: 110, y: 240), F.paragraph("4 mm", x: 310, y: 240)]
        let after = F.paragraph("Then close the housing.", y: 400)
        let table = Block.table(rows: [["Setting", "Low"], ["Drift", "4 mm"]],
                                rect: CGRect(x: 100, y: 200, width: 1000, height: 80))
        let layout = RecognisedLayout(title: nil, paragraphs: [before] + cells + [after], tables: [table])
        XCTAssertEqual(layout.blocks.count, 3)
        XCTAssertEqual(layout.blocks[1].kind, table.kind)
        XCTAssertEqual(layout.blocks[2].text, after.text)
    }

    func testAListTakesThePlaceOfItsFirstItemsParagraph() {
        let intro = F.paragraph("Before servicing the blorvex:", y: 100)
        let itemParagraphs = [F.paragraph("1. Close the zentor valve.", x: 120, y: 200),
                              F.paragraph("2. Lift both plinth clips.", x: 120, y: 224)]
        let list = RecognisedLayout.List(rect: CGRect(x: 110, y: 195, width: 520, height: 60),
                                         items: [F.item("Close the zentor valve.", marker: "1.", y: 200),
                                                 F.item("Lift both plinth clips.", marker: "2.", y: 224)])
        let outro = F.paragraph("Then wipe the vane.", y: 300)
        let layout = RecognisedLayout(title: nil, paragraphs: [intro] + itemParagraphs + [outro], lists: [list])
        XCTAssertEqual(layout.blocks.map(\.kind), [.paragraph, .listItem(marker: "1."), .listItem(marker: "2."), .paragraph])
    }

    func testAListInsideATableIsNotWrittenAgain() {
        // The table's cells, read as a list too: the list's centre lies inside the table.
        let before = F.paragraph("Set the drift before the flow.", y: 100)
        let cells = [F.paragraph("Setting", x: 110, y: 210), F.paragraph("Drift 4 mm", x: 110, y: 240)]
        let table = Block.table(rows: [["Setting"], ["Drift 4 mm"]], rect: CGRect(x: 100, y: 200, width: 1000, height: 80))
        let inside = RecognisedLayout.List(rect: CGRect(x: 105, y: 205, width: 400, height: 60),
                                           items: [F.item("Setting", marker: "", y: 210), F.item("Drift 4 mm", marker: "", y: 240)])
        let after = F.paragraph("Then close the housing.", y: 400)
        let outside = RecognisedLayout.List(rect: CGRect(x: 110, y: 495, width: 520, height: 30),
                                            items: [F.item("Wipe the vane.", marker: "1.", y: 500)])
        let layout = RecognisedLayout(title: nil, paragraphs: [before] + cells + [after], lists: [inside, outside], tables: [table])
        XCTAssertEqual(layout.blocks.map(\.kind), [.paragraph, table.kind, .paragraph, .listItem(marker: "1.")],
                       "the table's words once, as its rows; a list outside every table is kept")
        XCTAssertEqual(layout.render().components(separatedBy: "Drift 4 mm").count, 2, "written once")

        XCTAssertEqual(RecognisedLayout.listsOutsideTables([inside, outside], tables: [table]), [outside])
        XCTAssertEqual(RecognisedLayout.listsOutsideTables([inside], tables: []), [inside])
    }

    func testTheTitleReplacesItsParagraphOrGoesFirst() {
        let title = F.title("Blorvex Unit Servicing")
        let titleParagraph = F.paragraph("Blorvex Unit Servicing", y: 45)
        let body = F.paragraph("The housing keeps the quandle clear.", y: 120)
        let matched = RecognisedLayout(title: title, paragraphs: [titleParagraph, body])
        XCTAssertEqual(matched.blocks.map(\.kind), [.title, .paragraph], "written once, as the title")

        let unmatched = RecognisedLayout(title: title, paragraphs: [body])
        XCTAssertEqual(unmatched.blocks.first?.kind, .title)
        XCTAssertEqual(unmatched.blocks.count, 2)
    }

    func testARegionNoParagraphFellInsideIsPlacedByItsTop() {
        let above = F.paragraph("Above the table.", y: 100)
        let below = F.paragraph("Below the table.", y: 500)
        let table = Block.table(rows: [["Flow", "12 L"]], rect: CGRect(x: 100, y: 300, width: 300, height: 40))
        let layout = RecognisedLayout(title: nil, paragraphs: [above, below], tables: [table])
        XCTAssertEqual(layout.blocks.map(\.text), ["Above the table.", "Flow 12 L", "Below the table."],
                       "nothing the reading returned is dropped")
    }

    // MARK: - Rendering

    func testParagraphsAreSeparatedAndTheirLinesRunTogether() {
        let layout = RecognisedLayout(blocks: [
            F.paragraph(["The blorvex housing keeps the", "quandle clear of debris."], y: 100),
            F.paragraph(["Remove the outer cover."], y: 200),
        ])
        XCTAssertEqual(layout.render(),
                       "The blorvex housing keeps the quandle clear of debris.\n\nRemove the outer cover.")
    }

    func testANumberedListKeepsItsNumbersAndABulletListItsDashOnly() {
        let layout = RecognisedLayout(blocks: [
            F.paragraph("Before servicing:", y: 100),
            F.item("Close the zentor valve.", marker: "1.", y: 140),
            F.item("Lift both plinth clips.", marker: "2.", y: 164),
            F.item("Keep the frimble lamp dark.", marker: RecognisedLayout.listMarker("•"), y: 220),
            F.paragraph("Then wipe the vane.", y: 300),
        ])
        XCTAssertEqual(layout.render(), """
            Before servicing:

            - 1. Close the zentor valve.
            - 2. Lift both plinth clips.
            - Keep the frimble lamp dark.

            Then wipe the vane.
            """)
    }

    func testListMarkersKeepNumbersAndLettersOnly() {
        XCTAssertEqual(RecognisedLayout.listMarker(" 3. "), "3.")
        XCTAssertEqual(RecognisedLayout.listMarker("b)"), "b)")
        XCTAssertEqual(RecognisedLayout.listMarker("•"), "")
        XCTAssertEqual(RecognisedLayout.listMarker("-"), "")
    }

    func testAListItemIsItsContentWithTheMarkerTakenOffOnlyWhenItBeginsIt() {
        XCTAssertEqual(RecognisedLayout.listItemText(content: "3. Close the zentor valve.", marker: "3."),
                       "Close the zentor valve.", "a marker read into the content is taken off")
        XCTAssertEqual(RecognisedLayout.listItemText(content: "Close the zentor valve.", marker: "•"),
                       "Close the zentor valve.", "a drawn bullet never read into the content cuts nothing")
        XCTAssertEqual(RecognisedLayout.listItemText(content: "Lift the clips.", marker: " 2. "),
                       "Lift the clips.", "a marker the content doesn't begin with cuts nothing")
        XCTAssertEqual(RecognisedLayout.listItemText(content: "• Keep the frimble lamp dark.", marker: " • "),
                       "Keep the frimble lamp dark.")
        XCTAssertEqual(RecognisedLayout.listItemText(content: "Wipe the vane.", marker: ""), "Wipe the vane.")
    }

    func testAPageTheLayoutReadingMakesCarriesItsFloor() {
        let page = RecognisedLayout(blocks: [F.paragraph("The housing keeps the quandle clear.", y: 100)]).scannedPageText()
        XCTAssertEqual(page?.lowConfidenceFloor, RecognisedLayout.lowConfidenceFloor)
        XCTAssertEqual(RecognisedLayout.lowConfidenceFloor, 0.45, "measured 2026-12-19; the line reading keeps 0.5")
    }

    func testATableIsWrittenAsRowsNeverAsAGrid() {
        let table = Block.table(rows: [["Setting", "Low", "High"], ["Drift", "4 mm", ""], [" ", ""], ["Flow", "12 L", "30 L"]])
        let rendered = RecognisedLayout(blocks: [table]).render()
        XCTAssertEqual(rendered, "Setting Low High\nDrift 4 mm\nFlow 12 L 30 L")
        XCTAssertFalse(rendered.contains("|"), "no grid: cells read with language correction on keep no column")
    }

    func testAnEmptyLayoutRendersNothingAndGivesNoPage() {
        let empty = RecognisedLayout(blocks: [])
        XCTAssertEqual(empty.render(), "")
        XCTAssertNil(empty.scannedPageText())
        XCTAssertEqual(empty.meanConfidence, 0)

        let blankRegions = RecognisedLayout(blocks: [Block(.paragraph, text: "  "), .table(rows: [[""]])])
        XCTAssertEqual(blankRegions.render(), "", "regions with no text are left out")
        XCTAssertNil(blankRegions.scannedPageText(), "so the reader falls back to the line reading")
    }

    func testMeanConfidenceIsTheMeanOfWordsNotOfRegions() {
        let long = F.paragraph("one two three", y: 100, confidence: 0.9)
        let short = F.paragraph("four", y: 200, confidence: 0.1)
        let layout = RecognisedLayout(blocks: [long, short])
        XCTAssertEqual(layout.meanConfidence, (0.9 * 3 + 0.1) / 4, accuracy: 1e-6)
        XCTAssertEqual(short.confidence, 0.1, accuracy: 1e-6)
        XCTAssertEqual(Block(.paragraph, text: "no words kept").confidence, 0)

        let page = layout.scannedPageText()
        XCTAssertEqual(page?.text, "one two three\n\nfour")
        XCTAssertEqual(page?.confidence ?? 0, layout.meanConfidence, accuracy: 1e-6)
    }

    // MARK: - Through the chunker

    func testARenderedPageChunksAtSentencesWithNoHeadingsWhenTheyAreOff() {
        let layout = RecognisedLayout(blocks: [
            F.title("Blorvex Unit Servicing"),
            F.paragraph(["The blorvex housing keeps the quandle assembly clear", "of debris before any servicing begins."], y: 100),
            F.paragraph("Cleaning", y: 160, height: 30),
            F.paragraph(["Remove the outer cover by lifting the two plinth", "clips, then wipe the vane with a dry cloth."], y: 200),
            F.item("Close the zentor valve.", marker: "1.", y: 260),
            F.item("Lift both plinth clips.", marker: "2.", y: 284),
        ])
        let rendered = layout.render()
        XCTAssertFalse(DocumentChunker.hasStructuredHeadings(rendered), "headings off: the lexical headings stay")

        let chunker = DocumentChunker(targetChars: 120, maxChars: 300, overlapChars: 0)
        let chunks = chunker.chunk(rendered)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.contains { $0.text.contains("keeps the quandle assembly clear of debris before any servicing begins.") },
                      "a sentence the scan broke over two lines reaches the chunker whole")
        XCTAssertTrue(rendered.hasSuffix("- 1. Close the zentor valve.\n- 2. Lift both plinth clips."),
                      "a numbered list keeps its numbers")
        XCTAssertTrue(chunks.contains { $0.text.contains("- 2. Lift both plinth clips.") })
        // The sentence tokenizer reads "1." before a capital as a sentence of its own, so a packed
        // chunk can end on a bare step number, as it can on today's flat lines. Not changed here.
        XCTAssertTrue(chunks.allSatisfy { $0.section == nil }, "no section is invented from a step or a sentence")
        for chunk in chunks {
            XCTAssertFalse(chunk.text.hasPrefix("of debris") || chunk.text.hasPrefix("clips,"),
                           "no chunk opens part-way through a recognised paragraph's sentence")
        }

        let headed = chunker.chunk(layout.render(policy: LayoutHeadingPolicy(writesHeadings: true)))
        XCTAssertEqual(headed.last?.section, "Cleaning", "with headings written, the measured heading is the section")
    }

    func testRenderedPagesKeepTheirPageNumbersThroughTheExtractorsJoin() {
        let one = RecognisedLayout(blocks: [F.paragraph("The first scanned page closes the valve.", y: 100)]).render()
        let two = RecognisedLayout(blocks: [F.paragraph("The second scanned page wipes the vane.", y: 100)]).render()
        let chunks = DocumentChunker(targetChars: 60, maxChars: 200, overlapChars: 0).chunk(one + "\u{0C}" + two)
        XCTAssertEqual(chunks.map(\.page), [1, 2])
    }
}
