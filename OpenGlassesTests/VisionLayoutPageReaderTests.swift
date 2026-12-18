import CoreGraphics
import XCTest
@testable import OpenGlasses

/// Plan MA P7 — the layout-first reader's choice between the document reading and the line
/// reading, with the document reading replaced by a hand-built layout. No Vision runs here.
@MainActor
final class VisionLayoutPageReaderTests: XCTestCase {

    private typealias F = RecognisedLayoutFixtures

    /// A line reading that says whether it was asked.
    private final class FallbackReader: ScannedPageReader, @unchecked Sendable {
        private(set) var calls = 0
        func recognise(_ image: CGImage) async -> ScannedPageText {
            calls += 1
            return ScannedPageText(text: "line reading", confidence: 1)
        }
    }

    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    func testAPageWithALayoutIsItsRenderingAndMeanConfidence() async throws {
        let layout = RecognisedLayout(blocks: [F.paragraph("Close the zentor valve.", y: 100, confidence: 0.6),
                                               F.item("Lift the clips.", marker: "1.", y: 140)])
        let fallback = FallbackReader()
        let reader = VisionLayoutPageReader(fallback: fallback, layoutSource: { _ in layout })
        let page = await reader.recognise(try image())
        XCTAssertEqual(page.text, "Close the zentor valve.\n\n- 1. Lift the clips.")
        XCTAssertEqual(page.confidence, layout.meanConfidence, accuracy: 1e-6)
        XCTAssertEqual(fallback.calls, 0, "a clean page costs one reading")
    }

    func testAFailedOrEmptyDocumentReadingFallsBackToTheLineReading() async throws {
        let failed = FallbackReader()
        let page = await VisionLayoutPageReader(fallback: failed, layoutSource: { _ in nil }).recognise(try image())
        XCTAssertEqual(page.text, "line reading")
        XCTAssertEqual(failed.calls, 1)

        let empty = FallbackReader()
        let blank = RecognisedLayout(blocks: [RecognisedLayout.Block(.paragraph, text: "  ")])
        _ = await VisionLayoutPageReader(fallback: empty, layoutSource: { _ in blank }).recognise(try image())
        XCTAssertEqual(empty.calls, 1, "a reading that found no text never replaces one that might")
    }

    func testHeadingsFollowTheReadersPolicy() async throws {
        let layout = RecognisedLayout(blocks: [F.title("Blorvex Unit Servicing"), F.paragraph("The housing.", y: 120)])
        let off = await VisionLayoutPageReader(fallback: FallbackReader(), layoutSource: { _ in layout }).recognise(try image())
        XCTAssertFalse(off.text.contains("## "))
        let on = await VisionLayoutPageReader(headingPolicy: LayoutHeadingPolicy(writesHeadings: true),
                                              fallback: FallbackReader(), layoutSource: { _ in layout }).recognise(try image())
        XCTAssertTrue(on.text.hasPrefix("## Blorvex Unit Servicing"))
    }

    func testImportKeepsTheLineReadingUntilTheMeasurement() {
        XCTAssertTrue(VaultImporter.defaultScanReader is VisionScannedPageReader,
                      "the layout-first reader takes over only on the Mac measurement (Plan MA P7)")
    }

    func testTheLayoutReadersDefaultsAreHeadingsOffAndTheLineReadingAsFallback() {
        let reader = VisionLayoutPageReader()
        XCTAssertFalse(reader.headingPolicy.writesHeadings, "decision 8: headings written only on a measurement")
        XCTAssertTrue(reader.fallback is VisionScannedPageReader, "the line reading stays the fallback")
    }
}
