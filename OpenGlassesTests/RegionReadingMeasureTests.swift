import XCTest
@testable import OpenGlasses

/// Plan MA §3, *Regions* — of a recognised page's regions, how many came back empty or under the
/// low-confidence floor the import already counts pages against. Hand-built layouts.
final class RegionReadingMeasureTests: XCTestCase {

    private typealias F = RecognisedLayoutFixtures

    private let layout = RecognisedLayout(blocks: [
        F.title("Blorvex Unit Servicing"),
        F.paragraph("The housing keeps the quandle clear.", y: 100, confidence: 0.9),
        F.paragraph("smudged line", y: 140, confidence: 0.2),
        RecognisedLayout.Block(.paragraph, text: " ", rect: .zero),
        .table(rows: [["Drift", "4 mm"]], words: F.words("Drift 4 mm", confidence: 0.6)),
    ])

    func testCountsRegionsEmptyAndUnderTheFloor() {
        let measure = RegionReadingMeasure(layout: layout)
        XCTAssertEqual(measure, RegionReadingMeasure(regions: 5, empty: 1, underFloor: 1))
        XCTAssertEqual(measure.readBadly, 2)
        XCTAssertEqual(measure.shareReadBadly, 0.4, accuracy: 1e-9)
    }

    func testTheFloorIsTheLayoutReadingsFloor() {
        XCTAssertEqual(RegionReadingMeasure(layout: layout).underFloor,
                       RegionReadingMeasure(layout: layout, floor: RecognisedLayout.lowConfidenceFloor).underFloor)
        let stricter = RegionReadingMeasure(layout: layout, floor: 0.7)
        XCTAssertEqual(stricter.underFloor, 2, "the table at 0.6 is now under it too")

        let near = RecognisedLayout(blocks: [F.paragraph("The plinth sits level.", y: 100, confidence: 0.47)])
        XCTAssertEqual(RegionReadingMeasure(layout: near).underFloor, 0, "0.47 is over the layout floor, 0.45")
        XCTAssertEqual(RegionReadingMeasure(layout: near, floor: ScanRenderPolicy().lowConfidenceFloor).underFloor, 1,
                       "the line reading's 0.5 would have counted it")
    }

    func testAnEmptyRegionIsCountedOnceNotAlsoUnderTheFloor() {
        let blank = RecognisedLayout(blocks: [RecognisedLayout.Block(.paragraph, text: "")])
        XCTAssertEqual(RegionReadingMeasure(layout: blank), RegionReadingMeasure(regions: 1, empty: 1, underFloor: 0))
    }

    func testAPageWithNoRegionsReadsNothingBadly() {
        let none = RegionReadingMeasure(layout: RecognisedLayout(blocks: []))
        XCTAssertEqual(none.regions, 0)
        XCTAssertEqual(none.shareReadBadly, 0)
    }
}
