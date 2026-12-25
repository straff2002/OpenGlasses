import XCTest
@testable import OpenGlasses

/// When a price watch is met, when it is only "possibly", and when it stops (Plan IZ P0).
final class PriceWatchCheckerTests: XCTestCase {

    private let created = Date(timeIntervalSince1970: 1_800_000_000)
    private var day: TimeInterval { 24 * 60 * 60 }
    private let product = ProductQuery(name: "Dark Ghana", brand: "Whittaker's", variant: "250 g")

    private func price(_ amount: String, _ site: String, currency: String = "NZD", approximate: Bool = false,
                       at date: Date? = nil) -> PriceObservation {
        PriceObservation(amount: Decimal(string: amount)!, currency: currency,
                         store: site.prefix(1).uppercased() + site.dropFirst().prefix { $0 != "." },
                         site: site, url: "https://\(site)/p", observedAt: date ?? created, isApproximate: approximate)
    }

    private func watch(below amount: String = "6.00", history: [PriceObservation] = []) -> PriceWatch {
        PriceWatch(query: product, condition: .below(amount: Decimal(string: amount)!, currency: "NZD"),
                   createdAt: created, history: history)
    }

    private func check(_ watch: PriceWatch, _ observations: [PriceObservation], after days: Double = 1)
        -> PriceWatchChecker.Check {
        PriceWatchChecker.check(watch, observations: observations, now: created.addingTimeInterval(days * day))
    }

    // MARK: - Met

    func testAShopSeenBeforeThatDropsBelowMeetsTheWatch() {
        let seen = price("6.50", "countdown.co.nz")
        let cheaper = price("5.50", "countdown.co.nz")
        let result = check(watch(history: [seen]), [cheaper])
        XCTAssertEqual(result.outcome, .met(cheaper))
        XCTAssertEqual(result.watch.state, .met)
        XCTAssertEqual(result.watch.lastBest, cheaper)
        XCTAssertEqual(result.watch.history, [seen, cheaper])
    }

    func testTwoShopsBelowMeetTheWatchEvenIfNeitherWasSeenBefore() {
        let a = price("5.80", "paknsave.co.nz"), b = price("5.50", "newworld.co.nz")
        let result = check(watch(), [a, b, price("6.50", "countdown.co.nz")])
        XCTAssertEqual(result.outcome, .met(b))
        XCTAssertEqual(result.watch.state, .met)
    }

    func testAnyDropIsMeasuredFromThePriceWhenTheWatchWasSet() {
        let seen = price("6.50", "countdown.co.nz")
        let watch = PriceWatch(query: product, condition: .anyDrop(from: Decimal(string: "6.50")!, currency: "NZD"),
                               createdAt: created, history: [seen])
        XCTAssertEqual(check(watch, [price("6.50", "countdown.co.nz")]).outcome, .notMet(best: price("6.50", "countdown.co.nz")))
        XCTAssertEqual(check(watch, [price("6.49", "countdown.co.nz")]).outcome, .met(price("6.49", "countdown.co.nz")))
    }

    // MARK: - Possibly

    func testOneNewShopBelowIsOnlyPossiblyAndKeepsWatching() {
        let seen = price("6.50", "countdown.co.nz")
        let stranger = price("4.00", "cheapchoc.example")
        let result = check(watch(history: [seen]), [stranger, price("6.50", "countdown.co.nz")])
        XCTAssertEqual(result.outcome, .possibly(stranger))
        XCTAssertEqual(result.watch.state, .watching)
        XCTAssertEqual(result.watch.lastBest, stranger)
    }

    /// Being recorded once makes a shop known: the same price a second time is evidence.
    func testTheSameNewShopAtTheNextCheckMeetsTheWatch() {
        let stranger = price("4.00", "cheapchoc.example")
        let first = check(watch(), [stranger])
        XCTAssertEqual(first.outcome, .possibly(stranger))
        let second = check(first.watch, [stranger], after: 2)
        XCTAssertEqual(second.outcome, .met(stranger))
    }

    func testALowerBoundNeverMeetsAWatchByItself() {
        let seen = price("6.50", "countdown.co.nz")
        let from = price("5.00", "countdown.co.nz", approximate: true)
        let result = check(watch(history: [seen]), [from])
        XCTAssertEqual(result.outcome, .possibly(from))
        XCTAssertEqual(result.watch.state, .watching)
    }

    func testAnExactPriceIsTheRecordEvenWhenALowerBoundIsCheaper() {
        let exact = price("6.50", "countdown.co.nz"), from = price("5.00", "newworld.co.nz", approximate: true)
        let result = check(watch(below: "4.00"), [from, exact])
        XCTAssertEqual(result.outcome, .notMet(best: exact))
        XCTAssertEqual(result.watch.lastBest, exact)
    }

    // MARK: - Not met

    func testAPriceAtTheThresholdIsNotBelowIt() {
        let seen = price("6.50", "countdown.co.nz")
        let at = price("6.00", "countdown.co.nz")
        XCTAssertEqual(check(watch(history: [seen]), [at]).outcome, .notMet(best: at))
    }

    func testAnotherCurrencyIsNotCompared() {
        let seen = price("6.50", "countdown.co.nz")
        let result = check(watch(history: [seen]), [price("3.95", "carrefour.fr", currency: "EUR")])
        XCTAssertEqual(result.outcome, .noPrice)
        XCTAssertEqual(result.watch.history, [seen], "nothing is recorded when nothing could be compared")
        XCTAssertNotNil(result.watch.lastChecked)
    }

    func testNoPricesIsNoPriceAndTheCheckIsStillTimed() {
        let result = check(watch(), [])
        XCTAssertEqual(result.outcome, .noPrice)
        XCTAssertEqual(result.watch.lastChecked, created.addingTimeInterval(day))
        XCTAssertEqual(result.watch.state, .watching)
    }

    // MARK: - Lifetime

    func testAWatchExpiresAfterThirtyDays() {
        let fresh = watch()
        XCTAssertEqual(fresh.expiresAt, created.addingTimeInterval(30 * day))
        XCTAssertEqual(check(fresh, [], after: 29.9).outcome, .noPrice)
        let old = check(fresh, [price("1.00", "a.example"), price("1.00", "b.example")], after: 30)
        XCTAssertEqual(old.outcome, .expired)
        XCTAssertEqual(old.watch.state, .expired)
        XCTAssertNil(old.watch.lastBest, "an expired watch is not checked")
    }

    func testAWatchThatIsNotWatchingIsLeftAlone() {
        for state in [PriceWatch.State.met, .expired, .stopped] {
            var settled = watch()
            settled.state = state
            let result = check(settled, [price("1.00", "a.example"), price("1.00", "b.example")])
            XCTAssertEqual(result.outcome, .inactive, "\(state)")
            XCTAssertEqual(result.watch, settled)
        }
    }

    func testHistoryKeepsTheLastTenChecks() {
        var current = watch(below: "1.00")
        for step in 1...12 {
            current = check(current, [price("\(6 + step)", "countdown.co.nz")], after: Double(step)).watch
        }
        XCTAssertEqual(current.history.count, PriceWatch.historyLimit)
        XCTAssertEqual(current.history.first?.amount, 9)
        XCTAssertEqual(current.history.last?.amount, 18)
    }

    // MARK: - Storage

    func testWatchesSurviveBeingStored() throws {
        let seen = price("12.49", "countdown.co.nz")
        let coded = ProductQuery(code: ProductCode(gtin: "09419000030107", raw: "9419000030107", symbology: .ean13),
                                 name: "Dark Ghana", brand: "Whittaker's")
        let watches = [
            PriceWatch(query: coded, condition: .below(amount: Decimal(string: "12.49")!, currency: "NZD"),
                       createdAt: created, lastChecked: created.addingTimeInterval(day), lastBest: seen, history: [seen]),
            PriceWatch(query: product, condition: .anyDrop(from: Decimal(string: "0.99")!, currency: "EUR"),
                       createdAt: created, state: .stopped),
        ]
        let data = try PriceWatchCodec.encode(watches)
        XCTAssertEqual(try PriceWatchCodec.decode(data), watches)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"version\":1"))
        XCTAssertTrue(text.contains("\"amount\":\"12.49\""), "amounts are stored as exact text")
        XCTAssertTrue(text.contains("\"kind\":\"anyDrop\""))
    }

    func testAFileFromALaterBuildIsRefusedNotRewritten() {
        let later = Data(#"{"version":2,"watches":[]}"#.utf8)
        XCTAssertThrowsError(try PriceWatchCodec.decode(later)) { error in
            XCTAssertEqual(error as? PriceWatchCodec.Failure, .newerVersion(2))
        }
        XCTAssertThrowsError(try PriceWatchCodec.decode(Data("not json".utf8)))
    }
}
