import XCTest
@testable import OpenGlasses

/// The shopping and wine prompts promise only what the assistant can do (Plan IZ).
///
/// Both used to tell the model it could scan a barcode for product information and reviews and
/// compare prices, when `scan_code` returned a number and nothing looked a product up, so a model
/// told otherwise answered from memory: a price with no shop behind it. They now point at
/// `product_lookup` by what it does, since a prompt cannot know the tool is on offer this turn.
final class ShoppingPresetTests: XCTestCase {

    private func prompt(_ id: String, device: AssistantIdentity.Device) throws -> String {
        try XCTUnwrap(Config.builtInPresets(device: device, languageCode: "en").first { $0.id == id }?.prompt, id)
    }

    func testTheShoppingPromptPromisesNoLookupTheAppCannotMake() throws {
        for device in AssistantIdentity.Device.allCases {
            let prompt = try prompt("preset-shopping-assistant", device: device)
            XCTAssertFalse(prompt.contains("for product information and reviews"))
            XCTAssertFalse(prompt.contains("price comparisons and deal evaluation"))
            XCTAssertTrue(prompt.contains("Never give a price, a rating or a verdict on a deal from memory."))
            XCTAssertTrue(prompt.contains("say which shop each price is from"))
            XCTAssertTrue(prompt.contains("use the product lookup tool when you have it"))
            XCTAssertTrue(prompt.contains("A scanned barcode gives the product's number, not its name or price."))
            XCTAssertTrue(prompt.contains("set a price watch when you have that tool"))
            XCTAssertTrue(prompt.contains("promise no more than that"))
        }
    }

    func testTheWinePromptQuotesNoScoreFromMemory() throws {
        for device in AssistantIdentity.Device.allCases {
            let prompt = try prompt("preset-wine-sommelier", device: device)
            XCTAssertFalse(prompt.contains("barcodes/QR codes for ratings and reviews"))
            XCTAssertTrue(prompt.contains("Never quote a score or a price from memory."))
            XCTAssertTrue(prompt.contains("say which shop each price is from"))
        }
    }
}
