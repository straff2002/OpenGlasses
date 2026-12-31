import Foundation

/// When each watcher is checked, and how a finding reaches the wearer (Plan JO). Pure.
enum WatchPlanner {

    /// What the phone and the settings allow, read on every pass.
    struct Conditions: Equatable, Sendable {
        /// The tool is on. A company profile can pin it off.
        var enabled = true
        /// Medical Compliance: a topic is a search on the web, so only expectations are checked.
        var medical = false
        var online = true
        /// Saving power: half as often.
        var conservePower = false
        /// Nearly empty: not at all.
        var reservePower = false
    }

    static let topicInterval: TimeInterval = 4 * 60 * 60
    static let expectationInterval: TimeInterval = 60 * 60
    /// After a check that could not be made.
    static let retryInterval: TimeInterval = 30 * 60

    static func interval(_ kind: Watcher.Kind, _ conditions: Conditions) -> TimeInterval {
        (kind == .topic ? topicInterval : expectationInterval) * (conditions.conservePower ? 2 : 1)
    }

    /// Whether it is checked at all as things are. Being offline only delays it.
    static func runs(_ watcher: Watcher, _ conditions: Conditions) -> Bool {
        conditions.enabled && !conditions.reservePower && !watcher.isPaused
            && !(watcher.kind == .topic && conditions.medical)
    }

    /// The watchers to check now, the longest unchecked first.
    static func due(_ watchers: [Watcher], now: Date, conditions: Conditions) -> [Watcher] {
        watchers.filter { runs($0, conditions) && ($0.kind == .expectation || conditions.online) && isDue($0, now: now) }
            .sorted { ($0.lastChecked ?? .distantPast) < ($1.lastChecked ?? .distantPast) }
    }

    /// When the next check is wanted; nil when nothing is being watched.
    static func nextDue(_ watchers: [Watcher], now: Date, conditions: Conditions) -> Date? {
        watchers.filter { runs($0, conditions) }
            .map { isDue($0, now: now) ? now : $0.nextCheck ?? now }.min()
    }

    private static func isDue(_ watcher: Watcher, now: Date) -> Bool {
        guard let next = watcher.nextCheck else { return true }
        // Further off than any check is ever put: the clock has been set back.
        return next <= now || next.timeIntervalSince(now) > 26 * 60 * 60
    }

    /// When to look again after a check that worked. A topic that has told its one thing today has
    /// nothing more to say until tomorrow.
    static func nextCheck(after watcher: Watcher, now: Date, calendar: Calendar, conditions: Conditions) -> Date {
        let next = now.addingTimeInterval(interval(watcher.kind, conditions))
        guard watcher.kind == .topic, WatchMatcher.hasTold(watcher, on: now, calendar: calendar),
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else { return next }
        return max(next, tomorrow)
    }

    // MARK: - Delivery

    static let mostSaidADay = 3
    static let saidApart: TimeInterval = 60 * 60

    enum Delivery: Equatable, Sendable {
        case say
        case notify(sound: Bool)
    }

    /// Said when it can be heard and is allowed, otherwise one notification. At most three are said
    /// a day, an hour apart, whichever watchers they are from.
    ///
    /// - Parameter engaged: a meeting, or a live session. The wearer is there and not to be spoken over.
    static func delivery(canBeHeard: Bool, quiet: Bool, engaged: Bool, watchers: [Watcher], now: Date,
                         calendar: Calendar) -> Delivery {
        guard !quiet else { return .notify(sound: false) }
        let said = watchers.flatMap(\.findings).filter(\.wasHeard).map(\.at)
        let today = said.filter { calendar.isDate($0, inSameDayAs: now) }.count
        let isSoon = said.contains { abs(now.timeIntervalSince($0)) < saidApart }
        return canBeHeard && !engaged && today < mostSaidADay && !isSoon ? .say : .notify(sound: true)
    }
}
