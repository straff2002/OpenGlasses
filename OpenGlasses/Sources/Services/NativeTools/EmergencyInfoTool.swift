import Foundation
import CoreLocation

/// Provides emergency information based on the user's current location:
/// local emergency number, nearest hospital search hint, and current GPS coordinates.
final class EmergencyInfoTool: NativeTool, @unchecked Sendable {
    let name = "emergency_info"
    let description = "Get emergency information: local emergency phone number for your country, your exact GPS coordinates, and guidance on finding the nearest hospital."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [:] as [String: Any],
        "required": [] as [String]
    ]

    /// Everything live, so a test can say where they are and what the look-up answered.
    struct Seams {
        var currentLocation: () async -> CLLocation?
        var countryCode: (CLLocation) async -> String? = { await GeocodingHelper.countryCode(for: $0) }
        var phoneRegion: () -> String? = { Locale.current.region?.identifier }
    }

    private let seams: Seams

    init(seams: Seams) {
        self.seams = seams
    }

    convenience init(locationService: LocationService) {
        // The numbers are wanted now, so an unanswered question holds them up only briefly.
        self.init(seams: Seams(currentLocation: { await locationService.fixForRequest(answerLimit: 6) }))
    }

    // Emergency numbers by ISO country code. MapKit gives some territories a code of their own, so
    // those have rows too.
    private static let emergencyNumbers: [String: (police: String, ambulance: String, fire: String)] = [
        "US": ("911", "911", "911"),
        "CA": ("911", "911", "911"),
        "GB": ("999", "999", "999"),
        "AU": ("000", "000", "000"),
        "NZ": ("111", "111", "111"),
        "JP": ("110", "119", "119"),
        "KR": ("112", "119", "119"),
        "CN": ("110", "120", "119"),
        "TW": ("110", "119", "119"),
        "IN": ("112", "112", "112"),
        "DE": ("110", "112", "112"),
        "FR": ("17", "15", "18"),
        "IT": ("113", "118", "115"),
        "ES": ("112", "112", "112"),
        "PT": ("112", "112", "112"),
        "NL": ("112", "112", "112"),
        "BE": ("101", "112", "112"),
        "CH": ("117", "144", "118"),
        "AT": ("133", "144", "122"),
        "SE": ("112", "112", "112"),
        "NO": ("112", "113", "110"),
        "DK": ("112", "112", "112"),
        "FI": ("112", "112", "112"),
        "IE": ("999", "999", "999"),
        "MX": ("911", "911", "911"),
        "BR": ("190", "192", "193"),
        "AR": ("101", "107", "100"),
        "TH": ("191", "1669", "199"),
        "VN": ("113", "115", "114"),
        "SG": ("999", "995", "995"),
        "MY": ("999", "999", "999"),
        "ID": ("110", "118 or 119", "113"),
        "PH": ("911", "911", "911"),
        "IL": ("100", "101", "102"),
        "AE": ("999", "998", "997"),
        "SA": ("999", "997", "998"),
        "ZA": ("10111", "10177", "10177"),
        "EG": ("122", "123", "180"),
        "TR": ("112", "112", "112"),
        "GR": ("100", "166", "199"),
        "PL": ("997", "999", "998"),
        "CZ": ("158", "155", "150"),
        "HU": ("107", "104", "105"),
        "RO": ("112", "112", "112"),
        "RU": ("102", "103", "101"),
        // Territories
        "PR": ("911", "911", "911"),
        "VI": ("911", "911", "911"),
        "GU": ("911", "911", "911"),
        "MP": ("911", "911", "911"),
        "AS": ("911", "911", "911"),
        "HK": ("999", "999", "999"),
        "MO": ("999", "999", "999"),
        "JE": ("999", "999", "999"),
        "GG": ("999", "999", "999"),
        "IM": ("999", "999", "999"),
        "AX": ("112", "112", "112"),
        "SJ": ("112", "113", "110"),
    ]

    func execute(args: [String: Any]) async throws -> String {
        let location = await seams.currentLocation()

        var info: [String] = []

        // GPS coordinates
        if let loc = location {
            info.append(Self.coordinateLine(for: loc))
        } else {
            info.append("Location unavailable — enable location services for GPS coordinates")
        }

        // The look-up answers nothing under Medical Compliance's Local LLM Only, offline, or at sea.
        var country: String?
        if let loc = location { country = await seams.countryCode(loc) }
        info.append(Self.numbersLine(country: country, phoneRegion: seams.phoneRegion()))

        if MedicalSystemRequestGuard.allows(.addressLookup) {
            info.append("To find the nearest hospital, ask me to 'find nearby hospital' and I'll search for one")
        }

        return info.joined(separator: ". ") + "."
    }

    private static func numbersLine(_ numbers: (police: String, ambulance: String, fire: String), place: String) -> String {
        if numbers.police == numbers.ambulance && numbers.ambulance == numbers.fire {
            return "Emergency number (\(place)): \(numbers.police) (police, ambulance, and fire)"
        }
        return "Emergency numbers (\(place)): Police \(numbers.police), Ambulance \(numbers.ambulance), Fire \(numbers.fire)"
    }

    /// What to say when no number is known for where they are. 112 is not everywhere: in Australia
    /// it works from a mobile only, and a landline in China plays a recording. So it comes last, and
    /// never as a promise.
    static let lastResort = "call the local emergency number if you know it, or use Emergency SOS on your iPhone: "
        + "hold the side button and a volume button until the countdown ends. "
        + "112 works from a mobile phone in many countries, but not all"

    /// The numbers for the country they are in, or else for the phone's own region, saying so.
    /// A country that is known but not in the table never falls to the phone's region: that would be
    /// another country's number.
    static func numbersLine(country: String?, phoneRegion: String?) -> String {
        if let country {
            if let numbers = emergencyNumbers[country] { return numbersLine(numbers, place: country) }
            let name = Locale(identifier: "en").localizedString(forRegionCode: country) ?? country
            return "I don't have the emergency number for \(name), so \(lastResort)"
        }
        return phoneRegionLine(phoneRegion) ?? "I couldn't tell which country you are in, so \(lastResort)"
    }

    /// The phone's own region nearly always is the country they are in, and the line says which it
    /// used, because a wrong number here is worse than none. Nil for a region not in the table.
    static func phoneRegionLine(_ region: String?) -> String? {
        guard let region, let numbers = emergencyNumbers[region] else { return nil }
        return numbersLine(numbers, place: "from the phone's region, \(region)")
            + ". If you are in another country, \(lastResort)"
    }

    /// Read out to a dispatcher, so an old location's age comes before its numbers.
    static func coordinateLine(for location: CLLocation, now: Date = Date()) -> String {
        let coordinates = String(format: "%.6f, %.6f", location.coordinate.latitude, location.coordinate.longitude)
        guard !LocationFreshness.isFresh(location, within: LocationFreshness.here, now: now) else {
            return "Your GPS coordinates: \(coordinates)"
        }
        let age = LocationFreshness.agePhrase(LocationFreshness.age(of: location, now: now))
        return "Your last known GPS coordinates, from \(age): \(coordinates). You may have moved since; open Avenkin on your phone for where you are now"
    }
}
