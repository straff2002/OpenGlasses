import XCTest
@testable import OpenGlasses

/// Plan NV P2: moving through a tour by voice, finding a stop by what was said, and today's planned
/// stop. On an invented trip.
@MainActor
final class TourVoiceTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }()

    private func day(_ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: d, hour: 9))!
    }

    private func trip() -> TourPlan {
        var plan = TourPlan()
        plan.addStop(title: "Day 1, Vatican", date: day(3))
        plan.addStop(title: "Day 2, Colosseum and Forum", date: day(4))
        plan.addStop(title: "Day 3, Pantheon", date: day(5))
        return plan
    }

    // MARK: - Finding a stop by what was said

    func testAStopIsFoundByItsWholeTitleIgnoringCaseAndAccents() {
        var plan = TourPlan()
        plan.addStop(title: "Café Greco")
        plan.addStop(title: "Pantheon")
        XCTAssertEqual(plan.stopMatching("cafe greco")?.title, "Café Greco")
        XCTAssertEqual(plan.stopMatching("PANTHEON.")?.title, "Pantheon")
    }

    func testAStopIsFoundByAPartOfItsTitle() {
        let plan = trip()
        XCTAssertEqual(plan.stopMatching("the Pantheon")?.title, "Day 3, Pantheon")
        XCTAssertEqual(plan.stopMatching("colosseum")?.title, "Day 2, Colosseum and Forum")
        XCTAssertEqual(plan.stopMatching("day 2")?.title, "Day 2, Colosseum and Forum")
    }

    func testAStopIsFoundByItsNumberSpokenOrWritten() {
        var plan = TourPlan()
        for title in ["Gate", "Garden", "Gallery"] { plan.addStop(title: title) }
        XCTAssertEqual(plan.stopMatching("2")?.title, "Garden")
        XCTAssertEqual(plan.stopMatching("stop three")?.title, "Gallery")
        XCTAssertEqual(plan.stopMatching("the first")?.title, "Gate")
        XCTAssertNil(plan.stopMatching("stop 9"))
    }

    func testNothingMatchesWhenNothingFits() {
        XCTAssertNil(trip().stopMatching("Trevi Fountain"))
        XCTAssertNil(trip().stopMatching("   "))
    }

    // MARK: - Today's stop

    func testTodaysPlannedStopBecomesCurrent() {
        let plan = trip().applyingToday(day(4), calendar: calendar)
        XCTAssertEqual(plan.currentStop?.title, "Day 2, Colosseum and Forum")
    }

    func testADayWithNoStopLeavesTheCurrentOne() {
        let plan = trip().applyingToday(day(20), calendar: calendar)
        XCTAssertEqual(plan.currentStop?.title, "Day 1, Vatican")
    }

    func testAStopMovedByHandTodayIsKeptUntilTomorrow() {
        var plan = trip()
        plan.setCurrent(id: plan.stops[2].id)
        plan.markHandMoved(on: day(4))
        XCTAssertEqual(plan.applyingToday(day(4), calendar: calendar).currentStop?.title, "Day 3, Pantheon")
        XCTAssertEqual(plan.applyingToday(day(5), calendar: calendar).currentStop?.title, "Day 3, Pantheon",
                       "day 3 is also the stop planned for the 5th")
        XCTAssertEqual(plan.applyingToday(day(3), calendar: calendar).currentStop?.title, "Day 1, Vatican",
                       "a later day picks its own stop again")
    }

    // MARK: - The tool

    private func tool(_ plan: TourPlan, saved: @escaping (TourPlan) -> Void = { _ in }) -> TourTool {
        var tool = TourTool()
        tool.activeTour = { ("rome", "Rome", plan) }
        tool.save = { plan, id in
            XCTAssertEqual(id, "rome")
            saved(plan)
        }
        return tool
    }

    func testWithNoTourActiveItSaysSo() async throws {
        let result = try await TourTool().execute(args: ["action": "where"])
        XCTAssertTrue(result.hasPrefix("No tour is active"), result)
    }

    func testWhereNamesTheStopAndItsDocuments() async throws {
        var plan = trip()
        plan.attach(documentId: "d1", toStop: plan.stops[0].id)
        let result = try await tool(plan).execute(args: ["action": "where"])
        XCTAssertEqual(result, "Stop 1 of 3: Day 1, Vatican. It has 1 document.")
    }

    func testNextSavesTheMovedTourMarkedAsByHand() async throws {
        var saved: TourPlan?
        let result = try await tool(trip(), saved: { saved = $0 }).execute(args: ["action": "next"])
        XCTAssertTrue(result.hasPrefix("Moved. Stop 2 of 3: Day 2"), result)
        XCTAssertEqual(saved?.currentStop?.title, "Day 2, Colosseum and Forum")
        XCTAssertNotNil(saved?.handMovedOn)
    }

    func testNextOnTheLastStopSaysSoAndSavesNothing() async throws {
        var plan = trip()
        plan.setCurrent(id: plan.stops[2].id)
        var saved = false
        let result = try await tool(plan, saved: { _ in saved = true }).execute(args: ["action": "next"])
        XCTAssertTrue(result.hasPrefix("That is already the last stop."), result)
        XCTAssertFalse(saved)
    }

    func testBackOnTheFirstStopSaysSo() async throws {
        let result = try await tool(trip()).execute(args: ["action": "back"])
        XCTAssertTrue(result.hasPrefix("That is already the first stop."), result)
    }

    func testGoToMovesToANamedStop() async throws {
        var saved: TourPlan?
        let result = try await tool(trip(), saved: { saved = $0 })
            .execute(args: ["action": "go_to", "stop": "the Pantheon"])
        XCTAssertTrue(result.contains("Stop 3 of 3: Day 3, Pantheon"), result)
        XCTAssertEqual(saved?.currentStop?.title, "Day 3, Pantheon")
    }

    func testGoToAnUnknownStopListsTheStopsAndSavesNothing() async throws {
        var saved = false
        let result = try await tool(trip(), saved: { _ in saved = true })
            .execute(args: ["action": "go_to", "stop": "Trevi Fountain"])
        XCTAssertTrue(result.contains("no stop matching \"Trevi Fountain\""), result)
        XCTAssertTrue(result.contains("Day 2, Colosseum and Forum"), result)
        XCTAssertFalse(saved)
    }

    func testListMarksTheCurrentStop() async throws {
        let result = try await tool(trip()).execute(args: ["action": "list"])
        XCTAssertTrue(result.contains("1. Day 1, Vatican (current)"), result)
        XCTAssertTrue(result.contains("3. Day 3, Pantheon."), result)
    }

    func testATourWithNoStopsIsSaidToBeEmpty() async throws {
        let result = try await tool(TourPlan()).execute(args: ["action": "next"])
        XCTAssertTrue(result.contains("has no stops yet"), result)
    }
}

@MainActor
final class TourStartTests: XCTestCase {
    private func plan(_ title: String) -> TourPlan { var p = TourPlan(); p.addStop(title: title); return p }

    private func tool(started: @escaping (String) -> Void = { _ in }) -> TourTool {
        var tool = TourTool()
        tool.allTours = { [("rome", "Rome in January", self.plan("Vatican")), ("japan", "Japan", self.plan("Kyoto"))] }
        tool.start = started
        return tool
    }

    func testStartFindsATourByAPartOfItsName() async throws {
        var started: String?
        let result = try await tool(started: { started = $0 }).execute(args: ["action": "start", "tour": "the Rome tour"])
        XCTAssertEqual(started, "rome")
        XCTAssertTrue(result.hasPrefix("Started \"Rome in January\"."), result)
    }

    func testStartWithAnUnknownNameListsTheTours() async throws {
        var started = false
        let result = try await tool(started: { _ in started = true }).execute(args: ["action": "start", "tour": "Peru"])
        XCTAssertFalse(started)
        XCTAssertTrue(result.contains("Rome in January; Japan"), result)
    }

    func testStartRefusesAnExpiredTour() async throws {
        var expired = plan("A")
        expired.provenance = TourProvenance(issuer: "G", tourId: "t", revision: 1, validForSeconds: 60,
                                            activatedAt: Date(timeIntervalSince1970: 0), lastSeenAt: Date(timeIntervalSince1970: 0))
        var t = TourTool()
        t.allTours = { [("x", "Old", expired)] }
        var started = false
        t.start = { _ in started = true }
        let result = try await t.execute(args: ["action": "start", "tour": "Old"])
        XCTAssertFalse(started)
        XCTAssertTrue(result.contains("expired"), result)
    }

    func testStartWithNoToursSaysSo() async throws {
        let result = try await TourTool().execute(args: ["action": "start", "tour": "Rome"])
        XCTAssertTrue(result.contains("no saved tours"), result)
    }

    func testReplacingADocumentKeepsItsStops() {
        var p = plan("A"); p.addStop(title: "B")
        p.attach(documentId: "old", toStop: p.stops[0].id)
        p.attach(documentId: "old", toStop: p.stops[1].id)
        let swapped = p.replacingDocument("old", with: "new")
        XCTAssertEqual(swapped.stops.map(\.documentIds), [["new"], ["new"]])
    }
}
