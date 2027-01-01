import Foundation

// Plan PS P1 — the wearer's shift pattern, and what it says about one date.
//
// Everything here is counted in calendar dates, never in blocks of 24 hours, so a daylight-saving
// change does not move the pattern. Times are wall-clock times where the phone is.

/// A date on the calendar, with no time and no time zone: "Monday 4 January 2027".
///
/// Always Gregorian, whatever calendar the phone shows, so a stored one means the same date after
/// that setting changes.
struct ShiftDate: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    /// The date `date` falls on in `zone`.
    init(_ date: Date, in zone: TimeZone) {
        let parts = Self.gregorian(zone).dateComponents([.year, .month, .day], from: date)
        year = parts.year ?? 1970
        month = parts.month ?? 1
        day = parts.day ?? 1
    }

    /// From "2027-01-04". Nil for anything that is not a date on the calendar.
    init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.map(\.count) == [4, 2, 2],
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let wanted = DateComponents(year: year, month: month, day: day)
        guard let date = Self.gregorian(.gmt).date(from: wanted) else { return nil }
        self.init(date, in: .gmt)
        guard self.year == year, self.month == month, self.day == day else { return nil }
    }

    var text: String { String(format: "%04d-%02d-%02d", year, month, day) }

    func adding(_ days: Int) -> ShiftDate {
        let calendar = Self.gregorian(.gmt)
        let moved = calendar.date(byAdding: .day, value: days, to: at(minute: 0, in: .gmt))
        return ShiftDate(moved ?? at(minute: 0, in: .gmt), in: .gmt)
    }

    /// How many days after `other` this is; negative before it.
    func days(since other: ShiftDate) -> Int {
        Self.gregorian(.gmt).dateComponents([.day], from: other.at(minute: 0, in: .gmt),
                                            to: at(minute: 0, in: .gmt)).day ?? 0
    }

    /// As `Calendar` numbers them: 1 is Sunday, 7 is Saturday.
    var weekday: Int {
        Self.gregorian(.gmt).component(.weekday, from: at(minute: 12 * 60, in: .gmt))
    }

    /// The moment the clock in `zone` reads `minute` of this date. A time the clocks jump over is
    /// the moment they land on.
    func at(minute: Int, in zone: TimeZone) -> Date {
        let parts = DateComponents(year: year, month: month, day: day, hour: minute / 60, minute: minute % 60)
        return Self.gregorian(zone).date(from: parts) ?? .distantPast
    }

    static func < (lhs: ShiftDate, rhs: ShiftDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    private static func gregorian(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}

extension ShiftDate: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let date = ShiftDate(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a date")
        }
        self = date
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// One shift's times, in minutes of the day.
struct ShiftTimes: Codable, Equatable, Sendable {
    /// What the wearer calls it: "nights", "early". Nil when they gave no name.
    var name: String?
    var startMinute: Int
    /// At or before `startMinute`, it is a time on the next day.
    var endMinute: Int

    var endsNextDay: Bool { endMinute <= startMinute }

    /// Whether the wearer sleeps after it, in the daytime: it runs past midnight, or starts so
    /// early that the night before it was not a night's sleep.
    var isNight: Bool { endsNextDay || startMinute < Self.earliestDayStart }

    static let earliestDayStart = 3 * 60

    /// When the one that starts on `date` ends.
    func end(on date: ShiftDate, in zone: TimeZone) -> Date {
        date.adding(endsNextDay ? 1 : 0).at(minute: endMinute, in: zone)
    }

    var isValid: Bool {
        let day = 0..<(24 * 60)
        return day.contains(startMinute) && day.contains(endMinute)
    }
}

/// What the wearer does on one date.
enum ShiftDay: Codable, Equatable, Sendable {
    case off
    case shift(ShiftTimes)

    var times: ShiftTimes? {
        if case .shift(let times) = self { return times }
        return nil
    }
}

/// A repeating run of days. A plain working week is one of seven.
struct ShiftPattern: Codable, Equatable, Sendable {
    static let lengths = 1...56

    var days: [ShiftDay]
    /// The date `days[0]` falls on, and the first date the pattern says anything about.
    var anchor: ShiftDate

    var isValid: Bool {
        Self.lengths.contains(days.count) && days.allSatisfy { $0.times?.isValid ?? true }
    }

    /// Nil before the pattern starts.
    func day(on date: ShiftDate) -> ShiftDay? {
        let offset = date.days(since: anchor)
        guard offset >= 0, !days.isEmpty else { return nil }
        return days[offset % days.count]
    }

    /// The shifts in it, each once, in the order they come.
    var shifts: [ShiftTimes] {
        days.compactMap(\.times).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Its days with the same ones next to each other counted together.
    var runs: [(day: ShiftDay, count: Int)] {
        days.reduce(into: []) { runs, day in
            if let last = runs.last, last.day == day { runs[runs.count - 1].count += 1 } else { runs.append((day, 1)) }
        }
    }
}

/// The wearer's shifts: the pattern, and the dates that differ from it (a swap, leave, an extra shift).
struct ShiftPlan: Codable, Equatable, Sendable {
    /// How long a changed date is kept once it has passed.
    static let changeKeptDays = 60

    struct Change: Codable, Equatable, Sendable {
        let date: ShiftDate
        let day: ShiftDay
    }

    var pattern: ShiftPattern
    private(set) var changes: [Change] = []
    /// How long before a shift the briefing comes.
    var briefingLeadMinutes = 90
    /// Whether quiet hours move with the shifts, or stay at the times the wearer set.
    var quietHoursFollowShifts = true

    init(pattern: ShiftPattern) {
        self.pattern = pattern
    }

    var isValid: Bool {
        pattern.isValid && changes.allSatisfy { $0.day.times?.isValid ?? true }
            && (0...12 * 60).contains(briefingLeadMinutes)
    }

    /// What `date` holds: its change if it has one, else the pattern's day. Nil when neither says.
    func day(on date: ShiftDate) -> ShiftDay? {
        changes.last { $0.date == date }?.day ?? pattern.day(on: date)
    }

    func isChanged(_ date: ShiftDate) -> Bool { changes.contains { $0.date == date } }

    /// Change one date. The pattern carries on around it as before. Changed to what the pattern has
    /// there anyway, it is no change.
    mutating func change(_ date: ShiftDate, to day: ShiftDay) {
        restore(date)
        guard pattern.day(on: date) != day else { return }
        changes.append(Change(date: date, day: day))
        changes.sort { $0.date < $1.date }
    }

    /// Back to what the pattern has on that date.
    mutating func restore(_ date: ShiftDate) {
        changes.removeAll { $0.date == date }
    }

    /// The first date from `date` on that `isWanted`, looking a little over a year ahead.
    func first(from date: ShiftDate, where isWanted: (ShiftDay) -> Bool) -> ShiftDate? {
        (0..<430).lazy.map(date.adding).first { self.day(on: $0).map(isWanted) ?? false }
    }

    /// Without the changes that are long past.
    func pruned(today: ShiftDate) -> ShiftPlan {
        var kept = self
        kept.changes.removeAll { today.days(since: $0.date) > Self.changeKeptDays }
        return kept
    }
}
