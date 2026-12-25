import XCTest
@testable import OpenGlasses

/// A rating is only what a result wrote down (Plan IZ P0).
final class ReviewSummaryTests: XCTestCase {

    private func read(_ text: String) -> String? {
        ReviewSummary.parse(text).map { "\($0.rating)" + ($0.count.map { " from \($0)" } ?? "") }
    }

    func testRatingsAreReadInTheShapesShopsWriteThem() {
        let cases: [(String, String?)] = [
            ("Rated 4.6 out of 5 by 312 reviews", "4.6 from 312"),
            ("4.6 (312)", "4.6 from 312"),
            ("4.6 (1,204) · In stock", "4.6 from 1204"),
            ("4,6 von 5 Sternen. 4,6/5", "4.6"),
            ("4.5 stars · 87 ratings", "4.5 from 87"),
            ("Rating: 4.8 - 2,310 reviews", "4.8 from 2310"),
            ("★★★★☆ 4.2★ from 19 customer reviews", "4.2 from 19"),
            ("5/5", "5"),
            ("4 out of 5", "4"),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(read(text), expected, text)
        }
    }

    func testWhatIsNotARatingIsNotRead() {
        let cases = [
            "312 reviews",                       // a count alone says nothing about the product
            "Great chocolate, everyone loves it", // no sentiment inference
            "$4.50 (250g)",                      // a price and a pack size
            "9.5 out of 5",                      // not a rating out of five
            "0.5 stars",                         // below the scale
            "Version 4.6 released",
            "",
        ]
        for text in cases {
            XCTAssertNil(read(text), text)
        }
    }

    func testAPriceBesideARatingIsNotTheRating() {
        XCTAssertEqual(read("$6.50 · 4.6 (312)"), "4.6 from 312")
    }

    func testTheFirstResultThatQuotesARatingIsUsedAndItsShopNamed() {
        let set = SearchResultSet(backend: .brave, answer: "Rated 1.0 out of 5", results: [
            .init(title: "Dark Ghana 250g", url: "https://www.paknsave.co.nz/p/1", snippet: "$6.29 ea"),
            .init(title: "Dark Ghana 250g | Countdown", url: "https://www.countdown.co.nz/p/2", snippet: "4.6 (312) $6.50"),
            .init(title: "Dark Ghana", url: "https://www.newworld.co.nz/p/3", snippet: "3.9 out of 5"),
        ])
        XCTAssertEqual(ReviewSummary.find(in: set),
                       ReviewSummary(rating: Decimal(string: "4.6")!, count: 312, store: "Countdown"))
    }

    func testNoRatingAnywhereIsNoSummary() {
        let set = SearchResultSet(backend: .tavily, answer: "People like it. 4.9 out of 5.", results: [
            .init(title: "Dark Ghana", url: "https://www.paknsave.co.nz/p/1", snippet: "$6.29"),
        ])
        XCTAssertNil(ReviewSummary.find(in: set))
    }
}
