import CoreLocation
import XCTest
@testable import OpenGlasses

/// Setup ending used to make iOS ask for the location with nothing asked for that needed it.
@MainActor
final class LocationAskTests: XCTestCase {

    func testAsksOnlyWhenNobodyHasBeenAskedAndThePhoneIsInFront() {
        XCTAssertTrue(LocationAsk.shouldAsk(status: .notDetermined, phoneInFront: true))
        XCTAssertFalse(LocationAsk.shouldAsk(status: .notDetermined, phoneInFront: false))
        for answered in [CLAuthorizationStatus.denied, .restricted, .authorizedWhenInUse, .authorizedAlways] {
            XCTAssertFalse(LocationAsk.shouldAsk(status: answered, phoneInFront: true))
        }
    }

    /// The question and the first position have to fit the router's 30 seconds, with time left for
    /// the forecast or the search itself.
    func testTheWaitsLeaveTheToolTimeToAnswer() {
        XCTAssertLessThanOrEqual(LocationAsk.answerLimit + LocationAsk.firstFixLimit, 20)
    }

    func testARequestUsesAPositionItAlreadyHas() async {
        let service = LocationService()
        service.accept(CLLocation(latitude: -41.28, longitude: 174.77))
        let fix = await service.fixForRequest()
        XCTAssertEqual(fix?.coordinate.latitude, -41.28)
    }

    // MARK: - Weather: a question asks, My Day never does

    private func weather(requested: @escaping @MainActor () -> Void) -> WeatherTool {
        WeatherTool(dependencies: .init(
            provider: NoForecast(), currentLocation: { nil },
            requestedLocation: { requested(); return nil },
            missingLocationLine: { _ in "answer iOS first" },
            geocode: { _ in nil }, placeName: { _ in nil }, units: { WeatherUnits.forLocale(.current) },
            now: Date.init, isAllowed: { true }, onAnswered: {}))
    }

    func testAWeatherQuestionMayAsk() async throws {
        var requests = 0
        let reply = try await weather { requests += 1 }.execute(args: [:])
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(reply, "answer iOS first")
    }

    func testMyDaysWeatherNeverAsks() async {
        var requests = 0
        _ = await weather { requests += 1 }.lookUp(args: [:])
        XCTAssertEqual(requests, 0)
    }

    func testMyDayNeedsALocationOnlyForWeatherOrTravelFromHere() {
        func sources(weather: Bool, travel: Bool) -> MyDaySourceSelection {
            .init(calendar: true, reminders: true, weather: weather, travel: travel, digest: true)
        }
        XCTAssertTrue(sources(weather: true, travel: false).readsLocation(travelOrigin: .home))
        XCTAssertTrue(sources(weather: false, travel: true).readsLocation(travelOrigin: .currentLocation))
        XCTAssertFalse(sources(weather: false, travel: true).readsLocation(travelOrigin: .home))
        XCTAssertFalse(sources(weather: false, travel: false).readsLocation(travelOrigin: .currentLocation))
    }

    // MARK: - Who may ask

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("OpenGlasses/Sources/\(path)"), encoding: .utf8)
    }

    func testLaunchAndTheEndOfSetupNeverAsk() throws {
        let app = try source("App/OpenGlassesApp.swift")
        XCTAssertTrue(app.contains("locationService.startTrackingIfAnswered()"))
        XCTAssertFalse(app.contains("locationService.startTracking()"))
    }

    /// Both are gathered by the app itself, on a timer or as a card is prepared.
    func testTravelTimesAndPreparedCardsOnlyRead() throws {
        for path in ["Services/MyDay/TravelTimeDaySource.swift", "App/PreparedCardLiveContext.swift"] {
            let text = try source(path)
            XCTAssertFalse(text.contains("fixForRequest"), path)
            XCTAssertFalse(text.contains("askIfNeeded"), path)
        }
    }
}

private struct NoForecast: WeatherProviding {
    func report(for location: CLLocation) async throws -> WeatherReport { throw WeatherFetchFailure.offline }
}
