import Foundation
import CoreLocation
import UIKit

/// The region-monitoring surface a geofence tool needs (BK P1). Abstracting it lets `GeofenceTool`
/// route through the app's single `CLLocationManager`/delegate (`LocationService`) in production,
/// and lets tests inject a fake so entering/exiting a region, the authorization state, and the
/// 20-region cap are all drivable headlessly (no `CLLocationManager` on GPU / no permission prompt).
@MainActor
protocol RegionMonitoring: AnyObject {
    var regionAuthorizationStatus: CLAuthorizationStatus { get }
    var monitoredRegionCount: Int { get }
    func regionMonitoringAvailable() -> Bool
    func requestAlwaysAuthorization()
    func startMonitoringRegion(_ region: CLCircularRegion)
    func stopMonitoringRegion(_ region: CLCircularRegion)
    /// Fired on a region enter (`didEnter == true`) / exit (`false`).
    var onRegionEvent: ((CLRegion, _ didEnter: Bool) -> Void)? { get set }
    /// Fired when authorization becomes `authorizedAlways` — the moment deferred geofences can arm.
    var onBecameAuthorizedAlways: (() -> Void)? { get set }
}

/// Provides the user's current location for LLM context
@MainActor
class LocationService: NSObject, ObservableObject {
    @Published var currentLocation: CLLocation?
    /// Human-readable place for the current location (reverse geocoded).
    @Published var geocodedPlace: String?
    @Published var locationError: String?
    @Published var isAuthorized: Bool = false

    private let locationManager = CLLocationManager()

    /// When iOS stopped sending locations, or nil while it is sending them. While it sends, a phone
    /// that hasn't moved 100 m hears nothing and its last location still holds; once it stops, that
    /// location starts to age.
    private(set) var deliveryStoppedAt: Date?
    private var isInBackground = false

    var authorizationStatus: CLAuthorizationStatus { locationManager.authorizationStatus }

    /// Region-monitoring event forwarders (BK P1). Set by `GeofenceTool.activate()`.
    var onRegionEvent: ((CLRegion, Bool) -> Void)?
    var onBecameAuthorizedAlways: (() -> Void)?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        locationManager.distanceFilter = 100  // Update every 100m
        isInBackground = UIApplication.shared.applicationState == .background
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appEnteredBackground),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appEntersForeground),
                           name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @objc private func appEnteredBackground() { noteEnteredBackground() }
    @objc private func appEntersForeground() { noteEntersForeground() }

    /// No background location mode: nothing arrives from here until the app is in front again.
    func noteEnteredBackground(now: Date = Date()) {
        isInBackground = true
        noteDeliveryStopped(now: now)
    }

    /// Asks for a new location at once. The old one keeps its age until one arrives.
    func noteEntersForeground() {
        isInBackground = false
        if isAuthorized { restartUpdates() }
    }

    private func noteDeliveryStopped(now: Date = Date()) {
        if deliveryStoppedAt == nil { deliveryStoppedAt = now }
    }

    /// Stopping first makes iOS send a location even if the phone hasn't moved.
    private func restartUpdates() {
        locationManager.stopUpdatingLocation()
        locationManager.startUpdatingLocation()
    }

    /// Takes a location iOS sent. An older one than we hold (iOS replays its cached one on a
    /// restart) is ignored; false then.
    @discardableResult
    func accept(_ location: CLLocation) -> Bool {
        if let currentLocation, location.timestamp < currentLocation.timestamp { return false }
        currentLocation = location
        if isInBackground {
            deliveryStoppedAt = location.timestamp
        } else if let stopped = deliveryStoppedAt, location.timestamp >= stopped {
            deliveryStoppedAt = nil
        }
        return true
    }

    /// The last location, stamped with the last moment it was known to hold: now while iOS is
    /// sending locations, else when it stopped.
    func lastKnownFix(now: Date = Date()) -> CLLocation? {
        guard let fix = currentLocation else { return nil }
        let heldUntil = max(fix.timestamp, deliveryStoppedAt ?? now)
        return CLLocation(coordinate: fix.coordinate, altitude: fix.altitude,
                          horizontalAccuracy: fix.horizontalAccuracy, verticalAccuracy: fix.verticalAccuracy,
                          course: fix.course, courseAccuracy: fix.courseAccuracy,
                          speed: fix.speed, speedAccuracy: fix.speedAccuracy, timestamp: heldUntil)
    }

    /// The last location if it is no older than `limit`, else nil: for a record that would
    /// otherwise claim the wearer was somewhere they had left.
    func recentFix(within limit: TimeInterval = LocationFreshness.here, now: Date = Date()) -> CLLocation? {
        lastKnownFix(now: now).flatMap { LocationFreshness.isFresh($0, within: limit, now: now) ? $0 : nil }
    }

    /// At launch and when setup ends: follow the location only if iOS has already been answered.
    func startTrackingIfAnswered() {
        if authorizationStatus != .notDetermined { startTracking() }
    }

    /// Asks for location if nobody has been asked and the app is in front, and waits for the answer.
    /// Only for something the wearer just asked for, opened or switched on. True when it asked.
    @discardableResult
    func askIfNeeded(givingUpAfter limit: TimeInterval = LocationAsk.answerLimit) async -> Bool {
        guard LocationAsk.shouldAsk(status: authorizationStatus, phoneInFront: PermissionMoment.phoneInFront) else { return false }
        _ = await requestAuthorization(givingUpAfter: limit)
        return true
    }

    /// `awaitFix` for something the wearer asked for, so it may be what brings iOS's question up.
    func fixForRequest(timeout: TimeInterval = 2, answerLimit: TimeInterval = LocationAsk.answerLimit) async -> CLLocation? {
        if let fix = recentFix() { return fix }
        let asked = await askIfNeeded(givingUpAfter: answerLimit)
        return await awaitFix(timeout: asked ? LocationAsk.firstFixLimit : timeout)
    }

    /// What to say when there is no location: that iOS has yet to be answered, when that is why.
    func missingLine(_ otherwise: String) -> String {
        authorizationStatus == .notDetermined ? LocationAsk.needsPermissionLine : otherwise
    }

    /// Request location permissions and start updates. This asks if nobody has been asked.
    func startTracking() {
        let status = locationManager.authorizationStatus
        switch status {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            isAuthorized = true
            locationManager.startUpdatingLocation()
        case .denied, .restricted:
            isAuthorized = false
            locationError = "Location access denied"
        @unknown default:
            break
        }
    }

    /// Setup's Location row, waiting for the wearer to answer iOS's question.
    private var authorizationWaiters: [UUID: CheckedContinuation<CLAuthorizationStatus, Never>] = [:]

    /// Ask for location and return the answer when iOS reports it, however long the wearer takes to
    /// read the question. It gives up after `limit` so nothing waits for ever; the status is
    /// `.notDetermined` then.
    func requestAuthorization(givingUpAfter limit: TimeInterval = 60) async -> CLAuthorizationStatus {
        startTracking()
        guard authorizationStatus == .notDetermined else { return authorizationStatus }
        let waiter = UUID()
        return await withCheckedContinuation { (continuation: CheckedContinuation<CLAuthorizationStatus, Never>) in
            authorizationWaiters[waiter] = continuation
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(limit))
                self.answerAuthorizationWaiter(waiter)
            }
        }
    }

    /// Removed before it is resumed, so the callback and the limit can't both answer one waiter.
    private func answerAuthorizationWaiter(_ waiter: UUID) {
        authorizationWaiters.removeValue(forKey: waiter)?.resume(returning: authorizationStatus)
    }

    /// Step-level guidance needs Best accuracy and a tight filter (Plan CA); all-day context
    /// does not. Guiding only — `endPrecisionGuidance` restores the coarse defaults so
    /// navigation doesn't turn the app into a battery drain.
    func beginPrecisionGuidance() {
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 3
        locationManager.activityType = .fitness
        locationManager.startUpdatingLocation()
    }

    func endPrecisionGuidance() {
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        locationManager.distanceFilter = 100
        locationManager.activityType = .other
    }

    /// One-shot fix await: re-kick updates (idempotent) and poll briefly for a location.
    /// Covers the two nil-fix realities: the first GPS fix after launch takes seconds, and
    /// when-in-use permission stops updates while the app is backgrounded — a turn that
    /// needs location shouldn't silently proceed without one when ~a second would get it.
    ///
    /// The best location there is, which may be old: with the phone locked nothing newer can come,
    /// so the last known one is returned at once. Read its age with `LocationFreshness`.
    func awaitFix(timeout: TimeInterval = 1.5) async -> CLLocation? {
        if let fix = recentFix() { return fix }
        let old = lastKnownFix()
        guard isAuthorized, old == nil || !isInBackground else { return old }
        if old == nil { locationManager.startUpdatingLocation() } else { restartUpdates() }
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(150))
            if let fix = recentFix() { return fix }
        }
        return lastKnownFix()
    }

    /// `awaitFix` + the human-readable context string (nil if no fix arrives in time).
    func awaitLocationContext(timeout: TimeInterval = 1.5) async -> String? {
        if currentLocation == nil || recentFix() != nil, let context = locationContext { return context }
        guard await awaitFix(timeout: timeout) != nil else { return nil }
        return locationContext
    }

    /// Returns a human-readable location string for LLM context. An old location says how old.
    var locationContext: String? {
        guard let place = placeLabel else { return nil }
        guard let fix = lastKnownFix(), !LocationFreshness.isFresh(fix, within: LocationFreshness.area) else { return place }
        return "\(place) (last known, \(LocationFreshness.agePhrase(LocationFreshness.age(of: fix))); the wearer may have moved since)"
    }

    /// The place to write into a note or a memory, or nil when the location is too old to say.
    var recentPlaceLabel: String? {
        if currentLocation != nil, recentFix(within: LocationFreshness.area) == nil { return nil }
        return placeLabel
    }

    private var placeLabel: String? {
        if let geocodedPlace { return geocodedPlace }
        guard let location = currentLocation else { return nil }
        return String(format: "%.4f, %.4f", location.coordinate.latitude, location.coordinate.longitude)
    }

    /// Reverse geocode the current location to a human-readable place. A small on-device model
    /// can't map raw coordinates to a city, so the USER LOCATION prompt line needs a place name;
    /// coordinates remain the fallback while geocoding is pending or offline.
    private func reverseGeocode(_ location: CLLocation) {
        // No look-up is allowed, so a name from before would stay while the wearer moves on.
        guard MedicalSystemRequestGuard.allows(.addressLookup) else {
            geocodedPlace = nil
            return
        }
        Task { @MainActor [weak self] in
            guard let place = await GeocodingHelper.reverseGeocode(location) else { return }
            self?.geocodedPlace = place.cityState ?? place.fullAddress
            PrivacyLog.location(.placeResolved)
        }
    }
}

// MARK: - RegionMonitoring (BK P1)

extension LocationService: RegionMonitoring {
    var regionAuthorizationStatus: CLAuthorizationStatus { locationManager.authorizationStatus }
    var monitoredRegionCount: Int { locationManager.monitoredRegions.count }
    func regionMonitoringAvailable() -> Bool {
        CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
    }
    func requestAlwaysAuthorization() { locationManager.requestAlwaysAuthorization() }
    func startMonitoringRegion(_ region: CLCircularRegion) { locationManager.startMonitoring(for: region) }
    func stopMonitoringRegion(_ region: CLCircularRegion) { locationManager.stopMonitoring(for: region) }
}

// MARK: - CLLocationManagerDelegate

extension LocationService: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            if self.accept(location) { self.reverseGeocode(location) }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let status = manager.authorizationStatus
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                self.isAuthorized = true
                manager.startUpdatingLocation()
                PrivacyLog.location(.authorized)
                // BK P1: geofences deferred while permission was pending can arm now.
                if status == .authorizedAlways { self.onBecameAuthorizedAlways?() }
            case .denied, .restricted:
                self.isAuthorized = false
                self.noteDeliveryStopped()
                self.locationError = "Location access denied"
                PrivacyLog.location(.denied)
            default:
                break
            }
            if status != .notDetermined {
                for waiter in Array(self.authorizationWaiters.keys) { self.answerAuthorizationWaiter(waiter) }
            }
        }
    }

    /// iOS pauses updates by itself when the phone seems parked.
    nonisolated func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
        Task { @MainActor in self.noteDeliveryStopped() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            PrivacyLog.location(.updateFailed, error: SafeErrorSummary(error))
            self.locationError = error.localizedDescription
        }
    }

    // MARK: Region monitoring (BK P1) — the callbacks that were missing, so a geofence can fire.

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        Task { @MainActor in self.onRegionEvent?(region, true) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        Task { @MainActor in self.onRegionEvent?(region, false) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        Task { @MainActor in
            PrivacyLog.location(.regionMonitoringFailed, error: SafeErrorSummary(error))
            self.locationError = "Region monitoring failed: \(error.localizedDescription)"
        }
    }
}
