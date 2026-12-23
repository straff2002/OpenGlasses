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
        case .other: return String(localized: "Other transport")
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

    /// The line under a booking's title: who it is for when that was typed, when it starts, and the
    /// stop that day.
    static func detail(_ booking: TourBooking, stopTitle: String?) -> String {
        let when = [booking.traveller, time(booking.startsAt)].compactMap { $0 }.joined(separator: " · ")
        guard let stopTitle else { return String(localized: "\(when) · on no stop's day") }
        return "\(when) · \(stopTitle)"
    }

    /// The title with who it is for before it, "Mum: ZQ 481 · LWM → KVR".
    static func named(_ booking: TourBooking) -> String { forTraveller(booking.traveller, title(booking)) }

    static func forTraveller(_ traveller: String?, _ words: String) -> String {
        traveller.map { "\($0): \(words)" } ?? words
    }

    /// What is different in `new`, for the review of an update: "ZQ 481 now lands Tue 12 May, 16:50."
    /// A changed time is said; anything else is said as changed details.
    static func change(from old: TourBooking, to new: TourBooking, locale: Locale = .current) -> String {
        let what = new.flight?.designator ?? title(new)
        var sentences: [String] = []
        if new.kind == old.kind {
            if TourFile.BookingClock(new.startsAt) != TourFile.BookingClock(old.startsAt) {
                let when = time(new.startsAt, locale: locale)
                switch new.details {
                case .flight, .groundTransport: sentences.append(String(localized: "\(what) now leaves \(when).", comment: "A flight or train, then a day and time."))
                case .stay: sentences.append(String(localized: "Check-in at \(what) is now \(when).", comment: "A hotel, then a day and time."))
                case .ticket: sentences.append(String(localized: "\(what) is now \(when).", comment: "An event, then a day and time."))
                }
            }
            if let end = new.endsAt, old.endsAt.map({ TourFile.BookingClock($0) }) != TourFile.BookingClock(end) {
                let when = time(end, locale: locale)
                switch new.details {
                case .flight: sentences.append(String(localized: "\(what) now lands \(when).", comment: "A flight, then a day and time."))
                case .stay: sentences.append(String(localized: "Check-out from \(what) is now \(when).", comment: "A hotel, then a day and time."))
                case .groundTransport, .ticket: sentences.append(String(localized: "\(what) now arrives \(when).", comment: "A train, then a day and time."))
                }
            }
        }
        return sentences.isEmpty ? String(localized: "The details of \(what) are different.", comment: "A flight, hotel, train or event whose details changed.")
            : sentences.joined(separator: " ")
    }

    // MARK: - Prompt (English, like the rest of the prompt)

    /// "flight ZQ 481, 09:00 from LWM (terminal I), lands 10:40 local, for "Mum"". No reference, no seat.
    static func promptPhrase(_ booking: TourBooking) -> String {
        tripPhrase(booking) + forWhom(booking)
    }

    /// ", for "Mum"", or nothing when nobody is named.
    static func forWhom(_ booking: TourBooking) -> String {
        booking.traveller.map { ", for \"\(quotedFree($0))\"" } ?? ""
    }

    private static func tripPhrase(_ booking: TourBooking) -> String {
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
    static func quotedFree(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "'")
    }
}
