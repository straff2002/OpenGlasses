import XCTest
@testable import OpenGlasses

/// What several shops' prices amount to (Plan IZ P0).
final class PriceSummaryTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func price(_ amount: String, _ store: String, currency: String = "NZD") -> PriceObservation {
        PriceObservation(amount: Decimal(string: amount)!, currency: currency, store: store,
                         site: store.lowercased() + ".example", url: "https://\(store.lowercased()).example/p", observedAt: now)
    }

    func testNoPricesIsNone() {
        XCTAssertEqual(PriceSummary.summarise([], homeCurrency: "NZD"), PriceSummary(shape: .none, otherCurrencies: []))
    }

    func testOneShopIsSingle() {
        let only = price("6.50", "Countdown")
        XCTAssertEqual(PriceSummary.summarise([only], homeCurrency: "NZD").shape, .single(only))
    }

    func testTwoShopsWithinFifteenPercentAgree() {
        let a = price("6.00", "A"), b = price("6.90", "B")
        XCTAssertEqual(PriceSummary.summarise([b, a], homeCurrency: "NZD").shape,
                       .around(amount: Decimal(string: "6.45")!, stores: [a, b]))
    }

    func testTwoShopsFurtherApartAreASpread() {
        let a = price("6.00", "A"), b = price("6.91", "B")
        XCTAssertEqual(PriceSummary.summarise([b, a], homeCurrency: "NZD").shape, .spread(low: a, high: b))
    }

    func testAnOutlierDoesNotMoveWhatMostShopsAgreeOn() {
        let a = price("6.29", "A"), b = price("6.50", "B"), c = price("6.79", "C"), bulk = price("24.00", "Bulk")
        XCTAssertEqual(PriceSummary.summarise([bulk, c, a, b], homeCurrency: "NZD").shape,
                       .around(amount: Decimal(string: "6.50")!, stores: [a, b, c]))
    }

    func testNoMajorityIsASpread() {
        let a = price("6.00", "A"), b = price("6.20", "B"), c = price("12.00", "C"), d = price("24.00", "D")
        XCTAssertEqual(PriceSummary.summarise([a, b, c, d], homeCurrency: "NZD").shape, .spread(low: a, high: d))
    }

    func testTheWearersCurrencyComesFirstAndOthersAreKeptAsWritten() {
        let home = price("6.50", "Countdown")
        let euroLow = price("3.95", "Carrefour", currency: "EUR"), euroHigh = price("4.50", "Auchan", currency: "EUR")
        let summary = PriceSummary.summarise([euroHigh, euroLow, home], homeCurrency: "NZD")
        XCTAssertEqual(summary.shape, .single(home))
        XCTAssertEqual(summary.otherCurrencies, [euroLow])
    }

    func testWithNoPriceInTheWearersCurrencyTheCommonestIsUsed() {
        let a = price("3.95", "Carrefour", currency: "EUR"), b = price("4.10", "Auchan", currency: "EUR")
        let pound = price("3.25", "Tesco", currency: "GBP")
        let summary = PriceSummary.summarise([pound, a, b], homeCurrency: "NZD")
        XCTAssertEqual(summary.shape, .around(amount: Decimal(string: "4.025")!, stores: [a, b]))
        XCTAssertEqual(summary.otherCurrencies, [pound])
    }
}
