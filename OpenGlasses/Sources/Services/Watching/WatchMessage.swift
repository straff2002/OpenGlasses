import Foundation

/// An email or a notification the wearer's own Shortcut handed to Avenkin, as far as an expectation
/// looks at it (Plan JO). It lives for the length of one look: nothing here is ever written down.
struct WatchMessage: Equatable, Sendable {
    /// Who it is from and what it is about. A match here says more than one further in.
    var head = ""
    /// Everything else that is looked in.
    var rest = ""
    /// What the wearer is shown of it.
    let shown: String
    /// When it came, where that is known.
    var date: Date?

    static let shownLength = 160
    /// The most that are looked in at once, and how much of each.
    static let limit = 200
    static let lookedInLength = 1_000

    /// The emails in what the Avenkin Check Email Shortcut hands over, one to a line:
    /// "2026-03-05 09:12 | from Name | Subject | start of the body". A line in another shape, from a
    /// Shortcut the wearer made, is looked in whole.
    static func emails(in text: String, now: Date, timeZone: TimeZone) -> [WatchMessage] {
        text.split(whereSeparator: \.isNewline).prefix(limit).compactMap { line in
            let line = NotificationReadout.oneLine(String(line.prefix(lookedInLength)))
            guard !line.isEmpty, !NotificationReadout.looksLikeACode(line) else { return nil }
            // The spaces keep a first or last field that is empty.
            let fields = " \(line) ".components(separatedBy: " | ").map(NotificationReadout.oneLine)
            guard fields.count >= 3, fields[1].hasPrefix("from ") else {
                return WatchMessage(rest: line, shown: cut(line))
            }
            let sender = String(fields[1].dropFirst("from ".count)), subject = fields[2]
            return WatchMessage(head: "\(sender) \(subject)", rest: fields.dropFirst(3).joined(separator: " "),
                                shown: cut("\(sender): \(subject)"), date: date(fields[0], now: now, timeZone: timeZone))
        }
    }

    /// A notification, from the line that is said for it. Avenkin's own are not looked in: one that
    /// tells of a finding holds every word that was looked for.
    static func notification(_ line: String, app: String?, ours: String? = ownName) -> WatchMessage? {
        if let app, let ours, NotificationReadout.oneLine(app).caseInsensitiveCompare(ours) == .orderedSame { return nil }
        return WatchMessage(rest: line, shown: cut(line))
    }

    static var ownName: String? { Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String }

    /// Nil unless it is from about now: a phone set to another calendar writes another year.
    private static func date(_ text: String, now: Date, timeZone: TimeZone) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = timeZone
        format.dateFormat = "yyyy-MM-dd HH:mm"
        guard let date = format.date(from: text), abs(date.timeIntervalSince(now)) < 60 * 24 * 60 * 60 else { return nil }
        return date
    }

    private static func cut(_ line: String) -> String {
        line.count > shownLength ? line.prefix(shownLength - 1) + "…" : line
    }
}
