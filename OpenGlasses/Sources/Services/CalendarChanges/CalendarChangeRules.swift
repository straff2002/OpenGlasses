import Foundation

// MARK: - The calendar tool's rules, pure

/// Which event the wearer means, from words of its title.
enum CalendarEventFinder {

    /// Words said around a title rather than in it.
    private static let filler: Set<String> = ["the", "my", "a", "an", "our", "that", "this", "with", "at", "on", "for",
                                              "event", "meeting", "appointment", "calendar"]

    /// The events `words` fits: by the whole title, else by a title containing them, else by every
    /// word that carries meaning. Case and accents are folded.
    static func matches(_ words: String, in events: [CalendarEventDetails]) -> [CalendarEventDetails] {
        let wanted = tokens(words)
        guard !wanted.isEmpty else { return [] }
        let titled = events.map { (event: $0, tokens: tokens($0.title)) }

        // "The dentist" is the event called "Dentist".
        let phrases = [wanted, Array(wanted.drop { filler.contains($0) })].filter { !$0.isEmpty }
        for phrase in phrases {
            let exact = titled.filter { $0.tokens == phrase }
            if !exact.isEmpty { return exact.map(\.event) }
        }
        for phrase in phrases {
            let joined = phrase.joined(separator: " ")
            let containing = titled.filter { $0.tokens.joined(separator: " ").contains(joined) }
            if !containing.isEmpty { return containing.map(\.event) }
        }
        let meaning = wanted.filter { !filler.contains($0) }
        guard !meaning.isEmpty else { return [] }
        return titled.filter { entry in
            meaning.allSatisfy { word in entry.tokens.contains { $0.hasPrefix(word) } }
        }.map(\.event)
    }

    static func tokens(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }
}

/// Days and times as the model writes them.
enum CalendarWhen {

    /// The start of the day `text` names, or nil when it names none: "today", "tomorrow", a weekday
    /// (its next one after today), or a date `CalendarTool.resolveDate` reads.
    static func day(_ text: String, now: Date, calendar: Calendar) -> Date? {
        var words = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in ["on ", "this ", "next ", "the "] where words.hasPrefix(lead) {
            words = String(words.dropFirst(lead.count))
        }
        let today = calendar.startOfDay(for: now)
        switch words {
        case "": return nil
        case "today", "tonight": return today
        case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: today)
        case "day after tomorrow": return calendar.date(byAdding: .day, value: 2, to: today)
        default: break
        }
        if let weekday = weekday(words) {
            return calendar.nextDate(after: calendar.date(byAdding: .day, value: 1, to: today)?
                                        .addingTimeInterval(-1) ?? today,
                                     matching: DateComponents(weekday: weekday), matchingPolicy: .nextTime)
                .map { calendar.startOfDay(for: $0) }
        }
        // "2026-03-18T15:00": the day is the part before the time.
        if let split = splitDateAndTime(words) { words = split.date }
        if let date = CalendarTool.resolveDate(words, now: now, calendar: calendar) { return date }
        // The model writes English month names whatever language the phone is in.
        var english = calendar
        english.locale = Locale(identifier: "en_US_POSIX")
        return CalendarTool.resolveDate(words, now: now, calendar: english)
    }

    private static func weekday(_ word: String) -> Int? {
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        guard word.count >= 3 else { return nil }
        return names.firstIndex { $0.hasPrefix(word) }.map { $0 + 1 }
    }

    /// A date and a time written as one, "2026-03-18T15:00" or "2026-03-18 15:00"; nil for anything else.
    static func splitDateAndTime(_ text: String) -> (date: String, time: String)? {
        let words = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count > 11 else { return nil }
        let date = String(words.prefix(10))
        let mark = words.dropFirst(10).first
        guard mark == "t" || mark == " ", date.filter({ $0 == "-" }).count == 2,
              date.allSatisfy({ $0.isNumber || $0 == "-" }) else { return nil }
        return (date, String(words.dropFirst(11)))
    }

    /// "15:00", "3pm", "3:30 PM", "3.30 p.m.", "noon", or a date and time together. A bare number
    /// is not a time: "3" could be either end of the day.
    static func time(_ text: String) -> (hour: Int, minute: Int)? {
        var words = text.lowercased()
            .replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "a.m.", with: "am").replacingOccurrences(of: "p.m.", with: "pm")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if words.hasPrefix("at ") { words = String(words.dropFirst(3)) }
        if let split = splitDateAndTime(words) { words = split.time }
        switch words {
        case "noon", "midday", "12 noon": return (12, 0)
        case "midnight": return (0, 0)
        default: break
        }
        var half: String?
        for suffix in ["am", "pm"] where words.hasSuffix(suffix) {
            half = suffix
            words = String(words.dropLast(2)).trimmingCharacters(in: .whitespaces)
        }
        let mark: Character = words.contains(":") ? ":" : "."
        let parts = words.split(separator: mark, omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts.count > 1 || half != nil,
              parts.allSatisfy({ (1...2).contains($0.count) && $0.allSatisfy(\.isNumber) }),
              let hour = Int(parts[0]) else { return nil }
        var minute = 0
        if parts.count > 1 {
            guard parts[1].count == 2, let given = Int(parts[1]), given < 60 else { return nil }
            minute = given
        }
        guard let half else { return (0...23).contains(hour) ? (hour, minute) : nil }
        guard (1...12).contains(hour) else { return nil }
        return (hour % 12 + (half == "pm" ? 12 : 0), minute)
    }
}

/// Where a move puts an event.
enum CalendarMove {

    enum Refusal: Equatable {
        case allDayTakesOnlyADate
        case past
    }

    enum Target: Equatable {
        case to(start: Date, end: Date)
        case refused(Refusal)
    }

    /// The new start and end. What isn't given is kept: the length, the time of day when only a day
    /// is, the day when only a time is. Days and clock times go through `calendar`, so a move over
    /// a clock change keeps the time on the clock and the length in minutes.
    static func target(for event: CalendarEventDetails, day: Date?, time: (hour: Int, minute: Int)?,
                       minutes: Int?, now: Date, calendar: Calendar) -> Target {
        let oldDay = calendar.startOfDay(for: event.startDate)
        if event.isAllDay {
            guard time == nil, minutes == nil else { return .refused(.allDayTakesOnlyADate) }
            guard let day else { return .to(start: event.startDate, end: event.endDate) }
            guard day >= calendar.startOfDay(for: now) else { return .refused(.past) }
            let days = calendar.dateComponents([.day], from: oldDay, to: calendar.startOfDay(for: day)).day ?? 0
            guard let start = calendar.date(byAdding: .day, value: days, to: event.startDate),
                  let end = calendar.date(byAdding: .day, value: days, to: event.endDate) else {
                return .to(start: event.startDate, end: event.endDate)
            }
            return .to(start: start, end: end)
        }

        var start = event.startDate
        if day != nil || time != nil {
            let clock = calendar.dateComponents([.hour, .minute], from: event.startDate)
            let hour = time?.hour ?? clock.hour ?? 0
            let minute = time?.minute ?? clock.minute ?? 0
            let base = day.map { calendar.startOfDay(for: $0) } ?? oldDay
            start = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? event.startDate
        }
        // Only a new start can be in the past: making today's earlier meeting longer is fine.
        if abs(start.timeIntervalSince(event.startDate)) >= 1, start < now { return .refused(.past) }
        let length = minutes.map { TimeInterval($0 * 60) } ?? event.endDate.timeIntervalSince(event.startDate)
        return .to(start: start, end: start.addingTimeInterval(length))
    }
}

/// What else is on at the same time.
enum CalendarClash {

    /// The timed events that overlap `event`, earliest first. One that ends as this starts, or
    /// starts as it ends, does not overlap; nor does an all-day event, or one the wearer isn't
    /// going to.
    static func overlapping(_ event: CalendarEventDetails, in events: [CalendarEventDetails]) -> [CalendarEventDetails] {
        guard !event.isAllDay else { return [] }
        return events.filter { other in
            !other.isAllDay && other.takesTime && !other.occurrence.isSame(as: event.occurrence)
                && other.startDate < event.endDate && other.endDate > event.startDate
        }
        .sorted { $0.startDate < $1.startDate }
    }
}

/// The last change made by voice, for "undo that". Kept in memory only.
struct CalendarUndo: Equatable {
    enum Change: Equatable {
        case created(CalendarEventDetails)
        case changed(before: CalendarEventDetails, after: CalendarEventDetails, scope: CalendarChangeScope)
        case deleted(CalendarEventDetails)
        /// The last change was one that can't be put back. Kept so that "undo" never reaches past
        /// it to an older one.
        case cannotBeUndone
    }

    static let lifetime: TimeInterval = 30 * 60

    let change: Change
    let madeAt: Date

    func isLive(at now: Date) -> Bool {
        let age = now.timeIntervalSince(madeAt)
        return age >= 0 && age <= Self.lifetime
    }
}
