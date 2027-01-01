import Foundation

/// "I work four on, four off, nights from Monday", "I've swapped Thursday for Saturday", "when am I
/// next off?" (Plan PS P2). My Day's briefing, check-in and quiet hours follow what it keeps.
///
/// A whole pattern is read back in the app's own words and saved only on a yes, and so is removing
/// it. One changed day is saved at once and said back: "usual" undoes it.
struct ShiftsTool: NativeTool {
    let name = "shifts"
    let description = "The user's work shifts: a rotating pattern or a working week, and the days that differ from it. For 'I work four on, four off', 'I'm on nights from Monday', 'I've swapped Thursday for Saturday', 'I'm on leave Friday', 'when am I next off?', 'what am I on next Friday?'. Their briefing, check-in and quiet hours follow it. Answer from this, never by counting days yourself. 'set' and 'clear' ask the user to confirm by themselves, so don't ask first. For a wake-up use set_alarm; for an appointment use calendar."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "enum": ["set", "change", "swap", "next", "on_date", "clear"],
                       "description": "'set': the whole pattern. 'change': one day or a run of days. 'swap': two days trade places. 'next': today, the next shift and the next days off. 'on_date': what a day holds"],
            "cycle": ["type": "string",
                      "description": "For set, a repeating run of days in order, each part starting with how many days: '4 nights 19:00-07:00, 4 off, 4 days 07:00-19:00, 4 off'"],
            "week": ["type": "string",
                     "description": "For set, in place of cycle, when every week is the same: 'monday to wednesday 07:00-15:00; friday 14:00-22:00'. Days left out are off"],
            "starts_on": ["type": "string",
                          "description": "For set: the date the first part of cycle starts, as '2027-01-04'. It can be in the past"],
            "date": ["type": "string", "description": "For change, swap and on_date: the day, as '2027-01-08', 'today' or 'friday'"],
            "until_date": ["type": "string", "description": "For change and on_date: the last day of a run of days"],
            "with_date": ["type": "string", "description": "For swap: the other day"],
            "shift": ["type": "string",
                      "description": "For change: 'off', times such as '07:00-15:00', the name of one of their shifts, or 'usual' to undo a change"],
        ] as [String: Any],
        "required": ["action"],
    ]

    /// Ask the wearer. The card shows `text`, and `spoken` is said. Absent, nothing that asks can run.
    var confirm: (@MainActor (Question) async -> ConfirmationOutcome)?
    var store: ShiftStore = .shared
    var settings: @MainActor () -> MyDayDeliverySettings = { .current }
    var now: () -> Date = Date.init
    var calendar: () -> Calendar = { .autoupdatingCurrent }

    struct Question {
        let text: String
        let spoken: String
        /// Saying yes loses something that is there now.
        let losesShifts: Bool
        let answerWithin: TimeInterval
    }

    /// Long enough for eight parts to be read out and answered. The router waits longer.
    static let answerWithin: TimeInterval = 100
    /// A change or an answer about more days than this is not one the wearer could check.
    static let mostDays = 56
    static let mostDaysListed = 14

    static let locked = "The user's shifts can't be read until the phone has been unlocked once, so nothing was changed."
    static let damaged = "The user's shifts can't be read on this phone, so nothing was changed. They can be removed in Settings, under Everyday, Shifts, and set again."
    static let none = "No shifts are set. Ask how they run, and use action 'set'."
    static let notSaved = "Nothing was changed. It couldn't be saved on this phone."

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change your shifts")
        if store.isDamaged { return Self.damaged }
        let plan: ShiftPlan?
        switch store.reading {
        case .locked: return Self.locked
        case .none: plan = nil
        case .plan(let kept): plan = kept
        }
        let action = (args["action"] as? String ?? "next").lowercased().trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " ", with: "_")
        do {
            if action == "set" { return try await set(args, replacing: plan) }
            guard let plan else {
                if Self.reads.contains(action) { ActivityToolReporting.noRow() }
                return Self.none
            }
            switch action {
            case "change": return try change(args, in: plan)
            case "swap": return try swap(args, in: plan)
            case "clear", "remove", "delete": return await clear(plan)
            case "next", "next_off", "next_shift":
                ActivityToolReporting.noRow()
                return next(plan)
            case "on_date":
                ActivityToolReporting.noRow()
                return try onDate(args, in: plan)
            default: return "Unknown action. Use set, change, swap, next, on_date or clear."
            }
        } catch let problem as ShiftRequest.Problem {
            return Self.reads.contains(action) ? problem.words : "Nothing was changed. " + problem.words
        }
    }

    static let reads: Set<String> = ["next", "next_off", "next_shift", "on_date"]

    // MARK: Setting and clearing

    private func set(_ args: [String: Any], replacing old: ShiftPlan?) async throws -> String {
        let pattern = try ShiftRequest.pattern(args, today: today, now: now(), calendar: calendar())
        var plan = ShiftPlan(pattern: pattern)
        if let old {
            plan.briefingLeadMinutes = old.briefingLeadMinutes
            plan.quietHoursFollowShifts = old.quietHoursFollowShifts
            if old == plan { return "Those are already the user's shifts. " + next(old) }
        }
        let words = self.words
        let question = Question(text: words.question(pattern, replacing: old != nil),
                                spoken: words.spokenQuestion(pattern, replacing: old != nil),
                                losesShifts: old != nil, answerWithin: Self.answerWithin)
        if let refusal = await ask(question, about: old) { return refusal }
        guard store.save(plan, now: now(), zone: calendar().timeZone) else { return Self.notSaved }
        ActivityToolReporting.title(old == nil ? "Set your shifts" : "Changed your shifts")
        return "Saved. " + next(plan) + " " + briefing(plan)
    }

    private func clear(_ plan: ShiftPlan) async -> String {
        let text = words.clearQuestion
        let question = Question(text: text, spoken: text, losesShifts: true, answerWithin: Self.answerWithin)
        if let refusal = await ask(question, about: plan) { return refusal }
        store.deleteAll()
        guard store.reading == .none else { return Self.notSaved }
        ActivityToolReporting.title("Removed your shifts")
        return "Removed. My Day is back to its usual times."
    }

    /// The reply that ends the call, or nil when they said yes and the shifts are as they were.
    private func ask(_ question: Question, about plan: ShiftPlan?) async -> String? {
        guard let confirm else {
            return "Nothing was changed. That needs the user's confirmation, which isn't available right now."
        }
        let deadline = now().addingTimeInterval(question.answerWithin)
        let outcome = await confirm(question)
        if outcome == .busy { return ConfirmationOutcome.busyToolResult }
        guard outcome.isApproved else {
            return now() < deadline
                ? "Nothing was changed. The user said no. Ask what is different."
                : "Nothing was changed. The user didn't answer in time. Ask whether they still want it."
        }
        guard store.reading == plan.map(ShiftStore.Reading.plan) ?? .none else {
            return "Nothing was changed. The shifts changed while the user was being asked."
        }
        return nil
    }

    // MARK: Days that differ

    private func change(_ args: [String: Any], in plan: ShiftPlan) throws -> String {
        let first = try date(args["date"])
        let last = args["until_date"].flatMap(KeepAskingRequest.text) == nil ? first : try date(args["until_date"])
        guard last >= first else { throw ShiftRequest.Problem(words: "The last day is before the first.") }
        guard first >= today.adding(-1) else { throw ShiftRequest.Problem(words: "\(words.date(first)) has passed.") }
        let count = last.days(since: first) + 1
        guard count <= Self.mostDays else {
            throw ShiftRequest.Problem(words: "That is \(count) days. \(Self.mostDays) is the most at once.")
        }
        let wanted = try ShiftRequest.change(args["shift"], plan: plan)
        var changed = plan
        for date in (0..<count).map(first.adding) {
            switch wanted {
            case .usual: changed.restore(date)
            case .day(let day): changed.change(date, to: day)
            }
        }
        let held = lines(from: first, count: min(count, Self.mostDaysListed), in: changed)
            + (count > Self.mostDaysListed ? " And so on to \(words.date(last))." : "")
        guard changed != plan else { return "Nothing needed changing. " + held }
        guard store.save(changed, now: now(), zone: calendar().timeZone) else { return Self.notSaved }
        ActivityToolReporting.title("Changed a day in your shifts")
        return "Changed. " + held
    }

    private func swap(_ args: [String: Any], in plan: ShiftPlan) throws -> String {
        let one = try date(args["date"])
        let other = try date(args["with_date"], missing: "Swapped for which day?")
        guard one != other else { throw ShiftRequest.Problem(words: "Both are \(words.date(one)). Which day is the other?") }
        for date in [one, other] {
            guard date >= today.adding(-1) else { throw ShiftRequest.Problem(words: "\(words.date(date)) has passed.") }
        }
        guard let first = plan.day(on: one), let second = plan.day(on: other) else {
            throw ShiftRequest.Problem(words: "Their shifts only start on \(words.date(plan.pattern.anchor)).")
        }
        guard first != second else {
            throw ShiftRequest.Problem(words: "Both days are the same. \(line(one, in: plan)) \(line(other, in: plan))")
        }
        var changed = plan
        changed.change(one, to: second)
        changed.change(other, to: first)
        guard store.save(changed, now: now(), zone: calendar().timeZone) else { return Self.notSaved }
        ActivityToolReporting.title("Swapped two days in your shifts")
        return "Swapped. \(line(one, in: changed)) \(line(other, in: changed))"
    }

    // MARK: Answers

    private func onDate(_ args: [String: Any], in plan: ShiftPlan) throws -> String {
        let first = try date(args["date"])
        let last = args["until_date"].flatMap(KeepAskingRequest.text) == nil ? first : try date(args["until_date"])
        guard last >= first else { throw ShiftRequest.Problem(words: "The last day is before the first.") }
        let count = last.days(since: first) + 1
        return lines(from: first, count: min(count, Self.mostDaysListed), in: plan)
            + (count > Self.mostDaysListed ? " That is the first \(Self.mostDaysListed) days; ask for the rest separately." : "")
    }

    /// Today, the next shift to start, and the next days off after the ones they may be on now.
    private func next(_ plan: ShiftPlan) -> String {
        let now = now(), words = words, zone = calendar().timeZone
        let today = today
        var said: [String] = []
        // A night that began yesterday and is still running.
        let running = [today.adding(-1), today].compactMap { date -> Date? in
            guard let times = plan.day(on: date)?.times else { return nil }
            let end = times.end(on: date, in: zone)
            return date.at(minute: times.startMinute, in: zone) <= now && now < end ? end : nil
        }.last
        if let running {
            said.append("On shift now, until \(words.time(at: running)).")
        } else if plan.day(on: today) == .off {
            said.append("Off today, \(words.date(today)).")
        }
        let upcoming = plan.first(from: today) { $0.times != nil }.flatMap { date -> ShiftDate? in
            guard let times = plan.day(on: date)?.times else { return nil }
            return date.at(minute: times.startMinute, in: zone) > now ? date : plan.first(from: date.adding(1)) { $0.times != nil }
        }
        if let upcoming { said.append("Next shift: \(line(upcoming, in: plan))") }

        // From the next shift when they are off now: the days off after it.
        let isOffNow = running == nil && plan.day(on: today) == .off
        let from = isOffNow ? upcoming : today
        if let from, let off = plan.first(from: from, where: { $0 == .off }) {
            let back = plan.first(from: off) { $0.times != nil }
            let count = back?.days(since: off)
            var line = "Next off: \(words.date(off))"
            if let count, let back { line += count == 1 ? ", one day, back on \(words.date(back))" : ", \(count) days, back on \(words.date(back))" }
            line += "."
            if let before = plan.day(on: off.adding(-1))?.times, before.endsNextDay {
                line += " The shift before ends at \(words.time(before.endMinute)) that day."
            }
            said.append(line)
        } else {
            said.append("There are no days off in the pattern.")
        }
        return said.joined(separator: " ")
    }

    private func briefing(_ plan: ShiftPlan) -> String {
        var settings = settings()
        guard settings.myDayEnabled else {
            return "My Day is off, so no briefing comes until they turn it on in Settings, under Everyday."
        }
        guard settings.morningEnabled else {
            return "The morning briefing is off, so none comes until they turn it on in Settings, under Everyday, Scheduled Delivery."
        }
        settings.shifts = plan
        guard let days = settings.wakingDays(calendar: calendar()),
              let date = plan.first(from: today, where: { $0.times != nil }) else { return "" }
        let first = days.day(date).briefing > now() ? date : plan.first(from: date.adding(1)) { $0.times != nil }
        guard let first else { return "" }
        let briefing = days.day(first).briefing
        return "The briefing for that shift comes on \(words.date(ShiftDate(briefing, in: calendar().timeZone))) at \(words.time(at: briefing))."
    }

    private func lines(from first: ShiftDate, count: Int, in plan: ShiftPlan) -> String {
        (0..<count).map { line(first.adding($0), in: plan) }.joined(separator: " ")
    }

    /// "Friday, January 8: nights, 7:00 PM to 7:00 AM (changed from the pattern)."
    private func line(_ date: ShiftDate, in plan: ShiftPlan) -> String {
        guard let day = plan.day(on: date) else { return "\(words.date(date)): nothing set." }
        return "\(words.date(date)): \(words.day(day))\(plan.isChanged(date) ? " (changed from the pattern)" : "")."
    }

    private var words: ShiftWords { ShiftWords(now: now(), calendar: calendar()) }
    private var today: ShiftDate { ShiftDate(now(), in: calendar().timeZone) }

    private func date(_ value: Any?, missing: String = "Which day?") throws -> ShiftDate {
        try ShiftRequest.date(value, missing: missing, now: now(), calendar: calendar())
    }
}
