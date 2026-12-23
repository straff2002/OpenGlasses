import XCTest
@testable import OpenGlasses

/// Plan OK P3: a tour's memory. What goes to the trip and what is kept for everything, what the
/// app says about it, and what happens when the trip is over or the tour is removed. Every trip
/// and fact here is invented.
@MainActor
final class TripMemoryTests: XCTestCase {

    private var dir: URL!
    private var store: SemanticMemoryStore!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private let tourId = "tour-1"

    override func setUp() {
        super.setUp()
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TripMemory_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = SemanticMemoryStore(directory: dir)
        suiteName = "TripMemoryTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        store = nil
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func startTrip() {
        store.activePersonaId = tourId
        store.isTripActive = true
        store.isTrip = { [tourId] in $0 == tourId }
    }

    private func reply(_ tags: String, to utterance: String?) -> String {
        store.parseAndExecuteCommands(in: "OK. " + tags, userUtterance: utterance)
    }

    private let tripLine = TripMemoryLines.kept([.trip])!
    private let everythingLine = TripMemoryLines.kept([.everything])!

    // MARK: - Where a fact goes

    func testATripFactGoesToTheTourAndTheReplySaysSo() {
        startTrip()
        XCTAssertEqual(reply("[REMEMBER: room = 412]", to: "Remember our room is 412"), "OK. " + tripLine)
        XCTAssertEqual(store.entries(namespace: tourId).map(\.value), ["412"])
        XCTAssertNil(store.memories["room"])
        XCTAssertEqual(store.entries(namespace: tourId).first?.origin, .toldMe)
    }

    func testAFactAboutTheWearerIsKeptForEverything() {
        startTrip()
        XCTAssertEqual(reply("[REMEMBER_GLOBAL: coffee = flat white]", to: "Remember I like a flat white"),
                       "OK. " + everythingLine)
        XCTAssertEqual(store.memories["coffee"], "flat white")
        XCTAssertTrue(store.entries(namespace: tourId).isEmpty)
    }

    func testAnAllergyIsKeptForEverythingEvenWhenTaggedForTheTrip() {
        startTrip()
        XCTAssertEqual(reply("[REMEMBER: allergy = allergic to penicillin]", to: "Remember I'm allergic to penicillin"),
                       "OK. " + everythingLine)
        XCTAssertEqual(store.memories["allergy"], "allergic to penicillin")
        store.forgetAll(namespace: tourId)
        XCTAssertEqual(store.recall("allergy"), "allergic to penicillin")
    }

    func testTheWearersOwnWordsDecideAndNothingIsSaidAboutIt() {
        startTrip()
        XCTAssertEqual(reply("[REMEMBER_GLOBAL: breakfast = no eggs]", to: "Remember for the trip: no eggs at breakfast"), "OK.")
        XCTAssertEqual(store.entries(namespace: tourId).map(\.keyName), ["breakfast"])
        XCTAssertEqual(reply("[REMEMBER: seat = aisle]", to: "Remember, not just for this trip, that I want the aisle"), "OK.")
        XCTAssertEqual(store.memories["seat"], "aisle")
    }

    func testOnlyWholePhrasesCountAsTheWearerSaying() {
        XCTAssertEqual(TripMemoryScope.said(in: "Remember this for our trip."), .trip)
        XCTAssertEqual(TripMemoryScope.said(in: "Always remember I hate olives"), .everything)
        XCTAssertNil(TripMemoryScope.said(in: "Remember the queue for the tourist office opens at 9"))
        XCTAssertNil(TripMemoryScope.said(in: "Remember our room is 412"))
        XCTAssertNil(TripMemoryScope.said(in: nil))
    }

    func testTwoFactsInTwoPlacesAreSaidOnce() {
        startTrip()
        let both = reply("[REMEMBER: room = 412] [REMEMBER_GLOBAL: coffee = flat white]",
                         to: "Remember our room is 412 and I like a flat white")
        XCTAssertEqual(both, "OK. " + TripMemoryLines.kept([.trip, .everything])!)
    }

    func testAnInferredFactIsKeptWithoutALine() {
        startTrip()
        XCTAssertEqual(reply("[REMEMBER: room = 412]", to: "We're in room 412, where's lunch?"), "OK.")
        XCTAssertEqual(store.entries(namespace: tourId).first?.origin, .inferred)
    }

    func testOutsideATripNothingChanges() {
        XCTAssertEqual(reply("[REMEMBER: room = 412]", to: "Remember our room is 412"), "OK.")
        XCTAssertEqual(store.memories["room"], "412")
        store.activePersonaId = "ordinary"
        XCTAssertEqual(reply("[REMEMBER: allergy = allergic to nuts]", to: "Remember I'm allergic to nuts"), "OK.")
        XCTAssertEqual(store.entries(namespace: "ordinary").map(\.keyName), ["allergy"], "an ordinary persona is as it was")
    }

    func testTheGateHoldsOnATrip() {
        startTrip()
        let refused = reply("[REMEMBER: card = 4111 1111 1111 1111]", to: "Remember my card for the trip, 4111 1111 1111 1111")
        XCTAssertEqual(refused, "OK. " + MemoryRefusalNotice.sentence(for: .identifier))
        XCTAssertTrue(store.allEntries().isEmpty)
    }

    func testAnAddOnsFactIsNotTheTrips() {
        startTrip()
        XCTAssertTrue(store.remember("addon.x.score", value: "3", origin: .fromAddOn("x")))
        XCTAssertEqual(store.memories["addon.x.score"], "3")
    }

    // MARK: - Corrections and forgetting

    func testACorrectionWrittenAsForgetThenRememberKeepsTheNewValue() {
        XCTAssertTrue(store.rememberGlobal("room", value: "412"))
        _ = reply("[FORGET: room] [REMEMBER: room = 415]", to: "Actually, our room is 415")
        XCTAssertEqual(store.recall("room"), "415")
    }

    func testCorrectingAFactKeptForEverythingStaysThere() {
        XCTAssertTrue(store.rememberGlobal("diet", value: "vegetarian"))
        startTrip()
        _ = reply("[REMEMBER: diet = vegan]", to: "Actually I'm vegan")
        XCTAssertEqual(store.memories["diet"], "vegan")
        _ = reply("[FORGET: diet] [REMEMBER: diet = eats fish]", to: "Actually I eat fish now")
        XCTAssertEqual(store.memories["diet"], "eats fish")
        XCTAssertTrue(store.entries(namespace: tourId).isEmpty)
    }

    func testMovingAFactToEverythingLeavesNoCopyWithTheTrip() {
        startTrip()
        _ = reply("[REMEMBER: pillow = firm]", to: "Remember I need a firm pillow")
        _ = reply("[REMEMBER_GLOBAL: pillow = firm]", to: "Remember that for everything")
        XCTAssertEqual(store.memories["pillow"], "firm")
        XCTAssertTrue(store.entries(namespace: tourId).isEmpty)
    }

    func testForgetOnATripReachesAFactKeptForEverything() {
        XCTAssertTrue(store.rememberGlobal("coffee", value: "flat white"))
        startTrip()
        _ = reply("[REMEMBER: room = 412]", to: "Remember our room is 412")
        _ = reply("[FORGET: coffee] [FORGET: room]", to: "Forget my coffee and the room")
        XCTAssertTrue(store.allEntries().isEmpty)
    }

    func testForgettingATripTakesItsFactsAndNothingElse() {
        XCTAssertTrue(store.rememberGlobal("coffee", value: "flat white"))
        startTrip()
        _ = reply("[REMEMBER: room = 412] [REMEMBER: parking = level 3, bay 40]", to: "Remember the room and the car")
        store.activePersonaId = "tour-2"
        _ = reply("[REMEMBER: room = 9]", to: "Remember our room is 9")
        XCTAssertEqual(store.forgetAll(namespace: tourId), 2)
        XCTAssertEqual(Set(store.allEntries().map(\.value)), ["flat white", "9"])
        XCTAssertEqual(store.forgetAll(namespace: "global"), 0, "the shared facts are never let go this way")
        // The next trip may have the same room.
        store.activePersonaId = tourId
        _ = reply("[REMEMBER: room = 412]", to: "We're in 412")
        XCTAssertEqual(store.entries(namespace: tourId).map(\.value), ["412"])
    }

    // MARK: - The gateway

    func testATripFactIsNeverSentToTheGateway() throws {
        startTrip()
        _ = reply("[REMEMBER: room = 412]", to: "Remember our room is 412")
        XCTAssertEqual(store.gatewayPushesOffered, 0)
        let id = try XCTUnwrap(store.entries(namespace: tourId).first?.id)
        store.activePersonaId = nil
        store.isTripActive = false
        XCTAssertTrue(store.correct(entryID: id, newValue: "415"))
        XCTAssertEqual(store.gatewayPushesOffered, 0, "nor when it is corrected at home")
        XCTAssertTrue(store.rememberGlobal("coffee", value: "flat white"))
        XCTAssertEqual(store.gatewayPushesOffered, 1)
    }

    // MARK: - The prompt

    func testATripWithNothingKeptStillTeachesTheTags() throws {
        XCTAssertNil(store.systemPromptContext())
        startTrip()
        let context = try XCTUnwrap(store.systemPromptContext())
        XCTAssertTrue(context.contains("TRIP MEMORY (kept for this trip only): nothing yet."))
        XCTAssertNil(store.renderedContext(enabled: false).text, "memory switched off says nothing")
    }

    func testTheTripsFactsAreHeadedAsTheTrips() throws {
        startTrip()
        _ = reply("[REMEMBER: room = 412]", to: "Remember our room is 412")
        let context = try XCTUnwrap(store.systemPromptContext())
        XCTAssertTrue(context.contains("TRIP MEMORY (kept for this trip only):\n- room: 412"))
        XCTAssertFalse(context.contains(tourId))
    }

    func testEveryPromptThatTeachesTheTagsTeachesTheTripsOnATrip() {
        for compact in [false, true] {
            XCTAssertTrue(LLMService.memoryPromptBlock("m", compact: compact, trip: true).contains("[REMEMBER_GLOBAL:"))
            XCTAssertFalse(LLMService.memoryPromptBlock("m", compact: compact).contains("[REMEMBER_GLOBAL:"))
        }
        XCTAssertEqual(store.reviewPrompt, SemanticMemoryStore.nudgePrompt)
        startTrip()
        XCTAssertTrue(store.reviewPrompt.contains("[REMEMBER_GLOBAL:"))
    }

    // MARK: - The end of the trip

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        return calendar
    }

    private func day(_ string: String, hour: Int = 9) -> Date {
        calendar.date(byAdding: .hour, value: hour, to: TourDay.date(from: string, timeZone: calendar.timeZone)!)!
    }

    private func plan(lastStop: String) -> TourPlan {
        TourPlan(stops: [TourStop(title: "Alfama", date: day("2027-05-12", hour: 0)),
                         TourStop(title: "Belém", date: day(lastStop, hour: 0))])
    }

    private func due(_ plan: TourPlan, _ now: String, facts: Int = 2, answer: TripMemoryEnd.Answer? = nil) -> Bool {
        TripMemoryEnd.isDue(plan: plan, factCount: facts, answer: answer, now: day(now), calendar: calendar)
    }

    func testTheNoticeIsDueTheDayAfterTheLastStop() {
        let trip = plan(lastStop: "2027-05-14")
        XCTAssertFalse(due(trip, "2027-05-14"))
        XCTAssertTrue(due(trip, "2027-05-15"))
        XCTAssertTrue(due(trip, "2027-07-01"), "and still, if the app wasn't opened that day")
        XCTAssertFalse(due(trip, "2027-05-15", facts: 0), "nothing was kept, so there is nothing to ask")
        XCTAssertFalse(due(TourPlan(stops: [TourStop(title: "Someday")]), "2027-05-15"), "no dates, no end")
    }

    func testTheFlightHomeIsStillTheTrip() {
        var trip = plan(lastStop: "2027-05-14")
        let home = TourBooking.Flight(carrierCode: "ZQ", number: "482", departureAirport: "LIS", arrivalAirport: "OPO",
                                      departure: BookingTime(year: 2027, month: 5, day: 15, hour: 22, minute: 0),
                                      arrival: BookingTime(year: 2027, month: 5, day: 16, hour: 6, minute: 0))
        trip.addBookings([TourBooking(details: .flight(home), origin: .typed)])
        XCTAssertEqual(TripMemoryEnd.lastDay(of: trip, calendar: calendar), "2027-05-16")
        XCTAssertFalse(due(trip, "2027-05-16"))
        XCTAssertTrue(due(trip, "2027-05-17"))
    }

    func testAskedOnceAndWaitingUntilAnswered() {
        let trip = plan(lastStop: "2027-05-14")
        let asked = TripMemoryEnd.Answer(lastDay: "2027-05-14", state: .asked)
        XCTAssertFalse(due(trip, "2027-05-20", answer: asked), "the notice is raised once")
        func waiting(_ answer: TripMemoryEnd.Answer?) -> Bool {
            TripMemoryEnd.isWaiting(plan: trip, factCount: 2, answer: answer, now: day("2027-05-20"), calendar: calendar)
        }
        XCTAssertTrue(waiting(asked), "put off, it waits on the tour's screen")
        XCTAssertFalse(waiting(.init(lastDay: "2027-05-14", state: .kept)))
        XCTAssertTrue(due(plan(lastStop: "2027-06-02"), "2027-06-03", answer: .init(lastDay: "2027-05-14", state: .kept)),
                      "a trip moved to later dates has a new end")
    }

    func testAnswersAreKeptByTourAndClearedWithIt() {
        let answer = TripMemoryEnd.Answer(lastDay: "2027-05-14", state: .kept)
        TripMemoryAnswers.save(answer, for: tourId, in: defaults)
        XCTAssertEqual(TripMemoryAnswers.answer(for: tourId, in: defaults), answer)
        XCTAssertNil(TripMemoryAnswers.answer(for: "tour-2", in: defaults))
        TripMemoryAnswers.save(nil, for: tourId, in: defaults)
        XCTAssertNil(TripMemoryAnswers.answer(for: tourId, in: defaults))
    }

    // MARK: - The Memory screen

    private func screen(trip: String? = nil) -> MemoryScreenModel {
        let services = MemoryFactServices(stores: MemoryFactStores(semantic: store),
                                          coordinator: SubjectErasureCoordinator(stores: .init()))
        let tour = Persona.makeTour(named: "Lisbon in spring", modelId: "m", id: tourId)
        let model = MemoryScreenModel(repository: services.repository, forgetter: services.forgetter,
                                      corrector: services.corrector, tripFilter: trip, personas: { [tour] })
        model.reload()
        return model
    }

    func testTheMemoryScreenListsATripsFactsUnderTheTour() {
        XCTAssertTrue(store.rememberGlobal("favourite tea", value: "earl grey"))
        startTrip()
        _ = reply("[REMEMBER: room = 412]", to: "Remember our room is 412")
        let model = screen()
        XCTAssertEqual(model.tripGroups.map(\.name), ["Lisbon in spring"])
        XCTAssertEqual(model.tripGroups.first?.facts.map(\.correctableValue), ["412"])
        XCTAssertEqual(model.sections.flatMap(\.facts).map(\.correctableValue), ["earl grey"], "and not twice")
        model.query = "412"
        XCTAssertFalse(model.showsNoResults)
    }

    func testTheTripsOwnListShowsOnlyThatTrip() {
        XCTAssertTrue(store.rememberGlobal("favourite tea", value: "earl grey"))
        startTrip()
        _ = reply("[REMEMBER: room = 412]", to: "Remember our room is 412")
        let model = screen(trip: tourId)
        XCTAssertTrue(model.sections.isEmpty)
        XCTAssertEqual(model.tripGroups.count, 1)
        model.showEverything()
        XCTAssertEqual(model.sections.count, 1)
    }
}
