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

    private let locationService: LocationService

    init(locationService: LocationService) {
        self.locationService = locationService
    }

    // Emergency numbers by ISO country code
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
        "IN": ("100", "102", "101"),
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
        "MY": ("999", "999", "994"),
        "ID": ("110", "118", "113"),
        "PH": ("117", "911", "911"),
        "IL": ("100", "101", "102"),
        "AE": ("999", "998", "997"),
        "SA": ("999", "997", "998"),
        "ZA": ("10111", "10177", "10177"),
        "EG": ("122", "123", "180"),
        "TR": ("155", "112", "110"),
        "GR": ("100", "166", "199"),
        "PL": ("997", "999", "998"),
        "CZ": ("158", "155", "150"),
        "HU": ("107", "104", "105"),
        "RO": ("112", "112", "112"),
        "RU": ("102", "103", "101"),
    ]

    func execute(args: [String: Any]) async throws -> String {
        // The numbers are wanted now, so an unanswered question holds them up only briefly.
        let location = await locationService.fixForRequest(answerLimit: 6)

        var info: [String] = []

        // GPS coordinates
        if let loc = location {
            info.append(Self.coordinateLine(for: loc))
        } else {
            info.append("Location unavailable — enable location services for GPS coordinates")
        }

        // Determine country and emergency numbers
        let mayLookUp = MedicalSystemRequestGuard.allows(.addressLookup)
        if !mayLookUp, let line = Self.phoneRegionLine(Locale.current.region?.identifier) {
            info.append(line)
        } else if let loc = location {
            let countryCode = await getCountryCode(for: loc)
            if let code = countryCode, let numbers = Self.emergencyNumbers[code] {
                info.append(Self.numbersLine(numbers, place: code))
            } else {
                info.append("Emergency: Try 112 (international emergency number used in most countries)")
            }
        } else {
            info.append("Emergency: 112 is the international emergency number in most countries. In the US/Canada: 911")
        }

        if mayLookUp {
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

    /// With address look-ups off (Medical Compliance, Local LLM Only) the country can't be read from
    /// where they are. The phone's own region nearly always is that country, and the line says which
    /// it used, because a wrong number here is worse than none. Nil for a region not in the table.
    static func phoneRegionLine(_ region: String?) -> String? {
        guard let region, let numbers = emergencyNumbers[region] else { return nil }
        return numbersLine(numbers, place: "from the phone's region, \(region)")
            + ". If you are in another country, try 112"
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

    private func getCountryCode(for location: CLLocation) async -> String? {
        await GeocodingHelper.countryCode(for: location)
    }
}
