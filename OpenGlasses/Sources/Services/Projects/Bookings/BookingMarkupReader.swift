import Foundation

/// Reads the machine-readable reservations in a booking email (Plan OK P0): schema.org
/// `FlightReservation`, `LodgingReservation`, `TrainReservation` and `EventReservation`, written as
/// JSON-LD in the email's HTML. The email reaches the app only because the person shared or pasted
/// it (an `.eml` file, an HTML file, or its source); no inbox is read.
///
/// Only `application/ld+json` blocks are read. Nothing in the email is fetched, run or followed:
/// links, images and other scripts are ignored, and every value is kept as its field's text.
enum BookingMarkupReader {

    enum Limit {
        static let bytes = 5 * 1024 * 1024
        static let blocks = 40
        static let reservations = 60
        static let depth = 12
    }

    /// The reservations in an email file (`.eml`), or in HTML when the bytes are not an email.
    static func read(email data: Data, documentId: String? = nil, airports: AirportTable = .bundled,
                     newId: () -> String = { UUID().uuidString }) -> BookingReading {
        guard data.count <= Limit.bytes else { return BookingReading() }
        let html = MIMEMessage.htmlParts(of: data)
        let text = html.isEmpty ? (MIMEMessage.string(data, charset: nil) ?? "") : html.joined(separator: "\n")
        return read(html: text, documentId: documentId, airports: airports, newId: newId)
    }

    /// The reservations in an HTML page or a pasted email source.
    static func read(html: String, documentId: String? = nil, airports: AirportTable = .bundled,
                     newId: () -> String = { UUID().uuidString }) -> BookingReading {
        guard html.utf8.count <= Limit.bytes else { return BookingReading() }
        var reservations: [[String: Any]] = []
        for block in jsonLDBlocks(in: html).prefix(Limit.blocks) {
            guard let json = parse(block) else { continue }
            collect(json, into: &reservations, depth: 0)
        }
        var reading = BookingReading()
        for reservation in reservations.prefix(Limit.reservations) {
            guard let booking = booking(from: reservation, documentId: documentId, airports: airports, newId: newId) else {
                reading.incomplete += 1
                continue
            }
            // One reservation per passenger repeats the same flight or room: keep the first.
            if reading.bookings.contains(where: { $0.details.sameTrip(as: booking.details) }) { continue }
            reading.bookings.append(booking)
        }
        return reading
    }

    // MARK: - Finding the markup

    private static let scriptPattern = try! NSRegularExpression(
        pattern: #"<script\b[^>]*\btype\s*=\s*["']?\s*application/ld\+json\s*["']?[^>]*>(.*?)</script\s*>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    static func jsonLDBlocks(in html: String) -> [String] {
        let range = NSRange(html.startIndex..., in: html)
        return scriptPattern.matches(in: html, range: range).compactMap { match in
            Range(match.range(at: 1), in: html).map { String(html[$0]) }
        }
    }

    private static func parse(_ block: String) -> Any? {
        let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: "")
        if let json = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) { return json }
        // Some mail programs escape the block as if it were page text.
        let unescaped = trimmed.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#34;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
        return try? JSONSerialization.jsonObject(with: Data(unescaped.utf8))
    }

    private static let reservationTypes: Set<String> = ["FlightReservation", "LodgingReservation",
                                                         "TrainReservation", "EventReservation"]

    private static func collect(_ json: Any, into found: inout [[String: Any]], depth: Int) {
        guard depth < Limit.depth, found.count < Limit.reservations else { return }
        if let list = json as? [Any] {
            for item in list { collect(item, into: &found, depth: depth + 1) }
        } else if let object = json as? [String: Any] {
            if types(of: object).contains(where: reservationTypes.contains) {
                found.append(object)
                return
            }
            for value in object.values where value is [Any] || value is [String: Any] {
                collect(value, into: &found, depth: depth + 1)
            }
        }
    }

    /// "FlightReservation" from "FlightReservation", "http://schema.org/FlightReservation" or a list.
    static func types(of object: [String: Any]) -> [String] {
        let raw: [String]
        switch object["@type"] {
        case let one as String: raw = [one]
        case let many as [Any]: raw = many.compactMap { $0 as? String }
        default: raw = []
        }
        return raw.map { type in
            for prefix in ["http://schema.org/", "https://schema.org/", "schema:"] where type.hasPrefix(prefix) {
                return String(type.dropFirst(prefix.count))
            }
            return type
        }
    }

    // MARK: - Reading a reservation

    private static func object(_ value: Any?) -> [String: Any]? {
        (value as? [String: Any]) ?? (value as? [Any])?.first as? [String: Any]
    }

    private static func name(_ value: Any?) -> String? {
        BookingFields.text(value) ?? BookingFields.text(object(value)?["name"])
    }

    private static func booking(from reservation: [String: Any], documentId: String?, airports: AirportTable,
                                newId: () -> String) -> TourBooking? {
        let reference = BookingFields.reference(reservation["reservationNumber"])
            ?? BookingFields.reference(reservation["confirmationNumber"])
        let details: TourBooking.Details?
        switch types(of: reservation).first(where: reservationTypes.contains) {
        case "FlightReservation": details = flight(reservation, airports: airports).map(TourBooking.Details.flight)
        case "LodgingReservation": details = stay(reservation).map(TourBooking.Details.stay)
        case "TrainReservation": details = train(reservation).map(TourBooking.Details.groundTransport)
        case "EventReservation": details = ticket(reservation).map(TourBooking.Details.ticket)
        default: details = nil
        }
        return details.map { TourBooking(id: newId(), details: $0, origin: .emailMarkup, documentId: documentId,
                                          reference: reference) }
    }

    private static func flight(_ reservation: [String: Any], airports: AirportTable) -> TourBooking.Flight? {
        guard let trip = object(reservation["reservationFor"]) else { return nil }
        let airline = object(trip["airline"]) ?? object(trip["provider"])
        guard let number = BookingFields.flightNumber(trip["flightNumber"], carrier: airline?["iataCode"]),
              let from = BookingFields.airportCode(object(trip["departureAirport"])?["iataCode"] ?? trip["departureAirport"]),
              let to = BookingFields.airportCode(object(trip["arrivalAirport"])?["iataCode"] ?? trip["arrivalAirport"]),
              from != to else { return nil }
        let fromZone = airports.airport(from)?.timeZoneId
        let toZone = airports.airport(to)?.timeZoneId
        guard let leaves = BookingFields.localTime(trip["departureTime"], zoneId: fromZone) else { return nil }
        let ticket = object(reservation["reservedTicket"])
        let seat = BookingFields.text(reservation["airplaneSeat"], limit: BookingFields.Limit.short)
            ?? BookingFields.text(object(ticket?["ticketedSeat"])?["seatNumber"], limit: BookingFields.Limit.short)
        return TourBooking.Flight(
            carrierCode: number.carrier, number: number.number, airlineName: BookingFields.text(airline?["name"]),
            departureAirport: from, arrivalAirport: to, departure: leaves,
            arrival: BookingFields.localTime(trip["arrivalTime"], zoneId: toZone),
            departureTerminal: BookingFields.text(trip["departureTerminal"], limit: BookingFields.Limit.short),
            arrivalTerminal: BookingFields.text(trip["arrivalTerminal"], limit: BookingFields.Limit.short),
            gate: BookingFields.text(trip["departureGate"], limit: BookingFields.Limit.short),
            seat: seat,
            boardingGroup: BookingFields.text(reservation["boardingGroup"], limit: BookingFields.Limit.short))
    }

    private static func stay(_ reservation: [String: Any]) -> TourBooking.Stay? {
        guard let place = object(reservation["reservationFor"]), let name = BookingFields.text(place["name"]),
              let checkIn = BookingFields.localTime(reservation["checkinTime"] ?? reservation["checkinDate"], zoneId: nil)
        else { return nil }
        return TourBooking.Stay(name: name, address: address(place["address"]), checkIn: checkIn,
                                checkOut: BookingFields.localTime(reservation["checkoutTime"] ?? reservation["checkoutDate"],
                                                                  zoneId: nil))
    }

    private static func train(_ reservation: [String: Any]) -> TourBooking.GroundTransport? {
        guard let trip = object(reservation["reservationFor"]),
              let leaves = BookingFields.localTime(trip["departureTime"], zoneId: nil) else { return nil }
        let from = name(trip["departureStation"]), to = name(trip["arrivalStation"])
        guard from != nil || to != nil else { return nil }
        let service = [BookingFields.text(trip["trainName"], limit: BookingFields.Limit.short),
                       BookingFields.text(trip["trainNumber"], limit: BookingFields.Limit.short)]
            .compactMap { $0 }.joined(separator: " ")
        return TourBooking.GroundTransport(
            mode: .train, operatorName: name(trip["provider"]), service: service.isEmpty ? nil : service,
            from: from, to: to, departure: leaves, arrival: BookingFields.localTime(trip["arrivalTime"], zoneId: nil))
    }

    private static func ticket(_ reservation: [String: Any]) -> TourBooking.Ticket? {
        guard let event = object(reservation["reservationFor"]), let title = BookingFields.text(event["name"]),
              let time = BookingFields.localTime(event["startDate"], zoneId: nil) else { return nil }
        let location = object(event["location"])
        let place = [BookingFields.text(location?["name"]) ?? BookingFields.text(event["location"]),
                     address(location?["address"])].compactMap { $0 }
        return TourBooking.Ticket(title: title, place: place.isEmpty ? nil : place.joined(separator: ", "), time: time)
    }

    /// A postal address on one line, from text or a `PostalAddress`.
    private static func address(_ value: Any?) -> String? {
        if let text = BookingFields.text(value) { return text }
        guard let parts = object(value) else { return nil }
        let country = BookingFields.text(parts["addressCountry"]) ?? BookingFields.text(object(parts["addressCountry"])?["name"])
        let line = [parts["streetAddress"], parts["addressLocality"], parts["addressRegion"], parts["postalCode"]]
            .compactMap { BookingFields.text($0) } + [country].compactMap { $0 }
        return line.isEmpty ? nil : BookingFields.text(line.joined(separator: ", "))
    }
}

extension TourBooking.Details {
    /// The same journey or stay, whoever it is booked for.
    func sameTrip(as other: TourBooking.Details) -> Bool {
        switch (self, other) {
        case let (.flight(a), .flight(b)):
            // A pass writes the airport's zone and an email its offset: the same flight on the same day.
            return a.designator == b.designator && a.departureAirport == b.departureAirport
                && a.departure.dayString == b.departure.dayString
        case let (.stay(a), .stay(b)):
            return a.name == b.name && a.checkIn == b.checkIn
        case let (.groundTransport(a), .groundTransport(b)):
            return a.service == b.service && a.from == b.from && a.departure == b.departure
        case let (.ticket(a), .ticket(b)):
            return a.title == b.title && a.time == b.time
        default:
            return false
        }
    }
}

// MARK: - Email

/// Just enough of an email message to find its HTML: headers, multipart bodies, quoted-printable
/// and base64. Pure; nothing is fetched.
enum MIMEMessage {

    /// The decoded text of every `text/html` part, in order. Empty when the bytes are not an email.
    static func htmlParts(of data: Data) -> [String] { parts(of: data, type: "text/html") }

    /// The decoded text of every `text/plain` part, in order (Plan OK P1: the email kept as the
    /// tour's document). Empty when the bytes are not an email.
    static func plainParts(of data: Data) -> [String] { parts(of: data, type: "text/plain") }

    /// The email's subject, decoded only when it is plain text: an encoded-word subject is left out.
    static func subject(of data: Data) -> String? {
        guard let text = string(data, charset: nil) else { return nil }
        let subject = split(text).headers["subject"]?.trimmingCharacters(in: .whitespaces) ?? ""
        return subject.isEmpty || subject.contains("=?") ? nil : subject
    }

    private static func parts(of data: Data, type: String) -> [String] {
        guard let text = string(data, charset: nil) else { return [] }
        var found: [String] = []
        collect(text, type: type, into: &found, depth: 0)
        return found
    }

    private static func collect(_ entity: String, type wanted: String, into found: inout [String], depth: Int) {
        guard depth < 8, found.count < 20 else { return }
        let (headers, body) = split(entity)
        guard !headers.isEmpty else { return }
        let type = headers["content-type"] ?? "text/plain"
        let lowered = type.lowercased()
        if lowered.hasPrefix("multipart/"), let boundary = parameter("boundary", in: type) {
            for part in body.components(separatedBy: "--" + boundary).dropFirst() {
                if part.hasPrefix("--") { break }
                collect(part.trimmingLeadingLineBreak, type: wanted, into: &found, depth: depth + 1)
            }
        } else if lowered.hasPrefix(wanted) {
            let encoding = headers["content-transfer-encoding"]?.lowercased().trimmingCharacters(in: .whitespaces)
            if let html = decode(body, transferEncoding: encoding, charset: parameter("charset", in: type)) {
                found.append(html)
            }
        }
    }

    /// Headers (names lower-cased, folded lines joined) and the body after the first blank line.
    static func split(_ entity: String) -> (headers: [String: String], body: String) {
        let normalised = entity.replacingOccurrences(of: "\r\n", with: "\n")
        guard let blank = normalised.range(of: "\n\n") else { return ([:], normalised) }
        var headers: [String: String] = [:]
        var last: String?
        for line in normalised[..<blank.lowerBound].components(separatedBy: "\n") {
            if let first = line.first, first == " " || first == "\t", let key = last {
                headers[key, default: ""] += " " + line.trimmingCharacters(in: .whitespaces)
            } else if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                guard !key.isEmpty, !key.contains(" ") else { return ([:], normalised) }
                headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                last = key
            } else if !line.isEmpty {
                return ([:], normalised)
            }
        }
        return (headers, String(normalised[blank.upperBound...]))
    }

    static func parameter(_ name: String, in header: String) -> String? {
        for piece in header.components(separatedBy: ";").dropFirst() {
            let pair = piece.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, pair[0].lowercased() == name else { continue }
            return pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return nil
    }

    static func decode(_ body: String, transferEncoding: String?, charset: String?) -> String? {
        switch transferEncoding {
        case "base64":
            let compact = body.components(separatedBy: .whitespacesAndNewlines).joined()
            return Data(base64Encoded: compact).flatMap { string($0, charset: charset) }
        case "quoted-printable":
            return string(quotedPrintable(body), charset: charset)
        default:
            return body
        }
    }

    static func quotedPrintable(_ text: String) -> Data {
        var bytes: [UInt8] = []
        let source = Array(text.replacingOccurrences(of: "=\n", with: "").utf8)
        var index = 0
        while index < source.count {
            let byte = source[index]
            if byte == UInt8(ascii: "="), index + 2 < source.count,
               let value = UInt8(String(decoding: source[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) {
                bytes.append(value)
                index += 3
            } else {
                bytes.append(byte)
                index += 1
            }
        }
        return Data(bytes)
    }

    static func string(_ data: Data, charset: String?) -> String? {
        switch charset?.lowercased() {
        case "iso-8859-1", "latin1", "latin-1": return String(data: data, encoding: .isoLatin1)
        case "windows-1252", "cp1252": return String(data: data, encoding: .windowsCP1252)
        default: return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        }
    }
}

private extension String {
    var trimmingLeadingLineBreak: String {
        var text = Substring(self)
        if text.hasPrefix("\r\n") { text = text.dropFirst(2) } else if text.hasPrefix("\n") { text = text.dropFirst() }
        return String(text)
    }
}
