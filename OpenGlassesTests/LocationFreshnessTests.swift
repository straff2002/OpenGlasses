import XCTest
import CoreLocation
@testable import OpenGlasses

/// A location goes old once the phone is locked: how the service ages it, and what each answer
/// built on an old one says. No CLLocationManager fix or geocoding is exercised.
@MainActor
final class LocationFreshnessTests: XCTestCase {

    private func fix(ago: TimeInterval = 0, from now: Date = Date(), lat: Double = -36.8485) -> CLLocation {
        CLLocation(coordinate: .init(latitude: lat, longitude: 174.7633), altitude: 0,
                   horizontalAccuracy: 10, verticalAccuracy: -1, timestamp: now.addingTimeInterval(-ago))
    }

    /// A service whose last location came in, then the phone was locked `ago` seconds back.
    private func pocketed(_ ago: TimeInterval) -> LocationService {
        let service = LocationService()
        service.accept(fix(ago: ago + 5))
        service.noteEnteredBackground(now: Date().addingTimeInterval(-ago))
        return service
    }

    // MARK: Ageing

    func testAStillPhoneInFrontKeepsItsLocationFresh() {
        // iOS sends nothing until the phone moves 100 m, so an old timestamp is not an old place.
        let now = Date()
        let service = LocationService()
        service.accept(fix(ago: 3 * 3600, from: now))
        XCTAssertEqual(service.lastKnownFix(now: now)?.timestamp, now)
        XCTAssertNotNil(service.recentFix(now: now))
    }

    func testALocationAgesFromTheMomentThePhoneIsLocked() throws {
        let locked = Date()
        let service = LocationService()
        service.accept(fix(ago: 3 * 3600, from: locked))
        service.noteEnteredBackground(now: locked)
        let later = locked.addingTimeInterval(1800)
        let held = try XCTUnwrap(service.lastKnownFix(now: later))
        XCTAssertEqual(LocationFreshness.age(of: held, now: later), 1800, accuracy: 0.01)
        XCTAssertNil(service.recentFix(now: later))
        XCTAssertNotNil(service.recentFix(now: locked.addingTimeInterval(60)))
    }

    func testOpeningTheAppDoesNotFreshenALocationUntilANewOneArrives() {
        let service = pocketed(1800)
        service.noteEntersForeground()
        XCTAssertNil(service.recentFix(), "the old place is still only the old place")
        XCTAssertFalse(service.accept(fix(ago: 7200)), "iOS replaying an older cached one is ignored")
        XCTAssertNil(service.recentFix())
        XCTAssertTrue(service.accept(fix(lat: -41.28)))
        XCTAssertEqual(service.recentFix()?.coordinate.latitude, -41.28)
        XCTAssertNil(service.deliveryStoppedAt)
    }

    func testALocationThatDoesArriveWhileLockedIsUsedAndAgesFromThen() {
        let service = pocketed(1800)
        service.accept(fix(ago: 300, lat: -41.28))
        XCTAssertNil(service.recentFix(), "five minutes old is too old for here")
        XCTAssertEqual(service.recentFix(within: LocationFreshness.area)?.coordinate.latitude, -41.28)
    }

    func testAwaitFixWithThePhoneLockedReturnsTheOldLocationAtOnce() async throws {
        let service = pocketed(2400)
        service.isAuthorized = true
        let start = ContinuousClock.now
        let old = await service.awaitFix(timeout: 2)
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(500), "nothing newer can come")
        XCTAssertEqual(LocationFreshness.age(of: try XCTUnwrap(old)), 2400, accuracy: 5)
    }

    // MARK: Words

    func testAgePhrases() {
        XCTAssertEqual(LocationFreshness.agePhrase(200), "a few minutes ago")
        XCTAssertEqual(LocationFreshness.agePhrase(44 * 60), "about 40 minutes ago")
        XCTAssertEqual(LocationFreshness.agePhrase(70 * 60), "about an hour ago")
        XCTAssertEqual(LocationFreshness.agePhrase(90 * 60), "about 2 hours ago")
        XCTAssertEqual(LocationFreshness.agePhrase(5 * 3600), "about 5 hours ago")
        XCTAssertEqual(LocationFreshness.agePhrase(30 * 3600), "more than a day ago")
    }

    func testThePromptLineSaysAnOldLocationIsOld() {
        let service = pocketed(45 * 60)
        service.geocodedPlace = "Auckland, New Zealand"
        XCTAssertEqual(service.locationContext,
                       "Auckland, New Zealand (last known, about 40 minutes ago; the wearer may have moved since)")
        XCTAssertNil(service.recentPlaceLabel, "a note is not filed under a place the wearer may have left")
    }

    func testThePromptLineIsUnchangedWhileTheLocationIsRecent() {
        let service = pocketed(60)
        service.geocodedPlace = "Auckland, New Zealand"
        XCTAssertEqual(service.locationContext, "Auckland, New Zealand")
        XCTAssertEqual(service.recentPlaceLabel, "Auckland, New Zealand")
    }

    // MARK: Tools

    func testEmergencyNeverCallsOldCoordinatesYourCoordinates() {
        let now = Date()
        let old = EmergencyInfoTool.coordinateLine(for: fix(ago: 45 * 60, from: now), now: now)
        XCTAssertFalse(old.contains("Your GPS coordinates"), old)
        XCTAssertTrue(old.contains("last known GPS coordinates, from about 40 minutes ago: -36.848500, 174.763300"), old)
        XCTAssertEqual(EmergencyInfoTool.coordinateLine(for: fix(ago: 10, from: now), now: now),
                       "Your GPS coordinates: -36.848500, 174.763300")
    }

    func testAnOldLocationIsNotSavedAsThisSpot() async throws {
        let label = "freshness-test-\(UUID().uuidString)"
        let reply = try await SaveLocationTool(locationService: pocketed(45 * 60)).execute(args: ["label": label])
        XCTAssertTrue(reply.contains("haven't saved"), reply)
        XCTAssertTrue(reply.contains("Open Avenkin on your phone"), reply)
    }

    func testWeatherSaysWhenItIsForAnOldLocation() async throws {
        let old = fix(ago: 45 * 60, from: WeatherFixtures.now)
        let here = try await WeatherTool.testing(fix: old).execute(args: [:])
        XCTAssertTrue(here.hasPrefix("This is for your last known location, from about 40 minutes ago."), here)
        let recent = try await WeatherTool.testing(fix: fix(ago: 60, from: WeatherFixtures.now)).execute(args: [:])
        XCTAssertFalse(recent.contains("last known"), recent)
        let named = try await WeatherTool.testing(fix: old, geocoded: ["Paris": fix(ago: 9999, from: WeatherFixtures.now)])
            .execute(args: ["location": "Paris"])
        XCTAssertFalse(named.contains("last known"), "a named place has no age: \(named)")
    }
}
