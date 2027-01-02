import Combine
import CoreLocation
import Foundation
import MapKit

/// Plan CA — the live edge of walking navigation: resolves a spoken destination
/// (`MKLocalSearch`), requests a walking route (`MKDirections`), feeds `LocationService`
/// fixes through the pure `RouteProgressTracker`, renders the active maneuver on the HUD, and
/// speaks cues with urgency scaling. Walking only; no map tiles on the HUD (text card + arrow
/// glyph — the in-lens surface is a token DSL); offline routing is out of scope (MapKit needs
/// network). Real-walk GPS quality, reroute tuning, and backgrounded guidance are
/// device-pending.
@MainActor
final class WalkingRouteService: ObservableObject {

    enum NavState: Equatable {
        case idle
        case resolving(String)
        case guiding(destination: String)
        case arrived(destination: String)
    }

    @Published private(set) var state: NavState = .idle
    @Published private(set) var currentHUDLine: String?

    /// Wired by AppState.
    weak var locationService: LocationService?
    weak var glassesDisplay: GlassesDisplayService?
    var speak: ((String, TextToSpeechService.SpeechUrgency) -> Void)?
    var powerPosture: () -> PowerPosture = { PowerPolicyService.shared.posture }

    /// The three live edges, as seams so a headless test can prove which ones a start touches
    /// (Plan GH). Production leaves them at their defaults.
    var originFix: (() async -> CLLocation?)?
    var localSearch: (MKLocalSearch.Request) async throws -> [MKMapItem] = { request in
        try MedicalSystemRequestGuard.check(.placeSearch)
        return try await MKLocalSearch(request: request).start().mapItems
    }
    var directions: ((CLLocationCoordinate2D, MKMapItem) async throws -> MKRoute)?

    /// Which way the route goes, as a sound (Plan PB). Off until the wearer turns it on.
    let directionSounds = DirectionSoundService()

    private var tracker: RouteProgressTracker?
    private var cuePolicy = NavigationCuePolicy()
    private var destinationItem: MKMapItem?
    private var destinationName = ""
    private var lastRenderedBand: Int = -1
    private var fixSubscription: AnyCancellable?
    private var rerouting = false

    /// Metric unless the units override (or locale) says otherwise.
    var usesMetric: Bool {
        switch Config.navigationUnits {
        case .metric: return true
        case .imperial: return false
        case .auto: return Locale.current.measurementSystem == .metric
        }
    }

    // MARK: - Entry

    /// Resolve `query` near the user and start guiding to the top candidate. Returns the
    /// spoken confirmation (the tool's reply), or throws with a speakable message.
    @discardableResult
    func start(destination query: String) async throws -> String {
        try MedicalSystemRequestGuard.check(.placeSearch)
        stop(announce: false)
        state = .resolving(query)

        let fix: CLLocation?
        do { fix = try await currentOrigin() } catch {
            state = .idle
            throw error
        }
        guard let origin = fix else {
            state = .idle
            throw NavigationError.noLocation
        }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: origin.coordinate,
                                            latitudinalMeters: 5_000, longitudinalMeters: 5_000)
        let items: [MKMapItem]
        do {
            items = try await localSearch(request)
        } catch {
            state = .idle
            throw error
        }
        // Open decision resolved for hands-free flow: confirm-top-candidate (no pick list).
        guard let top = items.first else {
            state = .idle
            throw NavigationError.noMatch(query)
        }

        let name = top.name ?? query
        let route: MKRoute
        do {
            route = try await walkingRoute(from: origin.coordinate, to: top)
        } catch {
            state = .idle
            throw error
        }
        beginGuiding(route: route, origin: origin.coordinate, destination: top, name: name)

        Config.addRecentDestination(name)
        let distance = DistanceFormatter.spoken(DistanceFormatter.banded(route.distance), metric: usesMetric)
        let eta = Self.etaPhrase(seconds: route.expectedTravelTime)
        return "Starting walking directions to \(name) — \(distance), about \(eta)."
    }

    /// Walk to a known coordinate — a parked car, a saved spot (Plan GH). Skips `MKLocalSearch`
    /// entirely: the destination is already a point, and searching for its label would find some
    /// other place of the same name. Not added to the recent destinations — "My car" is not a
    /// place to go back to next week.
    @discardableResult
    func start(to coordinate: CLLocationCoordinate2D, label: String) async throws -> String {
        try MedicalSystemRequestGuard.check(.directions)
        stop(announce: false)
        state = .resolving(label)

        let fix: CLLocation?
        do { fix = try await currentOrigin() } catch {
            state = .idle
            throw error
        }
        guard let origin = fix else {
            state = .idle
            throw NavigationError.noLocation
        }
        let destination = MKMapItem(
            location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude),
            address: nil)
        destination.name = label

        let route: MKRoute
        do {
            route = try await walkingRoute(from: origin.coordinate, to: destination)
        } catch {
            state = .idle
            throw error
        }
        beginGuiding(route: route, origin: origin.coordinate, destination: destination, name: label)

        let distance = DistanceFormatter.spoken(DistanceFormatter.banded(route.distance), metric: usesMetric)
        let eta = Self.etaPhrase(seconds: route.expectedTravelTime)
        return "Starting walking directions to \(label) — \(distance), about \(eta)."
    }

    private func currentOrigin() async throws -> CLLocation? {
        if let originFix { return await originFix() }
        let fix = await locationService?.fixForRequest(timeout: 3)
        // Directions from where the wearer was earlier would start with a wrong turn.
        if let fix, let refusal = LocationFreshness.refusalForHere(fix) { throw NavigationError.oldLocation(refusal) }
        return fix
    }

    func stop(announce: Bool) {
        fixSubscription = nil
        directionSounds.stop()
        tracker = nil
        destinationItem = nil
        if state != .idle {
            locationService?.endPrecisionGuidance()
            glassesDisplay?.clear()
        }
        currentHUDLine = nil
        lastRenderedBand = -1
        state = .idle
        if announce { speak?("Navigation stopped.", .low) }
    }

    /// "How far to go?" — the tool's status reply.
    func statusSummary() -> String {
        guard case .guiding(let destination) = state, let tracker else {
            return "Navigation isn't running."
        }
        guard let remaining = tracker.remainingDistance else {
            return "Walking to \(destination) — waiting for a GPS fix."
        }
        let distance = DistanceFormatter.spoken(DistanceFormatter.banded(remaining), metric: usesMetric)
        return "\(distance) to \(destination)."
    }

    // MARK: - Routing

    private func walkingRoute(from origin: CLLocationCoordinate2D, to item: MKMapItem) async throws -> MKRoute {
        // Asked here as well as at the start: a reroute comes straight to this.
        try MedicalSystemRequestGuard.check(.directions)
        if let directions { return try await directions(origin, item) }
        let request = MKDirections.Request()
        // A coordinate-only origin: no address to attach, which is all `MKDirections` reads.
        request.source = MKMapItem(
            location: CLLocation(latitude: origin.latitude, longitude: origin.longitude),
            address: nil)
        request.destination = item
        request.transportType = .walking
        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first else { throw NavigationError.noRoute }
        return route
    }

    private func beginGuiding(route: MKRoute, origin: CLLocationCoordinate2D,
                              destination: MKMapItem, name: String) {
        let steps = Self.buildSteps(route: route, origin: origin)
        tracker = RouteProgressTracker(steps: steps)
        cuePolicy = NavigationCuePolicy()
        destinationItem = destination
        destinationName = name
        lastRenderedBand = -1
        state = .guiding(destination: name)

        locationService?.beginPrecisionGuidance()
        fixSubscription = locationService?.$currentLocation
            .compactMap { $0 }
            .sink { [weak self] location in
                self?.handleFix(location)
            }
    }

    /// Map `MKRoute` into the pure model. MapKit's step instruction applies at the *start* of
    /// that step's polyline, so our step's maneuver point is its polyline head and the inbound
    /// leg is the previous step's polyline. A missing final arrive step is synthesized.
    nonisolated static func buildSteps(route: MKRoute, origin: CLLocationCoordinate2D) -> [RouteStep] {
        let mkSteps = route.steps.filter { !$0.instructions.isEmpty || $0 === route.steps.first }
        var steps: [RouteStep] = []
        var previousLeg: [RoutePoint] = [RoutePoint(lat: origin.latitude, lon: origin.longitude)]
        var previousDistance: Double = 0

        for (index, mkStep) in mkSteps.enumerated() {
            let coords = polylinePoints(mkStep.polyline)
            let maneuverPoint = coords.first ?? previousLeg.last!
            let instruction = mkStep.instructions.isEmpty ? "Head out" : mkStep.instructions
            let maneuver: Maneuver = index == 0 ? .depart : Maneuver.parse(instruction: instruction)
            steps.append(RouteStep(
                instruction: instruction,
                maneuver: maneuver,
                streetName: Self.streetName(from: instruction),
                maneuverPoint: maneuverPoint,
                inboundLeg: previousLeg.count > 1 ? previousLeg : [maneuverPoint],
                inboundDistance: previousDistance))
            previousLeg = coords.isEmpty ? [maneuverPoint] : coords
            previousDistance = mkStep.distance
        }

        if steps.last?.maneuver != .arrive {
            let destination = previousLeg.last ?? RoutePoint(lat: origin.latitude, lon: origin.longitude)
            steps.append(RouteStep(
                instruction: "Arrive at your destination",
                maneuver: .arrive, streetName: nil,
                maneuverPoint: destination,
                inboundLeg: previousLeg, inboundDistance: previousDistance))
        }
        return steps
    }

    nonisolated private static func polylinePoints(_ polyline: MKPolyline) -> [RoutePoint] {
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid,
                                              count: polyline.pointCount)
        polyline.getCoordinates(&coords, range: NSRange(location: 0, length: polyline.pointCount))
        return coords.map { RoutePoint(lat: $0.latitude, lon: $0.longitude) }
    }

    /// "Turn left onto King Street" → "King Street". Conservative: nil when no marker.
    nonisolated static func streetName(from instruction: String) -> String? {
        for marker in [" onto ", " on to ", " on "] {
            if let range = instruction.range(of: marker) {
                let street = String(instruction[range.upperBound...])
                    .trimmingCharacters(in: CharacterSet(charactersIn: " .,"))
                return street.isEmpty ? nil : street
            }
        }
        return nil
    }

    nonisolated static func etaPhrase(seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "\(minutes) minute\(minutes == 1 ? "" : "s")" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) hour\(hours == 1 ? "" : "s")" : "\(hours) h \(rest) min"
    }

    // MARK: - Guidance loop

    private func handleFix(_ location: CLLocation) {
        guard case .guiding = state, tracker != nil else { return }
        let event = tracker!.accept(lat: location.coordinate.latitude,
                                    lon: location.coordinate.longitude,
                                    accuracy: max(5, location.horizontalAccuracy),
                                    now: Date())
        if event != .arrived, let step = tracker?.activeStep { directionSounds.update(location, step: step) }
        switch event {
        case .arrived:
            directionSounds.stop()
            glassesDisplay?.showNavigation("⚑ \(destinationName)", icon: .success)
            if Config.navigationVoiceCues { speak?("You've arrived at \(destinationName).", .high) }
            state = .arrived(destination: destinationName)
            locationService?.endPrecisionGuidance()
            fixSubscription = nil
            return
        case .offRoute:
            reroute()
            return
        case .advancedTo, .none:
            renderActiveStep()
        }
    }

    private func renderActiveStep() {
        guard let tracker, let step = tracker.activeStep,
              let distance = tracker.distanceToManeuver else { return }
        let band = DistanceFormatter.banded(distance)

        // Power reserve (Plan BV): no continuous countdown — the HUD updates only when a cue
        // fires; turns are still spoken.
        let cue = cuePolicy.cue(stepIndex: tracker.activeStepIndex, bandedMeters: band)
        let reserveMode = powerPosture() == .reserve

        if band != lastRenderedBand, !reserveMode || cue != nil {
            lastRenderedBand = band
            let line = ManeuverPhraser.hudLine(maneuver: step.maneuver, streetName: step.streetName,
                                               bandedMeters: band, metric: usesMetric)
            currentHUDLine = line
            // Plan LC §6: the turn arrow above the line, drawn only for a lens that shows pictures
            // now; a maneuver with no direction (a roundabout, the arrival) keeps the line alone.
            let arrow = glassesDisplay?.wantsGuidancePictures == true
                ? HUDTurnArrow.picture(for: step.maneuver) : nil
            glassesDisplay?.showNavigation(line, arrow: arrow)
        }

        if let cue, Config.navigationVoiceCues {
            let phrase = ManeuverPhraser.spoken(maneuver: step.maneuver, streetName: step.streetName,
                                                bandedMeters: band, metric: usesMetric)
            // An imminent turn speaks over anything; an approach cue is routine.
            speak?(phrase, cue == .imminent ? .high : .medium)
        }
    }

    private func reroute() {
        guard !rerouting, let destination = destinationItem,
              let origin = locationService?.currentLocation else { return }
        rerouting = true
        if Config.navigationVoiceCues { speak?("Rerouting.", .medium) }
        Task { [weak self] in
            guard let self else { return }
            defer { self.rerouting = false }
            do {
                let route = try await self.walkingRoute(from: origin.coordinate, to: destination)
                guard case .guiding = self.state else { return }
                self.beginGuiding(route: route, origin: origin.coordinate,
                                  destination: destination, name: self.destinationName)
            } catch {
                PrivacyLog.location(.rerouteFailed, error: SafeErrorSummary(error))
                self.speak?("I couldn't find a new route.", .medium)
            }
        }
    }
}

enum NavigationError: LocalizedError, Equatable {
    case noLocation
    /// The phone is locked and the last location is too old to start from; carries the sentence.
    case oldLocation(String)
    case noMatch(String)
    case noRoute

    var errorDescription: String? {
        switch self {
        case .noLocation:
            return String(localized: "I couldn't get your location — check location permissions.")
        case .oldLocation(let reason):
            return reason
        case .noMatch(let query):
            return String(localized: "I couldn't find \(query) nearby.", comment: "The value is a place the person asked for.")
        case .noRoute:
            return String(localized: "No walking route found.")
        }
    }
}

// MARK: - Config

enum NavigationUnits: String, CaseIterable {
    case auto, metric, imperial

    var displayName: String {
        switch self {
        case .auto: return String(localized: "Automatic")
        case .metric: return String(localized: "Metric")
        case .imperial: return String(localized: "Imperial")
        }
    }
}

extension Config {
    static var navigationUnits: NavigationUnits {
        get {
            UserDefaults.standard.string(forKey: "navigationUnits")
                .flatMap(NavigationUnits.init(rawValue:)) ?? .auto
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "navigationUnits") }
    }

    static var navigationVoiceCues: Bool {
        get { UserDefaults.standard.object(forKey: "navigationVoiceCues") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "navigationVoiceCues") }
    }

    /// Sounds that show which way the route goes (Plan PB).
    static var navigationDirectionSounds: Bool {
        get { UserDefaults.standard.bool(forKey: "navigationDirectionSounds") }
        set { UserDefaults.standard.set(newValue, forKey: "navigationDirectionSounds") }
    }

    /// Most-recent-first, deduplicated, capped — backs the HUD launcher's Navigate branch.
    static var recentDestinations: [String] {
        get { UserDefaults.standard.stringArray(forKey: "recentDestinations") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "recentDestinations") }
    }

    static func addRecentDestination(_ name: String) {
        var recents = recentDestinations.filter { $0.caseInsensitiveCompare(name) != .orderedSame }
        recents.insert(name, at: 0)
        recentDestinations = Array(recents.prefix(5))
    }
}
