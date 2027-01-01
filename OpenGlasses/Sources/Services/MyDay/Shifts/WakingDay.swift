import Foundation

// Plan PS P1 — the waking day. One date's briefing, check-in and sleep, worked out from the shift on
// it. My Day's delivery, its notifications, its composer and quiet hours all read this and work out
// no shift times of their own. Without a pattern nothing here is used and My Day is as it was.
//
// | Kind of day | Briefing                | Check-in              | Quiet hours |
// |-------------|-------------------------|-----------------------|-------------|
// | Day off     | Usual time              | Usual time            | Usual hours |
// | Day shift   | 90 min before the start | 30 min before the end | Usual hours, cut short from the briefing to the shift's end |
// | Night shift | 90 min before the start | 30 min before the end | Eight hours from an hour after the end, and none until then |
//
// A day off that follows a night shift starts with that sleep, so a briefing that would fall in it
// comes when it ends.

struct WakingDay: Equatable, Sendable {
    /// The date it is named by, whenever it ends: one night shift is one waking day.
    let date: ShiftDate
    let shift: DateInterval?
    let isNight: Bool
    let briefing: Date
    /// The look at tomorrow. None on a night shift: the briefing before it already covers the night.
    let evening: Date?
    let checkIn: Date
    /// The briefing was moved to the end of the sleep after the night before.
    let briefingFollowsSleep: Bool
}

/// The stretch My Day's page and spoken briefing cover.
struct MyDaySpan: Equatable, Sendable {
    let period: MyDayPeriod
    let startOfDay: Date
    let startOfNextDay: Date
    let endOfNextDay: Date
    /// Where today's timed events and reminders stop: midnight, or the end of a shift that runs past it.
    let end: Date

    /// The calendar date `now` is on, with the period read from the hour.
    static func calendarDay(at now: Date, calendar: Calendar) -> MyDaySpan {
        let start = calendar.startOfDay(for: now)
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? now
        return MyDaySpan(period: period(hour: calendar.component(.hour, from: now)), startOfDay: start,
                         startOfNextDay: next,
                         endOfNextDay: calendar.date(byAdding: .day, value: 1, to: next) ?? next, end: next)
    }

    /// The span at `now` when the wearer has a shift pattern; nil without one.
    static func current(at now: Date, calendar: Calendar) -> MyDaySpan? {
        guard case .plan = ShiftStore.shared.reading else { return nil }
        return MyDayDeliverySettings.current.wakingDays(calendar: calendar)?.span(at: now)
    }

    static func period(hour: Int) -> MyDayPeriod {
        if hour < 12 { return .morning }
        if hour < 18 { return .daytime }
        return .evening
    }
}

struct WakingDays {
    static let checkInLeadMinutes = 30
    static let sleepStartsAfterMinutes = 60
    static let sleepMinutes = 8 * 60

    let plan: ShiftPlan
    let settings: MyDayDeliverySettings
    let calendar: Calendar

    private var zone: TimeZone { calendar.timeZone }

    func date(of moment: Date) -> ShiftDate { ShiftDate(moment, in: zone) }

    /// The key deliveries and notifications name the day by, in the form they already use.
    func key(_ date: ShiftDate) -> String {
        MyDayDeliveryPolicy.dayKey(for: date.at(minute: 12 * 60, in: zone), calendar: calendar)
    }

    /// The date a day key was made from, looked for around `now`.
    func date(key: String, near now: Date) -> ShiftDate? {
        let today = date(of: now)
        return (-2...8).map(today.adding).first { self.key($0) == key }
    }

    // MARK: One day

    func day(_ date: ShiftDate) -> WakingDay {
        let usualBriefing = at(settings.morningMinutes, on: date)
        let usualEvening = at(settings.eveningMinutes, on: date)
        guard let shift = shift(on: date) else {
            let sleep = sleep(after: date.adding(-1))
            let asleep = sleep.map { Self.holds($0, usualBriefing) } ?? false
            return WakingDay(date: date, shift: nil, isNight: false,
                             briefing: asleep ? sleep?.end ?? usualBriefing : usualBriefing,
                             evening: usualEvening, checkIn: at(settings.resolvedCheckInMinutes, on: date),
                             briefingFollowsSleep: asleep)
        }
        let isNight = isNight(date)
        let checkIn = shift.end.addingTimeInterval(-Double(Self.checkInLeadMinutes) * 60)
        return WakingDay(date: date, shift: shift, isNight: isNight, briefing: shift.start.addingTimeInterval(-lead),
                         evening: isNight ? nil : usualEvening, checkIn: max(shift.start, checkIn),
                         briefingFollowsSleep: false)
    }

    func time(of slot: MyDayDeliverySlot, on date: ShiftDate) -> Date? {
        let day = day(date)
        switch slot {
        case .morning: return day.briefing
        case .evening: return day.evening
        case .checkIn: return day.checkIn
        }
    }

    private var lead: TimeInterval { Double(plan.briefingLeadMinutes) * 60 }

    private func at(_ minutes: Int, on date: ShiftDate) -> Date {
        date.at(minute: MyDayDeliveryPolicy.bounded(minutes), in: zone)
    }

    private func shift(on date: ShiftDate) -> DateInterval? {
        guard let times = plan.day(on: date)?.times else { return nil }
        let start = date.at(minute: times.startMinute, in: zone)
        return DateInterval(start: start, end: max(start, times.end(on: date, in: zone)))
    }

    private func isNight(_ date: ShiftDate) -> Bool {
        plan.day(on: date)?.times?.isNight ?? false
    }

    /// The sleep that follows a night shift.
    private func sleep(after date: ShiftDate) -> DateInterval? {
        guard isNight(date), let shift = shift(on: date) else { return nil }
        return DateInterval(start: shift.end.addingTimeInterval(Double(Self.sleepStartsAfterMinutes) * 60),
                            duration: Double(Self.sleepMinutes) * 60)
    }

    /// From the briefing to the end of the shift, and on to bed after a night one: alerts come through.
    private func awake(on date: ShiftDate) -> DateInterval? {
        guard let shift = shift(on: date) else { return nil }
        return DateInterval(start: shift.start.addingTimeInterval(-lead),
                            end: sleep(after: date)?.start ?? shift.end)
    }

    /// `DateInterval.contains` counts the end as inside; a window that ends at 7:00 is over at 7:00.
    private static func holds(_ interval: DateInterval, _ moment: Date) -> Bool {
        moment >= interval.start && moment < interval.end
    }

    // MARK: Quiet hours

    func isQuiet(at moment: Date) -> Bool {
        guard settings.quietHoursEnabled else { return false }
        let usual = MyDayDeliveryPolicy.isQuiet(
            minute: MyDayDeliveryPolicy.minuteOfDay(for: moment, calendar: calendar), settings: settings)
        guard plan.quietHoursFollowShifts else { return usual }
        // A shift and the sleep after it reach at most two dates past the one they are named by, and a
        // briefing can come the evening before.
        let near = (-2...1).map(date(of: moment).adding)
        if near.contains(where: { awake(on: $0).map { Self.holds($0, moment) } ?? false }) { return false }
        if near.contains(where: { sleep(after: $0).map { Self.holds($0, moment) } ?? false }) { return true }
        return usual
    }

    /// The quiet hours of `count` whole days from `first`, for a reader that can't ask `isQuiet(at:)`:
    /// the notification extension. Nothing changes between two of the marks.
    func quietSpells(from first: ShiftDate, days count: Int) -> [DateInterval] {
        let start = first.at(minute: 0, in: zone), end = first.adding(count).at(minute: 0, in: zone)
        var marks: Set<Date> = [start, end]
        for date in (-2...count + 1).map(first.adding) {
            marks.formUnion([at(settings.quietStartMinutes, on: date), at(settings.quietEndMinutes, on: date)])
            for spell in [awake(on: date), sleep(after: date)].compactMap({ $0 }) { marks.formUnion([spell.start, spell.end]) }
        }
        let sorted = marks.filter { $0 >= start && $0 <= end }.sorted()
        return zip(sorted, sorted.dropFirst()).reduce(into: []) { spells, pair in
            guard isQuiet(at: pair.0) else { return }
            if let last = spells.last, last.end == pair.0 {
                spells[spells.count - 1] = DateInterval(start: last.start, end: pair.1)
            } else {
                spells.append(DateInterval(start: pair.0, end: pair.1))
            }
        }
    }

    /// When the day's notification should count `slot` as due: its time, or for the briefing the end
    /// of quiet hours that cover it, if that comes within the delivery window. Nil when neither does.
    func dueTime(of slot: MyDayDeliverySlot, on date: ShiftDate) -> Date? {
        guard let time = time(of: slot, on: date) else { return nil }
        guard isQuiet(at: time) else { return time }
        guard slot == .morning else { return nil }
        return (1...MyDayDeliveryPolicy.deliveryWindowMinutes).lazy
            .map { time.addingTimeInterval(Double($0) * 60) }
            .first { !isQuiet(at: $0) }
    }

    // MARK: What My Day covers

    /// The waking day `now` belongs to: yesterday's while its shift is still running, tomorrow's once
    /// it is time for its briefing (a shift that starts just after midnight), else today's.
    func date(at now: Date) -> ShiftDate {
        let today = date(of: now)
        if let running = shift(on: today.adding(-1)), now < running.end { return today.adding(-1) }
        if let next = awake(on: today.adding(1)), now >= next.start { return today.adding(1) }
        return today
    }

    func span(at now: Date) -> MyDaySpan {
        let date = date(at: now)
        let day = day(date)
        let next = date.adding(1).at(minute: 0, in: zone)
        return MyDaySpan(period: period(of: day, at: now), startOfDay: date.at(minute: 0, in: zone),
                         startOfNextDay: next, endOfNextDay: date.adding(2).at(minute: 0, in: zone),
                         end: max(next, day.shift?.end ?? next))
    }

    /// Before a shift it is the morning of that day, whatever the clock says. A night shift has no
    /// evening: the day after it is slept through first.
    private func period(of day: WakingDay, at now: Date) -> MyDayPeriod {
        let byHour = MyDaySpan.period(hour: calendar.component(.hour, from: now))
        if let shift = day.shift {
            if now < shift.start { return .morning }
            return day.isNight || byHour == .morning ? .daytime : byHour
        }
        let window = Double(MyDayDeliveryPolicy.deliveryWindowMinutes) * 60
        if day.briefingFollowsSleep, now < day.briefing.addingTimeInterval(window) { return .morning }
        return byHour
    }

    // MARK: The check-in

    /// Whether the check-in's time has come and its waking day is not over: midnight, or the end of
    /// the sleep after a night shift.
    func isAfterCheckIn(_ now: Date) -> Bool {
        let today = date(of: now)
        return (-2...0).map(today.adding).contains { date in
            let over = sleep(after: date)?.end ?? date.adding(1).at(minute: 0, in: zone)
            return now >= day(date).checkIn && now < over
        }
    }

    /// Whether that day's evening briefing and check-in are close enough to be delivered as one.
    func mergesEvening(on date: ShiftDate) -> Bool {
        let day = day(date)
        guard let evening = day.evening else { return false }
        return abs(evening.timeIntervalSince(day.checkIn)) <= Double(MyDayDeliveryPolicy.mergeMinutes) * 60
    }
}

extension MyDayDeliverySettings {
    /// The waking days of a wearer with a shift pattern; nil without one.
    func wakingDays(calendar: Calendar) -> WakingDays? {
        shifts.map { WakingDays(plan: $0, settings: self, calendar: calendar) }
    }

    /// Two weeks of quiet hours from today, and when that runs out. Nil without a pattern, or with
    /// quiet hours off: the usual start and end then say it all.
    func quietSpells(now: Date, calendar: Calendar) -> QuietSpells? {
        guard quietHoursEnabled, let days = wakingDays(calendar: calendar) else { return nil }
        let today = days.date(of: now)
        return QuietSpells(spells: days.quietSpells(from: today, days: QuietSpells.days),
                           until: today.adding(QuietSpells.days).at(minute: 0, in: calendar.timeZone))
    }
}
