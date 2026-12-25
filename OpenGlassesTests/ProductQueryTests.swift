import XCTest
@testable import OpenGlasses

/// What is said and what is searched for, from a barcode, the pack's words, or both (Plan IZ P0).
final class ProductQueryTests: XCTestCase {

    private let code = ProductCode(gtin: "09419000030107", raw: "9419000030107", symbology: .ean13)

    func testBrandNameAndSizeAreSaidInThatOrder() {
        let query = ProductQuery(name: "Dark Ghana", brand: "Whittaker's", variant: "250 g")
        XCTAssertEqual(query.spokenName, "Whittaker's Dark Ghana, 250 g")
        XCTAssertEqual(query.searchPhrase, "Whittaker's Dark Ghana 250 g")
        XCTAssertEqual(query.priceSearchPhrase, "Whittaker's Dark Ghana 250 g price")
    }

    func testTheBrandIsSaidOnceWhenTheNameAlreadyStartsWithIt() {
        let query = ProductQuery(name: "whittaker's Dark Ghana", brand: "Whittaker's")
        XCTAssertEqual(query.spokenName, "whittaker's Dark Ghana")
    }

    func testTheNumberIsSearchedAsPrintedAndNeverSpoken() {
        let query = ProductQuery(code: code, name: "Dark Ghana", brand: "Whittaker's")
        XCTAssertEqual(query.searchPhrase, "Whittaker's Dark Ghana 9419000030107")
        XCTAssertEqual(query.spokenName, "Whittaker's Dark Ghana")
        XCTAssertEqual(query.gtin, "09419000030107")
    }

    func testANumberAloneIsSearchedAloneAndNamesNothing() {
        let query = ProductQuery(code: code)
        XCTAssertEqual(query.searchPhrase, "9419000030107")
        XCTAssertNil(query.spokenName)
        XCTAssertFalse(query.isNamed)
        XCTAssertFalse(query.isEmpty)
    }

    func testEmptyAndUntidyWordsAreAbsent() {
        let query = ProductQuery(name: "  ", brand: "\n", variant: "")
        XCTAssertTrue(query.isEmpty)
        XCTAssertNil(query.spokenName)
        XCTAssertNil(query.priceSearchPhrase)
        XCTAssertEqual(ProductQuery(name: " Dark \n Ghana ").name, "Dark Ghana")
    }

    func testAQuerySurvivesBeingStored() throws {
        let query = ProductQuery(code: code, name: "Dark Ghana", brand: "Whittaker's", variant: "250 g")
        let stored = try JSONEncoder().encode(query)
        XCTAssertEqual(try JSONDecoder().decode(ProductQuery.self, from: stored), query)
    }
}
