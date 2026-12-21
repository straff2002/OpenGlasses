import XCTest
@testable import OpenGlasses

/// Plan OL P0: the trip window, the one switch for travel help. On invented trips, in a Europe/Rome
/// calendar so the window's edges cross a real daylight-saving change.
final class TripWindowTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }()

    /// A moment in 2027, Rome time.
    private func at(_ month: Int, _ day: Int, hour: Int = 9, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Lowmere on 10 June, Ashby Vale on 11, Corrin Bay on 12.
    private func lowmereTrip() -> TourPlan {
        TourPlan(stops: [
            TourStop(id: "s1", title: "Lowmere old town", date: at(6, 10)),
            TourStop(id: "s2", title: "Ashby Vale", date: at(6, 11)),
            TourStop(id: "s3", title: "Corrin Bay", date: at(6, 12)),
        ])
    }

    private func phase(_ plan: TourPlan, active: Bool = false, on now: Date, leadDays: Int = 3) -> TripPhase {
        TripWindow.phase(of: plan, isActiveProject: active, now: now, calendar: calendar, leadDays: leadDays)
    }

    // MARK: - A dated tour's window, day by day

    func testBeforeTheLeadTheWindowIsShut() {
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 6, hour: 23, minute: 59)), TripPhase.none)
        XCTAssertFalse(phase(lowmereTrip(), on: at(6, 6)).isOpen)
    }

    func testTheLeadsFirstDayOpensItThreeDaysOut() {
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 7, hour: 0, minute: 0)), .upcoming(daysToGo: 3))
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 7, hour: 23, minute: 59)), .upcoming(daysToGo: 3))
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 8)), .upcoming(daysToGo: 2))
    }

    func testTheDayBeforeTheFirstStopIsOneToGo() {
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 9, hour: 23, minute: 30)), .upcoming(daysToGo: 1))
    }

    func testTheFirstStopsDayIsDuring() {
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 10, hour: 0, minute: 0)), .during)
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 11)), .during)
    }

    func testTheLastStopsDayIsDuringToItsEnd() {
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 12, hour: 23, minute: 59)), .during)
    }

    func testTheDayAfterIsJustEnded() {
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 13, hour: 0, minute: 0)), .justEnded)
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 13, hour: 23, minute: 59)), .justEnded)
        XCTAssertTrue(TripPhase.justEnded.isOpen)
    }

    func testTwoDaysAfterTheWindowIsShut() {
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 14, hour: 0, minute: 0)), TripPhase.none)
    }

    func testTheIntervalRunsFromTheLeadToTheEndOfTheDayAfter() throws {
        let window = try XCTUnwrap(TripWindow.interval(of: lowmereTrip(), calendar: calendar))
        XCTAssertEqual(window.start, at(6, 7, hour: 0))
        XCTAssertEqual(window.end, at(6, 14, hour: 0))
    }

    // MARK: - Undated and active tours

    func testAnUndatedTourIsOpenOnlyWhileItIsTheActiveProject() {
        let undated = TourPlan(stops: [TourStop(id: "u1", title: "Lowmere harbour"),
                                       TourStop(id: "u2", title: "The lighthouse")])
        XCTAssertEqual(phase(undated, active: true, on: at(6, 10)), .during)
        XCTAssertEqual(phase(undated, active: false, on: at(6, 10)), TripPhase.none)
        XCTAssertNil(TripWindow.interval(of: undated, calendar: calendar))
        XCTAssertEqual(phase(TourPlan(), active: true, on: at(6, 10)), .during, "a tour with no stops yet, opened")
    }

    func testADatedActiveTourOutsideItsDatesIsStillOpen() {
        XCTAssertEqual(phase(lowmereTrip(), active: true, on: at(5, 1)), .activeProject)
        XCTAssertEqual(phase(lowmereTrip(), active: true, on: at(6, 20)), .activeProject)
        XCTAssertTrue(TripPhase.activeProject.isOpen)
    }

    func testADatedActiveTourKeepsWhatItsDatesSay() {
        XCTAssertEqual(phase(lowmereTrip(), active: true, on: at(6, 8)), .upcoming(daysToGo: 2))
        XCTAssertEqual(phase(lowmereTrip(), active: true, on: at(6, 11)), .during)
        XCTAssertEqual(phase(lowmereTrip(), active: true, on: at(6, 13)), .justEnded)
    }

    // MARK: - Several tours

    func testTwoOverlappingToursAreEachAnsweredAndTheActiveOneLeads() {
        let family = lowmereTrip()
        let own = TourPlan(stops: [TourStop(id: "o1", title: "Corrin Bay walk", date: at(6, 12)),
                                   TourStop(id: "o2", title: "Ferry to Lowmere", date: at(6, 14))])
        let later = TourPlan(stops: [TourStop(id: "l1", title: "Ashby Vale in autumn", date: at(10, 2))])
        let tours: [(id: String, plan: TourPlan)] = [(id: "family", plan: family), (id: "own", plan: own),
                                                     (id: "later", plan: later)]

        XCTAssertEqual(TripWindow.phases(tours: tours, activeProjectId: nil, now: at(6, 12), calendar: calendar),
                       [TripWindowEntry(id: "family", phase: .during),
                        TripWindowEntry(id: "own", phase: .during),
                        TripWindowEntry(id: "later", phase: .none)])

        XCTAssertEqual(TripWindow.openTours(tours: tours, activeProjectId: "own", now: at(6, 12), calendar: calendar),
                       [TripWindowEntry(id: "own", phase: .during), TripWindowEntry(id: "family", phase: .during)])

        XCTAssertEqual(TripWindow.openTours(tours: tours, activeProjectId: nil, now: at(6, 13), calendar: calendar),
                       [TripWindowEntry(id: "family", phase: .justEnded), TripWindowEntry(id: "own", phase: .during)])
        XCTAssertTrue(TripWindow.anyOpen(tours: tours, activeProjectId: nil, now: at(6, 13), calendar: calendar))
        XCTAssertFalse(TripWindow.anyOpen(tours: tours, activeProjectId: nil, now: at(8, 1), calendar: calendar),
                       "a wearer whose tours are all outside their windows gets nothing travel-shaped")
    }

    func testNoToursMeansNothingOpen() {
        XCTAssertEqual(TripWindow.openTours(tours: [], activeProjectId: nil, now: at(6, 10), calendar: calendar), [])
    }

    // MARK: - Shapes of a plan

    func testStopsOutOfDateOrderUseTheEarliestAndLatest() {
        let shuffled = TourPlan(stops: [
            TourStop(id: "s3", title: "Corrin Bay", date: at(6, 12)),
            TourStop(id: "x", title: "Somewhere, some day"),
            TourStop(id: "s1", title: "Lowmere old town", date: at(6, 10)),
            TourStop(id: "s2", title: "Ashby Vale", date: at(6, 11)),
        ])
        XCTAssertEqual(phase(shuffled, on: at(6, 9)), .upcoming(daysToGo: 1))
        XCTAssertEqual(phase(shuffled, on: at(6, 13)), .justEnded)
        XCTAssertEqual(TripWindow.interval(of: shuffled, calendar: calendar),
                       TripWindow.interval(of: lowmereTrip(), calendar: calendar))
    }

    func testAMovedTripMovesItsWindow() {
        var moved = lowmereTrip()
        moved.stops = moved.stops.map { stop in
            var shifted = stop
            shifted.date = calendar.date(byAdding: .day, value: 7, to: stop.date!)
            return shifted
        }
        XCTAssertEqual(phase(moved, on: at(6, 10)), TripPhase.none)
        XCTAssertEqual(phase(moved, on: at(6, 14)), .upcoming(daysToGo: 3))
    }

    func testAStopLateInTheEveningStillCountsAsItsOwnDay() {
        let late = TourPlan(stops: [TourStop(id: "n", title: "Night ferry", date: at(6, 10, hour: 23, minute: 45))])
        XCTAssertEqual(phase(late, on: at(6, 10, hour: 0, minute: 5)), .during)
        XCTAssertEqual(phase(late, on: at(6, 11, hour: 0, minute: 5)), .justEnded)
    }

    // MARK: - Daylight saving and the lead

    /// Clocks in Rome go forward on Sunday 28 March 2027: that day has 23 hours. The window still
    /// opens and closes at midnight, and days still count one by one.
    func testTheWindowAcrossTheSpringChange() throws {
        let spring = TourPlan(stops: [TourStop(id: "a", title: "Lowmere spring fair", date: at(3, 30)),
                                      TourStop(id: "b", title: "Ashby Vale", date: at(3, 31))])
        XCTAssertEqual(phase(spring, on: at(3, 26, hour: 23, minute: 59)), TripPhase.none)
        XCTAssertEqual(phase(spring, on: at(3, 27, hour: 0, minute: 0)), .upcoming(daysToGo: 3))
        XCTAssertEqual(phase(spring, on: at(3, 28, hour: 12)), .upcoming(daysToGo: 2))
        XCTAssertEqual(phase(spring, on: at(3, 29, hour: 0, minute: 30)), .upcoming(daysToGo: 1))
        XCTAssertEqual(phase(spring, on: at(3, 30, hour: 0, minute: 0)), .during)

        let window = try XCTUnwrap(TripWindow.interval(of: spring, calendar: calendar))
        XCTAssertEqual(window.start, at(3, 27, hour: 0))
        XCTAssertEqual(window.end, at(4, 2, hour: 0))
        // 27 March 00:00 CET to 2 April 00:00 CEST is six days less the hour the clocks skipped.
        XCTAssertEqual(window.duration, 6 * 86_400 - 3_600)
    }

    /// And back on Sunday 31 October 2027: that day has 25 hours.
    func testTheDayAfterAcrossTheAutumnChange() {
        let autumn = TourPlan(stops: [TourStop(id: "a", title: "Corrin Bay", date: at(10, 30))])
        XCTAssertEqual(phase(autumn, on: at(10, 31, hour: 0, minute: 0)), .justEnded)
        XCTAssertEqual(phase(autumn, on: at(10, 31, hour: 23, minute: 59)), .justEnded)
        XCTAssertEqual(phase(autumn, on: at(11, 1, hour: 0, minute: 0)), TripPhase.none)
    }

    func testALeadOfNothingOpensOnTheFirstStopsDay() {
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 9, hour: 23, minute: 59), leadDays: 0), TripPhase.none)
        XCTAssertEqual(phase(lowmereTrip(), on: at(6, 10), leadDays: 0), .during)
        XCTAssertEqual(TripWindow.interval(of: lowmereTrip(), calendar: calendar, leadDays: 0)?.start,
                       at(6, 10, hour: 0))
    }

    func testTheDefaultLeadIsThreeDays() {
        XCTAssertEqual(TripWindow.defaultLeadDays, 3)
        XCTAssertEqual(TripWindow.phase(of: lowmereTrip(), isActiveProject: false, now: at(6, 7), calendar: calendar),
                       .upcoming(daysToGo: 3))
    }
}
