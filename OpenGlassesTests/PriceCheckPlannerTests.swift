import XCTest
@testable import OpenGlasses

/// When the watches are checked (Plan IZ P2).
final class PriceCheckPlannerTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        return calendar
    }()

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 25) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func watch(_ name: String, lastChecked: Date? = nil, created: Date? = nil,
                       state: PriceWatch.State = .watching) -> PriceWatch {
        PriceWatch(query: ProductQuery(name: name), condition: .below(amount: 6, currency: "NZD"),
                   createdAt: created ?? at(6, day: 20), lastChecked: lastChecked, state: state)
    }

    private func plan(_ now: Date, ledger: PriceCheckLedger = .empty, _ watches: [PriceWatch],
                      _ conditions: PriceCheckPlanner.Conditions = .init(), budget: Int = 10) -> PriceCheckPlanner.Plan {
        PriceCheckPlanner.plan(now: now, calendar: calendar, ledger: ledger, watches: watches,
                               conditions: conditions, budget: budget)
    }

    private func ran(_ plan: PriceCheckPlanner.Plan) -> (slot: PriceCheckSlot, names: [String], ledger: PriceCheckLedger)? {
        guard case .run(let slot, let watches, let ledger) = plan else { return nil }
        return (slot, watches.compactMap(\.query.name), ledger)
    }

    func testThereAreTwoSlotsADay() throws {
        let watches = [watch("Milk")]
        XCTAssertEqual(plan(at(6, 59), watches), .hold(.notDue), "before seven nothing is due")

        let morning = try XCTUnwrap(ran(plan(at(7), watches)))
        XCTAssertEqual(morning.slot, .morning)
        XCTAssertEqual(morning.ledger.day, "2026-12-25")
        let afterMorning = PriceCheckPlanner.recording(slot: .morning, searches: 1, in: morning.ledger)
        XCTAssertEqual(plan(at(12), ledger: afterMorning, watches), .hold(.notDue))

        let evening = try XCTUnwrap(ran(plan(at(17), ledger: afterMorning, watches)))
        XCTAssertEqual(evening.slot, .evening)
        let afterEvening = PriceCheckPlanner.recording(slot: .evening, searches: 1, in: evening.ledger)
        XCTAssertEqual(plan(at(23), ledger: afterEvening, watches), .hold(.notDue))

        let nextDay = try XCTUnwrap(ran(plan(at(8, day: 26), ledger: afterEvening, watches)))
        XCTAssertEqual(nextDay.slot, .morning)
        XCTAssertEqual(nextDay.ledger, PriceCheckLedger(day: "2026-12-26", searches: 0, slotsRun: []))
    }

    func testAPhoneFirstOpenedInTheAfternoonMakesTheMorningCheckThen() throws {
        XCTAssertEqual(ran(plan(at(14), [watch("Milk")]))?.slot, .morning)
    }

    func testAnEveningCheckIsNotFollowedByTheMorningOneItMissed() throws {
        let evening = try XCTUnwrap(ran(plan(at(18), [watch("Milk")])))
        XCTAssertEqual(evening.slot, .evening)
        let after = PriceCheckPlanner.recording(slot: .evening, searches: 1, in: evening.ledger)
        XCTAssertEqual(after.slotsRun, [.morning, .evening])
        XCTAssertEqual(plan(at(19), ledger: after, [watch("Milk")]), .hold(.notDue))
    }

    func testTheBudgetStopsAtTenADayHalfToEachSlot() throws {
        let twenty = (1...20).map { watch("Product \($0)", created: at(6, day: 1).addingTimeInterval(TimeInterval($0))) }
        let morning = try XCTUnwrap(ran(plan(at(7), twenty)))
        XCTAssertEqual(morning.names, (1...5).map { "Product \($0)" })

        var ledger = PriceCheckPlanner.recording(slot: .morning, searches: 5, in: morning.ledger)
        let evening = try XCTUnwrap(ran(plan(at(17), ledger: ledger, twenty)))
        XCTAssertEqual(evening.names.count, 5)

        ledger = PriceCheckLedger(day: "2026-12-25", searches: 8, slotsRun: [.morning])
        XCTAssertEqual(ran(plan(at(17), ledger: ledger, twenty))?.names.count, 2, "never past the day's ten")
        ledger.searches = 10
        XCTAssertEqual(plan(at(17), ledger: ledger, twenty), .hold(.budgetSpent))
    }

    func testTheLongestUncheckedWatchesGoFirst() throws {
        let never = watch("Never", created: at(6, day: 24))
        let old = watch("Old", lastChecked: at(7, day: 23))
        let recent = watch("Recent", lastChecked: at(17, day: 24))
        XCTAssertEqual(ran(plan(at(7), [recent, old, never], budget: 4))?.names, ["Never", "Old"])
    }

    func testAWatchCheckedInTheLastFourHoursWaitsForTheNextSlot() throws {
        let justSet = watch("Just set", lastChecked: at(16, 55))
        XCTAssertEqual(plan(at(17), [justSet]), .hold(.nothingToCheck))
        XCTAssertEqual(ran(plan(at(17), [justSet, watch("Milk")]))?.names, ["Milk"])
        // The slot was never spent on it, so it is checked once the gap has passed.
        XCTAssertEqual(ran(plan(at(20, 55), [justSet]))?.names, ["Just set"])
    }

    func testNothingRunsWhileOffSavingPowerOfflineOrLocalOnly() {
        let watches = [watch("Milk")]
        XCTAssertEqual(plan(at(8), watches, .init(enabled: false)), .hold(.off))
        XCTAssertEqual(plan(at(8), watches, .init(localOnly: true)), .hold(.localOnly))
        XCTAssertEqual(plan(at(8), watches, .init(online: false)), .hold(.offline))
        XCTAssertEqual(plan(at(8), watches, .init(reservePower: true)), .hold(.reservePower))
    }

    func testOnlyRunningWatchesAreChecked() {
        XCTAssertEqual(plan(at(8), []), .hold(.nothingToCheck))
        XCTAssertEqual(plan(at(8), [watch("Met", state: .met), watch("Stopped", state: .stopped)]), .hold(.nothingToCheck))
    }

    // MARK: - When it is next due (Plan LM P5)

    private func nextDue(_ now: Date, ledger: PriceCheckLedger = .empty, _ watches: [PriceWatch],
                         _ conditions: PriceCheckPlanner.Conditions = .init()) -> Date? {
        PriceCheckPlanner.nextDue(now: now, calendar: calendar, ledger: ledger, watches: watches, conditions: conditions)
    }

    func testTheNextCheckIsTheNextSlotNotYetRun() {
        let milk = watch("Milk")
        XCTAssertEqual(nextDue(at(5), [milk]), at(7))
        XCTAssertEqual(nextDue(at(9), [milk]), at(9), "the morning's has not been made")
        let morningDone = PriceCheckLedger(day: "2026-12-25", searches: 1, slotsRun: [.morning])
        XCTAssertEqual(nextDue(at(9), ledger: morningDone, [milk]), at(17))
        let bothDone = PriceCheckLedger(day: "2026-12-25", searches: 2, slotsRun: [.morning, .evening])
        XCTAssertEqual(nextDue(at(18), ledger: bothDone, [milk]), at(7, day: 26))
        XCTAssertEqual(nextDue(at(17), ledger: morningDone, [watch("Milk", lastChecked: at(16))]), at(20),
                       "one checked an hour ago waits out its four hours")
    }

    func testAWakeIsWantedToEndAWatchAndNeverForNothing() {
        let ending = watch("Milk", created: at(12, day: 25).addingTimeInterval(-PriceWatch.lifetime))
        let morningDone = PriceCheckLedger(day: "2026-12-25", searches: 1, slotsRun: [.morning])
        XCTAssertEqual(nextDue(at(9), ledger: morningDone, [ending]), at(12))
        XCTAssertEqual(nextDue(at(13), ledger: morningDone, [ending]), at(13), "it is over and has not been told")
        XCTAssertNil(nextDue(at(9), []))
        XCTAssertNil(nextDue(at(9), [watch("Met", state: .met)]))
        XCTAssertNil(nextDue(at(9), [watch("Milk")], .init(enabled: false)))
        XCTAssertNil(nextDue(at(9), [watch("Milk")], .init(localOnly: true)))
    }

    func testTheDayIsTheWearersOwn() {
        // 11:30 UTC on the 24th is half past midnight on the 25th in Auckland.
        let utc = Date(timeIntervalSince1970: 1_798_111_800)
        XCTAssertEqual(PriceCheckPlanner.day(utc, calendar: calendar), "2026-12-25")
    }
}
