import Foundation

/// Reads what the `keep_asking` tool was given into a reminder, or into the question to ask back.
enum KeepAskingRequest {

    enum Reading: Equatable {
        case reminder(KeepAskingReminder, notes: [String])
        case problem(String)
    }

    static func read(_ args: [String: Any], now: Date, calendar: Calendar) -> Reading {
        let title = KeepAskingReminder.cleanTitle(args["title"] as? String ?? "")
        guard !title.isEmpty else { return .problem("What should I keep asking about?") }
        var notes: [String] = []

        var interval = KeepAskingReminder.usualInterval
        if let given = args["interval_minutes"], !isBlank(given) {
            guard let minutes = number(given), minutes > 0 else {
                return .problem("I couldn't read how often to ask. Give interval_minutes as a number of minutes.")
            }
            interval = minutes
            if minutes < KeepAskingReminder.shortestInterval {
                interval = KeepAskingReminder.shortestInterval
                notes.append("Every \(interval) minutes is as often as I can ask.")
            }
            interval = min(interval, KeepAskingReminder.lastMinute)
        }

        let weekdays: [Int]?
        switch readWeekdays(args["days"]) {
        case .unreadable: return .problem("I couldn't read the days. Use 'once', 'weekdays', 'every day' or day names.")
        case .once: weekdays = nil
        case .weekly(let list): weekdays = list
        }

        let first: Int
        let firstText = text(args["first_ask"])
        let nowMinutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        if let firstText {
            guard let time = CalendarWhen.time(firstText) else {
                return .problem("I couldn't read \"\(firstText)\" as a time. Give first_ask like '7:15' or '7:15am'.")
            }
            first = time.hour * 60 + time.minute
        } else {
            guard weekdays == nil, text(args["date"]) == nil else {
                return .problem("What time should I first ask?")
            }
            first = nowMinutes + interval
            guard first <= KeepAskingReminder.lastMinute else {
                return .problem("It's too late in the day to start asking. What time should I first ask, and on which day?")
            }
        }

        var deadline: Int?
        if let deadlineText = text(args["deadline"]) {
            guard let time = CalendarWhen.time(deadlineText) else {
                return .problem("I couldn't read \"\(deadlineText)\" as a time. Give deadline like '8:15' or '8:15am'.")
            }
            let minutes = time.hour * 60 + time.minute
            guard minutes >= first else {
                return .problem("The deadline has to be later than the first ask, on the same day.")
            }
            deadline = minutes
        }

        let days: KeepAskingDays
        if let weekdays {
            var except: [String] = []
            for entry in list(args["except"]) {
                guard let date = CalendarWhen.day(entry, now: now, calendar: calendar) else {
                    return .problem("I couldn't read \"\(entry)\" as a day to leave out. Give dates like '2026-03-18'.")
                }
                except.append(KeepAskingDay.key(for: date, calendar: calendar))
            }
            days = .weekly(weekdays: weekdays, except: Array(Set(except)).sorted())
        } else if let dateText = text(args["date"]) {
            guard let date = CalendarWhen.day(dateText, now: now, calendar: calendar) else {
                return .problem("I couldn't read \"\(dateText)\" as a day. Give date like '2026-03-18' or 'tomorrow'.")
            }
            days = .once(day: KeepAskingDay.key(for: date, calendar: calendar))
        } else {
            // No day given: today while any ask is still to come, else tomorrow.
            let today = KeepAskingReminder(title: title, firstAsk: first, interval: interval, deadline: deadline,
                                           days: .once(day: KeepAskingDay.key(for: now, calendar: calendar)), createdAt: now)
            if KeepAskingPlanner.nextAsk(today, now: now, calendar: calendar) != nil {
                days = today.days
            } else {
                let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(24 * 60 * 60)
                days = .once(day: KeepAskingDay.key(for: tomorrow, calendar: calendar))
            }
        }

        let reminder = KeepAskingReminder(title: title, firstAsk: first, interval: interval, deadline: deadline,
                                          days: days, createdAt: now)
        guard KeepAskingPlanner.nextAsk(reminder, now: now, calendar: calendar) != nil else {
            if case .weekly = days { return .problem("Every one of those days is left out, so it would never ask.") }
            return .problem("That time has already passed. When should I ask?")
        }
        return .reminder(reminder, notes: notes)
    }

    // MARK: Days

    enum Weekdays: Equatable { case once, weekly([Int]), unreadable }

    static func readWeekdays(_ value: Any?) -> Weekdays {
        let words = list(value).flatMap { $0.lowercased().components(separatedBy: " and ") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !words.isEmpty, words != ["once"] else { return .once }
        var found: Set<Int> = []
        for word in words {
            var name = word
            for lead in ["on ", "every ", "each "] where name.hasPrefix(lead) { name = String(name.dropFirst(lead.count)) }
            switch name {
            case "weekday", "weekdays", "workdays", "school days": found.formUnion(KeepAskingDays.monToFri)
            case "weekend", "weekends": found.formUnion([1, 7])
            case "day", "daily", "days", "everyday", "all": found.formUnion(KeepAskingDays.everyDay)
            default:
                if name.count > 6, name.hasSuffix("s") { name = String(name.dropLast()) }
                let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
                guard name.count >= 3, let index = names.firstIndex(where: { $0.hasPrefix(name) }) else { return .unreadable }
                found.insert(index + 1)
            }
        }
        return .weekly(found.sorted())
    }

    // MARK: Values as a model writes them

    /// A list given as an array or as one string with commas.
    static func list(_ value: Any?) -> [String] {
        let raw: [String]
        if let array = value as? [Any] {
            raw = array.compactMap { $0 as? String }
        } else if let string = value as? String {
            raw = string.components(separatedBy: ",")
        } else {
            raw = []
        }
        return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    static func number(_ value: Any) -> Int? {
        if let int = value as? Int { return int }
        if let double = value as? Double { return double.isFinite && abs(double) < 1_000_000 ? Int(double.rounded()) : nil }
        return (value as? String).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    static func text(_ value: Any?) -> String? {
        let words = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return words.isEmpty ? nil : words
    }

    private static func isBlank(_ value: Any) -> Bool { (value as? String).map { text($0) == nil } ?? (value is NSNull) }
}

/// Days and times as a reply says them.
struct KeepAskingWords {
    let now: Date
    let calendar: Calendar

    init(now: Date, calendar: Calendar) {
        self.now = now
        self.calendar = calendar
    }

    private var locale: Locale { calendar.locale ?? .autoupdatingCurrent }

    func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    func time(minutes: Int) -> String {
        let day = calendar.startOfDay(for: now)
        return time(calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day)
    }

    /// "Thu 5 Mar", in the phone's own order.
    func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter.string(from: date)
    }

    func isToday(_ date: Date) -> Bool { calendar.isDate(date, inSameDayAs: now) }

    func isTomorrow(_ date: Date) -> Bool {
        calendar.date(byAdding: .day, value: 1, to: now).map { calendar.isDate(date, inSameDayAs: $0) } ?? false
    }
}
