import XCTest
@testable import OpenGlasses

/// What the camera's read of a pack is trusted for (Plan IZ P0).
final class ProductReadTests: XCTestCase {

    func testAConfidentReadNamesTheProduct() {
        let read = ProductRead(json: [
            "name": "Dark Ghana", "brand": "Whittaker's", "variant": "250 g", "category": "chocolate block",
            "visible_text": ["72% cocoa", " ", 4, "Made in Porirua"], "confidence": 0.9,
        ])
        XCTAssertEqual(read.visibleText, ["72% cocoa", "Made in Porirua"])
        XCTAssertTrue(read.isEstablished)
        XCTAssertFalse(read.isTentative)
        XCTAssertEqual(read.query, ProductQuery(name: "Dark Ghana", brand: "Whittaker's", variant: "250 g"))
        XCTAssertEqual(read.spokenLine, "Whittaker's Dark Ghana, 250 g.")
    }

    func testAMiddlingReadIsSaidWithIThink() {
        let read = ProductRead(json: ["name": "Dark Ghana", "brand": "Whittaker's", "confidence": 0.6])
        XCTAssertTrue(read.isEstablished)
        XCTAssertTrue(read.isTentative)
        XCTAssertEqual(read.spokenLine, "I think it's Whittaker's Dark Ghana.")
    }

    func testALowConfidenceReadAsksForTheBarcode() {
        let read = ProductRead(json: ["name": "Dark Ghana", "brand": "Whittaker's", "confidence": 0.49])
        XCTAssertFalse(read.isEstablished)
        XCTAssertNil(read.query)
        XCTAssertEqual(read.spokenLine, "I can't make out the product. Try the barcode.")
    }

    /// An unreported confidence is not a good one.
    func testAReadWithNoConfidenceIsNotEstablished() {
        let read = ProductRead(json: ["name": "Dark Ghana", "brand": "Whittaker's"])
        XCTAssertNil(read.confidence)
        XCTAssertFalse(read.isEstablished)
        XCTAssertNil(read.query)
    }

    func testAConfidentReadOfNothingIsNotAProduct() {
        let read = ProductRead(json: ["name": "  ", "brand": 7, "variant": "250 g", "confidence": 0.95])
        XCTAssertNil(read.name)
        XCTAssertNil(read.brand)
        XCTAssertFalse(read.isEstablished)
        XCTAssertEqual(read.spokenLine, ProductRead.unreadableLine)
    }

    func testABrandAloneIsEnoughToSearch() {
        let read = ProductRead(json: ["brand": "Whittaker's", "confidence": 1])
        XCTAssertEqual(read.query?.searchPhrase, "Whittaker's")
        XCTAssertEqual(read.confidence, 1)
    }
}
