import XCTest
@testable import OpenGlasses

/// `price_watch`: setting, listing and stopping a watch (Plan IZ P2). No network: the search and
/// the list are seams.
@MainActor
final class PriceWatchToolTests: XCTestCase {

    private final class Trail {
        var searches: [String] = []
        var watches: [PriceWatch] = []
        var saves = 0
        var canSave = true
    }

    private let trail = Trail()
    private let ghanaName = "Whittaker's Dark Ghana 250g"

    private let shops = SearchResultSet(backend: .brave, answer: nil, results: [
        .init(title: "Whittaker's Dark Ghana 250g | Countdown", url: "https://www.countdown.co.nz/p/1", snippet: "$6.50"),
        .init(title: "Whittaker's Dark Ghana | Paknsave", url: "https://www.paknsave.co.nz/p/2", snippet: "$6.29 each"),
    ])

    private func tool(search: WebSearchTool.StructuredOutcome = .nothing) -> PriceWatchTool {
        let trail = trail
        return PriceWatchTool(seams: .init(
            search: { query in
                trail.searches.append(query)
                return search
            },
            watches: { trail.watches },
            saveWatches: { list in
                guard trail.canSave else { return false }
                trail.watches = list
                trail.saves += 1
                return true
            },
            homeCurrency: { "NZD" },
            now: { Date(timeIntervalSince1970: 1_800_000_000) }))
    }

    private func run(_ tool: PriceWatchTool, _ args: [String: Any]) async throws -> String {
        try await tool.execute(args: args)
    }

    // MARK: - Set

    func testAWatchIsFiledWithWhatTheFirstSearchSaw() async throws {
        let reply = try await run(tool(search: .results(shops)), ["action": "set", "product": ghanaName, "below": 6])

        XCTAssertEqual(trail.searches, ["Whittaker's Dark Ghana 250g price"])
        XCTAssertEqual(trail.watches.count, 1)
        let watch = try XCTUnwrap(trail.watches.first)
        XCTAssertEqual(watch.condition, .below(amount: 6, currency: "NZD"))
        XCTAssertEqual(watch.state, .watching)
        XCTAssertEqual(watch.lastBest?.site, "paknsave.co.nz")
        XCTAssertEqual(watch.history.count, 1, "the first search is the first check")
        XCTAssertEqual(watch.expiresAt.timeIntervalSince(watch.createdAt), PriceWatch.lifetime)
        XCTAssertTrue(reply.hasPrefix("Watching Whittaker's Dark Ghana 250g for a price under $6. The best price found now is $6.29 at Paknsave."), reply)
    }

    func testAWatchWithNoPriceNamedWatchesForAnyDropFromNow() async throws {
        _ = try await run(tool(search: .results(shops)), ["action": "set", "product": ghanaName])
        XCTAssertEqual(trail.watches.first?.condition, .anyDrop(from: Decimal(string: "6.29")!, currency: "NZD"))
    }

    func testAnyDropNeedsAPriceToDropFrom() async throws {
        let reply = try await run(tool(search: .nothing), ["action": "set", "product": ghanaName])
        XCTAssertEqual(reply, PriceWatchPhraser.needsPrice)
        XCTAssertEqual(trail.saves, 0)

        // With a price named, a search that found nothing still sets the watch.
        let set = try await run(tool(search: .nothing), ["action": "set", "product": ghanaName, "below": "$5.50"])
        XCTAssertTrue(set.contains("under $5.50. No price was found just now."), set)
        XCTAssertEqual(trail.watches.first?.condition, .below(amount: Decimal(string: "5.5")!, currency: "NZD"))
    }

    func testAPriceAlreadyOnOfferAtTwoShopsSetsNoWatch() async throws {
        let reply = try await run(tool(search: .results(shops)), ["action": "set", "product": ghanaName, "below": 7])
        XCTAssertEqual(reply, "Whittaker's Dark Ghana 250g is already under $7: $6.29 at Paknsave. No watch was set.")
        XCTAssertEqual(trail.saves, 0)
    }

    func testAskingAgainChangesThePriceNotTheCount() async throws {
        _ = try await run(tool(search: .results(shops)), ["action": "set", "product": ghanaName, "below": 6])
        _ = try await run(tool(search: .results(shops)), ["action": "set", "product": "whittakers dark ghana 250 g", "below": 5])
        XCTAssertEqual(trail.watches.map(\.condition), [.below(amount: 5, currency: "NZD")])
    }

    func testNoWatchIsSetWithoutANameOrWithABadPriceOrNumber() async throws {
        let unnamed = try await run(tool(search: .results(shops)), ["action": "set", "below": 6])
        XCTAssertEqual(unnamed, PriceWatchPhraser.unnamed)
        let numberOnly = try await run(tool(search: .results(shops)), ["action": "set", "barcode": "9419000030107", "below": 6])
        XCTAssertEqual(numberOnly, PriceWatchPhraser.unnamed)
        let misread = try await run(tool(search: .results(shops)), ["action": "set", "product": ghanaName, "barcode": "9419000030108"])
        XCTAssertEqual(misread, ProductLookupTool.badNumber)

        for bad: Any in [0, -3, "cheap"] {
            let reply = try await run(tool(search: .results(shops)), ["action": "set", "product": ghanaName, "below": bad])
            XCTAssertEqual(reply, PriceWatchTool.badPrice)
        }
        XCTAssertEqual(trail.saves, 0)
        XCTAssertEqual(trail.searches, [], "nothing is searched for a watch that cannot be set")
    }

    func testABarcodeIsKeptWithTheNamedWatch() async throws {
        _ = try await run(tool(search: .nothing), ["action": "set", "product": ghanaName, "barcode": "9419000030107", "below": 6])
        XCTAssertEqual(trail.watches.first?.query.gtin, "09419000030107")
        XCTAssertEqual(trail.searches, ["Whittaker's Dark Ghana 250g 9419000030107 price"])
    }

    func testAWatchIsNotSetWhenTheSearchIsRefusedOrTheListCannotBeKept() async throws {
        let refused = try await run(tool(search: .refused("Cloud search is unavailable.")), ["action": "set", "product": ghanaName, "below": 6])
        XCTAssertEqual(refused, "Cloud search is unavailable. No watch was set.")
        XCTAssertEqual(trail.saves, 0)

        trail.canSave = false
        let unsaved = try await run(tool(search: .nothing), ["action": "set", "product": ghanaName, "below": 6])
        XCTAssertEqual(unsaved, PriceWatchTool.notKept)
        XCTAssertEqual(trail.watches, [])
    }

    func testTheTwentyFirstWatchIsRefused() async throws {
        trail.watches = (1...PriceWatch.limit).map {
            PriceWatch(query: ProductQuery(name: "Product \($0)"), condition: .below(amount: 1, currency: "NZD"),
                       createdAt: Date(timeIntervalSince1970: 1_799_000_000))
        }
        let reply = try await run(tool(search: .results(shops)), ["action": "set", "product": ghanaName, "below": 6])
        XCTAssertEqual(reply, PriceWatchPhraser.full)
        XCTAssertEqual(trail.saves, 0)
    }

    func testAnotherCurrencyIsKeptOnlyWhenItIsOne() async throws {
        _ = try await run(tool(search: .nothing), ["action": "set", "product": ghanaName, "below": 4, "currency": "aud"])
        XCTAssertEqual(trail.watches.first?.condition, .below(amount: 4, currency: "AUD"))
        _ = try await run(tool(search: .nothing), ["action": "set", "product": "Milk 2L", "below": 4, "currency": "dollars"])
        XCTAssertEqual(trail.watches.last?.condition, .below(amount: 4, currency: "NZD"))
    }

    // MARK: - List and stop

    func testListingAndStoppingWatches() async throws {
        let none = try await run(tool(), ["action": "list"])
        XCTAssertEqual(none, "There are no price watches.")
        let nothingToStop = try await run(tool(), ["action": "stop", "product": "milk"])
        XCTAssertEqual(nothingToStop, "There are no price watches.")

        _ = try await run(tool(), ["action": "set", "product": "Anchor Milk 2L", "below": 4])
        _ = try await run(tool(), ["action": "set", "product": "Anchor Cream 300ml", "below": 3])
        let listed = try await run(tool(), ["action": "LIST"])
        XCTAssertEqual(listed, "2 price watches: Anchor Milk 2L, under $4; Anchor Cream 300ml, under $3.")

        let unclear = try await run(tool(), ["action": "stop", "product": "anchor"])
        XCTAssertTrue(unclear.hasPrefix("More than one watch matches: Anchor Milk 2L; Anchor Cream 300ml."), unclear)
        let unnamed = try await run(tool(), ["action": "stop"])
        XCTAssertTrue(unnamed.hasPrefix(PriceWatchTool.whichWatch), unnamed)
        let missing = try await run(tool(), ["action": "stop", "product": "bread"])
        XCTAssertTrue(missing.hasPrefix("No price watch matches 'bread'."), missing)
        XCTAssertEqual(trail.watches.map(\.state), [.watching, .watching], "nothing is stopped on a guess")

        let done = try await run(tool(), ["action": "stop", "product": "the Anchor milk 2 L"])
        XCTAssertEqual(done, "Stopped watching Anchor Milk 2L.")
        XCTAssertEqual(trail.watches.map(\.state), [.stopped, .watching])

        // One watch left: "stop watching" needs no name.
        let last = try await run(tool(), ["action": "stop"])
        XCTAssertEqual(last, "Stopped watching Anchor Cream 300ml.")
        XCTAssertEqual(trail.searches.count, 2, "listing and stopping search for nothing")
    }

    func testAnActionIsAskedForNotAssumed() async throws {
        let missing = try await run(tool(), ["product": ghanaName])
        XCTAssertEqual(missing, PriceWatchTool.whichAction)
        let unknown = try await run(tool(), ["action": "buy"])
        XCTAssertEqual(unknown, "Unknown action 'buy'. Use 'set', 'list' or 'stop'.")
        XCTAssertEqual(trail.saves, 0)
    }

    // MARK: - Arguments and declaration

    func testAPriceArgumentIsReadFromANumberOrText() {
        XCTAssertEqual(PriceWatchTool.amount(6), 6)
        XCTAssertEqual(PriceWatchTool.amount(6.29), Decimal(string: "6.29"))
        XCTAssertEqual(PriceWatchTool.amount(NSNumber(value: 12.5)), Decimal(string: "12.5"))
        XCTAssertEqual(PriceWatchTool.amount("$6.50"), Decimal(string: "6.5"))
        XCTAssertEqual(PriceWatchTool.amount("under 6 dollars"), 6)
        XCTAssertNil(PriceWatchTool.amount("cheap"))
        XCTAssertNil(PriceWatchTool.amount(["6"]))
    }

    func testTheToolDeclaresWhatItSends() throws {
        let tool = tool()
        XCTAssertEqual(tool.name, "price_watch")
        let profile = try XCTUnwrap(tool.egressProfile)
        XCTAssertEqual(profile.route, .webSearch)
        XCTAssertEqual(profile.outboundText(from: ["product": "milk", "below": 4]), ["milk"])
        let properties = try XCTUnwrap(tool.parametersSchema["properties"] as? [String: [String: Any]])
        XCTAssertEqual(Set(properties.keys), ["action", "product", "barcode", "below", "currency"])
        XCTAssertTrue(properties.values.allSatisfy { $0["type"] is String })
    }
}
