import Foundation

/// Which alarm "cancel my 7 am alarm" means (Plan JH). Pure: it is handed the alarms that are set
/// and says which one was named, or why none was.
///
/// Cancelling the wrong alarm is heard only when it does not ring, so nothing here guesses: one
/// match is cancelled, several are asked about, and none is said with what is set.
struct AlarmSelection: Equatable {
    var hour: Int?
    var minute: Int?
    var label: String?
    /// The one day the wearer named, if they did.
    var day: Date?
    var repeats: AlarmRepeat?

    enum Outcome: Equatable {
        /// These are the alarm. More than one only when they are the same alarm set twice.
        case found([ScheduledAlarm])
        case nothingSet
        case noMatch
        case several([ScheduledAlarm])
        /// One day was named and the alarm repeats. Cancelling it would stop it on every day.
        case repeatsBeyondThatDay(ScheduledAlarm)
    }

    /// "Alarm" says nothing about which.
    private var usableLabel: String? {
        let words = Self.words(label ?? "")
        return words.isEmpty || words.allSatisfy(Self.genericWords.contains) ? nil : words.joined(separator: " ")
    }

    func choose(from alarms: [ScheduledAlarm], calendar: Calendar = .current) -> Outcome {
        guard !alarms.isEmpty else { return .nothingSet }
        var matches = alarms.filter { fits($0, calendar: calendar) }
        if let wanted = usableLabel {
            let exact = matches.filter { Self.words($0.label).joined(separator: " ") == wanted }
            matches = exact.isEmpty ? matches.filter { Self.names($0.label, wanted) } : exact
        }
        guard let first = matches.first else { return .noMatch }
        guard matches.allSatisfy({ Self.isSame($0, first, calendar: calendar) }) else { return .several(matches) }
        if day != nil, first.repeats != nil { return .repeatsBeyondThatDay(first) }
        return .found(matches)
    }

    private func fits(_ alarm: ScheduledAlarm, calendar: Calendar) -> Bool {
        if let hour, let minute {
            let time = calendar.dateComponents([.hour, .minute], from: alarm.date)
            guard time.hour == hour, time.minute == minute else { return false }
        }
        if let repeats, alarm.repeats != repeats { return false }
        if let day {
            if let days = alarm.repeats {
                return days.weekdays.contains(calendar.component(.weekday, from: day))
            }
            return calendar.isDate(alarm.date, inSameDayAs: day)
        }
        return true
    }

    /// The same alarm set twice: nothing the wearer could say would tell them apart.
    private static func isSame(_ a: ScheduledAlarm, _ b: ScheduledAlarm, calendar: Calendar) -> Bool {
        words(a.label) == words(b.label)
            && a.isAsPlanned(AlarmPlan(label: b.label, date: b.date, repeats: b.repeats), calendar: calendar)
    }

    /// Whether either label holds the other as whole words: "pills" and "Take pills".
    private static func names(_ label: String, _ wanted: String) -> Bool {
        let label = " \(words(label).joined(separator: " ")) ", wanted = " \(wanted) "
        guard label.count > 2 else { return false }
        return label.contains(wanted) || wanted.contains(label)
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    private static let genericWords: Set<String> = ["alarm", "alarms", "the", "my"]
}
