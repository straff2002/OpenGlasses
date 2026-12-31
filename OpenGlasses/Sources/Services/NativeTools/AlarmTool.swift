import Foundation

/// Sets an alarm at a clock time (Plan JH). Unlike timers (relative delay), alarms fire at a
/// specific time of day.
///
/// First choice is a real alarm through AlarmKit (iOS 26): the system rings it like a Clock
/// alarm — full-screen on the lock screen, through silent mode and Focus — and it is the app's,
/// so it is **not listed in the Clock app**; every string the model sees says so. A tester asked
/// for seven o'clock, was told it was set, asked whether he would see it in the Clock app, was
/// told yes, found nothing, and asked the assistant not to claim an alarm it had not set. If the
/// wearer refuses the alarm permission the alarm falls back to a notification from the app, and
/// the result says that too, with why.
struct AlarmTool: NativeTool {
    let name = "set_alarm"
    let description = "Set an alarm for a specific time. Unlike a timer, an alarm fires at a clock time (e.g. '7:00 AM'). Supports 'tomorrow', specific dates, or today by default. The alarm rings on this iPhone like a Clock alarm — through silent mode and Focus, with a Stop button — but it belongs to this app: \(Wording.notClockApp) It rings once, or with 'repeat' on the days you name. If the user asks where to see it, say the app's alarm list (ask me to list alarms); never say it is in the Clock app. This tool cannot make an alarm in the Clock app. If they want one there, use a Shortcut tool that makes Clock alarms if you have one; otherwise tell them to set it there or ask Siri."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "time": [
                "type": "string",
                "description": "The time for the alarm, e.g. '7:00 AM', '6:30', '22:00'. With 'cancel', the time of the alarm to cancel."
            ],
            "date": [
                "type": "string",
                "description": "Date for the alarm: 'tomorrow', 'today', or 'YYYY-MM-DD'. Defaults to next occurrence of the time. Leave out with 'repeat'. With 'cancel', only if the user named one day."
            ],
            "repeat": [
                "type": "string",
                "description": "Days it repeats on: 'every day', 'weekdays', 'weekends', or day names such as 'Monday, Wednesday'. Leave out for an alarm that rings once."
            ],
            "label": [
                "type": "string",
                "description": "Label for the alarm, e.g. 'Wake up', 'Take medicine'"
            ],
            "action": [
                "type": "string",
                "description": "Action: 'set' to create alarm, 'list' to show pending alarms, 'cancel' to remove one alarm (give its time or label), 'cancel_all' to remove every alarm, only when the user asks for all of them. Defaults to 'set'."
            ]
        ],
        "required": [] as [String]
    ]

    /// The real alarm, where this device has one; nil goes straight to `fallback`.
    let realAlarm: (any AlarmScheduler)?
    /// The notification the tool always had.
    let fallback: any AlarmScheduler
    /// "Now", for the date arithmetic; tests pin it.
    let now: () -> Date
    /// The wait between two looks at the alarms that are set; tests don't wait.
    let pause: () async -> Void

    init(realAlarm: (any AlarmScheduler)? = AlarmSchedulers.realAlarm,
         fallback: any AlarmScheduler = AlarmSchedulers.notification,
         now: @escaping () -> Date = Date.init,
         pause: @escaping () async -> Void = { try? await Task.sleep(nanoseconds: 200_000_000) }) {
        self.realAlarm = realAlarm
        self.fallback = fallback
        self.now = now
        self.pause = pause
    }

    /// The one fact about these alarms the model must never lose: they are the app's.
    enum Wording {
        static let notClockApp = "It is NOT an alarm in the iPhone's Clock app and never appears there."

        /// "Wake up at tomorrow at 7:00 AM", "Pills, every weekday at 7:30 AM, next on Monday…".
        static func naming(label: String, when: String, repeating: String?) -> String {
            repeating.map { "\(label), \($0), first ringing \(when)" } ?? "\(label) at \(when)"
        }

        /// A real alarm was set, and read back. `checked` is false when iOS took it and the list
        /// of alarms could not be read afterwards.
        static func alarmSet(label: String, when: String, repeating: String? = nil, hoursUntil: Int, minutesUntil: Int,
                             checked: Bool = true) -> String {
            "Alarm set: \(naming(label: label, when: when, repeating: repeating))\(untilClause(hoursUntil, minutesUntil)). "
            + "It will ring on this iPhone like a Clock alarm, even on silent, with a Stop button. "
            + (checked ? "" : "The iPhone accepted it, but it could not be read back to check; say so, and that listing the alarms will show whether it is there. ")
            + notClockApp
        }

        /// The notification fallback was used instead, and why.
        static func notificationSet(label: String, when: String, repeating: String? = nil, hoursUntil: Int, minutesUntil: Int,
                                    reason: AlarmBackendChoice.FallbackReason) -> String {
            let why: String
            switch reason {
            case .permissionDenied:
                why = "the alarm permission for this app is off (iPhone Settings > Apps > this app > Alarms turns it on)"
            case .unavailable:
                why = "this iPhone cannot ring a real alarm for this app"
            case .schedulingFailed:
                why = "the alarm could not be scheduled"
            }
            return "Alarm set as a notification from this app: "
                + "\(naming(label: label, when: when, repeating: repeating))\(untilClause(hoursUntil, minutesUntil)). "
                + "It is a notification, not a ringing alarm — it will not sound if the phone is on silent — because \(why). "
                + notClockApp
        }

        /// "Pills: every weekday at 7:30 AM, next Monday 7:30 AM".
        static func line(_ alarm: ScheduledAlarm, format: (Date) -> String) -> String {
            guard let repeats = alarm.repeats else { return "\(alarm.label): \(format(alarm.date))" }
            return "\(alarm.label): \(repeats.phrase) at \(timeOfDay(alarm.date)), next \(format(alarm.date))"
        }

        static func timeOfDay(_ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.dateFormat = "h:mm a"
            return formatter.string(from: date)
        }

        static func listing(_ alarms: [ScheduledAlarm], real: Bool, format: (Date) -> String) -> String {
            guard !alarms.isEmpty else { return "No alarms set in this app." }
            let kind = real ? "alarm" : "notification alarm"
            return "\(alarms.count) \(kind)\(alarms.count == 1 ? "" : "s") set in this app: "
                + "\(alarms.map { line($0, format: format) }.joined(separator: ". ")). \(notClockApp)"
        }

        static func cancelled(_ count: Int) -> String {
            count == 0 ? nothingToCancel : "Cancelled \(count) alarm\(count == 1 ? "" : "s")."
        }

        static let nothingToCancel = "No alarms to cancel."
        /// Starts every answer in which no alarm was cancelled, so a reply that says one was can be
        /// checked against it (`CloudActionClaim`).
        static let nothingCancelled = "Nothing was cancelled"
        static let couldNotRead = "This app's alarms could not be read just now, so don't say which are set. Try again in a moment."

        private static func untilClause(_ hours: Int, _ minutes: Int) -> String {
            if hours > 0 { return " (\(hours)h \(minutes)m from now)" }
            if minutes > 0 { return " (\(minutes) minutes from now)" }
            return ""
        }
    }

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't set an alarm")
        let action = (args["action"] as? String ?? "set").lowercased()

        switch action {
        case "list", "show":
            ActivityToolReporting.noRow()
            return await listAlarms()
        case "cancel", "remove", "delete":
            ActivityToolReporting.title("Didn't cancel an alarm")
            return await cancelOneAlarm(args: args)
        case "cancel_all", "clear":
            ActivityToolReporting.title("Didn't cancel an alarm")
            return await cancelAllAlarms()
        default:
            return await setAlarm(args: args)
        }
    }

    /// When the alarm rings, from the model's arguments. Pure; nil with the reason when it cannot
    /// be read.
    static func resolveDate(time timeStr: String?, date dateStr: String?, now: Date,
                            calendar: Calendar = .current) -> Result<Date, ResolutionError> {
        guard let timeStr, !timeStr.isEmpty else { return .failure(.noTime) }
        guard let time = parseTime(timeStr, calendar: calendar) else { return .failure(.unreadableTime(timeStr)) }
        let day = (dateStr ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !day.isEmpty, day != "today" {
            // A weekday means the next one this time is still ahead on.
            if let weekday = AlarmRepeat.weekday(named: day), let days = AlarmRepeat(weekdays: [weekday]),
               let ring = days.nextRing(hour: time.hour, minute: time.minute, after: now, calendar: calendar) {
                return .success(ring)
            }
            // A date that can't be read is said, never taken for today.
            guard let named = namedDay(day, now: now, calendar: calendar),
                  let ring = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: named) else {
                return .failure(.unreadableDate(day))
            }
            return ring > now ? .success(ring) : .failure(.alreadyPassed)
        }
        // Default: next occurrence (today if in the future, tomorrow if already passed)
        var target = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: now)!
        if target <= now {
            target = calendar.date(byAdding: .day, value: 1, to: target)!
        }
        return .success(target)
    }

    enum ResolutionError: Error, Equatable {
        case noTime
        case unreadableTime(String)
        case unreadableDate(String)
        case alreadyPassed

        var message: String {
            switch self {
            case .noTime:
                return "No time provided. Say something like 'set an alarm for 7 AM'."
            case .unreadableTime(let text):
                return "Couldn't parse time '\(text)'. Try formats like '7:00 AM', '6:30', or '22:00'."
            case .unreadableDate(let text):
                return "Couldn't set the alarm: '\(text)' is not a date this tool can read. Use 'today', 'tomorrow' or 'YYYY-MM-DD'."
            case .alreadyPassed:
                return "Couldn't set the alarm: that date and time have already passed."
            }
        }
    }

    private func setAlarm(args: [String: Any]) async -> String {
        let repeats: AlarmRepeat?
        switch AlarmRepeat.read(args["repeat"]) {
        case .once: repeats = nil
        case .days(let days): repeats = days
        case .unreadable(let text):
            return "Couldn't set the alarm: it can repeat on days of the week, and '\(text)' is not that. "
                + "Ask which days they want."
        }
        let time = args["time"] as? String, date = args["date"] as? String
        let alarmDate: Date
        // The days say when a repeating alarm rings, so a date only matters if it is later (below).
        switch Self.resolveDate(time: time, date: repeats == nil ? date : nil, now: now()) {
        case .failure(let error): return error.message
        case .success(let once):
            let clock = Calendar.current.dateComponents([.hour, .minute], from: once)
            alarmDate = repeats?.nextRing(hour: clock.hour ?? 0, minute: clock.minute ?? 0, after: now()) ?? once
        }
        let label = args["label"] as? String ?? "Alarm"
        let plan = AlarmPlan(label: label, date: alarmDate, repeats: repeats)
        let when = formatAlarmTime(alarmDate)
        let repeating = repeats.map { "\($0.phrase) at \(Wording.timeOfDay(alarmDate))" }
        let summary = "Alarm \(repeating ?? when)"
        let timeUntil = alarmDate.timeIntervalSince(now())
        let hoursUntil = Int(timeUntil) / 3600
        let minsUntil = (Int(timeUntil) % 3600) / 60
        let startNote = lateStartNote(repeats: repeats, date: date, firstRing: alarmDate)

        let authorization = await realAlarm?.authorize() ?? .unavailable
        var choice = AlarmBackendChoice.decide(authorization: authorization)
        if case .alarmKit = choice, let realAlarm {
            switch await set(plan, with: realAlarm) {
            case .failed:
                choice = .notification(reason: .schedulingFailed)
            case let outcome:
                let checked = outcome == .set
                ActivityToolReporting.title("Set an alarm for you")
                // Plan LC §6: the lens hears it ring (the permission may have just been granted).
                await MainActor.run { TimerCompletionWatch.shared.startWatchingAlarms() }
                // Plan LA: a real alarm is on the clock, once it has been seen there.
                ActionCompletionReport.record(checked ? .done(summary: summary) : .partial(reason: .unverified))
                return Wording.alarmSet(label: label, when: when, repeating: repeating, hoursUntil: hoursUntil,
                                        minutesUntil: minsUntil, checked: checked) + startNote
            }
        }
        guard case .notification(let reason) = choice else { return Wording.notClockApp }
        if await fallback.authorize() != .authorized {
            return "Couldn't set the alarm: the alarm permission is off and notifications for this app are off too. "
                + "Turn one of them on in iPhone Settings."
        }
        guard await set(plan, with: fallback) == .set else {
            return "Couldn't set the alarm: the iPhone did not keep it. Tell them no alarm is set."
        }
        ActivityToolReporting.title("Set a notification alarm for you")
        // Plan LA: only a notification stands in for the alarm, and the reply says why — the
        // wearer hears it.
        ActionCompletionReport.record(.partial(reason: .leftNotification))
        return Wording.notificationSet(label: label, when: when, repeating: repeating, hoursUntil: hoursUntil,
                                       minutesUntil: minsUntil, reason: reason) + startNote
    }

    /// A repeating alarm has no start date, so "every weekday from the 12th" rings before it.
    private func lateStartNote(repeats: AlarmRepeat?, date: String?, firstRing: Date) -> String {
        guard repeats != nil, let date, let day = Self.namedDay(date, now: now()),
              Calendar.current.startOfDay(for: day) > firstRing else { return "" }
        return " A repeating alarm cannot wait for a later start date: say that it starts ringing before the date they gave."
    }

    // MARK: - Setting one, and checking it is there

    private enum SetOutcome { case set, unchecked, failed }

    /// Schedules `plan` and reads the alarms back to see it among them, for the days and time that
    /// were asked for. One that isn't there is cancelled, so what replaces it never rings beside it.
    private func set(_ plan: AlarmPlan, with backend: any AlarmScheduler) async -> SetOutcome {
        guard let id = try? await backend.schedule(plan) else { return .failed }
        switch await look(at: backend, for: { $0.contains { $0.id == id && $0.isAsPlanned(plan) } }) {
        case .some(true): return .set
        case .none: return .unchecked
        case .some(false):
            _ = await backend.cancel(id: id)
            return .failed
        }
    }

    /// Whether the alarms that are set come to satisfy `isSettled`, looking up to three times
    /// because the system's list can trail a change. Nil when they could not be read at all.
    private func look(at backend: any AlarmScheduler, for isSettled: ([ScheduledAlarm]) -> Bool) async -> Bool? {
        var wasRead = false
        for attempt in 0..<3 {
            if attempt > 0 { await pause() }
            guard let alarms = try? await backend.pending() else { continue }
            if isSettled(alarms) { return true }
            wasRead = true
        }
        return wasRead ? false : nil
    }

    // MARK: - Listing

    private func listAlarms() async -> String {
        guard let real = try? await realAlarm?.pending() ?? [], let notices = try? await fallback.pending() else {
            return Wording.couldNotRead
        }
        // Both, because a permission turned on or off leaves some of each.
        let listings = [(real, true), (notices, false)].filter { !$0.0.isEmpty }
            .map { Wording.listing($0.0, real: $0.1, format: formatListTime) }
        return listings.isEmpty ? Wording.listing([], real: true, format: formatListTime) : listings.joined(separator: " ")
    }

    // MARK: - Cancelling

    private func cancelOneAlarm(args: [String: Any]) async -> String {
        let nothing = Wording.nothingCancelled
        var wanted = AlarmSelection(label: args["label"] as? String)
        if let text = args["time"] as? String, !text.isEmpty {
            guard let time = Self.parseTime(text) else { return "\(nothing): couldn't parse time '\(text)'." }
            (wanted.hour, wanted.minute) = (time.hour, time.minute)
        }
        if let text = args["date"] as? String, !text.isEmpty {
            guard let day = Self.namedDay(text, now: now()) else { return "\(nothing): couldn't read the date '\(text)'." }
            wanted.day = day
        }
        switch AlarmRepeat.read(args["repeat"]) {
        case .once: break
        case .days(let days): wanted.repeats = days
        case .unreadable(let text): return "\(nothing): couldn't tell which days '\(text)' means."
        }
        guard let alarms = await everyAlarm() else { return "\(nothing). \(Wording.couldNotRead)" }

        switch wanted.choose(from: alarms) {
        case .nothingSet:
            return Wording.nothingToCancel
        case .noMatch:
            return "\(nothing): no alarm matches that. Set in this app: \(lines(alarms)). Ask which one they mean."
        case .several(let matches):
            ActionCompletionReport.record(.awaitingWearer)
            return "\(nothing) yet: \(matches.count) alarms match. \(lines(matches)). Ask which one to cancel."
        case .repeatsBeyondThatDay(let alarm):
            ActionCompletionReport.record(.awaitingWearer)
            return "\(nothing) yet: \(alarm.label) rings \(alarm.repeats?.phrase ?? "more than once"), and one day alone "
                + "cannot be skipped. Ask whether to cancel it on every day; if yes, cancel it again without a date."
        case .found(let matches):
            let left = await cancel(matches)
            guard left.isEmpty else {
                return "\(nothing): the iPhone would not cancel \(lines(left)). Tell them it may still ring."
            }
            ActivityToolReporting.title("Cancelled an alarm")
            let still = alarms.count - matches.count
            return "Cancelled \(lines([matches[0]])). "
                + (still == 0 ? "No other alarms are set." : "\(still) other alarm\(still == 1 ? " is" : "s are") still set.")
        }
    }

    private func cancelAllAlarms() async -> String {
        guard let alarms = await everyAlarm() else { return "\(Wording.nothingCancelled). \(Wording.couldNotRead)" }
        let left = await cancel(alarms)
        let gone = alarms.count - left.count
        if gone > 0 { ActivityToolReporting.title("Cancelled your alarms") }
        guard !left.isEmpty else { return Wording.cancelled(gone) }
        return (gone == 0 ? "\(Wording.nothingCancelled). " : "\(Wording.cancelled(gone)) ")
            + "The iPhone would not cancel \(lines(left)). Tell them it may still ring."
    }

    /// Every alarm of both kinds, soonest first; nil when either could not be read.
    private func everyAlarm() async -> [ScheduledAlarm]? {
        guard let real = try? await realAlarm?.pending() ?? [], let notices = try? await fallback.pending() else { return nil }
        return (real + notices).sorted { $0.date < $1.date }
    }

    /// Cancels `alarms` and returns those still set afterwards. An id belongs to one backend; the
    /// other one answers that it has no such alarm.
    private func cancel(_ alarms: [ScheduledAlarm]) async -> [ScheduledAlarm] {
        var refused: Set<String> = []
        for alarm in alarms {
            if let realAlarm, await realAlarm.cancel(id: alarm.id) { continue }
            if await fallback.cancel(id: alarm.id) { continue }
            refused.insert(alarm.id)
        }
        let ids = Set(alarms.map(\.id)).subtracting(refused)
        for attempt in 0..<3 {
            if attempt > 0 { await pause() }
            guard let now = await everyAlarm() else { continue }
            let present = Set(now.map(\.id)).intersection(ids)
            if present.isEmpty { return alarms.filter { refused.contains($0.id) } }
            if attempt == 2 { return alarms.filter { refused.contains($0.id) || present.contains($0.id) } }
        }
        return alarms.filter { refused.contains($0.id) }
    }

    private func lines(_ alarms: [ScheduledAlarm]) -> String {
        alarms.map { Wording.line($0, format: formatListTime) }.joined(separator: "; ")
    }

    private func formatListTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        // A weekday names one day only within the week.
        let isWithinAWeek = date.timeIntervalSince(now()) < 6 * 86_400
        formatter.dateFormat = isWithinAWeek ? "EEEE h:mm a" : "EEEE, MMM d h:mm a"
        return formatter.string(from: date)
    }

    /// "today" and "tomorrow" relative to the tool's own `now`, not the wall clock, so a pinned
    /// test reads the same words a wearer would.
    private func formatAlarmTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        let calendar = Calendar.current
        let today = now()
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        if calendar.isDate(date, inSameDayAs: today) {
            formatter.dateFormat = "h:mm a"
            return "today at \(formatter.string(from: date))"
        } else if calendar.isDate(date, inSameDayAs: tomorrow) {
            formatter.dateFormat = "h:mm a"
            return "tomorrow at \(formatter.string(from: date))"
        } else {
            formatter.dateFormat = "EEEE, MMM d 'at' h:mm a"
            return formatter.string(from: date)
        }
    }

    static func parseTime(_ str: String, calendar: Calendar = .current) -> (hour: Int, minute: Int)? {
        let cleaned = str.lowercased().trimmingCharacters(in: .whitespaces)
        let formatter = DateFormatter()
        // The model writes these in English, whatever the phone's language or 24-hour setting.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["h:mm a", "h:mma", "ha", "h a", "HH:mm", "H:mm", "HHmm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: cleaned) {
                return (calendar.component(.hour, from: date), calendar.component(.minute, from: date))
            }
        }
        return nil
    }

    /// The day `text` names: "today", "tomorrow", a weekday or a date.
    static func namedDay(_ text: String, now: Date, calendar: Calendar = .current) -> Date? {
        let day = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let today = calendar.startOfDay(for: now)
        switch day {
        case "today": return today
        case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: today)
        default: break
        }
        if let weekday = AlarmRepeat.weekday(named: day) {
            return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
                .first { calendar.component(.weekday, from: $0) == weekday }
        }
        return parseDate(day, now: now, calendar: calendar)
    }

    /// A date with its own year keeps it. One without is the next such day, so "Jan 2" asked for on
    /// 31 December is two days away and not a year ago.
    static func parseDate(_ str: String, now: Date, calendar: Calendar = .current) -> Date? {
        guard !str.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        for format in ["yyyy-MM-dd", "MM/dd/yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: str) { return date }
        }
        for format in ["MMM d", "d MMM"] {
            formatter.dateFormat = format
            guard let date = formatter.date(from: str) else { continue }
            let named = calendar.dateComponents([.month, .day], from: date)
            return calendar.nextDate(after: calendar.startOfDay(for: now).addingTimeInterval(-1),
                                     matching: named, matchingPolicy: .nextTime)
        }
        return nil
    }
}
