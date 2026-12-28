import CoreLocation
import MapKit
import XCTest
@testable import OpenGlasses

/// How long it takes to get somewhere, with Maps and the location stubbed. Every place is invented.
@MainActor
final class TravelTimeToolTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var searched: [String] = []
    private var modes: [MKDirectionsTransportType] = []

    private func tool(home: String = "1 Example Road", work: String = "", fixAge: TimeInterval = 5,
                      found: Bool = true, seconds: TimeInterval? = 25 * 60) -> TravelTimeTool {
        let now = now
        return TravelTimeTool(seams: .init(
            currentLocation: {
                CLLocation(coordinate: .init(latitude: -36.85, longitude: 174.76), altitude: 0, horizontalAccuracy: 10,
                           verticalAccuracy: -1, timestamp: now.addingTimeInterval(-fixAge))
            },
            search: { [weak self] request in
                self?.searched.append(request.naturalLanguageQuery ?? "")
                guard found else { return [] }
                let item = MKMapItem(location: CLLocation(latitude: -36.9, longitude: 174.8), address: nil)
                item.name = "Example Library"
                return [item]
            },
            travelTime: { [weak self] request in
                self?.modes.append(request.transportType)
                guard let seconds else { throw URLError(.cannotFindHost) }
                return seconds
            },
            settings: {
                .init(mode: .driving, bufferMinutes: 10, origin: .currentLocation, homeAddress: home, workAddress: work)
            },
            now: { now },
            clock: { "T+\(Int($0.timeIntervalSince(now) / 60))" }))
    }

    private func run(_ tool: TravelTimeTool, _ args: [String: Any]) async throws -> String {
        try await tool.execute(args: args)
    }

    func testHomeIsTheWearersOwnAddressAndIsNotReadBack() async throws {
        let reply = try await run(tool(), ["destination": "Home"])
        XCTAssertEqual(reply, "Driving to home takes about 25 minutes, arriving around T+25 if they leave now.")
        XCTAssertEqual(searched, ["1 Example Road"])
        XCTAssertFalse(reply.contains("Example Road"))
    }

    func testAPlaceIsNamedAsMapsFoundItAndTheAskedModeWins() async throws {
        let reply = try await run(tool(seconds: 80 * 60), ["destination": "the library", "mode": "walking"])
        XCTAssertEqual(reply, "Walking to Example Library takes about 1 hour 20 minutes, arriving around T+80 if they leave now.")
        XCTAssertEqual(modes, [.walking])
    }

    func testNothingIsSearchedWithoutAnAddressOrANewLocation() async throws {
        let work = try await run(tool(), ["destination": "work"])
        XCTAssertTrue(work.contains("no work address"), work)
        let old = try await run(tool(fixAge: 3600), ["destination": "home"])
        XCTAssertTrue(old.contains("can't tell exactly where you are now"), old)
        let empty = try await run(tool(), [:])
        XCTAssertEqual(empty, "Where to?")
        XCTAssertEqual(searched, [])
    }

    func testAPlaceOrATimeMapsDoesNotHaveIsSaid() async throws {
        let unknown = try await run(tool(found: false), ["destination": "the library"])
        XCTAssertEqual(unknown, "Maps couldn't find the library, so there is no travel time.")
        let noTime = try await run(tool(seconds: nil), ["destination": "the library", "mode": "transit"])
        XCTAssertEqual(noTime, "Maps has no transit time to the library from here.")
    }

    func testDurationsReadAsPeopleSayThem() {
        XCTAssertEqual(TravelTimeTool.duration(10), "1 minute")
        XCTAssertEqual(TravelTimeTool.duration(59.6 * 60), "1 hour")
        XCTAssertEqual(TravelTimeTool.duration(61 * 60), "1 hour 1 minute")
        XCTAssertEqual(TravelTimeTool.duration(135 * 60), "2 hours 15 minutes")
    }
}
