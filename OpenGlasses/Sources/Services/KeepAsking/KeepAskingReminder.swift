import Foundation

// MARK: - Keep asking until it's done (Plan LG)
//
// "Every weekday at 7:15, keep asking me until I've taken my tablets": a first ask, a gap, a
// deadline, and the days it applies to. A day's asking ends when the wearer says it is done, says to
// stop for today, or the deadline passes. The next matching day always starts afresh.
//
// Pure values. A day is its key in the wearer's own calendar day ("2026-03-18"), and a time is
// minutes after midnight, so a reminder set for 7:15 is 7:15 wherever the phone is.

/// How one day's asking ended.
struct KeepAskingOutcome: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// The wearer said it is done.
        case done
        /// The wearer said to stop for that day.
        case stopped
        /// The deadline passed with no answer.
        case missed
    }

    let day: String
    let kind: Kind
    let at: Date
}

/// The days a reminder asks on.
enum KeepAskingDays: Equatable, Sendable {
    case once(day: String)
    /// Weekday numbers as `Calendar` counts them (1 is Sunday), sorted, and days left out.
    case weekly(weekdays: [Int], except: [String])

    static let monToFri = [2, 3, 4, 5, 6]
    static let everyDay = [1, 2, 3, 4, 5, 6, 7]
}

extension KeepAskingDays: Codable {
    private enum CodingKeys: String, CodingKey { case once, weekdays, except }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let day = try container.decodeIfPresent(String.self, forKey: .once) {
            guard KeepAskingDay.isKey(day) else {
                throw DecodingError.dataCorruptedError(forKey: .once, in: container, debugDescription: "Not a day")
            }
            self = .once(day: day)
            return
        }
        let weekdays = try container.decode([Int].self, forKey: .weekdays)
        guard !weekdays.isEmpty, weekdays.allSatisfy({ (1...7).contains($0) }) else {
            throw DecodingError.dataCorruptedError(forKey: .weekdays, in: container, debugDescription: "Not weekdays")
        }
        self = .weekly(weekdays: Array(Set(weekdays)).sorted(),
                       except: try container.decode([String].self, forKey: .except))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .once(let day):
            try container.encode(day, forKey: .once)
        case .weekly(let weekdays, let except):
            try container.encode(weekdays, forKey: .weekdays)
            try container.encode(except, forKey: .except)
        }
    }
}

/// A day's key and back. Gregorian, whatever calendar the phone shows, in the given time zone.
enum KeepAskingDay {
    static func key(for date: Date, calendar: Calendar) -> String {
        let parts = gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The start of the day a key names, or nil when it names none.
    static func start(of key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard isKey(key), let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let days = gregorian(calendar)
        guard let date = days.date(from: DateComponents(year: year, month: month, day: day)),
              self.key(for: date, calendar: calendar) == key else { return nil }
        return days.startOfDay(for: date)
    }

    static func isKey(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        return parts.map(\.count) == [4, 2, 2] && parts.joined().allSatisfy { ("0"..."9").contains($0) }
    }

    static func gregorian(_ calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }
}

/// One thing to keep asking about.
struct KeepAskingReminder: Codable, Equatable, Identifiable, Sendable {
    static let titleLength = 120
    static let asksADay = 12
    static let shortestInterval = 5
    static let usualInterval = 10
    /// How long it asks for when no deadline is given.
    static let usualSpan = 60
    static let lastMinute = 23 * 60 + 59
    /// How many days' outcomes are kept.
    static let outcomeDays = 14

    let id: UUID
    let title: String
    let firstAsk: Int
    let interval: Int
    let deadline: Int
    var days: KeepAskingDays
    let createdAt: Date
    var outcomes: [KeepAskingOutcome]

    init(id: UUID = UUID(), title: String, firstAsk: Int, interval: Int = usualInterval, deadline: Int? = nil,
         days: KeepAskingDays, createdAt: Date, outcomes: [KeepAskingOutcome] = []) {
        self.id = id
        self.title = Self.cleanTitle(title)
        self.firstAsk = firstAsk
        self.interval = max(Self.shortestInterval, interval)
        self.deadline = deadline ?? min(firstAsk + Self.usualSpan, Self.lastMinute)
        self.days = days
        self.createdAt = createdAt
        self.outcomes = outcomes
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, firstAsk, interval, deadline, days, createdAt, outcomes
    }

    /// Strict: a record whose times make no sense is refused, never repaired into a different one.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        firstAsk = try container.decode(Int.self, forKey: .firstAsk)
        interval = try container.decode(Int.self, forKey: .interval)
        deadline = try container.decode(Int.self, forKey: .deadline)
        days = try container.decode(KeepAskingDays.self, forKey: .days)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        outcomes = try container.decode([KeepAskingOutcome].self, forKey: .outcomes)
        guard !title.isEmpty, interval >= Self.shortestInterval,
              (0...Self.lastMinute).contains(firstAsk), (firstAsk...Self.lastMinute).contains(deadline) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a schedule"))
        }
    }

    /// The minutes after midnight it asks at: the first ask, then every interval up to the deadline,
    /// at most `asksADay`.
    var askMinutes: [Int] {
        Array(stride(from: firstAsk, through: deadline, by: interval).prefix(Self.asksADay))
    }

    /// Whether the day's limit ends the asking before the deadline.
    var isCutShort: Bool { (deadline - firstAsk) / interval + 1 > Self.asksADay }

    func outcome(on day: String) -> KeepAskingOutcome.Kind? {
        outcomes.last { $0.day == day }?.kind
    }

    /// Whether the asking on `day` is over for good: done, or stopped. A missed day can still be done.
    func isSettled(on day: String) -> Bool {
        switch outcome(on: day) {
        case .done, .stopped: return true
        case .missed, nil: return false
        }
    }

    /// Whether `day` (any moment of it) is one of its days, whatever became of it.
    func applies(on date: Date, calendar: Calendar) -> Bool {
        let key = KeepAskingDay.key(for: date, calendar: calendar)
        switch days {
        case .once(let day): return day == key
        case .weekly(let weekdays, let except):
            return weekdays.contains(calendar.component(.weekday, from: date)) && !except.contains(key)
        }
    }

    /// Same words, times and gap: adding it again only changes its days.
    func hasSameSchedule(as other: KeepAskingReminder) -> Bool {
        Self.folded(title) == Self.folded(other.title) && firstAsk == other.firstAsk
            && interval == other.interval && deadline == other.deadline
    }

    /// One line, no closing punctuation, at most `titleLength`.
    static func cleanTitle(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let bare = line.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!?"))
        return String(bare.prefix(titleLength)).trimmingCharacters(in: .whitespaces)
    }

    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }
}

/// Which reminder and which day a notification is about, as the notification centre keeps it: ids
/// and a date, never the words.
enum KeepAskingIdentity {
    static let prefix = "keepasking."

    /// What a button press carries back.
    static func subject(_ id: UUID, day: String) -> String { "\(id.uuidString.lowercased()).\(day)" }

    static func identifier(_ id: UUID, day: String, index: Int) -> String {
        "\(prefix)\(subject(id, day: day)).\(index)"
    }

    /// Every identifier a day's asks can have, so a press can take them away without asking first.
    static func identifiers(_ id: UUID, day: String) -> [String] {
        (0..<KeepAskingReminder.asksADay).map { identifier(id, day: day, index: $0) }
    }

    static func parse(subject: String?) -> (id: UUID, day: String)? {
        guard let parts = subject?.split(separator: ".", omittingEmptySubsequences: false), parts.count == 2,
              let id = UUID(uuidString: String(parts[0])), KeepAskingDay.isKey(String(parts[1])) else { return nil }
        return (id, String(parts[1]))
    }

    static func parse(identifier: String) -> (id: UUID, day: String)? {
        guard identifier.hasPrefix(prefix),
              let end = identifier.lastIndex(of: "."), end > identifier.startIndex else { return nil }
        let start = identifier.index(identifier.startIndex, offsetBy: prefix.count)
        guard start < end else { return nil }
        return parse(subject: String(identifier[start..<end]))
    }
}
