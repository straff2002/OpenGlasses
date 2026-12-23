import Foundation

/// A booking being typed in or changed by hand (Plan OK P1). Pure: the form edits the draft, and
/// `booking(...)` either makes the booking or says what is missing.
///
/// Times are picked on the phone's own date and time pickers, and what was picked is the clock
/// time the booking gives: 09:00 picked is 09:00 where it happens, whatever zone the phone is in. A
/// flight's times take their airports' zones from the table; any other booking's time has no zone,
/// and is said as local time.
struct BookingDraft: Equatable {
    var kind: TourBooking.Kind = .flight
    /// A flight's "ZQ 481", "ZQ481" or "zq 481".
    var flightNumber = ""
    var from = ""
    var to = ""
    /// A stay's name, a ticket's title, or ground transport's operator.
    var name = ""
    /// A stay's address or a ticket's place.
    var place = ""
    /// A train's number or a service's name.
    var service = ""
    var mode: TourBooking.GroundTransport.Mode = .train
    var start: Date
    var startHasTime = true
    var hasEnd = false
    var end: Date
    var endHasTime = true
    var reference = ""
    /// Who it is for, typed: "Mum", "Kids".
    var traveller = ""

    enum Problem: Equatable {
        case flightNumber
        case airport
        case name
        case endBeforeStart
    }

    init(start: Date = Date()) {
        self.start = start
        self.end = start
    }

    /// The draft for changing `booking`, its times put on the phone's pickers as the same clock times.
    init(_ booking: TourBooking, calendar: Calendar = .current) {
        func picked(_ time: BookingTime) -> Date {
            calendar.date(from: DateComponents(year: time.year, month: time.month, day: time.day,
                                               hour: time.hour ?? 12, minute: time.minute ?? 0)) ?? Date()
        }
        self.init(start: picked(booking.startsAt))
        kind = booking.kind
        reference = booking.reference ?? ""
        traveller = booking.traveller ?? ""
        startHasTime = booking.startsAt.hour != nil
        let ending: BookingTime?
        switch booking.details {
        case .flight(let flight):
            flightNumber = flight.designator
            from = flight.departureAirport
            to = flight.arrivalAirport
            ending = flight.arrival
        case .stay(let stay):
            name = stay.name
            place = stay.address ?? ""
            ending = stay.checkOut
        case .groundTransport(let transport):
            mode = transport.mode
            name = transport.operatorName ?? ""
            service = transport.service ?? ""
            from = transport.from ?? ""
            to = transport.to ?? ""
            ending = transport.arrival
        case .ticket(let ticket):
            name = ticket.title
            place = ticket.place ?? ""
            ending = nil
        }
        if let ending {
            hasEnd = true
            end = picked(ending)
            endHasTime = ending.hour != nil
        }
    }

    /// What is missing or wrong, first problem first; empty when the booking can be made.
    func problems(airports: AirportTable = .bundled) -> [Problem] {
        var problems: [Problem] = []
        switch kind {
        case .flight:
            if BookingFields.flightNumber(flightNumber) == nil { problems.append(.flightNumber) }
            if BookingFields.airportCode(from) == nil || BookingFields.airportCode(to) == nil || code(from) == code(to) {
                problems.append(.airport)
            }
        case .stay, .ticket:
            if text(name) == nil { problems.append(.name) }
        case .groundTransport:
            if text(name) == nil && text(service) == nil && text(from) == nil { problems.append(.name) }
        }
        if hasEnd, let made = made(airports: airports), let end = made.end,
           let left = made.start.instant ?? Self.wallClock(made.start), let right = end.instant ?? Self.wallClock(end), right < left {
            problems.append(.endBeforeStart)
        }
        return problems
    }

    /// The booking, keeping `id`, origin and document when it changes one; nil while `problems` has any.
    func booking(replacing existing: TourBooking? = nil, airports: AirportTable = .bundled, calendar: Calendar = .current,
                 newId: () -> String = { UUID().uuidString }) -> TourBooking? {
        guard problems(airports: airports).isEmpty, let made = made(airports: airports, calendar: calendar) else { return nil }
        let details: TourBooking.Details
        switch kind {
        case .flight:
            guard let number = BookingFields.flightNumber(flightNumber), let from = code(from), let to = code(to) else { return nil }
            var flight = existing?.flight ?? TourBooking.Flight(carrierCode: number.carrier, number: number.number,
                                                                 departureAirport: from, arrivalAirport: to, departure: made.start)
            flight.carrierCode = number.carrier
            flight.number = number.number
            flight.departureAirport = from
            flight.arrivalAirport = to
            flight.departure = made.start
            flight.arrival = made.end
            details = .flight(flight)
        case .stay:
            details = .stay(TourBooking.Stay(name: text(name) ?? "", address: text(place), checkIn: made.start, checkOut: made.end))
        case .groundTransport:
            details = .groundTransport(TourBooking.GroundTransport(mode: mode, operatorName: text(name), service: text(service, limit: BookingFields.Limit.short),
                                                                   from: text(from), to: text(to), departure: made.start, arrival: made.end))
        case .ticket:
            details = .ticket(TourBooking.Ticket(title: text(name) ?? "", place: text(place), time: made.start))
        }
        return TourBooking(id: existing?.id ?? newId(), details: details, origin: existing?.origin ?? .typed,
                           documentId: existing?.documentId, reference: BookingFields.reference(reference),
                           calendarEventId: existing?.calendarEventId,
                           traveller: text(traveller, limit: BookingFields.Limit.short))
    }

    // MARK: - Pieces

    private func made(airports: AirportTable, calendar: Calendar = .current) -> (start: BookingTime, end: BookingTime?)? {
        let startZone = kind == .flight ? code(from).flatMap { airports.airport($0)?.timeZoneId } : nil
        let endZone = kind == .flight ? code(to).flatMap { airports.airport($0)?.timeZoneId } : nil
        let start = Self.time(start, hasTime: startHasTime, zone: startZone, calendar: calendar)
        // A ticket has one time.
        let end = hasEnd && kind != .ticket ? Self.time(end, hasTime: endHasTime, zone: endZone, calendar: calendar) : nil
        return (start, end)
    }

    /// The clock time picked on the phone's calendar, on `zone`'s clock.
    static func time(_ picked: Date, hasTime: Bool, zone: String?, calendar: Calendar) -> BookingTime {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: picked)
        return BookingTime(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0,
                           hour: hasTime ? parts.hour : nil, minute: hasTime ? parts.minute : nil, timeZoneId: zone)
    }

    /// A time with no zone, read as if on one clock, for comparing two such times.
    private static func wallClock(_ time: BookingTime) -> Date? {
        var plain = time
        plain.timeZoneId = "UTC"
        plain.utcOffsetMinutes = nil
        if plain.hour == nil { plain.hour = 0 }
        return plain.instant
    }

    private func code(_ text: String) -> String? { BookingFields.airportCode(text) }

    private func text(_ value: String, limit: Int = BookingFields.Limit.name) -> String? {
        BookingFields.text(value, limit: limit)
    }
}
