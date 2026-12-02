import XCTest
@testable import OpenGlasses

/// "Show page 61" on Apple's on-device model is one `manual_figure` call made in code, and what the
/// wearer hears is the tool's result without its words to the model (Plan JD, the field report of
/// 2026-12-02, build 808).
@MainActor
final class ApplePageRouteTests: XCTestCase {

    // MARK: - The call

    func testAPageAskedForByNumberIsAPageCall() {
        for turn in ["show page 61", "Show page 61", "open page 61", "go to page 61",
                     "show me page 61 of the service manual"] {
            let arguments = ApplePageRoute.arguments(for: turn)
            XCTAssertEqual(arguments?.count, 1, turn)
            XCTAssertEqual(arguments?["page"] as? Int, 61, turn)
        }
    }

    func testAPrintedPageIsAPrintedPageCall() {
        let arguments = ApplePageRoute.arguments(for: "show printed page 57")
        XCTAssertEqual(arguments?.count, 1)
        XCTAssertEqual(arguments?["printed_page"] as? String, "57")
    }

    func testAFigureOrTableIsAFigureCall() {
        for (turn, figure) in [("show figure 58", "Figure 58"), ("show me fig 58", "Figure 58"),
                               ("open the wiring diagram, figure 58", "Figure 58"), ("show table 16", "Table 16")] {
            let arguments = ApplePageRoute.arguments(for: turn)
            XCTAssertEqual(arguments?.count, 1, turn)
            XCTAssertEqual(arguments?["figure"] as? String, figure, turn)
        }
    }

    func testAgainBringsBackTheLastOne() {
        for turn in ["show that figure again", "show the last page again"] {
            let arguments = ApplePageRoute.arguments(for: turn)
            XCTAssertEqual(arguments?.count, 1, turn)
            XCTAssertEqual(arguments?["again"] as? Bool, true, turn)
        }
    }

    func testAnythingElseIsTheModels() {
        for turn in ["Show page 61?", "show me the wiring diagram", "show me the table", "log supply air 140",
                     "page 61 says 140 degrees", "show me pages 61 and 62", "I'll look at page 61 later",
                     "show me page 61 and send it to the office", "What's on page 61?", ""] {
            XCTAssertNil(ApplePageRoute.arguments(for: turn), turn)
        }
    }

    // MARK: - What is said

    /// Never a sentence to the model.
    private func assertSpokenToTheWearer(_ spoken: String, file: StaticString = #filePath, line: UInt = #line) {
        for word in ["technician", "manual_lookup", "your next turn", "you asked"] {
            XCTAssertFalse(spoken.localizedCaseInsensitiveContains(word), "\(spoken) says \(word)", file: file, line: line)
        }
    }

    /// `ManualFigureTool.show`'s lines, copied: its first and its picture line.
    private let pictureLine = "The page is attached to your next turn as an image, so read the drawing there rather "
        + "than describing it from the labels."

    func testAFigureThatOpenedIsOnThePhone() {
        let result = "Showing Figure 58 on the technician's phone. Source: Service Manual, page 63, Figure 58. "
            + pictureLine
        let spoken = ApplePageRoute.spoken(result: result)
        XCTAssertEqual(spoken, "Figure 58 is on your phone.")
        assertSpokenToTheWearer(spoken)
    }

    func testAPageThatOpenedSaysWhichPage() {
        let opened = ManualFigureTool.openedPageLine(physical: 63, printed: "57", documentTitle: "Service Manual")
        let result = "Showing the drawing on page 63 on the technician's phone. Source: Service Manual, page 63. "
            + opened + " " + pictureLine
        let spoken = ApplePageRoute.spoken(result: result)
        XCTAssertEqual(spoken, "The drawing on page 63 is on your phone. PDF page 63, printed page 57, of Service Manual.")
        assertSpokenToTheWearer(spoken)

        let unprinted = ManualFigureTool.openedPageLine(physical: 12, printed: nil, documentTitle: "Service Manual")
        let plain = ApplePageRoute.spoken(result: "Showing the drawing on page 12 on the technician's phone. Source: "
            + "Service Manual, page 12. " + unprinted + " " + pictureLine)
        XCTAssertEqual(plain, "The drawing on page 12 is on your phone. PDF page 12 of Service Manual.")
        assertSpokenToTheWearer(plain)
    }

    func testAgainIsBackOnThePhone() {
        let spoken = ApplePageRoute.spoken(result: "Back to Figure 58 on the technician's phone. Source: Service Manual, "
            + "page 63, Figure 58. " + pictureLine)
        XCTAssertEqual(spoken, "Back to Figure 58 on your phone.")
        assertSpokenToTheWearer(spoken)
    }

    func testAManualImportedAsTextHasNoPage() {
        // `ManualFigureTool.show`, a document imported as text.
        let spoken = ApplePageRoute.spoken(result: "Showing Figure 58 on the technician's phone. Source: Service "
            + "Manual, page 63, Figure 58. The figure is cited but this document was imported as text, so there is no "
            + "page to show; import the PDF to see it.")
        XCTAssertEqual(spoken, "Figure 58 is cited, but that manual was imported as text, so there's no page to show. "
                       + "Import the PDF to see it.")
        assertSpokenToTheWearer(spoken)
    }

    func testThePrintedPageRefusalsAskTheWearer() {
        let unknown = ApplePageRoute.spoken(result: ManualFigureTool.printedPageRefusal("57", repeatedIn: []))
        XCTAssertEqual(unknown, "No loaded manual has a page printed \"57\" that the app could read, so nothing was "
                       + "opened — not PDF page 57 either, which is a different page. Say the PDF page, or a figure "
                       + "or table number.")
        assertSpokenToTheWearer(unknown)
        let repeated = ApplePageRoute.spoken(result: ManualFigureTool.printedPageRefusal("3", repeatedIn: ["Invented Book"]))
        XCTAssertEqual(repeated, "Printed page 3 is printed on more than one page of Invented Book (front matter and "
                       + "body, most likely), so nothing was opened. Say the PDF page, or a figure or table number.")
        assertSpokenToTheWearer(repeated)
    }

    func testTheToolsOtherAnswersAreSaidWithoutTheirWordsToTheModel() {
        let cases: [(result: String, spoken: String)] = [
            // `ManualFigureTool.execute`, a figure no manual has.
            ("No Figure 58 in the manuals loaded for this vault. Ask for it by page number, or search the manuals "
             + "with manual_lookup.",
             "No Figure 58 in the manuals loaded for this vault. Ask for it by page number."),
            // `ManualFigureTool.execute`, a page nothing is stored for.
            ("Nothing is stored for page 61 of the loaded manuals.",
             "Nothing is stored for page 61 of the loaded manuals."),
            // `ManualFigureTool.execute`, 'again' with nothing shown.
            ("No figure has been shown yet in this session. Name a figure or a page number.",
             "No figure has been shown yet in this session. Name a figure or a page number."),
            // `ManualDocumentChoice.pick`, the page in two manuals.
            ("Page 61 is in more than one manual: Installation Instructions; Service Manual. Ask the technician "
             + "which, then call again with 'document'. Nothing was opened.",
             "Page 61 is in more than one manual: Installation Instructions; Service Manual. Say it again with the "
             + "manual's name, as in \"of the service manual\". Nothing was opened."),
            // `VaultIndexingMonitor.unsearchableSentence`, still indexing.
            ("The Plant A manuals are still being indexed. They can't be searched until that finishes; tell the "
             + "technician, and don't search again this turn.",
             "The Plant A manuals are still being indexed."),
            (MyManualsPaywallCopy.locked, MyManualsPaywallCopy.locked),
            // `ManualFigureTool.execute`, Field Assist off.
            ("Field Assist is disabled. Enable it in Settings → Field Assist.",
             "Field Assist is disabled. Enable it in Settings → Field Assist."),
            (ManualFigureTool.notOpenedReply, ApplePageRoute.couldNotOpen),
            // `LLMService.runAppleTool`, a call the router refused.
            ("Error: tools are not available", ApplePageRoute.couldNotOpen),
            ("", ApplePageRoute.couldNotOpen),
        ]
        for (result, expected) in cases {
            let spoken = ApplePageRoute.spoken(result: result)
            XCTAssertEqual(spoken, expected, result)
            assertSpokenToTheWearer(spoken)
        }
    }
}
