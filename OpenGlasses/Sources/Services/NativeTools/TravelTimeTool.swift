import CoreLocation
import Foundation
import MapKit

/// "How long until I'm home?" and the arrival time for "text Sam I'm on my way": how long it takes to
/// get somewhere from here, by Apple Maps, without starting directions.
///
/// "Home" and "work" are the addresses in My Day's settings. The answer names the place Maps found, so
/// a wrong match is heard before it is put in a message.
struct TravelTimeTool: NativeTool {
    let name = "travel_time"
    /// Plan LT §2: the destination is model-written and goes to Apple Maps.
    var egressProfile: NativeEgressProfile? { .travelTime }
    let description = "How long it takes to get from where the user is now to a place, and the time they would arrive, without starting directions. For 'how long until I'm home?', 'when will I get there?', and before drafting a message that says when the user will arrive."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "destination": ["type": "string",
                            "description": "An address or place name, or exactly 'home' or 'work' for the user's own"],
            "mode": ["type": "string", "enum": ["driving", "walking", "transit"],
                     "description": "How they are travelling. Omit to use their usual way"],
        ],
        "required": ["destination"],
    ]

    /// Everything live, so a test runs the tool without Maps or a location.
    struct Seams {
        var currentLocation: () async -> CLLocation?
        /// What to say without one, given the usual line.
        var missingLine: (String) async -> String = { $0 }
        var search: (MKLocalSearch.Request) async throws -> [MKMapItem] = { request in
            try await MKLocalSearch(request: request).start().mapItems
        }
        /// An estimate rather than a route: Maps gives one for public transport too.
        var travelTime: (MKDirections.Request) async throws -> TimeInterval = { request in
            try await MKDirections(request: request).calculateETA().expectedTravelTime
        }
        var settings: () -> MyDayTravelSettings = { .current }
        var now: () -> Date = Date.init
        var clock: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }
    }

    let seams: Seams

    init(seams: Seams) {
        self.seams = seams
    }

    init(locationService: LocationService) {
        self.init(seams: Seams(currentLocation: { [weak locationService] in
            await locationService?.fixForRequest()
        }, missingLine: { [weak locationService] usual in
            await locationService?.missingLine(usual) ?? usual
        }))
    }

    func execute(args: [String: Any]) async throws -> String {
        let asked = (args["destination"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { return "Where to?" }
        let settings = seams.settings()
        let query: String
        switch asked.lowercased() {
        case "home":
            guard let address = Self.address(settings.homeAddress) else { return Self.noAddress("home") }
            query = address
        case "work":
            guard let address = Self.address(settings.workAddress) else { return Self.noAddress("work") }
            query = address
        default:
            query = asked
        }

        guard let here = await seams.currentLocation() else {
            return await seams.missingLine("I don't have your current location. Make sure location services are enabled.")
        }
        // An arrival time from where they were a while ago is wrong, and it may go in a message.
        if let refusal = LocationFreshness.refusalForHere(here, now: seams.now()) { return refusal }

        let mode = (args["mode"] as? String).flatMap { MyDayTransportMode(rawValue: $0.lowercased()) } ?? settings.mode
        let search = MKLocalSearch.Request()
        search.naturalLanguageQuery = query
        search.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 50_000, longitudinalMeters: 50_000)
        guard let place = try? await seams.search(search).first else {
            return "Maps couldn't find \(asked), so there is no travel time."
        }

        let trip = MKDirections.Request()
        trip.source = MKMapItem(location: here, address: nil)
        trip.destination = place
        trip.transportType = mode.mapKitType
        guard let seconds = try? await seams.travelTime(trip), seconds.isFinite, seconds >= 0 else {
            return "Maps has no \(Self.englishName(mode).lowercased()) time to \(asked) from here."
        }
        let arrival = seams.clock(seams.now().addingTimeInterval(seconds))
        return "\(Self.englishName(mode)) to \(Self.placeName(asked: asked, place: place)) takes about "
            + "\(Self.duration(seconds)), arriving around \(arrival) if they leave now."
    }

    // MARK: - Words (pure)

    /// The reply is English for the model to relay; `displayName` is the translated settings label.
    static func englishName(_ mode: MyDayTransportMode) -> String {
        switch mode {
        case .walking: "Walking"
        case .driving: "Driving"
        case .transit: "Transit"
        }
    }

    static func address(_ stored: String) -> String? {
        let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func noAddress(_ which: String) -> String {
        "There is no \(which) address in Avenkin yet. Ask for the address, or say it can be added in My Day settings."
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        func counted(_ number: Int, _ unit: String) -> String { "\(number) \(unit)\(number == 1 ? "" : "s")" }
        guard minutes >= 60 else { return counted(minutes, "minute") }
        let rest = minutes % 60
        return counted(minutes / 60, "hour") + (rest == 0 ? "" : " \(counted(rest, "minute"))")
    }

    private static func placeName(asked: String, place: MKMapItem) -> String {
        // Their own address is not read back: the words may be heard by others or sent to someone.
        if ["home", "work"].contains(asked.lowercased()) { return asked.lowercased() }
        let address = GeocodingHelper.locationAndAddress(from: place).address
        guard let name = place.name, !name.isEmpty else { return address ?? asked }
        guard let address, !address.localizedCaseInsensitiveContains(name) else { return name }
        return "\(name), \(address),"
    }
}
