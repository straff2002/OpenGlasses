import Foundation

/// Shifts in words, in the phone's language: the question before a pattern is saved, and the rows of
/// the Shifts screen (Plan PS P2).
struct ShiftWords {
    let now: Date
    let calendar: Calendar

    /// More runs than this are too long to listen to: the question then points at the card.
    static let mostSpokenRuns = 8

    private var today: ShiftDate { ShiftDate(now, in: calendar.timeZone) }

    // MARK: Times and days

    func time(_ minute: Int) -> String {
        // Any date without a clock change on it: only the time is shown.
        time(ShiftDate("2001-01-01")?.at(minute: minute, in: .gmt) ?? now, in: .gmt)
    }

    func time(at moment: Date) -> String { time(moment, in: calendar.timeZone) }

    private func time(_ moment: Date, in zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: moment)
    }

    /// "nights, 7:00 PM to 7:00 AM", or only the times when it has no name.
    func shift(_ times: ShiftTimes) -> String {
        let start = time(times.startMinute), end = time(times.endMinute)
        guard let name = times.name else {
            return String(localized: "\(start) to \(end)", comment: "Shifts: when a shift starts and ends, e.g. 7:00 PM to 7:00 AM.")
        }
        return String(localized: "\(name), \(start) to \(end)",
                      comment: "Shifts: the wearer's own name for a shift, then when it starts and ends, e.g. nights, 7:00 PM to 7:00 AM.")
    }

    /// A day without work, on its own in a list or a picker.
    static var dayOff: String {
        String(localized: "Off (a day without work)", defaultValue: "Off",
               comment: "Shifts: a day without work, on its own in a list. The English is only the word Off.")
    }

    func day(_ day: ShiftDay) -> String {
        // A key of its own: "off" is also a switch that is off, and other languages say the two differently.
        day.times.map(shift) ?? String(localized: "off (a day without work)", defaultValue: "off",
                                       comment: "Shifts: a day without work, after the day's name. The English is only the word off.")
    }

    /// "Monday, January 4", with the year once it could be taken for another.
    func date(_ date: ShiftDate) -> String {
        text(date, abs(date.days(since: today)) > 180 ? "EEEEdMMMMy" : "EEEEdMMMM")
    }

    /// "Today", "Tomorrow", "Fri, Jan 8".
    func row(_ date: ShiftDate) -> String {
        switch date.days(since: today) {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Tomorrow")
        default: return text(date, "EEEdMMM")
        }
    }

    private func text(_ date: ShiftDate, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = .gmt
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date.at(minute: 12 * 60, in: .gmt))
    }

    private var locale: Locale { calendar.locale ?? .autoupdatingCurrent }

    // MARK: The pattern

    /// "From Monday, January 4: nights, 7:00 PM to 7:00 AM, for 4 days; 4 days off. Then it repeats."
    func pattern(_ pattern: ShiftPattern) -> String {
        if pattern.days.count == 7 { return week(pattern) }
        let runs = pattern.runs.map { run -> String in
            guard let times = run.day.times else {
                return run.count == 1 ? String(localized: "one day off", comment: "Shifts: part of a pattern.")
                    : String(localized: "\(run.count) days off", comment: "Shifts: part of a pattern. Always more than one.")
            }
            return run.count == 1
                ? String(localized: "\(shift(times)), for one day", comment: "Shifts: part of a pattern. The value is a shift with its times.")
                : String(localized: "\(shift(times)), for \(run.count) days",
                         comment: "Shifts: part of a pattern. The first value is a shift with its times. Always more than one day.")
        }
        return String(localized: "From \(date(pattern.anchor)): \(runs.joined(separator: "; ")). Then it repeats.",
                      comment: "Shifts: the whole pattern. The first value is a date, the second its parts in order.")
    }

    private func week(_ pattern: ShiftPattern) -> String {
        var order: [ShiftTimes] = [], weekdays: [[Int]] = []
        // Monday first, as the list is said.
        for offset in 0..<7 {
            let weekday = (offset + 1) % 7 + 1
            guard let index = (0..<7).first(where: { pattern.anchor.adding($0).weekday == weekday }),
                  let times = pattern.days[index].times else { continue }
            if let known = order.firstIndex(of: times) { weekdays[known].append(offset) } else {
                order.append(times)
                weekdays.append([offset])
            }
        }
        let parts = zip(order, weekdays).map { times, offsets in
            String(localized: "\(names(offsets)), \(shift(times))",
                   comment: "Shifts: the weekdays, then the shift on them, e.g. Monday to Friday, 9:00 AM to 5:00 PM.")
        }
        return String(localized: "Every week from \(date(pattern.anchor)): \(parts.joined(separator: "; ")).",
                      comment: "Shifts: a working week. The first value is a date, the second its days and times.")
    }

    /// "Monday to Friday", "Monday, Wednesday, and Friday". Offsets are days after Monday.
    private func names(_ offsets: [Int]) -> String {
        var symbols = Calendar(identifier: .gregorian)
        symbols.locale = locale
        let names = offsets.map { symbols.standaloneWeekdaySymbols[($0 + 1) % 7] }
        if offsets.count > 2, let first = names.first, let last = names.last, offsets[offsets.count - 1] - offsets[0] == offsets.count - 1 {
            return String(localized: "\(first) to \(last)", comment: "Shifts: a run of weekdays, e.g. Monday to Friday.")
        }
        let list = ListFormatter()
        list.locale = locale
        return list.string(from: names) ?? names.joined(separator: ", ")
    }

    // MARK: Questions

    /// What the card shows before a pattern is saved. `replacing`: there is one already.
    func question(_ pattern: ShiftPattern, replacing: Bool) -> String {
        let words = self.pattern(pattern)
        return replacing
            ? String(localized: "\(words) This replaces the shifts you have now. Is that right?",
                     comment: "Shifts: asked before a pattern is saved. The value is the whole pattern, in sentences.")
            : String(localized: "\(words) Is that right?",
                     comment: "Shifts: asked before a pattern is saved. The value is the whole pattern, in sentences.")
    }

    /// The same, said aloud: a roster too long to listen to is read on the phone.
    func spokenQuestion(_ pattern: ShiftPattern, replacing: Bool) -> String {
        guard pattern.days.count != 7, pattern.runs.count > Self.mostSpokenRuns else {
            return question(pattern, replacing: replacing)
        }
        return String(localized: "Your shifts repeat every \(pattern.days.count) days from \(date(pattern.anchor)). They're on your phone to check. Are they right?",
                      comment: "Shifts: said before a long pattern is saved. Always more than one day.")
    }

    var clearQuestion: String {
        String(localized: "Remove your shifts? My Day goes back to its usual times.", comment: "Shifts: asked before the pattern is removed.")
    }
}
