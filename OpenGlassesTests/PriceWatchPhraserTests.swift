import XCTest
@testable import OpenGlasses

/// The words for price watches (Plan IZ P2).
final class PriceWatchPhraserTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func seen(_ amount: Decimal, _ store: String, approximate: Bool = false) -> PriceObservation {
        PriceObservation(amount: amount, currency: "NZD", store: store, site: store.lowercased() + ".co.nz",
                         url: "https://\(store.lowercased()).co.nz/p", observedAt: now, isApproximate: approximate)
    }

    private func watch(_ name: String = "Whittaker's Dark Ghana 250g",
                       _ condition: PriceWatch.Condition = .below(amount: 6, currency: "NZD"),
                       best: PriceObservation? = nil) -> PriceWatch {
        PriceWatch(query: ProductQuery(name: name), condition: condition, createdAt: now, lastBest: best)
    }

    // MARK: - For the model

    func testSettingAWatchSaysWhatIsWatchedForAndWhatItCostsNow() {
        XCTAssertEqual(PriceWatchPhraser.set(watch(best: seen(Decimal(string: "6.29")!, "Paknsave")), homeCurrency: "NZD"),
                       "Watching Whittaker's Dark Ghana 250g for a price under $6. The best price found now is $6.29 at Paknsave. "
                       + "It is checked twice a day for 30 days, and the wearer is told when it drops. "
                       + "With the app closed the phone decides when, so a check can be late. "
                       + "Say that; don't promise more.")
        XCTAssertTrue(PriceWatchPhraser.set(watch(), homeCurrency: "NZD").contains("No price was found just now."))
    }

    func testAWatchOnAnyDropNamesThePriceItWas() {
        let drop = watch("Milk 2L", .anyDrop(from: Decimal(string: "4.50")!, currency: "NZD"))
        XCTAssertEqual(PriceWatchPhraser.condition(drop.condition, homeCurrency: "NZD"), "under the $4.50 it was")
        XCTAssertEqual(PriceWatchPhraser.condition(drop.condition, homeCurrency: "USD"), "under the NZ$4.50 it was")
    }

    func testAPriceAlreadyOnOfferSetsNoWatch() {
        XCTAssertEqual(PriceWatchPhraser.alreadyMet(watch("milk 2L"), at: seen(Decimal(string: "5.49")!, "Countdown"), homeCurrency: "NZD"),
                       "Milk 2L is already under $6: $5.49 at Countdown. No watch was set.")
    }

    func testTheListSaysEachWatchAndWhatItLastSaw() {
        let list = [watch(best: seen(Decimal(string: "6.29")!, "Paknsave", approximate: true)),
                    watch("Milk 2L", .anyDrop(from: Decimal(string: "4.50")!, currency: "NZD")),
                    PriceWatch(query: ProductQuery(name: "Eggs"), condition: .below(amount: 9, currency: "NZD"),
                               createdAt: now, state: .met)]
        XCTAssertEqual(PriceWatchPhraser.listed(list, homeCurrency: "NZD"),
                       "2 price watches: Whittaker's Dark Ghana 250g, under $6, last seen at from $6.29 at Paknsave; "
                       + "Milk 2L, under the $4.50 it was.")
        XCTAssertEqual(PriceWatchPhraser.listed([list[1]], homeCurrency: "NZD"), "1 price watch: Milk 2L, under the $4.50 it was.")
        XCTAssertEqual(PriceWatchPhraser.listed([list[2]], homeCurrency: "NZD"), "There are no price watches.")
    }

    func testStoppingNamesWhatWasStopped() {
        XCTAssertEqual(PriceWatchPhraser.stopped([watch("Milk 2L")]), "Stopped watching Milk 2L.")
        XCTAssertEqual(PriceWatchPhraser.stopped([watch("Milk 2L"), watch("Eggs"), watch("Butter")]),
                       "Stopped watching Milk 2L, Eggs and Butter.")
        XCTAssertEqual(PriceWatchPhraser.ambiguous([watch("Anchor Milk"), watch("Anchor Cream")]),
                       "More than one watch matches: Anchor Milk; Anchor Cream. Ask which, and stop nothing until the wearer says.")
        XCTAssertEqual(PriceWatchPhraser.noMatch("bread", among: [watch("Milk 2L")], homeCurrency: "NZD"),
                       "No price watch matches 'bread'. 1 price watch: Milk 2L, under $6.")
    }

    // MARK: - For the wearer

    private func notice(_ outcome: PriceWatchChecker.Outcome) -> PriceWatchPhraser.Notice? {
        PriceWatchPhraser.notice(for: .init(watch: watch("milk 2L"), outcome: outcome), homeCurrency: "NZD")
    }

    func testADropIsSaidWithItsShopAndThePriceAskedFor() {
        XCTAssertEqual(notice(.met(seen(Decimal(string: "5.49")!, "Countdown"))),
                       .init(text: "Price drop: Milk 2L is $5.49 at Countdown, under $6.", isDrop: true))
    }

    func testAPossibleDropSaysWhyItIsOnlyPossible() {
        XCTAssertEqual(notice(.possibly(seen(Decimal(string: "5.49")!, "Newshop"))),
                       .init(text: "Milk 2L may be $5.49 at Newshop, under $6. I've seen that at one shop only, so I'm still watching.",
                             isDrop: false))
        XCTAssertEqual(notice(.possibly(seen(5, "Countdown", approximate: true)))?.text,
                       "Milk 2L may be from $5 at Countdown, under $6. That is a starting price, so I'm still watching.")
    }

    func testAnEndedWatchSaysSoOnce() {
        XCTAssertEqual(notice(.expired)?.text,
                       "Your price watch on Milk 2L has ended: 30 days without a price under $6. Ask me to watch it again if you still want it.")
        XCTAssertEqual(notice(.expired)?.isDrop, false)
    }

    func testACheckThatFoundNothingNewSaysNothing() {
        XCTAssertNil(notice(.notMet(best: seen(7, "Countdown"))))
        XCTAssertNil(notice(.noPrice))
        XCTAssertNil(notice(.inactive))
    }
}
