import Foundation

/// One ask of one day.
struct KeepAskingAsk: Equatable, Sendable {
    let reminderID: UUID
    let day: String
    let index: Int
    let at: Date
    /// The day's last one.
    let isLast: Bool

    var identifier: String { KeepAskingIdentity.identifier(reminderID, day: day, index: index) }
    /// The notification comes a little after the minute, so that an ask said aloud on the minute has
    /// already taken it away.
    var notifiesAt: Date { at.addingTimeInterval(KeepAskingPlanner.notificationDelay) }
}

/// What the phone should hold (Plan LG §3). iOS keeps few pending notifications for an app, so the
/// keep-asking reminders share `budget` of them: first the first ask of each of the next
/// `daysAssured` days of every reminder, so a phone whose app is never opened still asks each day;
/// then the rest, soonest first. The window is filled again whenever the app runs.
enum KeepAskingPlanner {
    static let budget = 24
    static let daysAssured = 7
    /// More would leave some of them without a place in tomorrow's window.
    static let mostReminders = 10
    /// How far ahead a day is looked for.
    static let horizonDays = 120
    static let notificationDelay: TimeInterval = 20
    /// How long after an ask its answer is still expected.
    static let replyWindow: TimeInterval = 10 * 60

    /// Everything a reminder asks on the day holding `date`, whatever became of that day. Asks from
    /// before it was set are not asks. A time the clocks skip is asked once, when they have moved.
    static func asks(_ reminder: KeepAskingReminder, on date: Date, calendar: Calendar) -> [KeepAskingAsk] {
        guard reminder.applies(on: date, calendar: calendar) else { return [] }
        let day = KeepAskingDay.key(for: date, calendar: calendar)
        let minutes = reminder.askMinutes
        var asks: [KeepAskingAsk] = []
        for (index, minute) in minutes.enumerated() {
            guard let at = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date),
                  at >= reminder.createdAt, asks.last.map({ $0.at < at }) ?? true else { continue }
            asks.append(KeepAskingAsk(reminderID: reminder.id, day: day, index: index, at: at,
                                      isLast: index == minutes.count - 1))
        }
        return asks
    }

    /// The asks still to come, a day at a time, for up to `days` days that have any.
    static func upcomingDays(_ reminder: KeepAskingReminder, now: Date, calendar: Calendar,
                             days: Int = budget) -> [[KeepAskingAsk]] {
        var found: [[KeepAskingAsk]] = []
        var candidates: [Date] = []
        let today = calendar.startOfDay(for: now)
        if case .once(let day) = reminder.days {
            candidates = [KeepAskingDay.start(of: day, calendar: calendar)].compactMap { $0 }
        } else {
            candidates = (0..<horizonDays).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        }
        for date in candidates {
            guard found.count < days else { break }
            guard !reminder.isSettled(on: KeepAskingDay.key(for: date, calendar: calendar)) else { continue }
            let asks = Self.asks(reminder, on: date, calendar: calendar).filter { $0.notifiesAt > now }
            if !asks.isEmpty { found.append(asks) }
        }
        return found
    }

    static func nextAsk(_ reminder: KeepAskingReminder, now: Date, calendar: Calendar) -> KeepAskingAsk? {
        upcomingDays(reminder, now: now, calendar: calendar, days: 2).joined().first { $0.at > now }
    }

    /// The asks to hold pending now, at most `budget`, in time order.
    static func plan(_ reminders: [KeepAskingReminder], now: Date, calendar: Calendar,
                     budget: Int = budget) -> [KeepAskingAsk] {
        var firsts: [KeepAskingAsk] = []
        var rest: [KeepAskingAsk] = []
        for reminder in reminders {
            for (offset, asks) in upcomingDays(reminder, now: now, calendar: calendar).enumerated() {
                if offset < daysAssured, let first = asks.first {
                    firsts.append(first)
                    rest += asks.dropFirst()
                } else {
                    rest += asks
                }
            }
        }
        let held = Array(firsts.sorted(by: isSooner).prefix(max(0, budget)))
        let filled = rest.sorted(by: isSooner).prefix(max(0, budget - held.count))
        return (held + filled).sorted(by: isSooner)
    }

    private static func isSooner(_ left: KeepAskingAsk, _ right: KeepAskingAsk) -> Bool {
        if left.at != right.at { return left.at < right.at }
        return left.identifier < right.identifier
    }

    /// Whether `new` fits beside `others`: on its first day, it and every other reminder that asks
    /// that day has all of its asks in the window by the time its own first one is due. The others
    /// count too: a new reminder never thins out one already promised.
    static func fits(_ new: KeepAskingReminder, beside others: [KeepAskingReminder], now: Date,
                     calendar: Calendar) -> Bool {
        guard let first = upcomingDays(new, now: now, calendar: calendar, days: 1).first?.first else { return false }
        let all = others + [new]
        for reminder in all where !reminder.isSettled(on: first.day) {
            let asks = Self.asks(reminder, on: first.at, calendar: calendar).filter { $0.notifiesAt > now }
            guard let start = asks.first else { continue }
            let held = plan(all, now: max(now, start.at.addingTimeInterval(-1)), calendar: calendar)
            let heldIDs = Set(held.map(\.identifier))
            guard asks.allSatisfy({ heldIDs.contains($0.identifier) }) else { return false }
        }
        return true
    }

    // MARK: What has been asked

    /// The reminders that asked within the reply window and are not settled, newest ask first.
    static func recentlyAsked(_ reminders: [KeepAskingReminder], now: Date, calendar: Calendar)
        -> [(reminder: KeepAskingReminder, day: String)] {
        let days = Set([now, now.addingTimeInterval(-replyWindow)].map { calendar.startOfDay(for: $0) })
        var asked: [(reminder: KeepAskingReminder, ask: KeepAskingAsk)] = []
        for reminder in reminders {
            let latest = days.flatMap { asks(reminder, on: $0, calendar: calendar) }
                .filter { $0.at <= now && now <= $0.at.addingTimeInterval(replyWindow) }
                .filter { !reminder.isSettled(on: $0.day) }
                .max { $0.at < $1.at }
            if let latest { asked.append((reminder, latest)) }
        }
        return asked.sorted { isSooner($1.ask, $0.ask) }.map { ($0.reminder, $0.ask.day) }
    }

    /// When a day with no answer counts as missed: the reply window after the deadline.
    static func closesAt(_ reminder: KeepAskingReminder, on date: Date, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: reminder.deadline / 60, minute: reminder.deadline % 60, second: 0, of: date)?
            .addingTimeInterval(replyWindow)
    }

    /// Whether today's asking has begun and is not over.
    static func isAsking(_ reminder: KeepAskingReminder, now: Date, calendar: Calendar) -> Bool {
        let today = KeepAskingDay.key(for: now, calendar: calendar)
        guard reminder.outcome(on: today) == nil,
              let first = asks(reminder, on: now, calendar: calendar).first,
              let closes = closesAt(reminder, on: now, calendar: calendar) else { return false }
        return first.at <= now && now < closes
    }
}

/// Changes to the list, as values.
enum KeepAskingBook {

    /// Record how `day` ended. Done always stands; stopping never undoes a done.
    static func settling(_ id: UUID, day: String, as kind: KeepAskingOutcome.Kind, at now: Date,
                         in list: [KeepAskingReminder]) -> [KeepAskingReminder] {
        list.map { reminder in
            guard reminder.id == id else { return reminder }
            let was = reminder.outcome(on: day)
            guard was != kind, was != .done, !(was == .stopped && kind == .missed) else { return reminder }
            var changed = reminder
            changed.outcomes.removeAll { $0.day == day }
            changed.outcomes.append(KeepAskingOutcome(day: day, kind: kind, at: now))
            return changed
        }
    }

    /// Record every day that ended with no answer, each once, and drop what is no longer needed: old
    /// outcomes, days left out that have passed, and a one-off reminder two days after its day.
    static func closing(_ list: [KeepAskingReminder], now: Date, calendar: Calendar) -> [KeepAskingReminder] {
        let today = calendar.startOfDay(for: now)
        let oldest = calendar.date(byAdding: .day, value: -KeepAskingReminder.outcomeDays, to: today) ?? today
        let oldestKey = KeepAskingDay.key(for: oldest, calendar: calendar)
        let overBefore = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let overBeforeKey = KeepAskingDay.key(for: overBefore, calendar: calendar)
        return list.compactMap { reminder in
            var changed = reminder
            // Keys compare as dates do: year, month, day, each at its full width.
            if case .once(let day) = reminder.days, day < overBeforeKey { return nil }
            for back in (0..<KeepAskingReminder.outcomeDays).reversed() {
                guard let date = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
                let day = KeepAskingDay.key(for: date, calendar: calendar)
                guard changed.outcome(on: day) == nil,
                      !KeepAskingPlanner.asks(changed, on: date, calendar: calendar).isEmpty,
                      let closes = KeepAskingPlanner.closesAt(changed, on: date, calendar: calendar),
                      closes <= now else { continue }
                changed.outcomes.append(KeepAskingOutcome(day: day, kind: .missed, at: closes))
            }
            changed.outcomes.removeAll { $0.day < oldestKey }
            if case .weekly(let weekdays, let except) = changed.days {
                // Kept as long as an outcome is, so a day left out never reads as missed.
                changed.days = .weekly(weekdays: weekdays, except: except.filter { $0 >= oldestKey })
            }
            return changed
        }
    }
}
