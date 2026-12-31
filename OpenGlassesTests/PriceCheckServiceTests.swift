import XCTest
@testable import OpenGlasses

/// A day of price checks with a fake clock and a fake search (Plan IZ P2).
@MainActor
final class PriceCheckServiceTests: XCTestCase {

    private final class World {
        var watches: [PriceWatch] = []
        var ledger = PriceCheckLedger.empty
        var conditions = PriceCheckPlanner.Conditions()
        var now = Date()
        var searches: [String] = []
        var reply: (String) -> WebSearchTool.StructuredOutcome = { _ in .nothing }
        var delivered: [(notice: PriceWatchPhraser.Notice, watch: PriceWatch)] = []
        /// Run in the middle of a search, to change the list under the service.
        var duringSearch: (() -> Void)?
    }

    private let world = World()

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        return calendar
    }()

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 25) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func service() -> PriceCheckService {
        let world = world
        let calendar = calendar
        return PriceCheckService(seams: .init(
            watches: { world.watches },
            saveWatches: { world.watches = $0 },
            ledger: { world.ledger },
            saveLedger: { world.ledger = $0 },
            conditions: { world.conditions },
            search: { query in
                world.searches.append(query)
                world.duringSearch?()
                return world.reply(query)
            },
            deliver: { world.delivered.append(($0, $1)) },
            homeCurrency: { "NZD" },
            now: { world.now },
            calendar: { calendar }))
    }

    private func watch(_ name: String, below: Decimal = 6, created: Date? = nil) -> PriceWatch {
        PriceWatch(query: ProductQuery(name: name), condition: .below(amount: below, currency: "NZD"),
                   createdAt: created ?? at(9, day: 20))
    }

    private func priced(_ prices: [(shop: String, price: String)]) -> WebSearchTool.StructuredOutcome {
        .results(SearchResultSet(backend: .brave, answer: nil, results: prices.map {
            .init(title: "Milk 2L | \($0.shop)", url: "https://www.\($0.shop.lowercased()).co.nz/p", snippet: $0.price)
        }))
    }

    func testTwoChecksADayAndNoMore() async {
        world.watches = [watch("Milk 2L")]
        let service = service()

        world.now = at(6)
        let early = await service.tick()
        XCTAssertEqual(early, .held(.notDue))

        world.now = at(7, 1)
        let morning = await service.tick()
        XCTAssertEqual(morning, .checked(slot: .morning, searches: 1, notices: 0))
        let again = await service.tick()
        XCTAssertEqual(again, .held(.nothingToCheck), "it was checked a minute ago")

        world.now = at(13)
        let noon = await service.tick()
        XCTAssertEqual(noon, .held(.notDue))

        world.now = at(17, 30)
        let evening = await service.tick()
        XCTAssertEqual(evening, .checked(slot: .evening, searches: 1, notices: 0))
        world.now = at(23)
        let night = await service.tick()
        XCTAssertEqual(night, .held(.notDue))

        XCTAssertEqual(world.searches, ["Milk 2L price", "Milk 2L price"])
        XCTAssertEqual(world.ledger, PriceCheckLedger(day: "2026-12-25", searches: 2, slotsRun: [.morning, .evening]))
        XCTAssertEqual(world.watches.first?.lastChecked, at(17, 30))
    }

    func testTheBudgetStopsAtTenSearchesADay() async {
        world.watches = (1...20).map { watch("Product \($0)", created: at(9, day: 1).addingTimeInterval(TimeInterval($0))) }
        let service = service()
        world.now = at(8)
        _ = await service.tick()
        world.now = at(18)
        _ = await service.tick()
        world.now = at(22, 30)
        let spent = await service.tick()

        XCTAssertEqual(world.searches.count, 10)
        XCTAssertEqual(spent, .held(.notDue))
        XCTAssertEqual(Set(world.searches).count, 10, "ten different watches, the longest unchecked first")
        world.now = at(8, day: 26)
        _ = await service.tick()
        XCTAssertEqual(Set(world.searches).count, 15, "the next day carries on down the list")
    }

    func testReservePowerOfflineLocalOnlyAndTheSwitchAllSkipTheSearch() async {
        world.watches = [watch("Milk 2L")]
        world.now = at(8)
        let service = service()
        for (conditions, hold) in [(PriceCheckPlanner.Conditions(reservePower: true), PriceCheckPlanner.Hold.reservePower),
                                   (.init(online: false), .offline), (.init(localOnly: true), .localOnly),
                                   (.init(enabled: false), .off)] {
            world.conditions = conditions
            let pass = await service.tick()
            XCTAssertEqual(pass, .held(hold))
        }
        XCTAssertEqual(world.searches, [])
        XCTAssertEqual(world.ledger, .empty, "a skipped slot is not spent")

        // Back online the same morning, the check is made.
        world.conditions = .init()
        let pass = await service.tick()
        XCTAssertEqual(pass, .checked(slot: .morning, searches: 1, notices: 0))
    }

    func testADropAtTwoShopsIsDeliveredOnceAndTheWatchIsMet() async {
        world.watches = [watch("Milk 2L", below: 5)]
        world.reply = { [self] _ in priced([("Countdown", "$4.50"), ("Paknsave", "$4.79")]) }
        world.now = at(8)
        let service = service()
        let pass = await service.tick()

        XCTAssertEqual(pass, .checked(slot: .morning, searches: 1, notices: 1))
        XCTAssertEqual(world.delivered.map(\.notice),
                       [.init(text: "Price drop: Milk 2L is $4.50 at Countdown, under $5.", isDrop: true)])
        XCTAssertEqual(world.watches.first?.state, .met)

        world.now = at(18)
        let evening = await service.tick()
        XCTAssertEqual(evening, .held(.nothingToCheck), "a met watch is not checked again")
        XCTAssertEqual(world.delivered.count, 1)
    }

    func testOneNewShopIsPossiblyThenMetWhenItIsSeenAgain() async {
        world.watches = [watch("Milk 2L", below: 5)]
        world.reply = { [self] _ in priced([("Newshop", "$4.50")]) }
        let service = service()

        world.now = at(8)
        _ = await service.tick()
        XCTAssertEqual(world.delivered.map(\.notice.isDrop), [false])
        XCTAssertEqual(world.watches.first?.state, .watching)

        world.now = at(18)
        _ = await service.tick()
        XCTAssertEqual(world.delivered.map(\.notice.isDrop), [false, true])
        XCTAssertEqual(world.watches.first?.state, .met)
    }

    func testAWatchPastThirtyDaysEndsWithOneNoticeAndNoSearch() async {
        world.watches = [watch("Milk 2L", created: at(9, day: 25).addingTimeInterval(-PriceWatch.lifetime - 60))]
        world.conditions = .init(online: false)
        world.now = at(9)
        let service = service()
        _ = await service.tick()
        _ = await service.tick()

        XCTAssertEqual(world.watches.first?.state, .expired)
        XCTAssertEqual(world.delivered.count, 1, "ending is told once, and needs no network")
        XCTAssertTrue(world.delivered[0].notice.text.hasPrefix("Your price watch on Milk 2L has ended"))
        XCTAssertEqual(world.searches, [])
    }

    func testAWatchStoppedWhileItsSearchRanIsNotBroughtBack() async {
        let milk = watch("Milk 2L", below: 5)
        world.watches = [milk]
        world.reply = { [self] _ in priced([("Countdown", "$4.50"), ("Paknsave", "$4.79")]) }
        world.duringSearch = { [world] in world.watches = PriceWatchBook.stopping([milk.id], in: world.watches) }
        world.now = at(8)
        let pass = await service().tick()

        XCTAssertEqual(pass, .checked(slot: .morning, searches: 1, notices: 0))
        XCTAssertEqual(world.watches.first?.state, .stopped)
        XCTAssertEqual(world.delivered.count, 0)
    }

    func testARefusedSearchSpendsTheSlotSoItIsNotAskedEveryMinute() async {
        world.watches = [watch("Milk 2L"), watch("Butter")]
        world.reply = { _ in .refused("Cloud processing is off.") }
        world.now = at(8)
        let service = service()
        let pass = await service.tick()
        XCTAssertEqual(pass, .refused(searches: 0))
        let next = await service.tick()
        XCTAssertEqual(next, .held(.notDue))
        XCTAssertEqual(world.searches.count, 1)
        XCTAssertNil(world.watches.first?.lastChecked)
    }

    // MARK: - In a background wake (Plan LM P5)

    /// Seven watches, and a wake with time for only some of them.
    private func seven() -> [PriceWatch] {
        (1...7).map { watch("Product \($0)", created: at(9, day: 1).addingTimeInterval(TimeInterval($0))) }
    }

    func testAWakeCutShortCountsItsSearchesAndFinishesTheRestLater() async {
        world.watches = Array(seven().prefix(4))
        world.duringSearch = { [world] in world.now += 8 }
        world.now = at(8)
        let service = service()

        let first = await service.tick(deadline: at(8).addingTimeInterval(20))
        XCTAssertEqual(first, .cutShort(slot: .morning, searches: 2, notices: 0),
                       "with four seconds left a third search is not started")
        XCTAssertEqual(world.ledger, PriceCheckLedger(day: "2026-12-25", searches: 2, slotsRun: []))
        XCTAssertEqual(service.nextBackgroundWake(now: world.now), world.now, "the rest are still due")

        world.now = at(8, 30)
        let second = await service.tick(deadline: at(8, 30).addingTimeInterval(20))
        XCTAssertEqual(second, .checked(slot: .morning, searches: 2, notices: 0))
        XCTAssertEqual(Set(world.searches).count, 4)
        XCTAssertEqual(world.searches.count, 4, "none was checked twice")
        XCTAssertEqual(world.ledger, PriceCheckLedger(day: "2026-12-25", searches: 4, slotsRun: [.morning]))
    }

    func testAMorningInPiecesStillLeavesTheEveningItsHalf() async {
        world.watches = seven()
        world.duringSearch = { [world] in world.now += 15 }
        let service = service()
        for minute in stride(from: 0, to: 120, by: 15) {
            world.now = at(8, minute)
            _ = await service.tick(deadline: at(8, minute).addingTimeInterval(20))
        }
        XCTAssertEqual(world.searches.count, 5)
        XCTAssertEqual(service.nextBackgroundWake(now: at(11)), at(17))
        world.now = at(17)
        let evening = await service.tick()
        XCTAssertEqual(evening, .checked(slot: .evening, searches: 5, notices: 0))
    }

    func testASearchTheWakeEndedIsCountedButTheWatchIsNotTakenAsChecked() async {
        world.watches = [watch("Milk 2L")]
        world.now = at(8)
        world.duringSearch = { withUnsafeCurrentTask { $0?.cancel() } }
        let service = service()
        let pass = await Task { @MainActor in await service.tick(deadline: at(8).addingTimeInterval(20)) }.value
        XCTAssertEqual(pass, .cutShort(slot: .morning, searches: 1, notices: 0))
        XCTAssertNil(world.watches.first?.lastChecked)
        XCTAssertEqual(world.ledger, PriceCheckLedger(day: "2026-12-25", searches: 1, slotsRun: []))
    }

    func testTheWakeSaysHowItWent() {
        XCTAssertEqual(PriceCheckService.outcome(of: .held(.notDue)), .nothingToDo)
        XCTAssertEqual(PriceCheckService.outcome(of: .held(.offline)), .deferred)
        XCTAssertEqual(PriceCheckService.outcome(of: .refused(searches: 0)), .failed)
        XCTAssertEqual(PriceCheckService.outcome(of: .checked(slot: .morning, searches: 1, notices: 0)), .didWork)
        XCTAssertEqual(PriceCheckService.outcome(of: .cutShort(slot: .morning, searches: 0, notices: 0)), .deferred)
    }
}
