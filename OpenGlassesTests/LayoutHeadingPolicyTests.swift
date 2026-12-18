import CoreGraphics
import XCTest
@testable import OpenGlasses

/// Plan MA §5, P7, decision 8 — headings on a recognised page by line height, the recognised-page
/// version of `ManualStructure`'s size rule, and written as `## ` only when the policy says so.
/// Hand-built layouts, invented words; body lines 20 tall.
final class LayoutHeadingPolicyTests: XCTestCase {

    private typealias F = RecognisedLayoutFixtures
    private let writing = LayoutHeadingPolicy(writesHeadings: true)

    private func page(_ heading: RecognisedLayout.Block) -> RecognisedLayout {
        RecognisedLayout(blocks: [
            F.paragraph(["The blorvex housing keeps the quandle", "assembly clear of debris."], y: 100),
            heading,
            F.paragraph(["Remove the outer cover by lifting", "the two plinth clips."], y: 260),
            F.item("Close the zentor valve.", marker: "1.", y: 330),
        ])
    }

    func testATallShortLineStandingAloneIsAHeading() {
        let layout = page(F.paragraph("Cleaning the Vane", y: 200, height: 30))
        XCTAssertEqual(writing.medianBodyLineHeight(in: layout), 20)
        XCTAssertEqual(writing.headings(in: layout), [1])
        XCTAssertTrue(layout.render(policy: writing).contains("\n\n## Cleaning the Vane\n\n"))
    }

    func testATallLongLineIsNotAHeading() {
        let long = "Every blorvex unit leaves the works with its zentor valve closed and its frimble lamp dark"
        let layout = page(F.paragraph(long, y: 200, height: 30))
        XCTAssertEqual(writing.headings(in: layout), [], "a pull quote or a lead-in, not a place in the document")
    }

    func testALineOnlySlightlyTallerOrNotStandingAloneIsNotAHeading() {
        XCTAssertEqual(writing.headings(in: page(F.paragraph("Cleaning the Vane", y: 200, height: 23))), [],
                       "under 1.2 times the body")
        XCTAssertEqual(writing.headings(in: page(F.paragraph(["Cleaning", "the Vane"], y: 200, height: 30))), [],
                       "two lines are a paragraph, not a heading standing alone")
        let tallItem = RecognisedLayout.Block(.listItem(marker: "2."), text: "Lift the clips.",
                                              rect: CGRect(x: 120, y: 200, width: 300, height: 30),
                                              lines: [.init("2. Lift the clips.", rect: CGRect(x: 120, y: 200, width: 300, height: 30))])
        XCTAssertEqual(writing.headings(in: page(tallItem)), [], "a list item is never a heading")
    }

    func testOneLineHeightOnThePageGivesNone() {
        let uniform = page(F.paragraph("Cleaning the Vane", y: 200))
        XCTAssertEqual(writing.headings(in: uniform), [])
        let single = RecognisedLayout(blocks: [F.paragraph("Cleaning the Vane", y: 200, height: 30)])
        XCTAssertEqual(writing.headings(in: single), [], "one line is its own median")
        XCTAssertNil(writing.medianBodyLineHeight(in: RecognisedLayout(blocks: [F.title("Blorvex")])))
    }

    func testTheTitleAlwaysIs() {
        let layout = RecognisedLayout(blocks: [F.title("Blorvex Unit Servicing", height: 20),
                                               F.paragraph("The housing keeps the quandle clear.", y: 120)])
        XCTAssertEqual(writing.headings(in: layout), [0], "the recogniser's title, whatever its height")
        XCTAssertTrue(layout.render(policy: writing).hasPrefix("## Blorvex Unit Servicing\n\n"))
    }

    func testHeadingsAreFoundButNeverWrittenInProduction() {
        XCTAssertFalse(LayoutHeadingPolicy.production.writesHeadings, "decision 8: written only on a measurement")
        XCTAssertFalse(LayoutHeadingPolicy().writesHeadings)

        var layout = page(F.paragraph("Cleaning the Vane", y: 200, height: 30))
        layout.blocks.insert(F.title("Blorvex Unit Servicing"), at: 0)
        XCTAssertEqual(LayoutHeadingPolicy.production.headings(in: layout), [0, 2], "found, for the measurement")
        let rendered = layout.render()
        XCTAssertFalse(rendered.contains("## "))
        XCTAssertFalse(DocumentChunker.hasStructuredHeadings(rendered))
        XCTAssertTrue(rendered.hasPrefix("Blorvex Unit Servicing\n\n"), "a heading is written as a paragraph")
        XCTAssertTrue(rendered.contains("\n\nCleaning the Vane\n\n"))
    }
}
