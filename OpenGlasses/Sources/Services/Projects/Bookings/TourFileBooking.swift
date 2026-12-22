import Foundation

/// One booking as a tour file carries it (Plan OK P5, tour file version 3).
///
/// Only what other people on the trip need. **There is no field for a seat, a gate, a boarding group
/// or a calendar event:** those are the sender's own, and the schema can't carry them. A reference is
/// here only when the sender switched it on for this booking.
extension TourFile {
    struct Booking: Codable, Equatable {
        /// The same on every phone the tour reaches, as a stop's id is.
        var id: String
        /// "flight", "stay", "transport" or "ticket".
        var kind: String
        /// The label the sender typed for who it is for.
        var traveller: String? = nil
        var reference: String? = nil
        /// The id of this file's document it was read from, when that document is sent too.
        var document: String? = nil
        var starts: Time
        var ends: Time? = nil
        /// The airline, the stay, the operator or the ticket's title.
        var name: String? = nil
        /// A stay's address, or where a ticket is for.
        var place: String? = nil
        /// Airport codes for a flight, stations for transport.
        var from: String? = nil
        var to: String? = nil
        /// A flight's number with its airline's code, or a train's number.
        var service: String? = nil
        var mode: String? = nil
        var fromTerminal: String? = nil
        var toTerminal: String? = nil
    }

    /// A booking's time: a day, and the time of day when known, on the clock where it happens.
    struct BookingClock: Codable, Equatable {
        /// "2026-05-12".
        var day: String
        /// "14:05".
        var time: String? = nil
        var zone: String? = nil
        var offsetMinutes: Int? = nil
    }
}

extension TourFile.Booking {
    typealias Time = TourFile.BookingClock

    /// Makes the file's form of `booking`. Its reference goes only when `reference` says so.
    init(_ booking: TourBooking, reference: Bool = false, document: String? = nil) {
        func text(_ value: String?, _ limit: Int = BookingFields.Limit.name) -> String? {
            BookingFields.text(value, limit: limit)
        }
        let short = BookingFields.Limit.short
        id = booking.id
        traveller = text(booking.traveller, short)
        self.reference = reference ? BookingFields.reference(booking.reference) : nil
        self.document = document
        starts = Time(booking.startsAt)
        switch booking.details {
        case .flight(let flight):
            kind = "flight"
            ends = flight.arrival.map { Time($0) }
            name = text(flight.airlineName)
            from = flight.departureAirport
            to = flight.arrivalAirport
            service = flight.designator
            fromTerminal = text(flight.departureTerminal, short)
            toTerminal = text(flight.arrivalTerminal, short)
        case .stay(let stay):
            kind = "stay"
            ends = stay.checkOut.map { Time($0) }
            name = text(stay.name)
            place = text(stay.address)
        case .groundTransport(let transport):
            kind = "transport"
            ends = transport.arrival.map { Time($0) }
            name = text(transport.operatorName)
            from = text(transport.from)
            to = text(transport.to)
            service = text(transport.service, short)
            mode = transport.mode.rawValue
        case .ticket(let ticket):
            kind = "ticket"
            name = text(ticket.title)
            place = text(ticket.place)
        }
    }

    /// The booking this says, or nil when it isn't one: a reader takes nothing from the file on trust.
    /// `documentId` is still the file's own document id.
    var booking: TourBooking? {
        guard TourFileCodec.isId(id), let start = starts.bookingTime else { return nil }
        var end: BookingTime?
        if let ends {
            guard let time = ends.bookingTime else { return nil }
            end = time
        }
        if let reference, BookingFields.reference(reference) != reference { return nil }
        func text(_ value: String?, _ limit: Int = BookingFields.Limit.name) -> String? {
            BookingFields.text(value, limit: limit)
        }
        let short = BookingFields.Limit.short
        let details: TourBooking.Details
        switch kind {
        case "flight":
            guard let number = BookingFields.flightNumber(service), let from = BookingFields.airportCode(from),
                  let to = BookingFields.airportCode(to) else { return nil }
            details = .flight(.init(carrierCode: number.carrier, number: number.number, airlineName: text(name),
                                    departureAirport: from, arrivalAirport: to, departure: start, arrival: end,
                                    departureTerminal: text(fromTerminal, short), arrivalTerminal: text(toTerminal, short)))
        case "stay":
            guard let name = text(name) else { return nil }
            details = .stay(.init(name: name, address: text(place), checkIn: start, checkOut: end))
        case "transport":
            guard let mode = mode.flatMap(TourBooking.GroundTransport.Mode.init(rawValue:)) else { return nil }
            details = .groundTransport(.init(mode: mode, operatorName: text(name), service: text(service, short),
                                             from: text(from), to: text(to), departure: start, arrival: end))
        case "ticket":
            guard let name = text(name) else { return nil }
            details = .ticket(.init(title: name, place: text(place), time: start))
        default:
            return nil
        }
        return TourBooking(id: id, details: details, origin: .received, documentId: document, reference: reference,
                           traveller: text(traveller, short))
    }

    /// A digest of what the booking says and who it is for. Its reference and its document are left
    /// out: a file without them says nothing about them.
    var fingerprint: String {
        var plain = self
        plain.reference = nil
        plain.document = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return TourFile.digest((try? encoder.encode(plain)) ?? Data())
    }

    static let fields: Set<String> = ["id", "kind", "traveller", "reference", "document", "starts", "ends", "name", "place",
                                      "from", "to", "service", "mode", "fromTerminal", "toTerminal"]
}

extension TourFile.BookingClock {
    init(_ time: BookingTime) {
        self.init(day: time.dayString, time: BookingWording.clockTime(time), zone: time.timeZoneId,
                  offsetMinutes: time.utcOffsetMinutes)
    }

    /// The time this says, or nil when there is no such day or time. A zone this phone doesn't know is
    /// left out, and the time is then said as local time.
    var bookingTime: BookingTime? {
        guard day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let date = day.split(separator: "-").compactMap { Int($0) }
        guard date.count == 3 else { return nil }
        var hour: Int?, minute: Int?
        if let time {
            guard time.range(of: #"^\d{2}:\d{2}$"#, options: .regularExpression) != nil else { return nil }
            let parts = time.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { return nil }
            (hour, minute) = (parts[0], parts[1])
        }
        if let offsetMinutes, !(-14 * 60...14 * 60).contains(offsetMinutes) { return nil }
        let made = BookingTime(year: date[0], month: date[1], day: date[2], hour: hour, minute: minute,
                               timeZoneId: zone.flatMap { TimeZone(identifier: $0) == nil ? nil : $0 },
                               utcOffsetMinutes: offsetMinutes)
        return made.isValid ? made : nil
    }

    static let fields: Set<String> = ["day", "time", "zone", "offsetMinutes"]
}
