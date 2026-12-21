import XCTest
@testable import OpenGlasses

/// Plan OL P0: "Get ready for no signal", decided from plain values. On an invented trip.
final class TripReadinessTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }()

    /// A moment in June 2027, Rome time.
    private func june(_ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 6, day: day, hour: hour))!
    }

    private let place = TourPlace(latitude: 45.1, longitude: 9.2, radiusMeters: 200)

    /// Lowmere (Italian spoken) on 10 June, Ashby Vale on 11 with its own language, Corrin Bay on 20.
    private func trip() -> TourPlan {
        TourPlan(stops: [
            TourStop(id: "s1", title: "Lowmere old town", date: june(10), place: place),
            TourStop(id: "s2", title: "Ashby Vale", date: june(11), place: place, spokenLanguage: "de-DE"),
            TourStop(id: "s3", title: "Corrin Bay", date: june(20), place: place),
        ], spokenLanguage: "it-IT")
    }

    private func make(plan: TourPlan? = nil, languages: Set<String> = ["it-IT", "de-DE"],
                      model: TripOnDeviceModelState = .downloaded,
                      rates: [String: Date?] = ["CHF": nil],
                      forecasts: [String: Date] = [:], stay: Bool? = nil, documents: Int = 4,
                      cities: [String] = ["Lowmere"], now: Date? = nil) -> TripReadiness {
        TripReadiness.make(plan: plan ?? trip(), preparedLanguages: languages, onDeviceModel: model,
                           keptRates: rates, keptForecasts: forecasts, stayHasCoordinates: stay,
                           documentCount: documents, cityNames: cities, now: now ?? june(8), calendar: calendar)
    }

    /// Everything kept and prepared on 8 June.
    private func allReady() -> TripReadiness {
        make(rates: ["CHF": june(7)], forecasts: ["s1": june(8), "s2": june(8)], stay: true)
    }

    // MARK: - The whole checklist

    func testEveryRowIsPresentInOrder() {
        XCTAssertEqual(allReady().rows.map(\.kind), TripReadinessRow.Kind.allCases)
    }

    func testATripWithEverythingKeptIsReady() {
        let readiness = allReady()
        XCTAssertTrue(readiness.isReady)
        XCTAssertEqual(readiness.rows.map(\.state), [.ready, .ready, .ready, .ready, .ready, .ready])
    }

    func testOneRowNeedingActionMeansNotReady() {
        let readiness = make(rates: ["CHF": june(7)], forecasts: ["s1": june(8)], stay: true)
        XCTAssertFalse(readiness.isReady)
        XCTAssertEqual(readiness.row(.forecasts)?.detail, .stopsWithoutForecast(["s2"]))
    }

    func testRowsThatDoNotApplyNeverHoldItBack() {
        let bare = TourPlan(stops: [TourStop(id: "u", title: "Lowmere harbour", place: place)])
        let readiness = make(plan: bare, languages: [], model: .notUsed, rates: [:], documents: 0, cities: [])
        XCTAssertTrue(readiness.isReady)
        XCTAssertEqual(readiness.row(.languages)?.state, .notApplicable)
        XCTAssertEqual(readiness.row(.onDeviceModel)?.state, .notApplicable)
        XCTAssertEqual(readiness.row(.rates)?.state, .notApplicable)
        XCTAssertEqual(readiness.row(.forecasts)?.state, .notApplicable, "an undated stop is never due a forecast")
        XCTAssertEqual(readiness.row(.places)?.state, .ready)
        XCTAssertEqual(readiness.row(.documents)?.state, .notApplicable)
        XCTAssertNil(readiness.mapsLine)
    }

    // MARK: - Languages

    func testTheToursLanguagesComeFromTheTourAndEachStopOnce() {
        var plan = trip()
        plan.stops.append(TourStop(id: "s4", title: "Lowmere again", spokenLanguage: "it_IT"))
        XCTAssertEqual(TripReadiness.languages(of: plan), ["it-IT", "de-DE"])
    }

    func testALanguageNotPreparedIsNamed() {
        let readiness = make(languages: ["it_it"])
        XCTAssertEqual(readiness.row(.languages)?.state, .needsAction)
        XCTAssertEqual(readiness.row(.languages)?.detail, .languagesNotPrepared(["de-DE"]))
    }

    func testATourWithNoLanguageHasNoLanguageRowToFix() {
        let plan = TourPlan(stops: [TourStop(id: "s1", title: "Lowmere", date: june(10), place: place)])
        XCTAssertEqual(make(plan: plan, languages: []).row(.languages)?.state, .notApplicable)
    }

    // MARK: - The on-device model

    func testTheModelRowFollowsItsState() {
        XCTAssertEqual(make(model: .downloaded).row(.onDeviceModel)?.state, .ready)
        XCTAssertEqual(make(model: .notUsed).row(.onDeviceModel)?.state, .notApplicable)
        let missing = make(model: .notDownloaded(sizeBytes: 3_100_000_000)).row(.onDeviceModel)
        XCTAssertEqual(missing?.state, .needsAction)
        XCTAssertEqual(missing?.detail, .modelToDownload(sizeBytes: 3_100_000_000))
    }

    // MARK: - Rates

    func testARateIsFreshForThreeDays() {
        let now = june(8, hour: 9)
        let edge = calendar.date(byAdding: .day, value: -3, to: now)!
        let rates: [String: Date?] = ["CHF": edge, "GBP": edge.addingTimeInterval(-60), "SEK": nil, "NOK": june(8, hour: 8)]
        let row = make(rates: rates, now: now).row(.rates)
        XCTAssertEqual(row?.state, .needsAction)
        XCTAssertEqual(row?.detail, .currenciesWithoutFreshRate(["GBP", "SEK"]),
                       "a rate three days old to the minute is kept; older, or none, is missing")
        XCTAssertEqual(make(rates: ["CHF": june(6)], now: now).row(.rates)?.state, .ready)
    }

    func testNoTripCurrencyMeansNoRatesRow() {
        XCTAssertEqual(make(rates: [:]).row(.rates)?.state, .notApplicable)
    }

    // MARK: - Forecasts

    func testOnlyDatedStopsWithAPlaceInsideTheHorizonAreDue() {
        var plan = trip()
        plan.stops.append(TourStop(id: "past", title: "Arrival", date: june(7), place: place))
        plan.stops.append(TourStop(id: "noplace", title: "Somewhere near Lowmere", date: june(12)))
        plan.stops.append(TourStop(id: "edge", title: "Six days out", date: june(14, hour: 22), place: place))
        // 8 June: s1 (10th), s2 (11th) and the 14th are within six days; the 20th is not yet; the
        // 7th has passed; a stop with no place has nothing to forecast.
        let due = TripReadiness.stopsDueAForecast(plan: plan, now: june(8), calendar: calendar)
        XCTAssertEqual(due.map(\.id), ["s1", "s2", "edge"])
        XCTAssertEqual(make(plan: plan, forecasts: ["s1": june(8)]).row(.forecasts)?.detail,
                       .stopsWithoutForecast(["s2", "edge"]))
    }

    func testAForecastIsDueOnTheStopsOwnDay() {
        let due = TripReadiness.stopsDueAForecast(plan: trip(), now: june(10, hour: 23), calendar: calendar)
        XCTAssertEqual(due.map(\.id), ["s1", "s2"])
    }

    func testNoStopInTheHorizonMeansNoForecastRow() {
        XCTAssertEqual(make(now: june(1)).row(.forecasts)?.state, .notApplicable)
    }

    // MARK: - Places

    func testAStopWithoutAPlaceAndAStayWithoutCoordinatesAreNamed() {
        var plan = trip()
        plan.stops[1].place = nil
        let row = make(plan: plan, stay: false).row(.places)
        XCTAssertEqual(row?.state, .needsAction)
        XCTAssertEqual(row?.detail, .placesMissing(stopIds: ["s2"], stayLacksCoordinates: true))
    }

    func testAnUnknownStayIsNotAGap() {
        XCTAssertEqual(make(stay: nil).row(.places)?.state, .ready)
        XCTAssertEqual(make(stay: false).row(.places)?.detail,
                       .placesMissing(stopIds: [], stayLacksCoordinates: true))
    }

    // MARK: - Documents

    func testDocumentsAreReadyAndCounted() {
        let row = make(documents: 4).row(.documents)
        XCTAssertEqual(row?.state, .ready)
        XCTAssertEqual(row?.detail, .documentCount(4))
    }

    // MARK: - The Maps line

    func testTheMapsLineNamesThreeCitiesOnceAndCountsTheRest() {
        let line = TripReadiness.mapsLine(["Lowmere", "lowmere ", "Ashby Vale", "", "Corrin Bay", "Fenwick", "Holt Cross"])
        XCTAssertEqual(line, TripMapsLine(cities: ["Lowmere", "Ashby Vale", "Corrin Bay"], moreCount: 2))
        XCTAssertEqual(TripReadiness.mapsLine(["Lowmere"]), TripMapsLine(cities: ["Lowmere"], moreCount: 0))
        XCTAssertNil(TripReadiness.mapsLine([" ", ""]))
    }

    func testTheMapsLineNeverChangesWhetherTheTripIsReady() {
        let without = allReady()
        let withCities = make(rates: ["CHF": june(7)], forecasts: ["s1": june(8), "s2": june(8)], stay: true,
                        cities: ["Lowmere", "Ashby Vale", "Corrin Bay", "Fenwick"])
        XCTAssertEqual(without.isReady, withCities.isReady)
        XCTAssertEqual(without.rows, withCities.rows)
        XCTAssertEqual(withCities.mapsLine?.moreCount, 1)
    }
}
