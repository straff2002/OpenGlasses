import XCTest
@testable import OpenGlasses

/// The `product_read` schema asks only for what is printed, and its card never names a product it
/// could not read (Plan IZ P0).
final class ProductReadSchemaTests: XCTestCase {

    private let schema = ProductReadSchema()

    func testTheSchemaAsksForThePackAndRequiresAConfidence() throws {
        XCTAssertEqual(schema.kind, "product_read")
        XCTAssertEqual(schema.confidenceFloor, ProductRead.confidenceFloor)
        let properties = try XCTUnwrap(schema.jsonSchema["properties"] as? [String: Any])
        XCTAssertEqual(Set(properties.keys), ["name", "brand", "variant", "category", "visible_text", "confidence"])
        XCTAssertEqual(schema.jsonSchema["required"] as? [String], ["confidence"])
    }

    /// The read is of the pack. Price and opinion come from a search that names its shops.
    func testThePromptForbidsCompletingFromMemoryAndPricing() {
        let prompt = schema.systemPrompt
        XCTAssertTrue(prompt.contains("Never complete a name from memory"))
        XCTAssertTrue(prompt.contains("Do not state or guess a price, a rating or an opinion"))
    }

    func testAConfidentReadMakesACardThatNamesTheProduct() throws {
        let card = try schema.makeCard(from: [
            "name": "Dark Ghana", "brand": "Whittaker's", "variant": "250 g", "category": "chocolate block",
            "confidence": 0.9,
        ], context: nil)
        XCTAssertEqual(card.kind, "product_read")
        XCTAssertEqual(card.tier, .ok)
        XCTAssertEqual(card.summary, "Whittaker's Dark Ghana, 250 g.")
        XCTAssertEqual(card.subtitle, "chocolate block")
        XCTAssertEqual(card.findings.map(\.label), ["Whittaker's Dark Ghana, 250 g"])
        XCTAssertEqual(card.confidence, 0.9)
        XCTAssertTrue(card.stillNeeded.isEmpty)
    }

    func testATentativeReadSaysIThink() throws {
        let card = try schema.makeCard(from: ["name": "Dark Ghana", "brand": "Whittaker's", "confidence": 0.6], context: nil)
        XCTAssertEqual(card.tier, .ok)
        XCTAssertEqual(card.summary, "I think it's Whittaker's Dark Ghana.")
    }

    func testAReadBelowTheFloorNamesNothingAndAsksForTheBarcode() throws {
        for json: [String: Any] in [
            ["name": "Dark Ghana", "brand": "Whittaker's", "confidence": 0.3],
            ["name": "Dark Ghana", "brand": "Whittaker's"],
            ["confidence": 0],
            [:],
        ] {
            let card = try schema.makeCard(from: json, context: nil)
            XCTAssertEqual(card.tier, .unknown)
            XCTAssertEqual(card.summary, ProductRead.unreadableLine)
            XCTAssertTrue(card.findings.isEmpty, "an unread product is never named on the card")
            XCTAssertEqual(card.stillNeeded.count, 1)
        }
    }
}
