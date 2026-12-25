import XCTest
@testable import OpenGlasses

/// The exact words for a lookup: a price always with its shop, and never surer than it is
/// (Plan IZ P0).
final class ProductPhraserTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let product = ProductQuery(name: "Dark Ghana", brand: "Whittaker's", variant: "250 g")

    private func price(_ amount: String, _ store: String, currency: String = "NZD", approximate: Bool = false,
                       assumed: Bool = false) -> PriceObservation {
        PriceObservation(amount: Decimal(string: amount)!, currency: currency, store: store,
                         site: store.lowercased().replacingOccurrences(of: " ", with: "") + ".example",
                         url: "https://example.com", observedAt: now, isApproximate: approximate, currencyIsAssumed: assumed)
    }

    private func spoken(_ prices: [PriceObservation], product: ProductQuery? = nil, reviews: ReviewSummary? = nil,
                        home: String = "NZD") -> String {
        ProductPhraser.spoken(product: product ?? self.product,
                              prices: PriceSummary.summarise(prices, homeCurrency: home),
                              reviews: reviews, homeCurrency: home)
    }

    private func hud(_ prices: [PriceObservation], product: ProductQuery? = nil, home: String = "NZD") -> String? {
        ProductPhraser.hudLine(product: product ?? self.product,
                               prices: PriceSummary.summarise(prices, homeCurrency: home), homeCurrency: home)
    }

    // MARK: - Spoken

    func testNoPriceSaysSo() {
        XCTAssertEqual(spoken([]), "I couldn't find a price for Whittaker's Dark Ghana, 250 g.")
        XCTAssertEqual(spoken([], product: ProductQuery()), "I couldn't find a price for that.")
    }

    func testOneShopIsSaidAsOneShop() {
        XCTAssertEqual(spoken([price("6.50", "Countdown")]),
                       "Whittaker's Dark Ghana, 250 g: one shop lists it at $6.50, Countdown.")
    }

    func testALowerBoundIsSaidAsFrom() {
        XCTAssertEqual(spoken([price("6.50", "Countdown", approximate: true)]),
                       "Whittaker's Dark Ghana, 250 g: one shop lists it from $6.50, Countdown.")
    }

    func testShopsThatAgreeAreSaidAsAround() {
        XCTAssertEqual(spoken([price("6.29", "Paknsave"), price("6.50", "Countdown")]),
                       "Whittaker's Dark Ghana, 250 g: around $6.40 at Paknsave and Countdown.")
        XCTAssertEqual(spoken([price("6.29", "Paknsave"), price("6.50", "Countdown"), price("6.79", "New World")]),
                       "Whittaker's Dark Ghana, 250 g: around $6.50 at Paknsave, Countdown and one other shop.")
        XCTAssertEqual(spoken([price("6.29", "A"), price("6.30", "B"), price("6.50", "C"), price("6.79", "D")]),
                       "Whittaker's Dark Ghana, 250 g: around $6.40 at A, B and 2 other shops.")
    }

    func testShopsThatDisagreeAreSaidAsASpread() {
        XCTAssertEqual(spoken([price("14.50", "New World"), price("9.99", "Paknsave")]),
                       "Whittaker's Dark Ghana, 250 g: prices vary, from $9.99 at Paknsave to $14.50 at New World.")
    }

    func testAnAssumedCurrencyIsSaidAsAssumed() {
        XCTAssertEqual(spoken([price("6.50", "Amazon", assumed: true)]),
                       "Whittaker's Dark Ghana, 250 g: one shop lists it at $6.50, Amazon, if that's in New Zealand dollars.")
        // One shop whose currency was written is enough to stop the caveat.
        XCTAssertEqual(spoken([price("6.40", "Amazon", assumed: true), price("6.50", "Countdown")]),
                       "Whittaker's Dark Ghana, 250 g: around $6.50 at Amazon and Countdown.")
    }

    func testAnotherCurrencyIsSaidAsWritten() {
        XCTAssertEqual(spoken([price("3.95", "Carrefour", currency: "EUR")]),
                       "Whittaker's Dark Ghana, 250 g: one shop lists it at €3.95, Carrefour.")
        XCTAssertEqual(spoken([price("7.20", "Coles", currency: "AUD")]),
                       "Whittaker's Dark Ghana, 250 g: one shop lists it at A$7.20, Coles.")
        XCTAssertEqual(spoken([price("7.20", "Coles", currency: "AUD")], home: "AUD"),
                       "Whittaker's Dark Ghana, 250 g: one shop lists it at $7.20, Coles.")
        XCTAssertEqual(spoken([price("12.5", "Migros", currency: "CHF")]),
                       "Whittaker's Dark Ghana, 250 g: one shop lists it at 12.50 CHF, Migros.")
    }

    func testAProductWithNoNameStillGetsASentence() {
        XCTAssertEqual(spoken([price("6.50", "Countdown")], product: ProductQuery()),
                       "One shop lists it at $6.50, Countdown.")
        XCTAssertEqual(spoken([price("6.29", "Paknsave"), price("6.50", "Countdown")], product: ProductQuery()),
                       "Around $6.40 at Paknsave and Countdown.")
    }

    func testARatingIsTheSecondSentence() {
        let rated = ReviewSummary(rating: Decimal(string: "4.6")!, count: 312, store: "Countdown")
        XCTAssertEqual(spoken([price("6.50", "Countdown")], reviews: rated),
                       "Whittaker's Dark Ghana, 250 g: one shop lists it at $6.50, Countdown. Rated 4.6 out of 5 from 312 reviews.")
        XCTAssertEqual(spoken([], reviews: ReviewSummary(rating: 4, count: nil)),
                       "I couldn't find a price for Whittaker's Dark Ghana, 250 g. Rated 4.0 out of 5.")
        XCTAssertEqual(spoken([], reviews: ReviewSummary(rating: 5, count: 1)),
                       "I couldn't find a price for Whittaker's Dark Ghana, 250 g. Rated 5.0 out of 5 from 1 review.")
    }

    /// The rule the plan turns on: no sentence carries an amount without the shop it came from.
    func testAPriceIsNeverSaidWithoutItsShop() {
        let sets: [[PriceObservation]] = [
            [price("6.50", "Countdown")],
            [price("6.50", "Countdown", approximate: true, assumed: true)],
            [price("6.29", "Paknsave"), price("6.50", "Countdown")],
            [price("9.99", "Paknsave"), price("14.50", "New World")],
            [price("3.95", "Carrefour", currency: "EUR"), price("6.50", "Countdown")],
        ]
        for prices in sets {
            let line = spoken(prices)
            let named = PriceSummary.summarise(prices, homeCurrency: "NZD")
            let stores: [String]
            switch named.shape {
            case .none: stores = []
            case .single(let only): stores = [only.store]
            case .around(_, let agreeing): stores = Array(agreeing.prefix(2).map(\.store))
            case .spread(let low, let high): stores = [low.store, high.store]
            }
            XCTAssertFalse(stores.isEmpty)
            for store in stores { XCTAssertTrue(line.contains(store), line) }
            XCTAssertLessThanOrEqual(line.components(separatedBy: ". ").count, 2, line)
        }
        XCTAssertFalse(spoken([]).contains("$"))
    }

    // MARK: - Lens

    func testTheLensLineIsTheNameAndTheBestPrice() {
        XCTAssertEqual(hud([price("6.29", "Paknsave"), price("6.50", "Countdown")]), "Whittaker's Dark Ghana, 250 g · ~$6.40")
        XCTAssertEqual(hud([price("6.50", "Countdown")]), "Whittaker's Dark Ghana, 250 g · $6.50")
        XCTAssertEqual(hud([price("6.50", "Countdown", approximate: true)]), "Whittaker's Dark Ghana, 250 g · from $6.50")
        XCTAssertEqual(hud([price("9.99", "Paknsave"), price("14.50", "New World")]), "Whittaker's Dark Ghana, 250 g · from $9.99")
        XCTAssertEqual(hud([]), "Whittaker's Dark Ghana, 250 g")
        XCTAssertEqual(hud([price("6.50", "Countdown")], product: ProductQuery()), "$6.50")
        XCTAssertNil(hud([], product: ProductQuery()))
    }

    // MARK: - Money

    func testMoneyIsWrittenTheSameInEveryRegion() {
        let cases: [(String, String, Bool, String)] = [
            ("12", "NZD", false, "$12"), ("12.5", "NZD", false, "$12.50"), ("12.499", "NZD", false, "$12.50"),
            ("1299", "NZD", false, "$1299"), ("0.99", "NZD", false, "$0.99"),
            ("6.395", "NZD", true, "$6.40"), ("6.04", "NZD", true, "$6"), ("19.96", "NZD", true, "$20"),
            ("24.49", "NZD", true, "$24"), ("24.5", "NZD", true, "$25"),
            ("1280", "JPY", false, "¥1280"), ("1280.4", "JPY", true, "¥1280"),
            ("12.5", "USD", false, "US$12.50"), ("12.5", "GBP", false, "£12.50"), ("12.5", "SEK", false, "12.50 SEK"),
        ]
        for (amount, currency, around, expected) in cases {
            XCTAssertEqual(ProductPhraser.money(Decimal(string: amount)!, currency: currency, homeCurrency: "NZD", around: around),
                           expected, "\(amount) \(currency)")
        }
    }
}
