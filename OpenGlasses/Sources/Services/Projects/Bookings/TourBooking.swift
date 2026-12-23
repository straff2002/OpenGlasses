import Foundation

/// One booking on a tour (Plan OK P0): a flight, a stay, ground transport or a ticket, read from a
/// Wallet pass, the reservation markup in a booking email or the text of a confirmation, or typed in.
///
/// Every text in it was read from something the person added, and is kept as that field's text and
/// nothing else (§ Imported text is data): on one line, without characters that draw nothing, and
/// no longer than its field allows. A booking reference stays with its booking and is said only when
/// the person asks about that booking (decision 6). Names of the people travelling are not kept: who it
/// is for is a label the person types.
struct TourBooking: Codable, Equatable, Identifiable {
    var id: String
    var details: Details
    /// Where it was read from.
    var origin: Origin
    /// The tour document it was read from, so "show me the booking" opens it. Nil for one typed in,
    /// or read from a pass or an email not kept as a document.
    var documentId: String?
    /// The booking reference, confirmation number or record locator.
    var reference: String?
    /// The event the person added to their calendar from it (Plan OK P2), so a change to the booking
    /// changes the event. Nil until Add to Calendar is pressed.
    var calendarEventId: String?
    /// Who it is for, as the person typed it: "Mum", "Kids" (Plan OK P5). Never read from a booking.
    var traveller: String?

    init(id: String = UUID().uuidString, details: Details, origin: Origin, documentId: String? = nil,
         reference: String? = nil, calendarEventId: String? = nil, traveller: String? = nil) {
        self.id = id
        self.details = details
        self.origin = origin
        self.documentId = documentId
        self.reference = reference
        self.calendarEventId = calendarEventId
        self.traveller = traveller
    }

    enum Origin: String, Codable, Equatable {
        case walletPass
        case emailMarkup
        case text
        /// Pointed at by the person's AI model in a document's text (Plan OK P4).
        case model
        case typed
        /// Came with a tour somebody sent (Plan OK P5).
        case received
    }

    enum Kind: String, Equatable {
        case flight
        case stay
        case groundTransport
        case ticket
    }

    enum Details: Codable, Equatable {
        case flight(Flight)
        case stay(Stay)
        case groundTransport(GroundTransport)
        case ticket(Ticket)
    }

    var kind: Kind {
        switch details {
        case .flight: return .flight
        case .stay: return .stay
        case .groundTransport: return .groundTransport
        case .ticket: return .ticket
        }
    }

    var flight: Flight? { if case .flight(let flight) = details { return flight } else { return nil } }
    var stay: Stay? { if case .stay(let stay) = details { return stay } else { return nil } }
    var groundTransport: GroundTransport? {
        if case .groundTransport(let transport) = details { return transport } else { return nil }
    }
    var ticket: Ticket? { if case .ticket(let ticket) = details { return ticket } else { return nil } }

    /// When it starts where it starts: a flight's departure, a stay's check-in, a train's departure,
    /// a ticket's time. The stop it belongs to is the one on this local day (`BookingPlacement`).
    var startsAt: BookingTime {
        switch details {
        case .flight(let flight): return flight.departure
        case .stay(let stay): return stay.checkIn
        case .groundTransport(let transport): return transport.departure
        case .ticket(let ticket): return ticket.time
        }
    }

    /// When it ends where it ends: a landing, a check-out, an arrival. Nil for a ticket, or when the
    /// booking doesn't say.
    var endsAt: BookingTime? {
        switch details {
        case .flight(let flight): return flight.arrival
        case .stay(let stay): return stay.checkOut
        case .groundTransport(let transport): return transport.arrival
        case .ticket: return nil
        }
    }

    // MARK: - Kinds

    struct Flight: Codable, Equatable {
        /// The airline's two-character designator, "ZQ".
        var carrierCode: String
        /// The flight's number without the designator, "481".
        var number: String
        var airlineName: String?
        /// IATA codes. An airport not in the bundled table is kept, with no time zone.
        var departureAirport: String
        var arrivalAirport: String
        /// Local time at the departure airport, with its zone when the table has it.
        var departure: BookingTime
        /// Local time at the arrival airport, when the booking says it.
        var arrival: BookingTime?
        var departureTerminal: String?
        var arrivalTerminal: String?
        var gate: String?
        var seat: String?
        var boardingGroup: String?

        /// "ZQ 481".
        var designator: String { "\(carrierCode) \(number)" }
    }

    struct Stay: Codable, Equatable {
        var name: String
        var address: String?
        var checkIn: BookingTime
        var checkOut: BookingTime?
    }

    struct GroundTransport: Codable, Equatable {
        enum Mode: String, Codable, Equatable {
            case train
            case bus
            case ferry
            case carHire
            case other
        }

        var mode: Mode
        var operatorName: String?
        /// A train's number or a service's name, as the booking gives it.
        var service: String?
        var from: String?
        var to: String?
        var departure: BookingTime
        var arrival: BookingTime?
    }

    struct Ticket: Codable, Equatable {
        var title: String
        var place: String?
        var time: BookingTime
    }
}

/// A booking's time as the booking gives it: a day, and the time of day when given, on the clock
/// of the place it happens. Its zone is an IANA identifier when the place's zone is known (an
/// airport in the table), and its offset from UTC when the booking wrote one; with neither it is
/// a local time and no zone, and said that way. Never converted to the phone's own zone to store.
struct BookingTime: Codable, Hashable {
    var year: Int
    var month: Int
    var day: Int
    var hour: Int?
    var minute: Int?
    var timeZoneId: String?
    /// The offset from UTC the booking wrote beside the time, in minutes, when it wrote one.
    var utcOffsetMinutes: Int?

    init(year: Int, month: Int, day: Int, hour: Int? = nil, minute: Int? = nil,
         timeZoneId: String? = nil, utcOffsetMinutes: Int? = nil) {
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.minute = minute
        self.timeZoneId = timeZoneId
        self.utcOffsetMinutes = utcOffsetMinutes
    }

    /// The local day, "2026-05-12", as a tour file writes a day.
    var dayString: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// Whether this is a real day on the calendar and a real time of day.
    var isValid: Bool {
        guard (1900...2200).contains(year), (1...12).contains(month), (1...31).contains(day) else { return false }
        if let hour, !(0...23).contains(hour) { return false }
        if let minute, !(0...59).contains(minute) { return false }
        if minute != nil && hour == nil { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return false }
        return calendar.component(.day, from: date) == day && calendar.component(.month, from: date) == month
    }

    /// The zone the time is on, when known: the place's own, else the offset the booking wrote.
    var timeZone: TimeZone? {
        if let timeZoneId, let zone = TimeZone(identifier: timeZoneId) { return zone }
        return utcOffsetMinutes.flatMap { TimeZone(secondsFromGMT: $0 * 60) }
    }

    /// The moment it is, when the time of day and the zone are both known.
    var instant: Date? {
        guard let hour, let zone = timeZone else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute ?? 0))
    }

    /// The same clock time on another day, `days` later (or earlier).
    func addingDays(_ days: Int) -> BookingTime {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              let moved = calendar.date(byAdding: .day, value: days, to: start) else { return self }
        var copy = self
        let parts = calendar.dateComponents([.year, .month, .day], from: moved)
        copy.year = parts.year ?? year
        copy.month = parts.month ?? month
        copy.day = parts.day ?? day
        return copy
    }

    /// The local time of `instant` in `zone`, keeping the zone's identifier.
    static func local(_ instant: Date, in zone: TimeZone) -> BookingTime {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: instant)
        return BookingTime(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0,
                           hour: parts.hour, minute: parts.minute, timeZoneId: zone.identifier)
    }
}
