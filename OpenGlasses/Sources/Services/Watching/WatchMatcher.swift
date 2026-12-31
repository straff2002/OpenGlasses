import CryptoKit
import Foundation

/// A headline as the news feed gives it.
struct WatchHeadline: Equatable, Sendable {
    let title: String
    let publisher: String?
    let published: Date
}

/// A calendar event or a reminder, as far as an expectation looks at it.
struct WatchEntry: Equatable, Sendable {
    let title: String
    /// Where the event is, or the list the reminder is on.
    var place: String?
    var date: Date?
    var hasTime = false
}

/// Decides what a check shows (Plan JO). Rules, not judgement: no model reads any of it.
enum WatchMatcher {

    // MARK: - News

    /// Check a topic against the headlines a search for it brought back.
    ///
    /// Every word of the topic has to be in the headline. It must have come out after the topic was
    /// set and after the last one told, and a topic tells one thing a day: the newest, with a count
    /// of the others. The first check only marks where to start from.
    static func check(_ watcher: Watcher, headlines: [WatchHeadline], now: Date,
                      calendar: Calendar) -> (watcher: Watcher, finding: WatchFinding?) {
        var watcher = watcher
        let topic = WatchWords.tokens(watcher.words)
        let fresh = headlines.filter { headline in
            // One dated in the future would silence everything until then.
            guard headline.published > watcher.toldThrough, headline.published <= now, !topic.isEmpty else { return false }
            let text = WatchWords.Text(headline.title)
            return topic.allSatisfy { WatchWords.contains($0, in: text) }
        }.sorted { $0.published > $1.published }

        guard watcher.started.contains(.news) else {
            watcher.started.insert(.news)
            if let newest = fresh.first { watcher.toldThrough = newest.published }
            return (watcher, nil)
        }
        guard let newest = fresh.first, !hasTold(watcher, on: now, calendar: calendar) else { return (watcher, nil) }
        let finding = WatchFinding(id: UUID(), at: now, source: .news, text: newest.title, publisher: newest.publisher,
                                   date: newest.published, hasTime: true, others: fresh.count - 1)
        watcher.toldThrough = newest.published
        watcher.add(finding)
        return (watcher, finding)
    }

    static func hasTold(_ watcher: Watcher, on day: Date, calendar: Calendar) -> Bool {
        watcher.findings.contains { calendar.isDate($0.at, inSameDayAs: day) }
    }

    // MARK: - Something awaited

    /// Check an expectation against what the calendar and Reminders hold. A source left out could
    /// not be read, and nothing is concluded from that.
    ///
    /// The first reading of a source is only remembered. After that an entry is told once. "Might
    /// be" is said unless every telling word the wearer gave is in it, and half of them have to be
    /// for it to be told at all. Several at once are one finding: the best, with a count.
    static func check(_ watcher: Watcher, entries: [WatchSource: [WatchEntry]],
                      now: Date) -> (watcher: Watcher, finding: WatchFinding?) {
        var watcher = watcher
        let words = WatchWords.telling(watcher.words)
        guard !words.isEmpty else { return (watcher, nil) }
        var met: [(source: WatchSource, entry: WatchEntry, found: Int)] = []
        var current: [String] = []
        for source in [WatchSource.calendar, .reminders] {
            guard let list = entries[source] else { continue }
            let isFirst = watcher.started.insert(source).inserted
            for entry in list {
                let text = WatchWords.Text([entry.title, entry.place ?? ""].joined(separator: " "))
                let found = words.filter { WatchWords.contains($0, in: text) }.count
                guard found > 0, found * 2 >= words.count else { continue }
                let print = fingerprint(source, entry)
                guard !current.contains(print) else { continue }
                current.append(print)
                if !isFirst, !watcher.seen.contains(print) { met.append((source, entry, found)) }
            }
        }
        // What is there now is always kept, so nothing is told twice however long the list grows.
        let gone = watcher.seen.filter { !current.contains($0) }
        watcher.seen = gone.suffix(max(0, Watcher.seenLimit - current.count)) + current

        // `max(by:)` keeps the first of equals: the soonest in the calendar's own order.
        guard let best = met.max(by: { $0.found < $1.found }) else { return (watcher, nil) }
        let finding = WatchFinding(id: UUID(), at: now, source: best.source, text: best.entry.title, date: best.entry.date,
                                   hasTime: best.entry.hasTime, others: met.count - 1,
                                   isCertain: best.found == words.count)
        watcher.add(finding)
        return (watcher, finding)
    }

    /// Look for what is awaited in emails or a notification just handed over. The words to show are
    /// given back beside the finding, which holds none of them.
    ///
    /// There are far more of these than calendar entries, so more is asked of one: half the telling
    /// words in who it is from and what it is about, or more than half anywhere in it. One is told a
    /// day, and a second only when the first was a "might be" and this one has every word. Nothing
    /// made from a message is kept to know it by, so it is known by when it came: what came before
    /// the wearer began to wait, or before the last one told, is not it.
    static func look(for watcher: Watcher, in messages: [WatchMessage], from source: WatchSource, now: Date,
                     calendar: Calendar) -> (watcher: Watcher, finding: WatchFinding, shown: String)? {
        let words = WatchWords.telling(watcher.words)
        guard watcher.kind == .expectation, !watcher.isPaused, !words.isEmpty else { return nil }
        let met: [(message: WatchMessage, found: Int)] = messages.compactMap { message in
            if let date = message.date, date <= watcher.toldThrough { return nil }
            let head = WatchWords.Text(message.head), all = WatchWords.Text("\(message.head) \(message.rest)")
            let inHead = words.filter { WatchWords.contains($0, in: head) }.count
            let found = words.filter { WatchWords.contains($0, in: all) }.count
            guard found * 2 > words.count || (inHead > 0 && inHead * 2 >= words.count) else { return nil }
            return (message, found)
        }
        guard let best = met.max(by: { $0.found < $1.found }) else { return nil }
        let isCertain = best.found == words.count
        let today = watcher.findings.filter { $0.source?.isMessage == true && calendar.isDate($0.at, inSameDayAs: now) }
        guard today.isEmpty || (isCertain && !today.contains(where: \.isCertain)) else { return nil }

        var watcher = watcher
        // A "might be" leaves what came since still to be looked in: the real one may be there.
        let through = isCertain ? now : met.compactMap(\.message.date).max()
        watcher.toldThrough = max(watcher.toldThrough, min(through ?? watcher.toldThrough, now))
        let finding = WatchFinding(id: UUID(), at: now, source: source, text: "", others: met.count - 1, isCertain: isCertain)
        watcher.add(finding)
        return (watcher, finding, best.message.shown)
    }

    /// The question asked once, when an expectation has run for 30 days.
    static func stillWaiting(_ watcher: Watcher, now: Date) -> (watcher: Watcher, finding: WatchFinding)? {
        guard watcher.kind == .expectation, !watcher.askedStillWaiting,
              now.timeIntervalSince(watcher.createdAt) >= Watcher.stillWaitingAfter else { return nil }
        var watcher = watcher
        let finding = WatchFinding(id: UUID(), at: now, source: nil, text: "")
        watcher.askedStillWaiting = true
        watcher.add(finding)
        return (watcher, finding)
    }

    /// An entry by its words, so that a repeating event, or one its calendar gives a new id, is not
    /// told again. A digest, not the title: most of what is remembered was never about the wearer's
    /// question.
    static func fingerprint(_ source: WatchSource, _ entry: WatchEntry) -> String {
        let words = WatchWords.tokens(entry.title).joined(separator: " ")
        return SHA256.hash(data: Data("\(source.rawValue)|\(words)".utf8)).prefix(8)
            .map { String(format: "%02x", $0) }.joined()
    }
}
