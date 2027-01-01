import Foundation

/// Reads what the `shifts` tool was given into a pattern, a day or a date, or into the words to ask
/// back with (Plan PS P2). A part it can't read is never guessed at or left out.
enum ShiftRequest {

    struct Problem: Error, Equatable {
        let words: String
    }

    /// How far from today a pattern may start: a wrong year would otherwise be read back unnoticed.
    static let furthestStartDays = 366
    static let longestName = 24

    // MARK: The pattern

    /// `cycle`: "4 nights 19:00-07:00, 4 off, 4 days 07:00-19:00, 4 off", from `starts_on`.
    /// `week`: "monday to wednesday 07:00-15:00; thursday and friday 14:00-22:00"; the rest are off.
    static func pattern(_ args: [String: Any], today: ShiftDate, now: Date, calendar: Calendar) throws -> ShiftPattern {
        let cycle = parts(args["cycle"]), week = parts(args["week"])
        var start: ShiftDate?
        if let text = KeepAskingRequest.text(args["starts_on"]) {
            start = try date(text, now: now, calendar: calendar)
        }
        if let start, abs(start.days(since: today)) > furthestStartDays {
            throw Problem(words: "\(start.text) is more than a year away. Which date do the shifts start on?")
        }
        let days: [ShiftDay]
        switch (cycle.isEmpty, week.isEmpty) {
        case (true, true): throw Problem(words: "How do the shifts run: how many days of each, and from when to when?")
        case (false, false): throw Problem(words: "Give either cycle or week, not both.")
        case (false, true):
            guard start != nil else { throw Problem(words: "Which date does the first of those days fall on?") }
            days = try self.cycle(cycle)
        case (true, false):
            days = try self.week(week, from: start ?? today)
        }
        guard days.contains(where: { $0.times != nil }) else {
            throw Problem(words: "There is no shift in that, only days off. When do they work?")
        }
        guard ShiftPattern.lengths.contains(days.count) else {
            throw Problem(words: "That is \(days.count) days. A pattern can be \(ShiftPattern.lengths.upperBound) days at most.")
        }
        return ShiftPattern(days: days, anchor: start ?? today)
    }

    private static func cycle(_ parts: [String]) throws -> [ShiftDay] {
        let split = parts.flatMap {
            $0.replacingOccurrences(of: #"\b(?:and )?then\b"#, with: ",", options: [.regularExpression, .caseInsensitive])
                .components(separatedBy: CharacterSet(charactersIn: ",;\n"))
        }
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return try split.flatMap { part -> [ShiftDay] in
            // "4 PM 14:00-22:00" is four late shifts, and "4 pm to 10 pm" is a time with no count.
            guard try times(in: part[...])?.at.lowerBound != part.startIndex,
                  let lead = part.range(of: #"^\d{1,2}(?![\d:.])"#, options: .regularExpression),
                  let count = Int(part[lead]), count > 0 else {
                throw Problem(words: "I couldn't read \"\(part)\". Start each part with how many days, like '4 nights 19:00-07:00' or '4 off'.")
            }
            return Array(repeating: try day(String(part[lead.upperBound...]), known: []), count: count)
        }
    }

    private static func week(_ parts: [String], from start: ShiftDate) throws -> [ShiftDay] {
        var byWeekday: [Int: ShiftDay] = [:]
        for part in parts {
            var rest = part[...]
            while let range = try times(in: rest) {
                let named = String(rest[..<range.at.lowerBound])
                guard case .days(let weekdays) = AlarmRepeat.read(named) else {
                    throw Problem(words: "I couldn't read the days in \"\(part)\". Give them like 'monday to friday 09:00-17:00'.")
                }
                for weekday in weekdays.weekdays {
                    guard byWeekday[weekday] == nil else {
                        throw Problem(words: "One of those days is given twice. Which times are right?")
                    }
                    byWeekday[weekday] = .shift(ShiftTimes(startMinute: range.start, endMinute: range.end))
                }
                rest = rest[range.at.upperBound...]
            }
            let left = rest.trimmingCharacters(in: CharacterSet.letters.inverted)
            guard left.isEmpty || saysOff(left) else {
                throw Problem(words: "I couldn't read \"\(left)\". Give each day's times, like 'saturday 09:00-13:00'.")
            }
        }
        return (0..<7).map { byWeekday[start.adding($0).weekday] ?? .off }
    }

    // MARK: One day

    enum DayReading: Equatable {
        case day(ShiftDay)
        /// Whatever the pattern has on it.
        case usual
    }

    /// "off", "leave", "usual", "07:00-15:00", "nights 19:00-07:00", or the name of a shift in the pattern.
    static func change(_ value: Any?, plan: ShiftPlan) throws -> DayReading {
        guard let text = KeepAskingRequest.text(value) else {
            throw Problem(words: "What should that day be: off, or a shift from when to when?")
        }
        let folded = text.lowercased()
        if ["usual", "as usual", "normal", "pattern", "back to normal"].contains(folded) { return .usual }
        return .day(try day(text, known: plan.pattern.shifts))
    }

    private static func day(_ text: String, known: [ShiftTimes]) throws -> ShiftDay {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = try times(in: words[...]) else {
            // By name first: a shift can be called "day off cover".
            let wanted = name(words).map(foldedName)
            if let wanted, let match = known.first(where: { $0.name.map(foldedName) == wanted }) { return .shift(match) }
            if saysOff(words) { return .off }
            throw Problem(words: "I couldn't read \"\(words)\". Give its times, like '19:00-07:00', or say 'off'.")
        }
        let left = words[..<range.at.lowerBound] + " " + words[range.at.upperBound...]
        return .shift(ShiftTimes(name: name(String(left)), startMinute: range.start, endMinute: range.end))
    }

    private static let offWords: Set<String> = ["off", "rest", "free", "leave", "holiday", "vacation", "none"]

    private static func saysOff(_ text: String) -> Bool {
        !offWords.isDisjoint(with: text.lowercased().components(separatedBy: CharacterSet.letters.inverted))
    }

    private static let nameFillers: Set<String> = ["x", "×", "from", "at", "on", "of", "shift", "shifts"]

    /// What is left once the count and the times are gone: "nights". Nil when nothing is.
    private static func name(_ text: String) -> String? {
        let words = text.components(separatedBy: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "():,")))
            .filter { !$0.isEmpty && !nameFillers.contains($0.lowercased()) }
        let name = String(words.joined(separator: " ").prefix(longestName)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// "Nights", "night" and "night shift" are one name.
    private static func foldedName(_ name: String) -> String {
        let folded = name.lowercased()
        return folded.hasSuffix("s") ? String(folded.dropLast()) : folded
    }

    // MARK: Times

    private static let clock = #"(?:\d{1,2}(?:[:.]\d{2})?(?:\s*[ap]\.?m\b\.?)?|noon|midday|midnight)"#

    /// The first "19:00-07:00" or "7pm to 7am" in `text`.
    private static func times(in text: Substring) throws -> (start: Int, end: Int, at: Range<Substring.Index>)? {
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let join = #"\s*(?:-|–|—|\bto\b|\buntil\b|\btill\b)\s*"#
        guard let at = text.range(of: #"(?<![\d:.])"# + clock + join + clock, options: options),
              let middle = text[at].range(of: join, options: options) else { return nil }
        func minutes(_ words: Substring) throws -> Int {
            let word = words.trimmingCharacters(in: .whitespaces)
            guard let time = CalendarWhen.time(word == "24:00" ? "0:00" : word) else {
                throw Problem(words: "I couldn't read \"\(text[at])\" as times. Give them like '19:00-07:00'.")
            }
            return time.hour * 60 + time.minute
        }
        return (try minutes(text[at.lowerBound..<middle.lowerBound]), try minutes(text[middle.upperBound..<at.upperBound]), at)
    }

    // MARK: Dates

    static func date(_ value: Any?, missing: String = "Which day?", now: Date, calendar: Calendar) throws -> ShiftDate {
        guard let text = KeepAskingRequest.text(value) else { throw Problem(words: missing) }
        if let date = ShiftDate(text) { return date }
        guard let day = CalendarWhen.day(text, now: now, calendar: calendar) else {
            throw Problem(words: "I couldn't read \"\(text)\" as a day. Give it like '2027-01-04', 'tomorrow' or 'friday'.")
        }
        return ShiftDate(day, in: calendar.timeZone)
    }

    /// An array of strings, or one string.
    private static func parts(_ value: Any?) -> [String] {
        let raw = (value as? [Any])?.compactMap { $0 as? String } ?? (value as? String).map { [$0] } ?? []
        return raw.map { $0.replacingOccurrences(of: "[\u{00A0}\u{202F}]", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
