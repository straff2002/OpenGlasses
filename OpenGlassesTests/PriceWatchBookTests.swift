import XCTest
@testable import OpenGlasses

/// The list of price watches (Plan IZ P2).
final class PriceWatchBookTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func watch(_ name: String, gtin: String? = nil, below: Decimal = 6, state: PriceWatch.State = .watching,
                       age: TimeInterval = 0) -> PriceWatch {
        let code = gtin.map { ProductCode(gtin: $0, raw: $0, symbology: .ean13) }
        return PriceWatch(query: ProductQuery(code: code, name: name), condition: .below(amount: below, currency: "NZD"),
                          createdAt: start.addingTimeInterval(-age), state: state)
    }

    func testAddingAWatchOnTheSameProductReplacesIt() throws {
        let first = watch("Whittaker's Dark Ghana 250g", below: 6)
        let again = watch("whittakers dark ghana 250 g", below: 5)
        let list = try PriceWatchBook.adding(again, to: [first, watch("Milk 2L")]).get()
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.last?.condition, .below(amount: 5, currency: "NZD"))
        XCTAssertFalse(list.contains { $0.id == first.id })
    }

    func testTheSameBarcodeIsTheSameProductWhateverItIsCalled() {
        XCTAssertTrue(PriceWatchBook.sameProduct(watch("Dark Ghana", gtin: "09419000030107").query,
                                                 watch("Whittaker's chocolate", gtin: "09419000030107").query))
        XCTAssertFalse(PriceWatchBook.sameProduct(watch("Dark Ghana", gtin: "09419000030107").query,
                                                  watch("Dark Ghana", gtin: "00036000291452").query))
        XCTAssertFalse(PriceWatchBook.sameProduct(watch("Dark Ghana").query, watch("Milk").query))
    }

    func testTheTwentyFirstRunningWatchIsRefused() {
        let twenty = (1...PriceWatch.limit).map { watch("Product \($0)") }
        XCTAssertEqual(PriceWatchBook.adding(watch("One more"), to: twenty), .failure(.full))
        // Replacing one of the twenty is not a twenty-first.
        XCTAssertNotNil(try? PriceWatchBook.adding(watch("Product 3", below: 2), to: twenty).get())
        // A finished watch does not count.
        var nineteen = twenty
        nineteen[0].state = .met
        XCTAssertEqual(try? PriceWatchBook.adding(watch("One more"), to: nineteen).get().count, 21)
    }

    func testAFinishedWatchOnTheSameProductIsKeptBesideTheNewOne() throws {
        let met = watch("Milk 2L", state: .met)
        let list = try PriceWatchBook.adding(watch("Milk 2L"), to: [met]).get()
        XCTAssertEqual(list.map(\.state), [.met, .watching])
    }

    func testOnlyTheNewestFinishedWatchesAreKept() {
        let finished = (0..<25).map { watch("Old \($0)", state: .stopped, age: TimeInterval($0) * 60) }
        let running = watch("Milk 2L", age: 99_999)
        let kept = PriceWatchBook.trimmed(finished + [running])
        XCTAssertEqual(kept.count, PriceWatchBook.finishedLimit + 1)
        XCTAssertTrue(kept.contains { $0.id == running.id }, "a running watch is never trimmed, however old")
        XCTAssertFalse(kept.contains { $0.query.name == "Old 24" }, "the oldest finished ones go first")
        XCTAssertTrue(kept.contains { $0.query.name == "Old 0" })
    }

    func testStoppingMarksOnlyRunningWatches() {
        let a = watch("Milk 2L"), b = watch("Butter 500g"), done = watch("Eggs", state: .met)
        let list = PriceWatchBook.stopping([a.id, done.id], in: [a, b, done])
        XCTAssertEqual(list.map(\.state), [.stopped, .watching, .met])
    }

    func testANameFindsTheWatchItMeans() {
        let ghana = watch("Whittaker's Dark Ghana 250g"), milk = watch("Anchor Blue Milk 2L"), cream = watch("Anchor Cream 300ml")
        let all = [ghana, milk, cream, watch("Whittaker's Creamy Milk", state: .stopped)]
        XCTAssertEqual(PriceWatchBook.matching("dark ghana", in: all).map(\.id), [ghana.id])
        XCTAssertEqual(PriceWatchBook.matching("the Anchor Blue Milk 2 L one", in: all).map(\.id), [milk.id])
        XCTAssertEqual(PriceWatchBook.matching("anchor", in: all).map(\.id), [milk.id, cream.id])
        XCTAssertEqual(PriceWatchBook.matching("Anchor Cream 300 ml", in: all).map(\.id), [cream.id], "an exact name wins")
        XCTAssertEqual(PriceWatchBook.matching("creamy milk", in: all), [], "a stopped watch is not found")
        XCTAssertEqual(PriceWatchBook.matching("  ", in: all), [])
    }

    func testWatchesPastThirtyDaysAreMarkedExpired() {
        let old = watch("Milk 2L", age: PriceWatch.lifetime + 1), young = watch("Butter 500g", age: 60)
        let result = PriceWatchBook.expiring([old, young], now: start)
        XCTAssertEqual(result.watches.map(\.state), [.expired, .watching])
        XCTAssertEqual(result.expired.map(\.id), [old.id])
        XCTAssertEqual(PriceWatchBook.expiring(result.watches, now: start).expired, [], "an expired watch is not expired twice")
    }
}
