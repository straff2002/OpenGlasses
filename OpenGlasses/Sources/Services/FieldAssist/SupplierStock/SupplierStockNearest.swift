import Foundation
import CoreLocation

// Plan NS §5, the owner's change of 2026-12-03 — answers ordered by distance from the technician.
// Each branch's address (from the profile) is placed once with Apple's geocoder and kept by its
// text; at question time the phone's own location, if it has a recent one, orders the branches that
// have the part, nearest first, across every supplier read. The location is read on the phone and
// never sent anywhere or logged. Pure, so the ordering and the words run headless with fixed
// coordinates.

/// One branch's figure for the part asked about, from one supplier's list.
struct SupplierBranchCandidate: Equatable, Sendable {
    let supplierName: String
    let branch: String
    let figure: SupplierStockSnapshot.Figure
    /// Whether it is the company's own branch of this supplier.
    let isDefault: Bool
    /// Where the list came from: live, or the saved copy with its time.
    let source: SupplierStockAnswer.Source
    /// Metres in a straight line from the technician, when both places are known.
    let distance: CLLocationDistance?
    /// The branch's city, when the partner gave one; never its region.
    var city: String? = nil
}

enum SupplierStockNearest {
    /// A location older than this is not used: the answer falls back to the company's branch first.
    static let locationMaxAge: TimeInterval = 600
    /// The most in-stock branches named; the rest are counted.
    static let shownLimit = 3

    /// The technician's location if it is recent enough to order by, else nil.
    static func usable(_ location: CLLocation?, now: Date) -> CLLocation? {
        guard let location, location.horizontalAccuracy >= 0,
              now.timeIntervalSince(location.timestamp) <= locationMaxAge else { return nil }
        return location
    }

    /// The branches to name: those with some, nearest first; then those with no known distance, the
    /// company's own first, in the order given. At most `shownLimit`, and how many more there are. A
    /// branch with none is never named here, however near.
    static func order(_ candidates: [SupplierBranchCandidate]) -> (shown: [SupplierBranchCandidate], more: Int) {
        let stocked = candidates.enumerated().filter { $0.element.figure.hasSome }
        let sorted = stocked.sorted { a, b in
            switch (a.element.distance, b.element.distance) {
            case let (x?, y?): return x != y ? x < y : a.offset < b.offset
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil):
                if a.element.isDefault != b.element.isDefault { return a.element.isDefault }
                return a.offset < b.offset
            }
        }.map(\.element)
        return (Array(sorted.prefix(shownLimit)), max(0, sorted.count - shownLimit))
    }

    /// Whether ordering by distance says anything: some branch with the part has a known distance.
    static func ordersByDistance(_ candidates: [SupplierBranchCandidate]) -> Bool {
        candidates.contains { $0.figure.hasSome && $0.distance != nil }
    }

    /// A straight-line distance in the phone's measurement system, rounded so it never sounds more
    /// exact than it is: "less than 1 km", "about 5 km", "about 25 km", "140 km" (miles where miles
    /// are used). Never a driving distance or time.
    static func distanceWords(_ metres: CLLocationDistance, locale: Locale = .current) -> String {
        let miles = locale.measurementSystem == .us || locale.measurementSystem == .uk
        let unit: UnitLength = miles ? .miles : .kilometers
        let value = Measurement(value: metres, unit: UnitLength.meters).converted(to: unit).value
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitOptions = .providedUnit
        formatter.unitStyle = .medium
        formatter.numberFormatter.maximumFractionDigits = 0
        func say(_ rounded: Double) -> String { formatter.string(from: Measurement(value: rounded, unit: unit)) }
        if value < 1 { return "less than " + say(1) }
        if value < 10 { return "about " + say(value.rounded()) }
        if value < 100 { return "about " + say((value / 5).rounded() * 5) }
        return say((value / 10).rounded() * 10)
    }

    /// "QMX90-12, Condenser fan motor, nearest in stock: Northside Supply's Eastgate branch, about 5 km
    /// away, shows 6; … and 2 more. Straight-line distances. That's their list, not a hold."
    static func sentence(partLabel: String, _ candidates: [SupplierBranchCandidate], now: Date,
                         calendar: Calendar = .current, locale: Locale = .current) -> String {
        let (shown, more) = order(candidates)
        let each = shown.map { candidate -> String in
            let answer = SupplierStockAnswer(supplierName: candidate.supplierName, defaultBranch: nil, source: candidate.source,
                                             now: now, calendar: calendar)
            let away = candidate.distance.map { ", \(distanceWords($0, locale: locale)) away," } ?? ""
            let live = candidate.source == .live
            let figure: String
            switch candidate.figure {
            case .count(let n): figure = "\(live ? "shows" : "showed") \(n)"
            default: figure = "\(live ? "shows" : "showed") it in stock"
            }
            let when = candidate.source == .live ? "" : " " + answer.asOf()
            let city = candidate.city.map { " in \($0)" } ?? ""
            return "\(answer.whose) \(candidate.branch) branch\(city)\(away) \(figure)\(when)"
        }
        var line = "\(partLabel), nearest in stock: " + each.joined(separator: "; ")
        if more > 0 { line += "; and \(more) more" }
        return line + ". Straight-line distances. " + SupplierStockAnswer.notAHold
    }
}

/// Places a branch's address. Apple's geocoder in the app; fixed coordinates in tests.
protocol SupplierBranchGeocoding: Sendable {
    func coordinate(of address: String) async -> CLLocationCoordinate2D?
}

/// Apple's geocoder (MapKit's `MKGeocodingRequest`, through `GeocodingHelper`). Only the branch's
/// address, as the partner gave it, is sent; nothing about the technician.
struct AppleSupplierBranchGeocoder: SupplierBranchGeocoding {
    func coordinate(of address: String) async -> CLLocationCoordinate2D? {
        guard MedicalEgressGuard.allows(.supplierSheetLink) else { return nil }
        return await GeocodingHelper.geocodeAddress(address)?.coordinate
    }
}
