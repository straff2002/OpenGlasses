import Foundation

/// The wearer's calendar by voice: read it, add to it, and move, change, delete and undo.
///
/// What is changed is one occurrence unless the wearer asked for the later ones too, and it is said
/// to have changed only after the calendar saved it. The rules are in `CalendarChangeRules.swift`;
/// the calendar itself is behind `CalendarEventStoring`.
final class CalendarTool: NativeTool, @unchecked Sendable {
    let name = "calendar"
    let description = "The user's iPhone calendar: read what's on, and add, move, change or delete events, or undo the last change. To change one, give words from its title in 'search'. If several fit, nothing changes and you get their ids. A task to be reminded of is 'reminder'."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "description": "today, tomorrow, next, upcoming, create, move (day or time), update (title, place, length), delete or undo."
            ],
            "title": [
                "type": "string",
                "description": "A new event's title, or the new title."
            ],
            "search": [
                "type": "string",
                "description": "Event to change: words from its title now."
            ],
            "event_id": [
                "type": "string",
                "description": "An id you were given."
            ],
            "current_date": [
                "type": "string",
                "description": "Day that event is on now, to narrow search. Never the new day."
            ],
            "date": [
                "type": "string",
                "description": "New event's day, or the day to move to: '2026-03-18', 'tomorrow' or a weekday."
            ],
            "start_time": [
                "type": "string",
                "description": "Start, or new start: '15:00' or '3pm'."
            ],
            "duration_minutes": [
                "type": "integer",
                "description": "60 if not given for a new event."
            ],
            "location": [
                "type": "string"
            ],
            "scope": [
                "type": "string",
                "enum": ["this", "future"],
                "description": "Repeating event: this one (default), or it and later ones."
            ]
        ] as [String: Any],
        "required": ["action"]
    ]

    /// Asks the wearer before a change that other people may be told about, or that can't be undone.
    /// Set by the app; without it those changes are refused.
    var confirm: (@MainActor (CalendarQuestion) async -> ConfirmationOutcome)?

    /// How long after the call began a yes still counts. Inside the call's own time limit
    /// (`executionSemantics`): once that has passed the assistant has said it doesn't know what
    /// happened, and nothing may happen after it.
    static let answerWithin: TimeInterval = 50

    /// How far ahead an event is looked for.
    static let daysAhead = 90
    static let listed = 5
    private static let longestMinutes = 14 * 24 * 60

    private let eventStore: any CalendarEventStoring
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    /// The last change, in memory only.
    private var lastChange: CalendarUndo?

    @MainActor
    convenience init() {
        self.init(eventStore: EventKitDayStore())
    }

    @MainActor
    init(eventStore: any CalendarEventStoring, calendar: Calendar = .current,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.eventStore = eventStore
        self.calendar = calendar
        self.now = now
    }

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change your calendar")
        let deadline = now().addingTimeInterval(Self.answerWithin)
        // Request calendar access
        let granted: Bool
        granted = try await eventStore.requestCalendarAccess()

        guard granted else {
            return "Calendar access denied. Please enable calendar access in iPhone Settings > Privacy & Security > Calendars."
        }

        let action = (args["action"] as? String ?? "today").lowercased()

        switch action {
        case "today", "schedule":
            ActivityToolReporting.noRow()
            return getTodayEvents()
        case "next":
            ActivityToolReporting.noRow()
            return getNextEvent()
        case "upcoming", "week", "this_week":
            ActivityToolReporting.noRow()
            return getUpcomingEvents(days: 7)
        case "tomorrow":
            ActivityToolReporting.noRow()
            return getTomorrowEvents()
        case "create", "add":
            ActivityToolReporting.title("Didn't add an event to your calendar")
            return createEvent(args: args)
        case "move", "reschedule":
            return await change(args, as: .move, by: deadline)
        case "update", "change", "edit", "rename":
            return await change(args, as: .update, by: deadline)
        case "delete", "cancel", "remove":
            return await delete(args, by: deadline)
        case "undo":
            return await undo(by: deadline)
        default:
            return "Unknown action '\(action)'. Use: today, next, upcoming, tomorrow, create, move, update, delete, or undo."
        }
    }

    // MARK: - Reading

    private func getTodayEvents() -> String {
        let startOfDay = calendar.startOfDay(for: now())
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay)!
        let events = eventStore.calendarEvents(from: startOfDay, to: endOfDay)
        guard !events.isEmpty else {
            return "Your calendar is clear today. No events scheduled."
        }
        return "Today's schedule (\(events.count) event\(events.count == 1 ? "" : "s")): \(dayList(events))."
    }

    private func getTomorrowEvents() -> String {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now()))!
        let endOfTomorrow = calendar.date(byAdding: .day, value: 1, to: tomorrow)!
        let events = eventStore.calendarEvents(from: tomorrow, to: endOfTomorrow)
        guard !events.isEmpty else {
            return "No events scheduled for tomorrow."
        }
        return "Tomorrow's schedule (\(events.count) event\(events.count == 1 ? "" : "s")): \(dayList(events))."
    }

    private func dayList(_ events: [EventKitCalendarRecord]) -> String {
        events.map { event -> String in
            var desc = event.isAllDay ? "All day: \(event.title)" : "\(clock(event.startDate)): \(event.title)"
            if let location = event.location, !location.isEmpty {
                desc += " at \(location)"
            }
            return desc
        }
        .joined(separator: ". ")
    }

    private func getNextEvent() -> String {
        let now = self.now()
        let endDate = calendar.date(byAdding: .day, value: 7, to: now)!

        let events = eventStore.calendarEvents(from: now, to: endDate)
            .filter { !$0.isAllDay }
            .sorted { $0.startDate < $1.startDate }

        guard let next = events.first else {
            return "No upcoming events in the next 7 days."
        }

        if calendar.isDate(next.startDate, inSameDayAs: now) {
            let minsUntil = Int(next.startDate.timeIntervalSince(now) / 60)

            var desc = "Next up: \(next.title) at \(clock(next.startDate))"
            if minsUntil > 0 {
                if minsUntil < 60 {
                    desc += " (in \(minsUntil) minute\(minsUntil == 1 ? "" : "s"))"
                } else {
                    let hours = minsUntil / 60
                    let mins = minsUntil % 60
                    desc += " (in \(hours)h\(mins > 0 ? " \(mins)m" : ""))"
                }
            }
            if let location = next.location, !location.isEmpty {
                desc += " at \(location)"
            }
            return desc + "."
        } else {
            var desc = "Next up: \(next.title) on \(text(next.startDate, "EEEE 'at' h:mm a"))"
            if let location = next.location, !location.isEmpty {
                desc += " at \(location)"
            }
            return desc + "."
        }
    }

    private func getUpcomingEvents(days: Int) -> String {
        let start = now()
        let end = calendar.date(byAdding: .day, value: days, to: start)!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: start)!

        let events = eventStore.calendarEvents(from: start, to: end)

        guard !events.isEmpty else {
            return "No events in the next \(days) days."
        }

        let descriptions = events.prefix(10).map { event -> String in
            let day = calendar.isDate(event.startDate, inSameDayAs: start) ? "Today" :
                      calendar.isDate(event.startDate, inSameDayAs: tomorrow) ? "Tomorrow" :
                      text(event.startDate, "EEEE")
            if event.isAllDay {
                return "\(day): \(event.title) (all day)"
            }
            return "\(day) \(clock(event.startDate)): \(event.title)"
        }

        var result = "Upcoming (\(events.count) event\(events.count == 1 ? "" : "s")): \(descriptions.joined(separator: ". "))."
        if events.count > 10 {
            result += " Plus \(events.count - 10) more."
        }
        return result
    }

    // MARK: - Adding

    private func createEvent(args: [String: Any]) -> String {
        guard let title = Self.words(args, "title") else {
            return "No event title provided."
        }
        let when: When
        switch readWhen(args) {
        case .success(let read): when = read
        case .failure(let unreadable): return "Nothing was added. \(unreadable.sentence)"
        }
        guard let length = readMinutes(args) else { return "Nothing was added. \(Self.badLength)" }

        let startDate = Self.resolveStart(day: when.day, time: when.time, now: now(), calendar: calendar)
        let durationMinutes = length.minutes ?? 60
        let endDate = startDate.addingTimeInterval(TimeInterval(durationMinutes * 60))
        let location = Self.words(args, "location")

        do {
            let created = try eventStore.createEvent(CalendarEventDraft(
                title: title, startDate: startDate, endDate: endDate, location: location,
                alarms: [.offset(-15 * 60)]))
            remember(.created(created))
            ActivityToolReporting.title("Added an event to your calendar")
            var result = "Created: '\(title)' on \(text(startDate, "EEEE, MMM d 'at' h:mm a")) (\(durationMinutes) min)"
            if let location {
                result += " at \(location)"
            }
            result += ". You'll get a reminder 15 minutes before."
            return result + clash(with: created)
        } catch {
            return "Couldn't create event: \(error.localizedDescription)"
        }
    }

    // MARK: - Moving and changing

    private enum Edit {
        case move
        case update
    }

    private func change(_ args: [String: Any], as edit: Edit, by deadline: Date) async -> String {
        let wantedScope = Self.scope(args)
        let when: When
        switch readWhen(args) {
        case .success(let read): when = read
        case .failure(let unreadable): return "Nothing was changed. \(unreadable.sentence)"
        }
        guard let length = readMinutes(args) else { return "Nothing was changed. \(Self.badLength)" }
        // An empty place takes the place off; a place that isn't mentioned is left alone.
        let location = (args["location"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var title = Self.words(args, "title")

        let otherChange = when.isGiven || length.minutes != nil || location != nil
        var search = Self.words(args, "search")
        if edit == .move || (search == nil && otherChange && !Self.namesEvent(args)) {
            // A move has no new title, and a title given with only something else to change says
            // which event it is.
            search = search ?? title
            title = nil
        }
        if edit == .move, !when.isGiven {
            return "Nothing was changed. When should it move to? Give a new date, a start time, or both."
        }
        guard title != nil || otherChange else {
            return "Nothing was changed. Say what should be different: the title, place, length, day or time."
        }

        let event: CalendarEventDetails
        switch find(args, search: search, scope: wantedScope) {
        case .event(let found): event = found
        case .reply(let reply): return reply
        }
        if let refusal = Self.refusal(event, doing: edit == .move ? "move" : "change") { return refusal }

        var wanted = CalendarEventChange(event)
        if let title { wanted.title = title }
        if let location { wanted.location = location.isEmpty ? nil : location }
        switch CalendarMove.target(for: event, day: when.day, time: when.time, minutes: length.minutes,
                                   now: now(), calendar: calendar) {
        case .to(let start, let end):
            wanted.startDate = start
            wanted.endDate = end
        case .refused(.allDayTakesOnlyADate):
            return "Nothing was changed. \(Self.quoted(event)) is an all-day event, so it can move to another day but has no time or length to set."
        case .refused(.past):
            return "Nothing was changed. That time has already passed."
        }
        guard !wanted.changesNothing(in: event) else {
            return "Nothing was changed. \(Self.quoted(event)) is already like that: \(describe(event))."
        }

        let scope = Self.scope(wantedScope, for: event)
        let moves = wanted.startDate != event.startDate
        if event.hasGuests {
            let question: String
            if moves, scope == .thisAndLater {
                question = String(localized: "Move “\(Self.short(event.title))” and every later one to \(spokenDay(wanted.startDate, allDay: event.isAllDay))? The people invited may be told.")
            } else if moves {
                question = String(localized: "Move “\(Self.short(event.title))” to \(spokenDay(wanted.startDate, allDay: event.isAllDay))? The people invited may be told.")
            } else if scope == .thisAndLater {
                question = String(localized: "Change “\(Self.short(event.title))” on \(spokenDay(event.startDate, allDay: event.isAllDay)) and every later one? The people invited may be told.")
            } else {
                question = String(localized: "Change “\(Self.short(event.title))” on \(spokenDay(event.startDate, allDay: event.isAllDay))? The people invited may be told.")
            }
            if let stop = await ask(question, .changeWithGuests, about: event, by: deadline) { return stop }
        }

        do {
            let after = try eventStore.changeEvent(event.occurrence, to: wanted, scope: scope)
            remember(.changed(before: event, after: after, scope: scope))
            var reply: String
            if moves {
                ActivityToolReporting.title("Moved an event on your calendar")
                reply = "Moved \(Self.quoted(event)) to \(describe(after))."
            } else {
                ActivityToolReporting.title("Changed an event on your calendar")
                reply = "Changed \(Self.quoted(event)): \(describe(after))."
            }
            if after.title != event.title { reply += " It's now called \(Self.quoted(after))." }
            if after.location != event.location {
                reply += after.location.map { " The place is now \($0)." } ?? " It no longer has a place."
            }
            reply += Self.reach(event, scope)
            if event.hasGuests { reply += " The people invited may be told." }
            reply += " It can be undone for 30 minutes."
            let busier = moves || after.endDate > event.endDate
            return reply + (busier ? clash(with: after) : "")
        } catch {
            return "Nothing was changed. The calendar didn't save it: \(error.localizedDescription)"
        }
    }

    // MARK: - Deleting

    private func delete(_ args: [String: Any], by deadline: Date) async -> String {
        let wantedScope = Self.scope(args)
        let event: CalendarEventDetails
        switch find(args, search: Self.words(args, "search") ?? Self.words(args, "title"), scope: wantedScope) {
        case .event(let found): event = found
        case .reply(let reply): return reply
        }
        if let refusal = Self.refusal(event, doing: "cancel") { return refusal }

        // One event of the wearer's own comes back whole with "undo"; anything else is asked about.
        let scope = Self.scope(wantedScope, for: event)
        if let (question, kind) = deletionQuestion(event, scope: scope),
           let stop = await ask(question, kind, about: event, by: deadline) {
            return stop
        }
        do {
            try eventStore.deleteEvent(event.occurrence, scope: scope)
        } catch {
            return "Nothing was changed. The calendar didn't delete it: \(error.localizedDescription)"
        }
        ActivityToolReporting.title("Deleted an event from your calendar")
        remember(scope == .thisAndLater ? .cannotBeUndone : .deleted(event))
        var reply = "Deleted \(Self.quoted(event)), \(describe(event))."
        if scope == .thisAndLater {
            reply += " Every later one went too. That can't be undone."
        } else {
            if event.isRepeating { reply += " Only that one; the rest of the repeating event is still there." }
            reply += " It can be undone for 30 minutes"
            if event.isRepeating { reply += ", as a single event of its own" }
            if event.hasGuests { reply += ", without the people who were invited" }
            reply += "."
        }
        if event.hasGuests { reply += " The people invited may be told." }
        return reply
    }

    private func deletionQuestion(_ event: CalendarEventDetails, scope: CalendarChangeScope)
        -> (text: String, kind: CalendarQuestion.Kind)? {
        let title = Self.short(event.title)
        let when = spokenDay(event.startDate, allDay: event.isAllDay)
        switch (scope, event.hasGuests) {
        case (.thisOccurrence, false):
            return nil
        case (.thisOccurrence, true):
            return (String(localized: "Delete “\(title)” on \(when)? The people invited may be told. Undoing it won't invite them again."),
                    .deleteWithGuests)
        case (.thisAndLater, false):
            return (String(localized: "Delete “\(title)” on \(when) and every later one? This can't be undone."), .deleteLater)
        case (.thisAndLater, true):
            return (String(localized: "Delete “\(title)” on \(when) and every later one? The people invited may be told, and this can't be undone."),
                    .deleteLaterWithGuests)
        }
    }

    // MARK: - Undo

    private func remember(_ change: CalendarUndo.Change) {
        lastChange = CalendarUndo(change: change, madeAt: now())
    }

    private func undo(by deadline: Date) async -> String {
        guard let last = lastChange, last.isLive(at: now()) else {
            return "Nothing was changed. There is no calendar change from the last 30 minutes to undo."
        }
        switch last.change {
        case .cannotBeUndone:
            return "Nothing was changed. The last calendar change can't be undone."

        case .created(let created):
            guard let event = current(created) else { return Self.changedSince(created) }
            if event.hasGuests {
                let question = String(localized: "Delete “\(Self.short(event.title))” on \(spokenDay(event.startDate, allDay: event.isAllDay))? The people invited may be told.")
                if let stop = await ask(question, .deleteWithGuests, about: event, by: deadline) { return stop }
            }
            do { try eventStore.deleteEvent(event.occurrence, scope: .thisOccurrence) } catch {
                return "Nothing was changed. The calendar didn't delete it: \(error.localizedDescription)"
            }
            finishUndo()
            return "Undone. \(Self.quoted(event)) is off the calendar again."

        case .changed(let before, let after, let scope):
            guard let event = current(after) else { return Self.changedSince(after) }
            if event.hasGuests {
                let question = String(localized: "Put “\(Self.short(before.title))” back to \(spokenDay(before.startDate, allDay: before.isAllDay))? The people invited may be told.")
                if let stop = await ask(question, .changeWithGuests, about: event, by: deadline) { return stop }
            }
            do {
                let restored = try eventStore.changeEvent(event.occurrence, to: CalendarEventChange(before), scope: scope)
                finishUndo()
                return "Undone. \(Self.quoted(restored)) is back as it was: \(describe(restored))."
            } catch {
                return "Nothing was changed. The calendar didn't save it: \(error.localizedDescription)"
            }

        case .deleted(let event):
            do {
                let restored = try eventStore.createEvent(CalendarEventDraft(restoring: event))
                finishUndo()
                var reply = "Undone. \(Self.quoted(restored)) is back on the calendar: \(describe(restored))."
                if event.isRepeating { reply += " It's a single event now, not part of the repeating one." }
                if event.hasGuests { reply += " The people who were invited are not on it." }
                return reply
            } catch {
                return "Nothing was changed. The calendar didn't save it: \(error.localizedDescription)"
            }
        }
    }

    private func finishUndo() {
        lastChange = nil
        ActivityToolReporting.title("Undid your last calendar change")
    }

    /// The event as a change left it; nil when it has gone or anything about it is different now.
    /// The calendar can give a saved event another identifier when it syncs, so one that is the same
    /// in every other way is taken for it, when there is only one.
    private func current(_ left: CalendarEventDetails) -> CalendarEventDetails? {
        if let event = eventStore.eventDetails(left.occurrence) { return event.isUnchanged(from: left) ? event : nil }
        let same = eventStore.eventDetails(from: left.startDate.addingTimeInterval(-1),
                                           to: left.endDate.addingTimeInterval(1))
            .filter { $0.isUnchanged(from: left) && $0.calendarID == left.calendarID }
        return same.count == 1 ? same[0] : nil
    }

    private static func changedSince(_ event: CalendarEventDetails) -> String {
        "Nothing was changed. \(quoted(event)) has been changed or removed since, so it was left as it is."
    }

    // MARK: - Finding

    private enum Found {
        case event(CalendarEventDetails)
        case reply(String)
    }

    /// Whether the call says which event in a way that leaves `title` free to be the new title.
    private static func namesEvent(_ args: [String: Any]) -> Bool {
        words(args, "event_id") != nil || words(args, "current_date") != nil
    }

    private func find(_ args: [String: Any], search: String?, scope: CalendarChangeScope) -> Found {
        if let id = Self.words(args, "event_id") {
            guard let occurrence = CalendarOccurrenceID(text: id), let event = eventStore.eventDetails(occurrence) else {
                return .reply("Nothing was changed. No event has that id now. Look for it by words from its title.")
            }
            return .event(event)
        }

        let today = calendar.startOfDay(for: now())
        var from = today
        var to = calendar.date(byAdding: .day, value: Self.daysAhead + 1, to: today) ?? today
        var place = "in the next \(Self.daysAhead) days"
        if let text = Self.words(args, "current_date") {
            guard let day = CalendarWhen.day(text, now: now(), calendar: calendar) else {
                return .reply("Nothing was changed. \(Unreadable.day(text).sentence)")
            }
            guard day >= today else {
                return .reply("Nothing was changed. Only events from today on can be changed.")
            }
            from = day
            to = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            place = "on \(self.text(day, "EEEE, MMM d"))"
        } else if search == nil {
            return .reply("Nothing was changed. Which event? Give a few words from its title.")
        }

        let events = eventStore.eventDetails(from: from, to: to).filter { $0.endDate > from || $0.startDate >= from }
        let fits = search.map { CalendarEventFinder.matches($0, in: events) } ?? events
        guard let first = fits.first else {
            return .reply(search.map { "Nothing was changed. No event \(place) matches '\($0)'." }
                ?? "Nothing was changed. There is no event \(place).")
        }
        if fits.count == 1 { return .event(first) }
        // "All of them from now on" doesn't need to say which one it starts from.
        if scope == .thisAndLater, first.isRepeating,
           fits.allSatisfy({ $0.occurrence.eventID == first.occurrence.eventID }) {
            return .event(fits.first { $0.startDate >= now() } ?? first)
        }
        let list = fits.prefix(Self.listed)
            .map { "\(Self.quoted($0)) \(describe($0)) [event_id \($0.occurrence.text)]" }
            .joined(separator: "; ")
        let more = fits.count > Self.listed ? "; and \(fits.count - Self.listed) more" : ""
        return .reply("Nothing was changed. \(fits.count) events fit, so ask the user which one, by day and time, never by id: \(list)\(more).")
    }

    private static func refusal(_ event: CalendarEventDetails, doing verb: String) -> String? {
        if case .someoneElse(let name) = event.organizer {
            let who = name.map { short($0) } ?? "Someone else"
            return "Nothing was changed. \(who) organised that, so only they can \(verb) it."
        }
        guard event.calendarAllowsChanges else {
            return "Nothing was changed. \(quoted(event)) is on a calendar that can only be read, so it can't be changed from here."
        }
        return nil
    }

    // MARK: - Asking

    /// The reply that ends the call, or nil when the wearer said yes and the event is as it was.
    private func ask(_ question: String, _ kind: CalendarQuestion.Kind, about event: CalendarEventDetails,
                     by deadline: Date) async -> String? {
        guard let confirm else {
            return "Nothing was changed. That needs the user's confirmation, which isn't available right now."
        }
        let outcome = await confirm(CalendarQuestion(text: question, kind: kind,
                                                     answerWithin: max(1, deadline.timeIntervalSince(now()))))
        if outcome == .busy { return ConfirmationOutcome.busyToolResult }
        guard now() < deadline else {
            return "Nothing was changed. The user didn't answer in time. Ask whether they still want it."
        }
        guard outcome.isApproved else { return "Okay, nothing was changed." }
        // The answer was about the event as it was read out.
        guard let current = eventStore.eventDetails(event.occurrence), current.isUnchanged(from: event) else {
            return "Nothing was changed. \(Self.quoted(event)) changed while you were being asked."
        }
        return nil
    }

    // MARK: - Reading the call

    private struct When {
        var day: Date?
        var time: (hour: Int, minute: Int)?
        var isGiven: Bool { day != nil || time != nil }
    }

    private enum Unreadable: Error {
        case day(String)
        case time(String)

        var sentence: String {
            switch self {
            case .day(let text): "'\(CalendarTool.short(text))' isn't a day that can be read. Use a date like 2026-03-18, 'tomorrow' or a weekday."
            case .time(let text): "'\(CalendarTool.short(text))' isn't a time that can be read. Use a time like 15:00 or 3pm."
            }
        }
    }

    private func readWhen(_ args: [String: Any]) -> Result<When, Unreadable> {
        var when = When()
        var clock = Self.words(args, "start_time")
        if let date = Self.words(args, "date") {
            guard let day = CalendarWhen.day(date, now: now(), calendar: calendar) else { return .failure(.day(date)) }
            when.day = day
            clock = clock ?? CalendarWhen.splitDateAndTime(date)?.time
        }
        if let clock {
            guard let time = CalendarWhen.time(clock) else { return .failure(.time(clock)) }
            when.time = time
        }
        return .success(when)
    }

    private static let badLength = "The length has to be a number of minutes, from 1 up to two weeks."

    private struct Length {
        var minutes: Int?
    }

    /// The length asked for, with nil minutes when none was; nil when what was given is no length.
    private func readMinutes(_ args: [String: Any]) -> Length? {
        let minutes: Int
        switch args["duration_minutes"] {
        case nil, is NSNull: return Length()
        case let value as Int: minutes = value
        case let value as Double where value.isFinite && abs(value) < 1_000_000: minutes = Int(value.rounded())
        case let value as String:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return Length() }
            guard let read = Int(trimmed) else { return nil }
            minutes = read
        default: return nil
        }
        return (1...Self.longestMinutes).contains(minutes) ? Length(minutes: minutes) : nil
    }

    private static func words(_ args: [String: Any], _ key: String) -> String? {
        let text = (args[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func scope(_ args: [String: Any]) -> CalendarChangeScope {
        switch words(args, "scope")?.lowercased() {
        case "future", "following", "later", "all", "series": .thisAndLater
        default: .thisOccurrence
        }
    }

    /// Later ones only exist for a repeating event.
    private static func scope(_ wanted: CalendarChangeScope, for event: CalendarEventDetails) -> CalendarChangeScope {
        event.isRepeating ? wanted : .thisOccurrence
    }

    private static func reach(_ event: CalendarEventDetails, _ scope: CalendarChangeScope) -> String {
        guard event.isRepeating else { return "" }
        return scope == .thisAndLater ? " Every later one changed too; earlier ones didn't."
            : " Only that one changed; the rest of the repeating event is as it was."
    }

    // MARK: - Saying it

    /// "That overlaps with Lunch at 12:30 PM, and 2 more." with a space before it, or nothing.
    private func clash(with event: CalendarEventDetails) -> String {
        let others = CalendarClash.overlapping(event, in: eventStore.eventDetails(from: event.startDate, to: event.endDate))
        guard let first = others.first else { return "" }
        let more = others.count > 1 ? ", and \(others.count - 1) more" : ""
        return " That overlaps with \(Self.short(first.title)) at \(clock(first.startDate))\(more)."
    }

    /// "Friday, Jan 3 at 3:00 PM (45 min)", or "Friday, Jan 3, all day".
    private func describe(_ event: CalendarEventDetails) -> String {
        guard !event.isAllDay else { return text(event.startDate, "EEEE, MMM d") + ", all day" }
        let minutes = Int((event.endDate.timeIntervalSince(event.startDate) / 60).rounded())
        return "\(text(event.startDate, "EEEE, MMM d 'at' h:mm a")) (\(minutes) min)"
    }

    private func clock(_ date: Date) -> String { text(date, "h:mm a") }

    private func text(_ date: Date, _ format: String) -> String {
        let formatter = self.makeFormatter()
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    /// The day and time in the approval question, the way the phone's language writes them.
    private func spokenDay(_ date: Date, allDay: Bool) -> String {
        let formatter = self.makeFormatter()
        formatter.setLocalizedDateFormatFromTemplate(allDay ? "EEEEMMMd" : "EEEEMMMdjmm")
        return formatter.string(from: date)
    }

    private func makeFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = calendar.locale ?? .current
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        return formatter
    }

    private static func quoted(_ event: CalendarEventDetails) -> String { "'\(short(event.title))'" }

    private nonisolated static func short(_ text: String) -> String {
        text.count > 60 ? text.prefix(60) + "…" : text
    }

    // MARK: - Dates

    /// The new event's start: `day` (today when nil) at `time`.
    ///
    /// With no time it is the next full hour after `now`. Today that can be tomorrow's midnight:
    /// asked at 23:22, the next hour is 00:00, and setting hour 24 on today used to return nil and
    /// crash. On another day it is the same clock hour, capped at 23:00 so it stays on that day.
    nonisolated static func resolveStart(
        day: Date?,
        time: (hour: Int, minute: Int)?,
        now: Date,
        calendar: Calendar
    ) -> Date {
        let today = calendar.startOfDay(for: now)
        let day = day.map { calendar.startOfDay(for: $0) } ?? today

        if let time {
            return calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day)
                ?? calendar.date(byAdding: DateComponents(hour: time.hour, minute: time.minute), to: day)
                ?? day
        }

        let nextHour = calendar.nextDate(
            after: now,
            matching: DateComponents(minute: 0, second: 0),
            matchingPolicy: .nextTime
        ) ?? now.addingTimeInterval(3600)
        if day == today {
            return nextHour
        }
        let hour = min(calendar.component(.hour, from: now) + 1, 23)
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)
            ?? calendar.date(byAdding: .hour, value: hour, to: day)
            ?? day
    }

    /// Resolves a typed or spoken date to the start of that day in `calendar`'s time zone.
    ///
    /// An explicit year ("2027-01-15", "01/15/2027") is kept as given. A month and day alone
    /// ("Jan 15", "January 15") resolve to their next occurrence on or after `now`'s day, so a
    /// January date asked for in December lands in the coming year rather than the one just
    /// ending. 29 February resolves to the next year that has one.
    nonisolated static func resolveDate(_ str: String, now: Date, calendar: Calendar) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if let locale = calendar.locale {
            formatter.locale = locale
        }

        for format in ["yyyy-MM-dd", "MM/dd/yyyy", "MM-dd-yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: str) {
                return calendar.startOfDay(for: date)
            }
        }

        let today = calendar.startOfDay(for: now)
        for format in ["MMM d", "MMMM d"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: str) {
                let monthDay = calendar.dateComponents([.month, .day], from: date)
                // `nextDate(after:)` is exclusive, so step back a second to include today.
                guard let justBeforeToday = calendar.date(byAdding: .second, value: -1, to: today) else {
                    return nil
                }
                return calendar.nextDate(
                    after: justBeforeToday,
                    matching: monthDay,
                    matchingPolicy: .strict,
                    direction: .forward
                )
            }
        }
        return nil
    }
}

/// What the calendar tool asks before it touches an event other people are on, or something that
/// can't be put back.
struct CalendarQuestion {
    enum Kind: String, CaseIterable {
        case changeWithGuests, deleteWithGuests, deleteLater, deleteLaterWithGuests
    }

    let text: String
    let kind: Kind
    /// Seconds after which the question is taken away unanswered.
    let answerWithin: TimeInterval
}
