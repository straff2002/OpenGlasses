import Foundation

/// Reads flights from the plain text of a confirmation (Plan OK P0): a tour document's text, from a
/// PDF, a pasted email or a note. Pure and on the phone: nothing is sent.
///
/// A flight is found by its number (`NSDataDetector`'s transit information, or an airline's
/// two-character designator and a number), and read from the lines from its own to the next
/// flight's: airport codes the bundled table has, a date with its year written (in several
/// languages' formats), and times of day. **A flight is kept only when its number, both airports and
/// its departure date are all found.** Anything less is not guessed, and neither is an arrival day:
/// it is taken when written, when marked "+1", or when it is the only day that gives a flight of a
/// plausible length between the two airports' zones.
enum BookingTextReader {

    enum Limit {
        static let characters = 200_000
        /// How far past a flight's number its details are looked for, when no other flight is nearer.
        static let window = 800
        /// How far above a flight's line a date printed once for it (a heading) is looked for.
        static let lookback = 300
        static let flights = 40
        /// The longest scheduled flight, for telling which day one lands.
        static let longestFlight: TimeInterval = 20 * 3600
    }

    static func read(text input: String, documentId: String? = nil, airports: AirportTable = .bundled,
                     newId: () -> String = { UUID().uuidString }) -> BookingReading {
        let text = String(input.prefix(Limit.characters))
        let ns = text as NSString
        let candidates = Array(flightCandidates(in: text).prefix(Limit.flights))
        let reference = bookingReference(in: text)
        var reading = BookingReading()
        var previousLineEnd = 0
        for (index, candidate) in candidates.enumerated() {
            let line = ns.lineRange(for: NSRange(location: candidate.range.location, length: 0))
            let lineStart = line.location
            let lookbackStart = max(previousLineEnd, lineStart - Limit.lookback)
            let lookback = NSRange(location: lookbackStart, length: max(0, lineStart - lookbackStart))
            previousLineEnd = NSMaxRange(line)
            let next = index + 1 < candidates.count ? candidates[index + 1] : nil
            var end = min(ns.length, NSMaxRange(candidate.range) + Limit.window)
            if let next {
                let nextLine = ns.lineRange(for: NSRange(location: next.range.location, length: 0)).location
                end = min(end, nextLine > candidate.range.location ? nextLine : next.range.location)
            }
            let window = NSRange(location: lineStart, length: max(0, end - lineStart))
            guard let flight = flight(candidate, in: text, window: window, lookback: lookback, airports: airports) else {
                reading.incomplete += 1
                continue
            }
            let booking = TourBooking(id: newId(), details: .flight(flight), origin: .text, documentId: documentId,
                                      reference: reference)
            if reading.bookings.contains(where: { $0.details.sameTrip(as: booking.details) }) { continue }
            reading.bookings.append(booking)
        }
        return reading
    }

    // MARK: - Flight numbers

    struct Candidate: Equatable {
        let range: NSRange
        let carrier: String
        let number: String
        let airlineName: String?
    }

    private static let designatorPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}])([A-Z][A-Z0-9]|[0-9][A-Z])[ \u00A0-]?(\d{1,4})(?![\p{L}\p{N}:.,]\d|[\p{L}\p{N}])"#)

    static func flightCandidates(in text: String) -> [Candidate] {
        let whole = NSRange(text.startIndex..., in: text)
        var found: [Candidate] = []
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.transitInformation.rawValue) {
            for match in detector.matches(in: text, range: whole) {
                let parts = match.components ?? [:]
                let matched = Range(match.range, in: text).map { String(text[$0]) }
                let airline = parts[.airline]
                guard let number = BookingFields.flightNumber(parts[.flight], carrier: airline)
                        ?? BookingFields.flightNumber(matched) else { continue }
                let name = airline.flatMap { BookingFields.isCarrier($0.uppercased()) ? nil : BookingFields.text($0) }
                found.append(Candidate(range: match.range, carrier: number.carrier, number: number.number, airlineName: name))
            }
        }
        for match in designatorPattern.matches(in: text, range: whole) {
            guard !found.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }),
                  let carrier = Range(match.range(at: 1), in: text).map({ String(text[$0]) }),
                  let digits = Range(match.range(at: 2), in: text).map({ String(text[$0]) }),
                  let number = BookingFields.flightNumber(digits, carrier: carrier) else { continue }
            found.append(Candidate(range: match.range, carrier: number.carrier, number: number.number, airlineName: nil))
        }
        return found.sorted { $0.range.location < $1.range.location }
    }

    // MARK: - One flight

    /// One flight from its own lines (`window`, from the start of its line). A date only above it
    /// (`lookback`, as an itinerary prints a day once over its flights) is its departure day when
    /// its own lines have none; its airports and times are only ever its own lines'.
    private static func flight(_ candidate: Candidate, in text: String, window: NSRange, lookback: NSRange,
                               airports: AirportTable) -> TourBooking.Flight? {
        let codes = airportCodes(in: text, range: window, excluding: candidate.range, airports: airports)
        guard codes.count >= 2 else { return nil }
        let dates = self.dates(in: text, range: window)
        guard let leavingDay = dates.first ?? self.dates(in: text, range: lookback).last else { return nil }
        let times = self.times(in: text, range: window, avoiding: dates.filter { !$0.fromDetector }.map(\.range))
        let from = airports.airport(codes[0])?.timeZoneId
        let to = airports.airport(codes[1])?.timeZoneId

        let departure = BookingTime(year: leavingDay.year, month: leavingDay.month, day: leavingDay.day,
                                    hour: times.first?.hour, minute: times.first?.minute, timeZoneId: from)
        var arrival: BookingTime?
        if times.count >= 2 {
            let landing = times[1]
            if dates.count >= 2 {
                arrival = BookingTime(year: dates[1].year, month: dates[1].month, day: dates[1].day,
                                      hour: landing.hour, minute: landing.minute, timeZoneId: to)
            } else {
                let sameDay = BookingTime(year: departure.year, month: departure.month, day: departure.day,
                                          hour: landing.hour, minute: landing.minute, timeZoneId: to)
                if let shift = landing.dayShift {
                    arrival = sameDay.addingDays(shift)
                } else {
                    arrival = landingDay(departure: departure, sameDay: sameDay)
                }
            }
        }
        return TourBooking.Flight(carrierCode: candidate.carrier, number: candidate.number,
                                  airlineName: candidate.airlineName, departureAirport: codes[0],
                                  arrivalAirport: codes[1], departure: departure, arrival: arrival,
                                  departureTerminal: nil, arrivalTerminal: nil, gate: nil, seat: nil, boardingGroup: nil)
    }

    /// The landing time on the one day, of the day before, the same day and the day after, that
    /// makes the flight last more than nothing and no more than the longest flight. Nil when the
    /// zones aren't both known, or when more than one day would do.
    static func landingDay(departure: BookingTime, sameDay: BookingTime) -> BookingTime? {
        guard let leaves = departure.instant else { return nil }
        let fits = [-1, 0, 1].map { sameDay.addingDays($0) }.filter { candidate in
            guard let lands = candidate.instant else { return false }
            let length = lands.timeIntervalSince(leaves)
            return length > 0 && length <= Limit.longestFlight
        }
        return fits.count == 1 ? fits[0] : nil
    }

    // MARK: - Airports

    /// Words in capitals that an itinerary uses and that are also airports' codes.
    private static let notAirports: Set<String> = [
        "THE", "AND", "FOR", "NOT", "ARR", "DEP", "PNR", "REF", "VIA", "TBA", "TBC", "UTC", "GMT", "ETA", "ETD",
        "STD", "STA", "FLT", "PAX", "ECO", "VIP", "ONE", "WAY", "NON", "CHG", "OUT", "RET", "YES", "ALL", "NEW",
        "MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN",
        "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC",
    ]

    private static let codePattern = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])[A-Z]{3}(?![\p{L}\p{N}])"#)

    /// The distinct airport codes in `range`, in order, that the table has.
    static func airportCodes(in text: String, range: NSRange, excluding: NSRange, airports: AirportTable) -> [String] {
        var codes: [String] = []
        for match in codePattern.matches(in: text, range: range)
        where NSIntersectionRange(match.range, excluding).length == 0 {
            guard let code = Range(match.range, in: text).map({ String(text[$0]) }),
                  !notAirports.contains(code), airports.contains(code), !codes.contains(code) else { continue }
            codes.append(code)
        }
        return codes
    }

    // MARK: - Dates

    struct FoundDate: Equatable {
        let range: NSRange
        let year: Int
        let month: Int
        let day: Int
        /// Read by the system's detector, whose range may run on over a time beside the date.
        var fromDetector = false
    }

    private static let numericDates: [(NSRegularExpression, order: (y: Int, m: Int, d: Int), dayFirstOnly: Bool)] = [
        (try! NSRegularExpression(pattern: #"(?<!\d)(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)"#), (1, 2, 3), false),
        (try! NSRegularExpression(pattern: #"(?<!\d)(\d{4})/(\d{1,2})/(\d{1,2})(?!\d)"#), (1, 2, 3), false),
        (try! NSRegularExpression(pattern: #"(\d{4})年(\d{1,2})月(\d{1,2})日"#), (1, 2, 3), false),
        (try! NSRegularExpression(pattern: #"(?<![\d.])(\d{1,2})\.(\d{1,2})\.(\d{4})(?!\d)"#), (3, 2, 1), false),
        (try! NSRegularExpression(pattern: #"(?<![\d/])(\d{1,2})/(\d{1,2})/(\d{4})(?!\d)"#), (3, 2, 1), true),
    ]

    private static let dayMonthName = try! NSRegularExpression(
        pattern: #"(?<!\d)(\d{1,2})(?:st|nd|rd|th|er|º)?\.?\s*(?:de\s+)?(\p{L}{3,12})\.?,?\s*(?:de\s+)?(\d{4})(?!\d)"#,
        options: [.caseInsensitive])
    private static let monthNameDay = try! NSRegularExpression(
        pattern: #"(?<![\p{L}])(\p{L}{3,12})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})(?!\d)"#,
        options: [.caseInsensitive])

    /// Month names in the languages the app speaks, full and short, lower-cased; a name two
    /// languages use for different months is left out.
    static let monthNames: [String: Int] = {
        var names: [String: Int] = [:]
        var clashes: Set<String> = []
        let languages = ["en", "de", "fr", "es", "it", "pt", "nl", "sv", "da", "nb", "fi", "pl", "cs", "tr",
                         "id", "ms", "ro", "hu", "hr", "uk", "ru", "el", "vi"]
        for language in languages {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: language)
            let lists = [formatter.monthSymbols, formatter.standaloneMonthSymbols, formatter.shortMonthSymbols,
                         formatter.shortStandaloneMonthSymbols].compactMap { $0 }
            for list in lists {
                for (index, name) in list.enumerated() {
                    let key = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    guard key.count >= 3 else { continue }
                    if let existing = names[key], existing != index + 1 { clashes.insert(key) }
                    names[key] = index + 1
                }
            }
        }
        for clash in clashes { names[clash] = nil }
        return names
    }()

    /// The dates in `range` with their year written, in order. A date written "05/12/2026" is read
    /// only when it can be one day alone (one number over 12, or both the same).
    static func dates(in text: String, range: NSRange) -> [FoundDate] {
        var found: [FoundDate] = []
        // Dates that could be two different days: the system's detector must not read them either.
        var refused: [NSRange] = []
        func add(_ range: NSRange, _ year: Int?, _ month: Int?, _ day: Int?, detector: Bool = false) {
            guard let year, let month, let day, !found.contains(where: { NSIntersectionRange($0.range, range).length > 0 }),
                  BookingTime(year: year, month: month, day: day).isValid else { return }
            found.append(FoundDate(range: range, year: year, month: month, day: day, fromDetector: detector))
        }
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
        for (pattern, order, dayFirstOnly) in numericDates {
            for match in pattern.matches(in: text, range: range) {
                let year = group(match, order.y).flatMap(Int.init)
                var month = group(match, order.m).flatMap(Int.init)
                var day = group(match, order.d).flatMap(Int.init)
                if dayFirstOnly, let first = day, let second = month, first != second {
                    if first > 12 && second <= 12 { /* day first, as read */ } else if second > 12 && first <= 12 {
                        (day, month) = (second, first)
                    } else { refused.append(match.range); continue }
                }
                add(match.range, year, month, day)
            }
        }
        for match in dayMonthName.matches(in: text, range: range) {
            add(match.range, group(match, 3).flatMap(Int.init), group(match, 2).flatMap { monthNames[$0.lowercased()] },
                group(match, 1).flatMap(Int.init))
        }
        for match in monthNameDay.matches(in: text, range: range) {
            add(match.range, group(match, 3).flatMap(Int.init), group(match, 1).flatMap { monthNames[$0.lowercased()] },
                group(match, 2).flatMap(Int.init))
        }
        // The system's own reading, for a format not above, kept only when its year is written.
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
            for match in detector.matches(in: text, range: range) {
                guard !refused.contains(where: { NSIntersectionRange($0, match.range).length > 0 }),
                      let date = match.date, let written = Range(match.range, in: text).map({ String(text[$0]) }),
                      written.range(of: #"\d{4}"#, options: .regularExpression) != nil else { continue }
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = match.timeZone ?? .current
                let parts = calendar.dateComponents([.year, .month, .day], from: date)
                add(match.range, parts.year, parts.month, parts.day, detector: true)
            }
        }
        return found.sorted { $0.range.location < $1.range.location }
    }

    // MARK: - Times

    struct FoundTime: Equatable {
        let range: NSRange
        let hour: Int
        let minute: Int
        /// "+1" written after it: it is that many days after the day it would otherwise be.
        let dayShift: Int?
    }

    private static let timePattern = try! NSRegularExpression(
        pattern: #"(?<![\d:.])([01]?\d|2[0-3])\s?[:.hH]\s?([0-5]\d)(?![\d])(?:\s?([AaPp])\.?\s?[Mm]\.?(?![\p{L}]))?(?:\s*\(?\s*([+-]\d)(?![\d:.])\s*(?:day|d)?\s*\)?)?"#)

    static func times(in text: String, range: NSRange, avoiding: [NSRange]) -> [FoundTime] {
        timePattern.matches(in: text, range: range).compactMap { match in
            guard !avoiding.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return nil }
            let group: (Int) -> String? = { index in Range(match.range(at: index), in: text).map { String(text[$0]) } }
            guard var hour = group(1).flatMap(Int.init), let minute = group(2).flatMap(Int.init) else { return nil }
            if let meridiem = group(3)?.lowercased() {
                guard (1...12).contains(hour) else { return nil }
                hour = (hour % 12) + (meridiem == "p" ? 12 : 0)
            }
            return FoundTime(range: match.range, hour: hour, minute: minute, dayShift: group(4).flatMap { Int($0) })
        }
    }

    // MARK: - Reference

    private static let referencePattern = try! NSRegularExpression(
        pattern: #"(?i:booking reference|booking ref\.?|booking code|reference|confirmation(?: number| code)?|record locator|PNR|Buchungsnummer|Buchungscode|Buchungsreferenz|référence(?: de réservation)?|code de réservation|código de reserva|localizador|codice di prenotazione|boekingscode|bokningsnummer)\s*(?:no\.?|number|nr\.?)?\s*[:#]?\s*([A-Z0-9]{5,8})(?![\p{L}\p{N}])"#)

    /// The booking reference a confirmation labels as one, or nil.
    static func bookingReference(in text: String) -> String? {
        guard let match = referencePattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let value = Range(match.range(at: 1), in: text).map({ String(text[$0]) }),
              value.contains(where: \.isLetter) else { return nil }
        return BookingFields.reference(value)
    }
}
