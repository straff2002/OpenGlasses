import Foundation

/// How a booking is written on the screen and in the prompt (Plan OK P1). Pure.
///
/// A time is the booking's own: the clock of the place it happens, never the phone's. One whose
/// zone is not known says so rather than borrowing the phone's. A booking reference and a seat are
/// on the booking's own screen and never in the prompt line (decision 6).
enum BookingWording {

    // MARK: - Screen

    static func symbol(for booking: TourBooking) -> String {
        switch booking.details {
        case .flight: return "airplane"
        case .stay: return "bed.double"
        case .ticket: return "ticket"
        case .groundTransport(let transport):
            switch transport.mode {
            case .train: return "tram"
            case .bus: return "bus"
            case .ferry: return "ferry"
            case .carHire: return "car"
            case .other: return "figure.walk"
            }
        }
    }

    static func kindName(_ booking: TourBooking) -> String {
        switch booking.details {
        case .flight: return String(localized: "Flight")
        case .stay: return String(localized: "Stay")
        case .ticket: return String(localized: "Ticket")
        case .groundTransport(let transport): return modeName(transport.mode)
        }
    }

    static func modeName(_ mode: TourBooking.GroundTransport.Mode) -> String {
        switch mode {
        case .train: return String(localized: "Train")
        case .bus: return String(localized: "Bus")
        case .ferry: return String(localized: "Ferry")
        case .carHire: return String(localized: "Car hire")
        case .other: return String(localized: "Transport")
        }
    }

    /// "ZQ 481 · LWM → KVR", the stay's name, "Train IC 12 · Lowmere → Kestrel Vale", the ticket's title.
    static func title(_ booking: TourBooking) -> String {
        switch booking.details {
        case .flight(let flight):
            return "\(flight.designator) · \(flight.departureAirport) → \(flight.arrivalAirport)"
        case .stay(let stay):
            return stay.name
        case .ticket(let ticket):
            return ticket.title
        case .groundTransport(let transport):
            let head = [modeName(transport.mode), transport.service ?? transport.operatorName].compactMap { $0 }.joined(separator: " ")
            guard let from = transport.from, let to = transport.to else { return head }
            return "\(head) · \(from) → \(to)"
        }
    }

    /// A booking's local day and time as the wearer reads it: "Tue 12 May, 23:30".
    static func time(_ time: BookingTime, locale: Locale = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let date = calendar.date(from: DateComponents(year: time.year, month: time.month, day: time.day,
                                                             hour: time.hour ?? 0, minute: time.minute ?? 0)) else {
            return time.dayString
        }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.abbreviated).day().month(.abbreviated)
        if time.hour != nil { style = style.hour().minute() }
        return date.formatted(style)
    }

    /// Where the time is on: "Lowmere time" for an airport the table knows, "local time" otherwise.
    static func clock(_ time: BookingTime, airport code: String?, airports: AirportTable = .bundled) -> String {
        if let code, let airport = airports.airport(code), airport.timeZoneId != nil, time.timeZoneId != nil {
            return String(localized: "\(airport.city) time")
        }
        return time.timeZone == nil ? String(localized: "local time, zone not known") : String(localized: "local time")
    }

    /// The line under a booking's title: when it starts, and the stop that day.
    static func detail(_ booking: TourBooking, stopTitle: String?) -> String {
        let when = time(booking.startsAt)
        guard let stopTitle else { return String(localized: "\(when) · on no stop's day") }
        return "\(when) · \(stopTitle)"
    }

    // MARK: - Prompt (English, like the rest of the prompt)

    /// "flight ZQ 481, 09:00 from LWM (terminal I), lands 10:40 local". No reference, no seat.
    static func promptPhrase(_ booking: TourBooking) -> String {
        switch booking.details {
        case .flight(let flight):
            var phrase = "flight \(flight.designator)"
            if let leaves = clockTime(flight.departure) { phrase += ", \(leaves)" }
            phrase += " from \(flight.departureAirport)"
            if let terminal = flight.departureTerminal { phrase += " (terminal \(quotedFree(terminal)))" }
            phrase += " to \(flight.arrivalAirport)"
            if let arrival = flight.arrival, let lands = clockTime(arrival) {
                phrase += arrival.dayString == flight.departure.dayString
                    ? ", lands \(lands) local" : ", lands \(lands) local on \(arrival.dayString)"
            }
            return phrase
        case .stay(let stay):
            var phrase = "stay at \"\(quotedFree(stay.name))\""
            if let checkIn = clockTime(stay.checkIn) { phrase += ", check-in \(checkIn)" }
            if let checkOut = stay.checkOut { phrase += ", check-out \(checkOut.dayString)" }
            return phrase
        case .groundTransport(let transport):
            var phrase = promptMode(transport.mode)
            if let service = transport.service { phrase += " \"\(quotedFree(service))\"" }
            if let from = transport.from { phrase += " from \"\(quotedFree(from))\"" }
            if let to = transport.to { phrase += " to \"\(quotedFree(to))\"" }
            if let leaves = clockTime(transport.departure) { phrase += ", \(leaves)" }
            return phrase
        case .ticket(let ticket):
            var phrase = "ticket \"\(quotedFree(ticket.title))\""
            if let place = ticket.place { phrase += " at \"\(quotedFree(place))\"" }
            if let at = clockTime(ticket.time) { phrase += ", \(at)" }
            return phrase
        }
    }

    private static func promptMode(_ mode: TourBooking.GroundTransport.Mode) -> String {
        switch mode {
        case .train: return "train"
        case .bus: return "bus"
        case .ferry: return "ferry"
        case .carHire: return "car hire"
        case .other: return "transport"
        }
    }

    /// "09:00", or nil without a time of day.
    static func clockTime(_ time: BookingTime) -> String? {
        guard let hour = time.hour else { return nil }
        return String(format: "%02d:%02d", hour, time.minute ?? 0)
    }

    /// Imported text inside the prompt's quotes cannot close them.
    private static func quotedFree(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "'")
    }
}
