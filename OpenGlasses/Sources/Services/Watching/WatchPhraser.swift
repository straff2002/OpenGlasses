import Foundation

/// The words for what a watcher found (Plan JO). Fixed sentences around the wearer's own words and
/// the text that was found, which is quoted as it is.
enum WatchPhraser {

    /// One line, for saying aloud and for the digest.
    static func line(_ finding: WatchFinding, of watcher: Watcher, now: Date, calendar: Calendar,
                     locale: Locale = .current) -> String {
        let words = watcher.words
        guard let source = finding.source else {
            return String(localized: "Are you still waiting on \(words)? If not, tell me to stop watching for it.",
                          comment: "Asked once, after 30 days. The value is what the wearer is waiting for, e.g. a letter from the council.")
        }
        var line: String
        switch source {
        case .news:
            line = finding.publisher.map {
                String(localized: "News about \(words), from \($0): “\(finding.text)”",
                       comment: "The values are the topic the wearer asked about, who published the headline, and the headline.")
            } ?? String(localized: "News about \(words): “\(finding.text)”",
                        comment: "The values are the topic the wearer asked about and a headline.")
        case .calendar:
            line = finding.isCertain
                ? String(localized: "You're waiting on \(words). This is in your calendar: “\(entry(finding, now, calendar, locale))”",
                         comment: "The values are what the wearer is waiting for, and an event with its day.")
                : String(localized: "You're waiting on \(words). This might be it, in your calendar: “\(entry(finding, now, calendar, locale))”",
                         comment: "The values are what the wearer is waiting for, and an event with its day.")
        case .reminders:
            line = finding.isCertain
                ? String(localized: "You're waiting on \(words). This is in Reminders: “\(entry(finding, now, calendar, locale))”",
                         comment: "The values are what the wearer is waiting for, and a reminder. Reminders is Apple's app.")
                : String(localized: "You're waiting on \(words). This might be it, in Reminders: “\(entry(finding, now, calendar, locale))”",
                         comment: "The values are what the wearer is waiting for, and a reminder. Reminders is Apple's app.")
        case .email:
            line = finding.isCertain
                ? String(localized: "You're waiting on \(words). It looks like it came in an email.",
                         comment: "The value is what the wearer is waiting for, e.g. a letter from the council.")
                : String(localized: "You're waiting on \(words). An email might be it.",
                         comment: "The value is what the wearer is waiting for, e.g. a letter from the council.")
        case .notification:
            line = finding.isCertain
                ? String(localized: "You're waiting on \(words). It looks like it came in a notification.",
                         comment: "The value is what the wearer is waiting for. The notification is another app's.")
                : String(localized: "You're waiting on \(words). A notification might be it.",
                         comment: "The value is what the wearer is waiting for. The notification is another app's.")
        }
        if finding.others > 0 {
            line += " " + String(localized: "And \(finding.others) more.", comment: "After one thing that was found: how many others there are.")
        }
        return line
    }

    /// The heading over a finding's notification.
    static func heading(_ watcher: Watcher) -> String {
        switch watcher.kind {
        case .topic:
            return String(localized: "News: \(watcher.words)", comment: "A notification's title. The value is the topic the wearer asked about.")
        case .expectation:
            return String(localized: "Waiting on: \(watcher.words)",
                          comment: "A notification's title. The value is what the wearer is waiting for.")
        }
    }

    /// The finding alone, for a notification or a row that already names the watcher.
    static func body(_ finding: WatchFinding, now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        guard let source = finding.source else {
            return String(localized: "Are you still waiting? If not, tell me to stop watching for it.",
                          comment: "A notification under what the wearer is waiting for, sent once after 30 days.")
        }
        let found = entry(finding, now, calendar, locale)
        var line: String
        switch source {
        case .news: line = finding.publisher.map { "\(finding.text) (\($0))" } ?? finding.text
        case .calendar:
            line = finding.isCertain
                ? String(localized: "In your calendar: \(found)", comment: "Under what the wearer is waiting for. The value is an event with its day.")
                : String(localized: "This might be it, in your calendar: \(found)", comment: "Under what the wearer is waiting for. The value is an event with its day.")
        case .reminders:
            line = finding.isCertain
                ? String(localized: "In Reminders: \(found)", comment: "Under what the wearer is waiting for. The value is a reminder. Reminders is Apple's app.")
                : String(localized: "This might be it, in Reminders: \(found)", comment: "Under what the wearer is waiting for. The value is a reminder. Reminders is Apple's app.")
        case .email:
            line = finding.isCertain
                ? String(localized: "In an email", comment: "Under what the wearer is waiting for: where it was found.")
                : String(localized: "This might be it, in an email", comment: "Under what the wearer is waiting for: where something like it was found.")
        case .notification:
            line = finding.isCertain
                ? String(localized: "In a notification", comment: "Under what the wearer is waiting for: where it was found. The notification is another app's.")
                : String(localized: "This might be it, in a notification", comment: "Under what the wearer is waiting for: where something like it was found. The notification is another app's.")
        }
        if finding.others > 0 {
            line += " " + String(localized: "And \(finding.others) more.", comment: "After one thing that was found: how many others there are.")
        }
        return line
    }

    /// The one time an email's or a notification's words are shown: in the notification that tells of
    /// it. They are kept nowhere, so nothing else can hold them.
    static func message(_ finding: WatchFinding, shown: String) -> String {
        var line: String
        if finding.source == .email {
            line = finding.isCertain
                ? String(localized: "In an email: \(shown)", comment: "Under what the wearer is waiting for. The value is who the email is from and its subject.")
                : String(localized: "This might be it, in an email: \(shown)", comment: "Under what the wearer is waiting for. The value is who the email is from and its subject.")
        } else {
            line = finding.isCertain
                ? String(localized: "In a notification: \(shown)", comment: "Under what the wearer is waiting for. The value is another app's notification.")
                : String(localized: "This might be it, in a notification: \(shown)", comment: "Under what the wearer is waiting for. The value is another app's notification.")
        }
        if finding.others > 0 {
            line += " " + String(localized: "And \(finding.others) more.", comment: "After one thing that was found: how many others there are.")
        }
        return line
    }

    /// "Council letter, Thu 5 Mar, 3:00 PM".
    private static func entry(_ finding: WatchFinding, _ now: Date, _ calendar: Calendar, _ locale: Locale) -> String {
        guard finding.source != .news, let date = finding.date else { return finding.text }
        return "\(finding.text), \(when(date, hasTime: finding.hasTime, now: now, calendar: calendar, locale: locale))"
    }

    static func when(_ date: Date, hasTime: Bool, now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        var day = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.abbreviated).day().month(.abbreviated)
        if !calendar.isDate(date, equalTo: now, toGranularity: .year) { day = day.year() }
        guard hasTime else { return date.formatted(day) }
        return date.formatted(day.hour().minute())
    }
}
