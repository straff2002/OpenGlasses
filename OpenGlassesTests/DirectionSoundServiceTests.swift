import CoreLocation
import XCTest
@testable import OpenGlasses

/// When the direction sound plays during a walk.
@MainActor
final class DirectionSoundServiceTests: XCTestCase {

    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    private var played: [DirectionSound] = []
    private var on = true
    private var quiet = true

    private func makeService() -> DirectionSoundService {
        let service = DirectionSoundService()
        service.now = { [unowned self] in self.time }
        service.isOn = { [unowned self] in self.on }
        service.canPlay = { [unowned self] in self.quiet }
        service.play = { [unowned self] in self.played.append($0) }
        return service
    }

    /// Walking east along a street that runs north: the route is on the left.
    private func walk(_ service: DirectionSoundService) {
        let from = RoutePoint(lat: 51.5, lon: -0.1), to = RoutePoint(lat: 51.501, lon: -0.1)
        service.update(CLLocation(coordinate: .init(latitude: 51.5001, longitude: -0.1), altitude: 0,
                                  horizontalAccuracy: 5, verticalAccuracy: 5, course: 90, courseAccuracy: 10,
                                  speed: 1.3, speedAccuracy: 0.2, timestamp: time),
                       step: RouteStep(instruction: "Turn left", maneuver: .turnLeft, streetName: nil,
                                       maneuverPoint: to, inboundLeg: [from, to], inboundDistance: 111))
    }

    func testItPlaysThenKeepsItsPace() {
        let service = makeService()
        walk(service)
        service.tick()
        service.tick()
        XCTAssertEqual(played, [.left])
        time += 3
        service.tick()
        XCTAssertEqual(played, [.left, .left])
        service.stop()
    }

    func testItStopsWhenTheWearerStops() {
        let service = makeService()
        walk(service)
        time += 10
        service.tick()
        XCTAssertEqual(played, [])
        service.stop()
    }

    func testItWaitsForTheAppToBeQuiet() {
        let service = makeService()
        walk(service)
        quiet = false
        service.tick()
        XCTAssertEqual(played, [])
        quiet = true
        service.tick()
        XCTAssertEqual(played, [.left], "and has not spent its turn while waiting")
        service.stop()
    }

    func testOffPlaysNothingAndStoppingForgetsTheRoute() {
        let service = makeService()
        on = false
        walk(service)
        service.tick()
        on = true
        service.stop()
        service.tick()
        XCTAssertEqual(played, [])
    }

    func testItIsOffUntilTurnedOn() {
        let saved = UserDefaults.standard.object(forKey: "navigationDirectionSounds")
        defer { UserDefaults.standard.set(saved, forKey: "navigationDirectionSounds") }
        UserDefaults.standard.removeObject(forKey: "navigationDirectionSounds")
        XCTAssertFalse(Config.navigationDirectionSounds)
    }
}
