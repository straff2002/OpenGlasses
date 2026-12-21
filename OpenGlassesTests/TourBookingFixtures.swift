import Foundation
@testable import OpenGlasses

/// Plan OK P0 — invented airports, airlines, places and bookings. Nothing here is a real person,
/// booking or email. The codes are only shapes; the names and cities are made up. The zones are
/// real IANA zones, chosen for what each test needs (a date line, a daylight-saving change).
enum TourBookingFixtures {

    static let airports = AirportTable([
        .init(code: "LWM", name: "Lowmere International", city: "Lowmere", country: "NZ", timeZoneId: "Pacific/Auckland"),
        .init(code: "KVR", name: "Kestrel Vale", city: "Kestrel Vale", country: "AU", timeZoneId: "Australia/Sydney"),
        .init(code: "HRB", name: "Harbourne Field", city: "Harbourne", country: "US", timeZoneId: "Pacific/Honolulu"),
        .init(code: "TMB", name: "Tamberlin Changwe", city: "Tamberlin", country: "SG", timeZoneId: "Asia/Singapore"),
        .init(code: "PEL", name: "Pellmouth Downs", city: "Pellmouth", country: "GB", timeZoneId: "Europe/London"),
        .init(code: "NZN", name: "Norzen Strip", city: "Norzen", country: "NZ", timeZoneId: nil),
    ])

    /// A code no table here has.
    static let unknownAirport = "QQZ"

    static func calendar(_ zone: String = "Pacific/Auckland") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    static func day(_ year: Int, _ month: Int, _ day: Int, in calendar: Calendar = calendar()) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    static func time(_ year: Int, _ month: Int, _ day: Int, _ hour: Int? = nil, _ minute: Int? = nil,
                     zone: String? = nil) -> BookingTime {
        BookingTime(year: year, month: month, day: day, hour: hour, minute: minute, timeZoneId: zone)
    }

    static func flight(_ designator: (String, String) = ("ZQ", "481"), from: String = "LWM", to: String = "KVR",
                       leaves: BookingTime, lands: BookingTime? = nil, id: String = "flight-1",
                       reference: String? = "QXT7RM") -> TourBooking {
        TourBooking(id: id, details: .flight(.init(carrierCode: designator.0, number: designator.1,
                                                   airlineName: "Zephyr Air", departureAirport: from,
                                                   arrivalAirport: to, departure: leaves, arrival: lands,
                                                   departureTerminal: "I", arrivalTerminal: nil, gate: "7",
                                                   seat: "14A", boardingGroup: "2")),
                    origin: .walletPass, documentId: "doc-pass", reference: reference)
    }

    static func stay(checkIn: BookingTime, id: String = "stay-1") -> TourBooking {
        TourBooking(id: id, details: .stay(.init(name: "The Gullhaven Inn", address: "4 Quay Row, Kestrel Vale",
                                                 checkIn: checkIn, checkOut: checkIn.addingDays(2))),
                    origin: .emailMarkup, documentId: "doc-email", reference: "GH4821")
    }

    /// Builds a `.pkpass` from a `pass.json` object, with the app's own stored-zip writer.
    static func pkpass(_ passJSON: [String: Any], extra: [(String, Data)] = []) -> Data {
        let json = try! JSONSerialization.data(withJSONObject: passJSON, options: [.sortedKeys])
        return StoredZipWriter.zip([(name: "pass.json", data: json)] + extra.map { (name: $0.0, data: $0.1) })
    }
}
