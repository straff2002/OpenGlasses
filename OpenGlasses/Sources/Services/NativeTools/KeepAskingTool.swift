import Foundation

/// "Every weekday from 7:15, keep asking me until I've taken my tablets" (Plan LG). Sets, lists,
/// settles and removes; `KeepAskingService` does the asking.
struct KeepAskingTool: NativeTool {
    let name = "keep_asking"
    let description = "Ask the user again and again until they say something is done: 'keep asking me until I've sent it', 'nag me every 10 minutes'. Also for their answer to one that is asking: done, or stop for today. For a single reminder use reminder; to wake up use set_alarm; to count down use set_timer; for getting in or out of the car use car_reminder; for an event use calendar."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "enum": ["add", "list", "done", "stop_today", "remove"],
                       "description": "'done': they did it. 'stop_today': no more today, the next day still asks. 'remove': never again"],
            "title": ["type": "string",
                      "description": "What to ask about, short: 'Take your tablets'. For done, stop_today and remove: words from it, or leave out for the one asking now"],
            "id": ["type": "string", "description": "An id you were given, when several match"],
            "first_ask": ["type": "string",
                          "description": "Time of day to start, such as '7:15'. Leave out to start one interval from now"],
            "interval_minutes": ["type": "integer", "description": "Minutes between asks. Default 10, at least 5"],
            "deadline": ["type": "string", "description": "Time of day to give up. Default one hour after first_ask"],
            "days": ["type": "string",
                     "description": "'once' (default), 'weekdays', 'every day', or the weekdays it repeats on: 'monday, thursday'"],
            "date": ["type": "string", "description": "For once: the day, such as '2026-03-18' or 'tomorrow'"],
            "except": ["type": "string", "description": "For repeating: days to leave out, as dates with commas between"],
        ] as [String: Any],
        "required": ["action"],
    ]

    var service: KeepAskingService = .shared

    static let unreadable = "The keep-asking list can't be read on this phone right now, so nothing was changed."
    static let notificationsOff = "Notifications are off for Avenkin, so it can only ask while the app is open. "
        + "The user can turn them on in the phone's Settings."

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change what I keep asking about")
        if service.store.isUnreadable { service.store.reload() }
        guard !service.store.isUnreadable else { return Self.unreadable }
        service.closeMissed()
        switch (args["action"] as? String ?? "list").lowercased().replacingOccurrences(of: " ", with: "_") {
        case "add", "create", "set": return await add(args)
        case "list", "show":
            ActivityToolReporting.noRow()
            return list()
        case "done", "complete", "finished": return settle(args, as: .done)
        case "stop_today", "stop", "skip", "skip_today": return settle(args, as: .stopped)
        case "remove", "delete": return await remove(args)
        default: return "Unknown action. Use add, list, done, stop_today or remove."
        }
    }

    // MARK: Adding

    private func add(_ args: [String: Any]) async -> String {
        let reminder: KeepAskingReminder
        var notes: [String]
        switch KeepAskingRequest.read(args, now: service.now(), calendar: service.calendar()) {
        case .problem(let words): return words
        case .reminder(let read, let said):
            reminder = read
            notes = said
        }
        let twin = service.store.reminders.first {
            KeepAskingReminder.folded($0.title) == KeepAskingReminder.folded(reminder.title) && !$0.hasSameSchedule(as: reminder)
        }
        switch await service.add(reminder) {
        case .full:
            return "Not set. There are already \(KeepAskingPlanner.mostReminders) of these, the most the phone can keep. "
                + "Remove one first."
        case .noRoom:
            return "Not set. The phone can only hold \(KeepAskingPlanner.budget) of these notifications at a time, and with the "
                + "others that day, \(Self.times(reminder.askMinutes.count)) is too many. "
                + "Ask less often, stop sooner, or remove another one."
        case .notSaved:
            return "Not set. It couldn't be saved on this phone."
        case .added(let kept, let replaced, let mayNotify):
            ActivityToolReporting.title("Set something to keep asking about")
            let words = self.words
            if reminder.isCutShort, let last = reminder.askMinutes.last {
                notes.append("That's \(KeepAskingReminder.asksADay) times, the most in a day, so the last is at \(words.time(minutes: last)).")
            }
            if let twin {
                notes.append("There is also one with the same words from \(words.time(minutes: twin.firstAsk)) (id \(Self.id(twin))). "
                             + "If this replaces it, remove that one.")
            }
            if !mayNotify { notes.append(Self.notificationsOff) }
            let lead = replaced ? "Changed" : "Set"
            return ([lead + ": " + schedule(kept) + ".", next(kept)] + notes).joined(separator: " ")
        }
    }

    // MARK: Answering

    private func settle(_ args: [String: Any], as kind: KeepAskingOutcome.Kind) -> String {
        let now = service.now(), calendar = service.calendar()
        let asked = KeepAskingPlanner.recentlyAsked(service.store.reminders, now: now, calendar: calendar)
        let found: [KeepAskingReminder]
        switch find(args) {
        case .none(let words): return words
        case .all(let matches): found = matches
        }
        // Several fit: the one that has just asked, or is asking today, is the one they mean.
        var fitting = found
        if fitting.count > 1 {
            let justAsked = found.filter { reminder in asked.contains { $0.reminder.id == reminder.id } }
            let asking = found.filter { KeepAskingPlanner.isAsking($0, now: now, calendar: calendar) }
            fitting = !justAsked.isEmpty ? justAsked : !asking.isEmpty ? asking : found
        }
        guard fitting.count == 1, let reminder = fitting.first else { return Self.which(fitting) }
        let today = KeepAskingDay.key(for: now, calendar: calendar)
        let day: String
        if let recent = asked.first(where: { $0.reminder.id == reminder.id }) {
            day = recent.day
        } else if case .once(let only) = reminder.days {
            day = only
        } else if reminder.applies(on: now, calendar: calendar) {
            day = today
        } else {
            return "\(reminder.title) isn't one for today, so nothing was changed. " + next(reminder)
        }
        if reminder.outcome(on: day) == .done { return "\(reminder.title) was already marked done." }
        guard service.settle(reminder.id, day: day, as: kind) else {
            return "It won't ask again for now, but that couldn't be saved on this phone."
        }
        let after = service.store.reminders.first { $0.id == reminder.id } ?? reminder
        if kind == .done {
            ActivityToolReporting.title("Marked something done and stopped asking")
            return "Done: \(reminder.title). " + next(after, orElse: "It won't ask again.")
        }
        ActivityToolReporting.title("Stopped asking for the day")
        return "Stopped for \(day == today ? "today" : "that day"): \(reminder.title). " + next(after, orElse: "It won't ask again.")
    }

    private func remove(_ args: [String: Any]) async -> String {
        let found: [KeepAskingReminder]
        switch find(args) {
        case .none(let words): return words
        case .all(let matches): found = matches
        }
        guard found.count == 1, let reminder = found.first else { return Self.which(found) }
        guard await service.remove([reminder.id]) else { return "Not removed. It couldn't be saved on this phone." }
        ActivityToolReporting.title("Stopped asking about something for good")
        return "Removed: \(reminder.title). It won't ask again on any day."
    }

    // MARK: Finding one

    private enum Found {
        case none(String)
        case all([KeepAskingReminder])
    }

    private func find(_ args: [String: Any]) -> Found {
        let all = service.store.reminders
        guard !all.isEmpty else { return .none("There is nothing it keeps asking about.") }
        if let id = KeepAskingRequest.text(args["id"])?.lowercased() {
            let matches = all.filter { $0.id.uuidString.lowercased().hasPrefix(id) }
            return matches.count == 1 ? .all(matches) : .none("No reminder has that id. Use action 'list' to see them.")
        }
        let wanted = KeepAskingReminder.folded(args["title"] as? String ?? "")
        guard !wanted.isEmpty else { return .all(all) }
        let exact = all.filter { KeepAskingReminder.folded($0.title) == wanted }
        if !exact.isEmpty { return .all(exact) }
        let words = Set(wanted.split(separator: " "))
        let matches = all.filter { words.isSubset(of: Set(KeepAskingReminder.folded($0.title).split(separator: " "))) }
        return matches.isEmpty
            ? .none("None of them has those words: \(all.map(\.title).joined(separator: "; ")).") : .all(matches)
    }

    private static func which(_ reminders: [KeepAskingReminder]) -> String {
        "Which one? Nothing was changed. " + reminders.map { "\($0.title) (id \(id($0)))" }.joined(separator: "; ") + "."
    }

    // MARK: Words

    private var words: KeepAskingWords { KeepAskingWords(now: service.now(), calendar: service.calendar()) }

    static func id(_ reminder: KeepAskingReminder) -> String { String(reminder.id.uuidString.lowercased().prefix(8)) }

    private static func times(_ count: Int) -> String { count == 1 ? "1 time" : "\(count) times" }

    private func list() -> String {
        let reminders = service.store.reminders
        guard !reminders.isEmpty else { return "There is nothing it keeps asking about." }
        let now = service.now(), calendar = service.calendar()
        let today = KeepAskingDay.key(for: now, calendar: calendar)
        return reminders.map { reminder in
            var line = schedule(reminder) + "."
            switch reminder.outcome(on: today) {
            case .done: line += " Done today."
            case .stopped: line += " Stopped for today."
            case .missed: line += " Not answered today."
            case nil:
                if KeepAskingPlanner.isAsking(reminder, now: now, calendar: calendar) { line += " Asking now." }
            }
            return "\(line) \(next(reminder, orElse: "It won't ask again.")) (id \(Self.id(reminder)))"
        }.joined(separator: "\n")
    }

    /// "Take your tablets, weekdays from 7:15 AM every 10 minutes until 8:15 AM".
    private func schedule(_ reminder: KeepAskingReminder) -> String {
        let words = self.words
        let last = reminder.askMinutes.last ?? reminder.firstAsk
        let start = words.time(minutes: reminder.firstAsk)
        let times = last == reminder.firstAsk
            ? "at \(start)" : "from \(start) every \(reminder.interval) minutes until \(words.time(minutes: last))"
        return "\(reminder.title), \(days(reminder)) \(times)"
    }

    private func days(_ reminder: KeepAskingReminder) -> String {
        let calendar = service.calendar(), words = self.words
        func name(_ key: String) -> String {
            guard let date = KeepAskingDay.start(of: key, calendar: calendar) else { return key }
            if words.isToday(date) { return "today" }
            return words.isTomorrow(date) ? "tomorrow" : words.day(date)
        }
        switch reminder.days {
        case .once(let day):
            return name(day)
        case .weekly(let weekdays, let except):
            let base: String
            switch weekdays {
            case KeepAskingDays.everyDay: base = "every day"
            case KeepAskingDays.monToFri: base = "weekdays"
            default:
                let names = ["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"]
                base = weekdays.map { names[$0 - 1] }.joined(separator: ", ")
            }
            let today = KeepAskingDay.key(for: words.now, calendar: calendar)
            let ahead = except.filter { $0 >= today }
            return ahead.isEmpty ? base : "\(base) except \(ahead.map(name).joined(separator: ", ")),"
        }
    }

    /// "It next asks tomorrow at 7:15 AM."
    private func next(_ reminder: KeepAskingReminder, orElse none: String = "") -> String {
        let words = self.words
        guard let ask = KeepAskingPlanner.nextAsk(reminder, now: words.now, calendar: words.calendar) else { return none }
        let day = words.isToday(ask.at) ? "today" : words.isTomorrow(ask.at) ? "tomorrow" : "on \(words.day(ask.at))"
        return "It next asks \(day) at \(words.time(ask.at))."
    }
}
