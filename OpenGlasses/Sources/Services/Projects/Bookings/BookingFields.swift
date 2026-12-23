import Foundation

/// How the booking readers take a value from what they read (Plan OK § Imported text is data):
/// every text becomes one line no longer than its field allows, and a code or a time is kept only
/// when it has the shape of one. A value that reads like an instruction is still only that field's
/// text; nothing a reader reads is ever followed.
enum BookingFields {

    enum Limit {
        /// A hotel's, an event's or an airline's name, an address, a station.
        static let name = 120
        /// A seat, gate, terminal, boarding group or service number.
        static let short = 40
        static let reference = 24
    }

    /// `value` as one line of at most `limit` characters, or nil when it is empty or not text.
    static func text(_ value: Any?, limit: Int = Limit.name) -> String? {
        let raw: String
        switch value {
        case let string as String: raw = string
        case let number as NSNumber: raw = number.stringValue
        default: return nil
        }
        let line = TourText.oneLine(raw, limit: limit)
        return line.isEmpty ? nil : line
    }

    /// An IATA airport code, upper-cased, or nil when `value` isn't three letters.
    static func airportCode(_ value: Any?) -> String? {
        guard let text = text(value, limit: Limit.short)?.uppercased(), AirportTable.isCode(text) else { return nil }
        return text
    }

    /// A booking reference: letters and digits only, 5 to 13 of them, as airlines, hotels and rail
    /// operators write them. Anything else is not a reference.
    static func reference(_ value: Any?) -> String? {
        guard let text = text(value, limit: Limit.reference)?.uppercased().replacingOccurrences(of: " ", with: ""),
              (5...13).contains(text.count),
              text.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) || ("0"..."9").contains($0) }) else { return nil }
        return text
    }

    /// A flight's designator and number from "ZQ481", "ZQ 481" or "ZQ-0481", or from a number alone
    /// with the airline's designator beside it. The designator is two characters, at least one a
    /// letter (IATA's form).
    static func flightNumber(_ value: Any?, carrier: Any? = nil) -> (carrier: String, number: String)? {
        guard let text = text(value, limit: Limit.short)?.uppercased() else { return nil }
        guard let result = Self.flightPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        let group: (Int) -> String? = { index in
            Range(result.range(at: index), in: text).map { String(text[$0]) }
        }
        let written = group(1)
        let given = self.text(carrier, limit: Limit.short)?.uppercased()
        let designator = written ?? given
        guard let designator, isCarrier(designator), let number = group(2) else { return nil }
        if let written, let given, isCarrier(given), written != given { return nil }
        return (designator, number)
    }

    private static let flightPattern = try! NSRegularExpression(pattern: #"^([A-Z][A-Z0-9]|[0-9][A-Z])?\s?-?\s?0*(\d{1,4}[A-Z]?)$"#)
    private static let writtenPattern = try! NSRegularExpression(
        pattern: #"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?)?\s*(Z|[+-]\d{2}:?\d{2})?$"#)

    static func isCarrier(_ text: String) -> Bool {
        text.range(of: #"^([A-Z][A-Z0-9]|[0-9][A-Z])$"#, options: .regularExpression) != nil
    }

    // MARK: - Times

    /// A date and time as structured data writes it: "2026-05-12", "2026-05-12T14:05",
    /// "2026-05-12T14:05:00+12:00", "2026-05-12T02:05:00Z" or "2026-05-12 14:05".
    struct Written: Equatable {
        let time: BookingTime
        /// Whether the text gave an offset ("+12:00", "Z").
        var hasOffset: Bool { time.utcOffsetMinutes != nil }
    }

    static func written(_ value: Any?) -> Written? {
        guard let text = text(value, limit: Limit.short) else { return nil }
        guard let match = writtenPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        let group: (Int) -> String? = { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
        guard let year = group(1).flatMap(Int.init), let month = group(2).flatMap(Int.init),
              let day = group(3).flatMap(Int.init) else { return nil }
        var offset: Int?
        if let zone = group(7) {
            if zone == "Z" {
                offset = 0
            } else {
                let digits = zone.dropFirst().replacingOccurrences(of: ":", with: "")
                guard digits.count == 4, let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)),
                      hours <= 14, minutes < 60 else { return nil }
                offset = (hours * 60 + minutes) * (zone.hasPrefix("-") ? -1 : 1)
            }
        }
        let time = BookingTime(year: year, month: month, day: day, hour: group(4).flatMap(Int.init),
                               minute: group(5).flatMap(Int.init), utcOffsetMinutes: offset)
        guard time.isValid else { return nil }
        return Written(time: time)
    }

    /// The local time at a place from a written date and time. With the place's zone known, a time
    /// written with an offset is read as that moment on the place's clock (a pass may write it in
    /// UTC), and one without is the place's own clock time. With no zone it is kept as written,
    /// with the offset it gave if any.
    static func localTime(_ value: Any?, zoneId: String?) -> BookingTime? {
        guard let written = written(value) else { return nil }
        guard let zoneId, let zone = TimeZone(identifier: zoneId) else { return written.time }
        if written.hasOffset, written.time.hour != nil, let instant = written.time.instant {
            return BookingTime.local(instant, in: zone)
        }
        var time = written.time
        time.timeZoneId = zoneId
        time.utcOffsetMinutes = nil
        return time
    }
}

/// A list of bookings read from one thing, and what wasn't read, for the review to say.
struct BookingReading: Equatable {
    var bookings: [TourBooking] = []
    /// How many reservations were found but left out because something needed was missing.
    var incomplete: Int = 0
}
