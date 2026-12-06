import XCTest
@testable import OpenGlasses

/// Plan NV P1: the edits the setup screens make, a new tour, and when the Home card shows. Pure.
final class TourSetupTests: XCTestCase {

    private func plan(_ titles: String...) -> TourPlan {
        var plan = TourPlan()
        for title in titles { plan.addStop(title: title) }
        return plan
    }

    // MARK: - Stops

    func testTheFirstStopAddedIsCurrentAndLaterOnesAreNot() {
        var plan = TourPlan()
        let first = plan.addStop(title: "Vatican")
        let second = plan.addStop(title: "Forum")
        XCTAssertEqual(plan.currentStop?.id, first)
        XCTAssertNotEqual(plan.currentStop?.id, second)
        XCTAssertEqual(plan.stops.map(\.title), ["Vatican", "Forum"])
    }

    func testABlankNewStopGetsADefaultNameByPosition() {
        var plan = plan("Vatican")
        plan.addStop(title: "   ")
        XCTAssertEqual(plan.stops[1].title, TourPlan.defaultStopTitle(position: 2))
    }

    func testRenamingRefusesABlankName() {
        var plan = plan("Vatican")
        let id = plan.stops[0].id
        plan.renameStop(id: id, to: "  ")
        XCTAssertEqual(plan.stops[0].title, "Vatican")
        plan.renameStop(id: id, to: " Vatican Museums ")
        XCTAssertEqual(plan.stops[0].title, "Vatican Museums")
    }

    func testRemovingTheCurrentStopHandsOverToTheNextThenThePrevious() {
        var plan = plan("A", "B", "C")
        plan.setCurrent(id: plan.stops[1].id)
        plan.removeStop(id: plan.stops[1].id)
        XCTAssertEqual(plan.currentStop?.title, "C")
        plan.removeStop(id: plan.stops[1].id)
        XCTAssertEqual(plan.currentStop?.title, "A")
        plan.removeStop(id: plan.stops[0].id)
        XCTAssertNil(plan.currentStopId)
        XCTAssertNil(plan.currentStop)
    }

    func testRemovingAnotherStopLeavesTheCurrentOne() {
        var plan = plan("A", "B", "C")
        plan.setCurrent(id: plan.stops[2].id)
        plan.removeStop(id: plan.stops[0].id)
        XCTAssertEqual(plan.currentStop?.title, "C")
    }

    func testAnUnknownIdChangesNothing() {
        var plan = plan("A", "B")
        let before = plan
        plan.setCurrent(id: "nope")
        plan.removeStop(id: "nope")
        plan.renameStop(id: "nope", to: "X")
        plan.attach(documentId: "d", toStop: "nope")
        plan.setDate(Date(), forStop: "nope")
        XCTAssertEqual(plan, before)
    }

    func testADayCanBeSetAndCleared() {
        var plan = plan("A")
        let id = plan.stops[0].id
        let day = Date(timeIntervalSince1970: 1_767_398_400)
        plan.setDate(day, forStop: id)
        XCTAssertEqual(plan.stops[0].date, day)
        plan.setDate(nil, forStop: id)
        XCTAssertNil(plan.stops[0].date)
    }

    // MARK: - Documents

    func testADocumentIsAttachedOnceAndCanBelongToTwoStops() {
        var plan = plan("A", "B")
        let a = plan.stops[0].id, b = plan.stops[1].id
        plan.attach(documentId: "doc", toStop: a)
        plan.attach(documentId: "doc", toStop: a)
        plan.attach(documentId: "doc", toStop: b)
        XCTAssertEqual(plan.stops[0].documentIds, ["doc"])
        XCTAssertEqual(plan.stops[1].documentIds, ["doc"])
    }

    func testDetachingTakesItOutOfOneStopOnly() {
        var plan = plan("A", "B")
        let a = plan.stops[0].id, b = plan.stops[1].id
        plan.attach(documentId: "doc", toStop: a)
        plan.attach(documentId: "doc", toStop: b)
        plan.detach(documentId: "doc", fromStop: a)
        XCTAssertEqual(plan.stops.map(\.documentIds), [[], ["doc"]])
        plan.detachEverywhere(documentId: "doc")
        XCTAssertEqual(plan.stops.map(\.documentIds), [[], []])
    }

    // MARK: - Moving between stops

    func testNextAndBackMoveOneStopAndStopAtTheEnds() {
        let plan = plan("A", "B", "C")
        XCTAssertEqual(plan.stepped(by: 1).currentStop?.title, "B")
        XCTAssertEqual(plan.stepped(by: 1).stepped(by: 1).currentStop?.title, "C")
        XCTAssertEqual(plan.stepped(by: -1).currentStop?.title, "A", "back from the first stays on it")
        let last = plan.stepped(by: 5)
        XCTAssertEqual(last.currentStop?.title, "C")
        XCTAssertEqual(last.stepped(by: 1).currentStop?.title, "C", "next from the last never wraps")
    }

    func testTheButtonsKnowTheEnds() {
        let plan = plan("A", "B", "C")
        XCTAssertFalse(plan.canStepBack)
        XCTAssertTrue(plan.canStepForward)
        XCTAssertTrue(plan.stepped(by: 1).canStepBack)
        XCTAssertFalse(plan.stepped(by: 2).canStepForward)
        XCTAssertFalse(TourPlan().canStepBack)
        XCTAssertFalse(TourPlan().canStepForward)
    }

    func testSteppingAnEmptyTourChangesNothing() {
        XCTAssertEqual(TourPlan().stepped(by: 1), TourPlan())
    }

    // MARK: - A new tour

    func testANewTourIsATravelGuideWithOneStop() {
        let tour = Persona.makeTour(named: "  Rome in January ", modelId: "model-1", id: "t1")
        XCTAssertEqual(tour.id, "t1")
        XCTAssertEqual(tour.name, "Rome in January")
        XCTAssertEqual(tour.wakePhrase, "hey rome in january")
        XCTAssertEqual(tour.presetId, "preset-travel-guide")
        XCTAssertEqual(tour.modelId, "model-1")
        XCTAssertTrue(tour.enabled)
        XCTAssertEqual(tour.tour?.stops.count, 1)
        XCTAssertEqual(tour.tour?.currentStop?.title, TourPlan.defaultStopTitle(position: 1))
    }

    func testANewTourWithNoNameStillHasOne() {
        XCTAssertFalse(Persona.makeTour(named: "   ", modelId: "m").name.isEmpty)
    }

    func testTheTravelGuidePresetTheTourPointsAtExists() {
        XCTAssertTrue(Config.builtInPresets(device: .phone).contains { $0.id == "preset-travel-guide" })
    }

    // MARK: - The Home card

    func testTheCardShowsForATourWithAStopWhenTheZoneIsFree() {
        let plan = plan("A")
        XCTAssertTrue(TourHomeCardRule.shows(tour: plan, surfaceFree: true))
        XCTAssertFalse(TourHomeCardRule.shows(tour: plan, surfaceFree: false))
        XCTAssertFalse(TourHomeCardRule.shows(tour: TourPlan(), surfaceFree: true), "no stops, no card")
        XCTAssertFalse(TourHomeCardRule.shows(tour: nil, surfaceFree: true), "an ordinary persona has none")
    }
}

final class TourListRuleTests: XCTestCase {
    private func persona(_ id: String, tour: TourPlan?, enabled: Bool = true) -> Persona {
        var p = Persona.makeTour(named: id, modelId: "m", id: id)
        p.tour = tour
        p.enabled = enabled
        return p
    }

    func testOnlyEnabledPersonasWithAStopAreListed() {
        var one = TourPlan(); one.addStop(title: "A")
        let list = TourListRule.usable(in: [
            persona("rome", tour: one),
            persona("off", tour: one, enabled: false),
            persona("empty", tour: TourPlan()),
            persona("plain", tour: nil)
        ])
        XCTAssertEqual(list.map(\.id), ["rome"])
    }
}

final class TourDocumentUseTests: XCTestCase {
    func testADocumentNamesTheStopsThatUseIt() {
        var plan = TourPlan()
        plan.addStop(title: "Vatican")
        plan.addStop(title: "Forum")
        plan.attach(documentId: "d", toStop: plan.stops[0].id)
        plan.attach(documentId: "d", toStop: plan.stops[1].id)
        XCTAssertEqual(TourDocumentUse.line(for: "d", in: plan), "In: Vatican, Forum")
    }

    func testADocumentInNoStopSaysSo() {
        var plan = TourPlan()
        plan.addStop(title: "Vatican")
        XCTAssertTrue(TourDocumentUse.line(for: "x", in: plan).hasPrefix("Not in any stop"))
    }
}
