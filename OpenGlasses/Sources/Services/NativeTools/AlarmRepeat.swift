import Foundation

/// The days an alarm repeats on (Plan JH). Never empty: an alarm that rings once has no repeat.
struct AlarmRepeat: Equatable, Sendable {
    /// Weekdays as `Calendar` numbers them: 1 is Sunday, 7 is Saturday.
    let weekdays: Set<Int>

    /// Nil when no day is named.
    init?(weekdays: Set<Int>) {
        let real = weekdays.intersection(1...7)
        guard !real.isEmpty else { return nil }
        self.weekdays = real
    }

    private init(known: Set<Int>) { weekdays = known }

    static let everyDay = AlarmRepeat(known: [1, 2, 3, 4, 5, 6, 7])
    static let weekdaysOnly = AlarmRepeat(known: [2, 3, 4, 5, 6])
    static let weekend = AlarmRepeat(known: [1, 7])

    // MARK: - Foundation's weekdays, for AlarmKit

    private static let localeOrder: [Locale.Weekday] = [
        .sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday,
    ]

    init?(localeWeekdays: [Locale.Weekday]) {
        self.init(weekdays: Set(localeWeekdays.compactMap { Self.localeOrder.firstIndex(of: $0).map { $0 + 1 } }))
    }

    var localeWeekdays: [Locale.Weekday] { weekdays.sorted().map { Self.localeOrder[$0 - 1] } }

    // MARK: - When and in words

    /// The first time after `now` that an alarm at this time rings on one of these days.
    func nextRing(hour: Int, minute: Int, after now: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let ring = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                  ring > now else { continue }
            return ring
        }
        return nil
    }

    private static let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// "every day", "every weekday", "every Monday, Wednesday and Friday". Read by the model.
    var phrase: String {
        if self == .everyDay { return "every day" }
        if self == .weekdaysOnly { return "every weekday" }
        // Monday first, as people say it.
        let said = weekdays.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { Self.names[$0 - 1] }
        guard let last = said.last, said.count > 1 else { return "every \(said.first ?? "day")" }
        return "every \(said.dropLast().joined(separator: ", ")) and \(last)"
    }

    // MARK: - Reading the model's argument

    enum Reading: Equatable {
        /// Nothing asked for: the alarm rings once.
        case once
        case days(AlarmRepeat)
        /// Something was asked for that is not a set of weekdays ("every other day"). It is never
        /// read as once, or the wearer would miss every ring after the first.
        case unreadable(String)
    }

    static func read(_ argument: Any?) -> Reading {
        switch argument {
        case nil, is NSNull: return .once
        case let text as String: return read(text: text)
        case let list as [Any]:
            let days = list.compactMap { $0 as? String }
            guard days.count == list.count else { return .unreadable("\(list)") }
            return read(text: days.joined(separator: ", "))
        case let flag as Bool where !flag: return .once
        case let other?: return .unreadable("\(other)")
        }
    }

    private static func read(text: String) -> Reading {
        let words = text.lowercased()
            .replacingOccurrences(of: "[-\u{2013}\u{2014}]", with: " to ", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:week|work|working) ?days?\b"#, with: "weekday", options: .regularExpression)
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty && !fillers.contains($0) }
        if words.isEmpty {
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .once : .unreadable(text)
        }
        if words.count == 1, onceWords.contains(words[0]) { return .once }

        var found: Set<Int> = []
        var index = 0
        while index < words.count {
            let word = words[index]
            if let start = weekday(named: word) {
                if index + 2 < words.count, rangeWords.contains(words[index + 1]),
                   let end = weekday(named: words[index + 2]) {
                    var day = start
                    found.insert(day)
                    while day != end { day = day % 7 + 1; found.insert(day) }
                    index += 3
                    continue
                }
                found.insert(start)
            } else if let group = groups[word] {
                found.formUnion(group.weekdays)
            } else {
                return .unreadable(text)
            }
            index += 1
        }
        return AlarmRepeat(weekdays: found).map(Reading.days) ?? .unreadable(text)
    }

    /// A day by its English name, short or long: the tool asks the model for those.
    static func weekday(named word: String) -> Int? {
        let word = word.lowercased()
        guard word.count >= 3 else { return nil }
        let singular = word.hasSuffix("days") ? String(word.dropLast()) : word
        if let whole = names.firstIndex(where: { $0.lowercased() == singular }) { return whole + 1 }
        return shortNames[singular]
    }

    private static let shortNames = ["sun": 1, "mon": 2, "tue": 3, "tues": 3, "wed": 4, "weds": 4,
                                     "thu": 5, "thur": 5, "thurs": 5, "fri": 6, "sat": 7]
    private static let groups: [String: AlarmRepeat] = [
        "weekday": .weekdaysOnly, "weekend": .weekend, "weekends": .weekend,
        "day": .everyDay, "daily": .everyDay, "everyday": .everyDay,
    ]
    private static let fillers: Set<String> = ["every", "each", "on", "and", "the", "weekly"]
    private static let rangeWords: Set<String> = ["to", "through", "thru", "until", "till"]
    private static let onceWords: Set<String> = ["once", "never", "none", "no", "false"]
}
