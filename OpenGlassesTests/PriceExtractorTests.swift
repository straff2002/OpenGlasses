import XCTest
@testable import OpenGlasses

/// Which amounts in a search snippet are the price, and which only look like one (Plan IZ P0).
final class PriceExtractorTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// "6.5 NZD", with "~" for a lower bound and "?" for an assumed currency.
    private func read(_ text: String, home: String = "NZD", host: String? = nil) -> [String] {
        PriceExtractor.amounts(in: text, homeCurrency: home, host: host).map {
            "\($0.isApproximate ? "~" : "")\($0.amount) \($0.currency)\($0.currencyIsAssumed ? "?" : "")"
        }
    }

    // MARK: - The table

    func testSnippetsAreReadConservatively() {
        let cases: [(text: String, host: String?, expected: [String], why: String)] = [
            // Currencies
            ("Whittaker's Dark Ghana 250g $6.50", "countdown.co.nz", ["6.5 NZD"], "a bare dollar on a .nz shop"),
            ("Whittaker's Dark Ghana 250g $6.50", "amazon.com", ["6.5 NZD?"], "a bare dollar elsewhere is assumed"),
            ("Now NZ$6.50 each", "example.com", ["6.5 NZD"], "a written prefix"),
            ("Price: A$7.20 | US$4.10 | C$5.60", nil, ["7.2 AUD", "4.1 USD", "5.6 CAD"], "dollar prefixes"),
            ("Tablette 250 g à 4,95 €", "carrefour.fr", ["4.95 EUR"], "European decimal, symbol after"),
            ("€4,95 – in stock", nil, ["4.95 EUR"], "European decimal, symbol before"),
            ("£3.25 at Tesco", nil, ["3.25 GBP"], "sterling"),
            ("Costs 12.50 NZD delivered free", nil, ["12.5 NZD"], "a code after"),
            ("EUR 12,50 inkl. MwSt.", nil, ["12.5 EUR"], "a code before"),
            ("$12.50 USD", "shop.example.nz", ["12.5 USD"], "a code after a dollar beats the address"),
            ("¥1,280 税込", "amazon.co.jp", ["1280 JPY"], "yen on a .jp shop"),
            // Thousands
            ("MacBook Air $1,299.00", "apple.com", ["1299 NZD?"], "comma thousands"),
            ("MacBook Air 1.299,00 €", nil, ["1299 EUR"], "dot thousands, comma decimal"),
            ("MacBook Air 1 299,00 €", nil, ["1299 EUR"], "space thousands, comma decimal"),
            ("Montre CHF 1'250", nil, ["1250 CHF"], "apostrophe thousands"),
            ("Chocolate $12 500g block", "countdown.co.nz", ["12 NZD"], "a pack size is not thousands"),
            // Lower bounds and ranges
            ("From $12.00 at selected stores", "countdown.co.nz", ["~12 NZD"], "from"),
            ("Prices starting at $9", "countdown.co.nz", ["~9 NZD"], "starting at"),
            ("$10 – $15 depending on size", "countdown.co.nz", ["~10 NZD"], "a range keeps its low end"),
            ("$10 to $15", "countdown.co.nz", ["~10 NZD"], "a range written with to"),
            ("$10-15", "countdown.co.nz", ["~10 NZD"], "a range whose high end has no symbol"),
            // Not the price
            ("Save $3.00 this week", "countdown.co.nz", [], "a saving"),
            ("$3 off when you buy two", "countdown.co.nz", [], "money off"),
            ("Was $15.00, now $12.00", "countdown.co.nz", ["12 NZD"], "the old price is dropped"),
            ("$12.00 (RRP $15.00)", "countdown.co.nz", ["12 NZD"], "the recommended price is dropped"),
            ("$12.00 ($2.40 per 100g)", "countdown.co.nz", ["12 NZD"], "the unit price is dropped"),
            ("$4.80/kg", "countdown.co.nz", [], "a unit price alone is not what the pack costs"),
            ("Free shipping on orders over $50", "countdown.co.nz", [], "a spending threshold"),
            ("$5 delivery, $12.50", "countdown.co.nz", ["12.5 NZD"], "a delivery charge"),
            ("Delivery from $5.99", "countdown.co.nz", [], "a delivery charge with from"),
            ("Up to $50 cashback", "countdown.co.nz", [], "a range with no low end"),
            ("Under $20 gifts", "countdown.co.nz", [], "a category"),
            ("4 payments of $3.12 with Afterpay", "countdown.co.nz", [], "an instalment"),
            ("$9.99 a month", "countdown.co.nz", [], "a subscription"),
            ("Win a $500 voucher", "countdown.co.nz", [], "a prize"),
            ("Raised $2m in funding", "example.com", [], "not a retail amount"),
            ("A $2M prize pool", "example.com", [], "a magnitude in capitals"),
            ("$12.50USD", "example.com", ["12.5 USD"], "a code run straight on"),
            ("$6.50ea", "countdown.co.nz", ["6.5 NZD"], "each, run straight on"),
            ("20% off all chocolate", "countdown.co.nz", [], "a percentage is not money"),
            ("Rated 4.6 (312 reviews)", "countdown.co.nz", [], "review numbers carry no currency"),
            ("Model EUR2024X and USDA organic", nil, [], "letters that only look like a code"),
            ("$0.00", "countdown.co.nz", [], "zero is not a price"),
        ]
        XCTAssertGreaterThanOrEqual(cases.count, 25)
        for item in cases {
            XCTAssertEqual(read(item.text, host: item.host), item.expected, "\(item.why): \(item.text)")
        }
    }

    func testABareDollarFollowsTheWearersCurrencyOnlyWhenItIsADollar() {
        XCTAssertEqual(read("$12.50", home: "AUD", host: "example.com"), ["12.5 AUD?"])
        XCTAssertEqual(read("$12.50", home: "EUR", host: "example.com"), ["12.5 USD?"])
        XCTAssertEqual(read("$12.50", home: "EUR", host: "shop.com.au"), ["12.5 AUD"])
    }

    func testABareYenSignFollowsTheAddressThenTheWearer() {
        XCTAssertEqual(read("¥88", home: "NZD", host: "jd.cn"), ["88 CNY"])
        XCTAssertEqual(read("¥88", home: "CNY", host: "example.com"), ["88 CNY?"])
        XCTAssertEqual(read("¥88", home: "NZD", host: "example.com"), ["88 JPY?"])
    }

    // MARK: - Amounts

    func testAmountsAreReadWhateverTheSeparators() {
        let cases: [(String, String?)] = [
            ("12", "12"), ("12.5", "12.5"), ("12.50", "12.5"), ("12,50", "12.5"),
            ("1,299", "1299"), ("1.299", "1299"), ("1,299.00", "1299"), ("1.299,00", "1299"),
            ("1 299,00", "1299"), ("1'299", "1299"), ("12,345,678", "12345678"),
            ("", nil), (".50", nil), ("12.", nil), ("abc", nil),
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(PriceExtractor.parseAmount(raw).map { "\($0)" }, expected, raw)
        }
    }

    // MARK: - Results → observations

    private func set(_ results: [SearchResultSet.Result]) -> SearchResultSet {
        SearchResultSet(backend: .brave, answer: nil, results: results)
    }

    func testAnObservationNamesItsShopAndSite() {
        let observations = PriceExtractor.observations(in: set([
            .init(title: "Whittaker's Dark Ghana 250g | Countdown", url: "https://www.countdown.co.nz/p/1", snippet: "$6.50"),
            .init(title: "Dark Ghana", url: "https://shop.newworld.co.nz/p/2", snippet: "$6.79", siteName: "New World"),
            .init(title: "Dark Ghana 250g", url: "https://www.paknsave.co.nz/p/3", snippet: "$6.29 ea"),
        ]), homeCurrency: "NZD", now: now)
        XCTAssertEqual(observations.map(\.store), ["Countdown", "New World", "Paknsave"])
        XCTAssertEqual(observations.map(\.site), ["countdown.co.nz", "newworld.co.nz", "paknsave.co.nz"])
        XCTAssertEqual(observations.map(\.amount), [Decimal(string: "6.5")!, Decimal(string: "6.79")!, Decimal(string: "6.29")!])
        XCTAssertEqual(Set(observations.map(\.observedAt)), [now])
        XCTAssertTrue(observations.allSatisfy { $0.currency == "NZD" && !$0.isApproximate && !$0.currencyIsAssumed })
    }

    func testTheTitlesPriceWinsAndASecondPriceMakesItApproximate() {
        let observations = PriceExtractor.observations(in: set([
            .init(title: "Dark Ghana 250g $6.50", url: "https://countdown.co.nz/p/1", snippet: "Also: Dark Ghana 100g $3.20"),
            .init(title: "Dark Ghana 250g $6.50", url: "https://newworld.co.nz/p/2", snippet: "Dark Ghana 250g for $6.50 today"),
        ]), homeCurrency: "NZD", now: now)
        XCTAssertEqual(observations.map(\.amount), [Decimal(string: "6.5")!, Decimal(string: "6.5")!])
        XCTAssertEqual(observations.map(\.isApproximate), [true, false])
    }

    func testOneObservationPerShopInSearchOrder() {
        let observations = PriceExtractor.observations(in: set([
            .init(title: "A", url: "https://www.countdown.co.nz/p/1", snippet: "$6.50"),
            .init(title: "B", url: "https://shop.countdown.co.nz/p/2", snippet: "$5.00"),
        ]), homeCurrency: "NZD", now: now)
        XCTAssertEqual(observations.map(\.amount), [Decimal(string: "6.5")!])
    }

    func testPagesThatTalkAboutPricesAreNotShops() {
        let observations = PriceExtractor.observations(in: set([
            .init(title: "Is $6.50 too much for chocolate?", url: "https://old.reddit.com/r/newzealand/1", snippet: "$6.50"),
            .init(title: "Whittaker's", url: "https://en.wikipedia.org/wiki/Whittaker%27s", snippet: "sold for $6.50"),
            .init(title: "Review", url: "https://www.youtube.com/watch?v=1", snippet: "$6.50"),
            .init(title: "No address", url: "not a url", snippet: "$6.50"),
        ]), homeCurrency: "NZD", now: now)
        XCTAssertEqual(observations, [])
    }

    func testAShopsSiteDropsItsSubdomains() {
        XCTAssertEqual(PriceExtractor.site(of: "countdown.co.nz"), "countdown.co.nz")
        XCTAssertEqual(PriceExtractor.site(of: "shop.countdown.co.nz"), "countdown.co.nz")
        XCTAssertEqual(PriceExtractor.site(of: "amazon.com"), "amazon.com")
        XCTAssertEqual(PriceExtractor.site(of: "smile.amazon.com.au"), "amazon.com.au")
        XCTAssertEqual(PriceExtractor.site(of: "en.wikipedia.org"), "wikipedia.org")
    }

    // MARK: - Storage

    func testAnObservationKeepsItsExactAmountWhenStored() throws {
        let observation = PriceObservation(amount: Decimal(string: "12.49")!, currency: "NZD", store: "Countdown",
                                           site: "countdown.co.nz", url: "https://countdown.co.nz/p/1", observedAt: now,
                                           isApproximate: true, currencyIsAssumed: true)
        let stored = try JSONEncoder().encode(observation)
        XCTAssertTrue(String(decoding: stored, as: UTF8.self).contains("\"amount\":\"12.49\""))
        XCTAssertEqual(try JSONDecoder().decode(PriceObservation.self, from: stored), observation)
    }

    func testAnAmountIsWrittenWithAFullStopInEveryRegion() throws {
        XCTAssertEqual(MoneyText.encode(Decimal(string: "1299.5")!), "1299.5")
        XCTAssertEqual(try MoneyText.decode("0.99"), Decimal(string: "0.99")!)
        XCTAssertThrowsError(try MoneyText.decode("twelve"))
    }
}
