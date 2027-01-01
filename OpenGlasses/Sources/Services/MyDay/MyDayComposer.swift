import Foundation

struct MyDayComposer: Sendable {
    let calendar: Calendar
    let locale: Locale
    let maxItems: Int

    init(calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent, maxItems: Int = 6) {
        self.calendar = calendar
        self.locale = locale
        self.maxItems = max(1, maxItems)
    }

    /// `span` is the stretch to cover for a wearer who works shifts (Plan PS); without one it is the
    /// calendar day, with the period read from the hour.
    func compose(inputs: MyDayInputs, now: Date, span: MyDaySpan? = nil) -> MyDaySnapshot {
        let span = span ?? .calendarDay(at: now, calendar: calendar)
        let period = span.period
        // Before midnight, with the briefing for a shift that starts just after it, today is still today.
        let startOfToday = min(span.startOfDay, calendar.startOfDay(for: now))
        let startOfTomorrow = span.startOfNextDay
        let endOfTomorrow = span.endOfNextDay

        // An all-day event today is briefing information, not a commitment: "today is someone's
        // birthday" is worth a slot over breakfast and is noise by lunchtime, because there is
        // nothing to do about it and nothing that changes. It holds a slot in the morning only.
        // Tomorrow's all-day events are untouched — the evening preview below is forward-looking,
        // which is a different question.
        let todayEvents = inputs.events
            .filter { $0.endDate > now && $0.startDate < ($0.isAllDay ? startOfTomorrow : span.end) }
            .filter { period == .morning || !$0.isAllDay }
            .sorted(by: eventOrder)
        let tomorrowEvents = inputs.events
            .filter { $0.startDate >= startOfTomorrow && $0.startDate < endOfTomorrow }
            .sorted(by: eventOrder)

        var ranked: [RankedItem] = []
        for event in todayEvents {
            ranked.append(eventItem(event, now: now))
        }
        if let travel = inputs.travel,
           travel.eventStart > now,
           travel.eventStart < endOfTomorrow {
            ranked.append(leaveByItem(travel, now: now))
        }
        let firstTomorrow = tomorrowEvents.first
        if period == .evening, let firstTomorrow {
            ranked.append(tomorrowItem(firstTomorrow))
            ranked.append(preparationItem(firstTomorrow))
        }

        for reminder in inputs.reminders {
            guard let item = reminderItem(
                reminder,
                now: now,
                startOfToday: startOfToday,
                startOfTomorrow: startOfTomorrow,
                endOfToday: span.end
            ) else { continue }
            ranked.append(item)
        }

        if let weather = inputs.weather {
            let includeRoutineWeather = period == .morning
            if weather.isDecisionRelevant || includeRoutineWeather {
                ranked.append(weatherItem(weather))
            }
        }

        for update in inputs.digestUpdates.prefix(MyDayDigestPolicy.limit) {
            ranked.append(digestItem(update))
        }

        if let goal = goalItem(inputs.goalSteps, now: now, startOfToday: startOfToday,
                               startOfTomorrow: startOfTomorrow, endOfTomorrow: endOfTomorrow) {
            ranked.append(goal)
        }

        // Cleared rows drop out *here* — after ranking, before the cap. Filtering the inputs would
        // have hidden the row from the headline's counts as well and left travel selection looking
        // at events the card no longer shows; filtering the finished snapshot would have left the
        // headline describing rows that are gone. Here, a cleared row also frees its slot for the
        // next-ranked one, which is what a wearer clearing clutter is asking for.
        let dismissed = inputs.dismissals
        // Each row once. EventKit gives every occurrence of a recurring event the same
        // identifier, so last night's occurrence still running and tonight's can both be today's,
        // and the card is drawn in a `List` keyed by id — two rows with one id assert in
        // `UICollectionView`'s batch-update validation. The first in rank order is kept.
        var seen = Set<MyDayItemID>()
        let surviving = ranked
            .sorted(by: rankedOrder)
            .filter { !MyDayDismissalPolicy.isDismissed($0.item, in: dismissed) }
            .map(\.item)
            .filter { seen.insert($0.id).inserted }
        // The cap still decides what the card and the spoken briefing carry — but what it left
        // out travels with the snapshot now instead of vanishing. A row appearing the moment
        // another was cleared is the same list all along; it only looked like conjuring because
        // nothing on screen could say how long the list was.
        let items = Array(surviving.prefix(maxItems))
        let overflowItems = Array(surviving.dropFirst(maxItems))

        return MyDaySnapshot(
            generatedAt: now,
            period: period,
            headline: headline(
                // The headline counts what the card is willing to show: an all-day event is part
                // of the morning's count and no part of the afternoon's, which keeps the sentence
                // and the rows telling the same story.
                todayCommitments: inputs.events.filter {
                    $0.startDate >= startOfToday && $0.startDate < ($0.isAllDay ? startOfTomorrow : span.end)
                        && (period == .morning || !$0.isAllDay)
                }.count,
                overdueReminders: inputs.reminders.filter {
                    guard let due = $0.dueDate else { return false }
                    return $0.hasTime ? due < now : due < startOfToday
                }.count,
                period: period,
                firstTomorrow: firstTomorrow,
                travel: inputs.travel,
                items: items
            ),
            items: items,
            overflowItems: overflowItems,
            sourceStates: inputs.sourceStates.sorted { $0.source.rawValue < $1.source.rawValue },
            nextRefreshAt: calendar.date(byAdding: .minute, value: 15, to: now)
        )
    }

    private func eventOrder(_ lhs: MyDayCalendarEvent, _ rhs: MyDayCalendarEvent) -> Bool {
        if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
        return lhs.id < rhs.id
    }

    private func eventItem(_ event: MyDayCalendarEvent, now: Date) -> RankedItem {
        let startsIn = event.startDate.timeIntervalSince(now)
        let isInProgress = !event.isAllDay && event.startDate <= now && event.endDate > now
        let urgency: MyDayUrgency
        let rank: Int
        if event.isAllDay {
            urgency = .upcoming
            rank = 4
        } else if isInProgress || startsIn <= 30 * 60 {
            urgency = .immediate
            rank = 0
        } else if startsIn <= 2 * 60 * 60 {
            urgency = .important
            rank = 2
        } else {
            urgency = .upcoming
            rank = 4
        }

        let detail: String
        if event.isAllDay {
            detail = place(event).map { String(localized: "All day at \($0)", comment: "My Day: an event. The value is a place.") }
                ?? String(localized: "All day")
        } else if isInProgress {
            let end = formatTime(event.endDate)
            detail = place(event).map { String(localized: "In progress until \(end) at \($0)", comment: "My Day: an event. A time, then a place.") }
                ?? String(localized: "In progress until \(end)", comment: "My Day: an event. The value is a time.")
        } else {
            let start = formatTime(event.startDate)
            detail = place(event).map { String(localized: "\(start) at \($0)", comment: "My Day: an event. A time, then a place.") } ?? start
        }

        return RankedItem(
            rank: rank,
            item: MyDayItem(
                id: .init(source: .calendar, rawValue: event.id),
                kind: .event,
                title: event.title,
                detail: detail,
                dueAt: event.startDate,
                urgency: urgency,
                actions: [.open]
            )
        )
    }

    /// Keyed apart from today's rows: tomorrow's first event is often the next occurrence of a
    /// series already on today's list, and the two share an EventKit identifier.
    private func tomorrowItem(_ event: MyDayCalendarEvent) -> RankedItem {
        RankedItem(
            rank: 5,
            item: MyDayItem(
                id: .init(source: .calendar, rawValue: "tomorrow:\(event.id)"),
                kind: .event,
                title: event.title,
                detail: tomorrowDetail(event),
                dueAt: event.startDate,
                urgency: .upcoming,
                actions: [.open]
            )
        )
    }

    private func tomorrowDetail(_ event: MyDayCalendarEvent) -> String {
        if event.isAllDay {
            return place(event).map { String(localized: "Tomorrow, all day at \($0)", comment: "My Day: an event. The value is a place.") }
                ?? String(localized: "Tomorrow, all day")
        }
        let start = formatTime(event.startDate)
        return place(event).map { String(localized: "Tomorrow, \(start) at \($0)", comment: "My Day: an event. A time, then a place.") }
            ?? String(localized: "Tomorrow, \(start)", comment: "My Day: an event. The value is a time.")
    }

    private func preparationDetail(_ event: MyDayCalendarEvent) -> String {
        if event.isAllDay {
            return place(event).map { String(localized: "Tomorrow, all day at \($0). Check what you need before then.", comment: "My Day: get ready for an event. The value is a place.") }
                ?? String(localized: "Tomorrow, all day. Check what you need before then.")
        }
        let start = formatTime(event.startDate)
        return place(event).map { String(localized: "Tomorrow at \(start) at \($0). Check what you need before then.", comment: "My Day: get ready for an event. A time, then a place.") }
            ?? String(localized: "Tomorrow at \(start). Check what you need before then.", comment: "My Day: get ready for an event. The value is a time.")
    }

    private func preparationItem(_ event: MyDayCalendarEvent) -> RankedItem {
        RankedItem(
            rank: 5,
            secondaryRank: 1,
            item: MyDayItem(
                id: .init(source: .calendar, rawValue: "prepare:\(event.id)"),
                kind: .preparation,
                title: String(localized: "Prepare for \(event.title)", comment: "My Day: get ready for an event tomorrow. The value is its title."),
                detail: preparationDetail(event),
                dueAt: event.startDate,
                urgency: .upcoming,
                actions: [.open]
            )
        )
    }

    /// A reminder's row, or nil if it is not part of *today*.
    ///
    /// My Day carried every incomplete reminder, ranking the undated ones last. On a real list
    /// that is most of them: a "someday" pile with no date attached is not a day's work, and it
    /// crowded out the things that were. So the card takes exactly two kinds — overdue, and due
    /// today — and everything else stays in Reminders, which is the app for it. Future-dated items
    /// were already ranked last for the same reason and are now excluded outright, so tomorrow's
    /// task cannot displace today's.
    ///
    /// This is the same contract the morning-only all-day rule set: the card curates, the source
    /// app keeps everything.
    private func reminderItem(
        _ reminder: MyDayReminder,
        now: Date,
        startOfToday: Date,
        startOfTomorrow: Date,
        endOfToday: Date
    ) -> RankedItem? {
        guard let dueDate = reminder.dueDate else { return nil }
        let isOverdue = reminder.hasTime ? dueDate < now : dueDate < startOfToday
        let isDueToday = dueDate >= startOfToday && dueDate < (reminder.hasTime ? endOfToday : startOfTomorrow)
        guard isOverdue || isDueToday else { return nil }

        let rank = isOverdue ? 2 : 3
        let urgency: MyDayUrgency = isOverdue ? .important : .upcoming

        let timing: String
        if isOverdue {
            timing = String(localized: "Overdue")
        } else {
            timing = reminder.hasTime ? String(localized: "Due \(formatTime(dueDate))") : String(localized: "Due today")
        }
        // The list is the answer to "which part of my life is this?", which a bare title cannot
        // give when the day's reminders arrive from every list at once.
        let detail = [timing, reminder.listName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        return RankedItem(
            rank: rank,
            secondaryRank: -reminder.priority,
            item: MyDayItem(
                id: .init(source: .reminders, rawValue: reminder.id),
                kind: .reminder,
                title: reminder.title,
                detail: detail,
                dueAt: reminder.dueDate,
                urgency: urgency,
                actions: [.complete, .open]
            )
        )
    }

    private func leaveByItem(_ estimate: MyDayTravelEstimate, now: Date) -> RankedItem {
        let secondsUntilLeave = estimate.leaveAt.timeIntervalSince(now)
        let urgency: MyDayUrgency
        if secondsUntilLeave <= 0 {
            urgency = .immediate
        } else if secondsUntilLeave <= 30 * 60 {
            urgency = .important
        } else {
            urgency = .upcoming
        }

        let title = secondsUntilLeave <= 0
            ? String(localized: "Leave now for \(estimate.eventTitle)", comment: "My Day: time to go. The value is an event.")
            : String(localized: "Leave by \(formatTime(estimate.leaveAt)) for \(estimate.eventTitle)", comment: "My Day. A time, then an event.")
        let routeMinutes = max(1, Int((estimate.travelDuration / 60).rounded()))
        let bufferMinutes = max(0, Int((estimate.bufferDuration / 60).rounded()))
        let detail = travelDetail(estimate.mode, to: estimate.destination,
                                  routeMinutes: routeMinutes, bufferMinutes: bufferMinutes)

        return RankedItem(
            rank: 1,
            item: MyDayItem(
                id: .init(source: .travel, rawValue: "leave-by:\(estimate.eventID)"),
                kind: .leaveBy,
                title: title,
                detail: detail,
                dueAt: estimate.leaveAt,
                urgency: urgency,
                actions: [.directions]
            )
        )
    }

    /// A whole line for each way of travelling: an inserted "walking" cannot be translated.
    private func travelDetail(_ mode: MyDayTransportMode, to destination: String,
                              routeMinutes: Int, bufferMinutes: Int) -> String {
        guard bufferMinutes > 0 else {
            switch mode {
            case .walking:
                return String(localized: "\(routeMinutes) min walking to \(destination)", comment: "My Day. Minutes, then a place.")
            case .driving:
                return String(localized: "\(routeMinutes) min driving to \(destination)", comment: "My Day. Minutes, then a place.")
            case .transit:
                return String(localized: "\(routeMinutes) min transit to \(destination)", comment: "My Day. Minutes by public transport, then a place.")
            }
        }
        switch mode {
        case .walking:
            return String(localized: "\(routeMinutes) min walking to \(destination) + \(bufferMinutes) min buffer", comment: "My Day. Minutes, a place, then spare minutes.")
        case .driving:
            return String(localized: "\(routeMinutes) min driving to \(destination) + \(bufferMinutes) min buffer", comment: "My Day. Minutes, a place, then spare minutes.")
        case .transit:
            return String(localized: "\(routeMinutes) min transit to \(destination) + \(bufferMinutes) min buffer", comment: "My Day. Minutes by public transport, a place, then spare minutes.")
        }
    }

    private func weatherItem(_ weather: MyDayWeather) -> RankedItem {
        RankedItem(
            rank: weather.isDecisionRelevant ? 3 : 7,
            item: MyDayItem(
                id: .init(source: .weather, rawValue: "current"),
                kind: .weather,
                title: String(localized: "Weather"),
                detail: weather.summary,
                dueAt: nil,
                urgency: weather.isDecisionRelevant ? .important : .routine,
                actions: []
            )
        )
    }

    private func digestItem(_ update: MyDayDigestUpdate) -> RankedItem {
        RankedItem(
            rank: 8,
            item: MyDayItem(
                id: .init(source: .digest, rawValue: update.id),
                kind: .update,
                title: update.title,
                detail: update.detail,
                dueAt: update.createdAt,
                urgency: update.urgency,
                actions: [.dismiss]
            )
        )
    }

    /// Between the goal's id and the step's in a goals row's id: `<goal uuid>|<step uuid>`.
    static let goalItemSeparator = "|"

    /// The goals row (Plan IW P2): one item at most — the open step due soonest across the
    /// wearer's goals, if it is overdue, due today or due tomorrow. It ranks below a leave-by (rank
    /// 1) and above the weather: overdue and due-today steps sit with the day's other due work at
    /// rank 2, tomorrow's at rank 3, where a dated row still comes before the undated weather.
    /// Kind `.preparation` — a step is something to get ready, not an appointment.
    private func goalItem(
        _ steps: [MyDayGoalStep],
        now: Date,
        startOfToday: Date,
        startOfTomorrow: Date,
        endOfTomorrow: Date
    ) -> RankedItem? {
        guard let step = steps
            .filter({ $0.dueAt < endOfTomorrow })
            .min(by: { ($0.dueAt, $0.stepID.uuidString) < ($1.dueAt, $1.stepID.uuidString) })
        else { return nil }

        let isOverdue = step.dueAt < now
        let isDueToday = !isOverdue && step.dueAt < startOfTomorrow
        let timing: String
        if isOverdue {
            timing = String(localized: "Overdue")
        } else if isDueToday {
            timing = String(localized: "Due today")
        } else {
            timing = String(localized: "Due tomorrow")
        }
        return RankedItem(
            rank: isOverdue || isDueToday ? 2 : 3,
            item: MyDayItem(
                id: .init(source: .goals,
                          rawValue: step.goalID.uuidString.lowercased() + Self.goalItemSeparator
                              + step.stepID.uuidString.lowercased()),
                kind: .preparation,
                title: step.stepTitle,
                detail: "\(timing) · \(step.goalTitle)",
                dueAt: step.dueAt,
                urgency: isOverdue ? .important : .upcoming,
                actions: [.open, .complete, .dismiss]
            )
        )
    }

    private func rankedOrder(_ lhs: RankedItem, _ rhs: RankedItem) -> Bool {
        if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
        if lhs.item.dueAt != rhs.item.dueAt {
            return (lhs.item.dueAt ?? .distantFuture) < (rhs.item.dueAt ?? .distantFuture)
        }
        if lhs.secondaryRank != rhs.secondaryRank { return lhs.secondaryRank < rhs.secondaryRank }
        return lhs.item.id < rhs.item.id
    }

    private func headline(
        todayCommitments: Int,
        overdueReminders: Int,
        period: MyDayPeriod,
        firstTomorrow: MyDayCalendarEvent?,
        travel: MyDayTravelEstimate?,
        items: [MyDayItem]
    ) -> String {
        var parts: [String] = []
        if period == .evening, let firstTomorrow {
            if firstTomorrow.isAllDay {
                // No "all day" here: an event named "X's birthday" already is, and the absence
                // of a time says the rest. The card's detail row still carries the qualifier.
                parts.append(String(localized: "tomorrow includes \(firstTomorrow.title)", comment: "One clause of the day's summary, spoken; its first letter is made a capital. An event."))
            } else {
                parts.append(String(localized: "tomorrow starts with \(firstTomorrow.title) at \(formatTime(firstTomorrow.startDate))", comment: "One clause of the day's summary, spoken; its first letter is made a capital. An event, then a time."))
            }
        } else if todayCommitments > 0 {
            parts.append(todayCommitments == 1
                ? String(localized: "1 commitment today", comment: "One clause of the day's summary, spoken. Events in the calendar.")
                : String(localized: "\(todayCommitments) commitments today", comment: "One clause of the day's summary, spoken. Events in the calendar."))
        }
        if overdueReminders > 0 {
            parts.append(overdueReminders == 1
                ? String(localized: "1 overdue reminder", comment: "One clause of the day's summary, spoken.")
                : String(localized: "\(overdueReminders) overdue reminders", comment: "One clause of the day's summary, spoken."))
        }
        if let travel, items.contains(where: { $0.kind == .leaveBy }) {
            parts.append(String(localized: "leave by \(formatTime(travel.leaveAt)) for \(travel.eventTitle)", comment: "One clause of the day's summary, spoken; its first letter is made a capital. A time, then an event."))
        }
        if parts.isEmpty {
            if period == .evening {
                return items.isEmpty ? String(localized: "Your evening is clear.")
                    : String(localized: "Here is what matters before tomorrow.")
            }
            return items.isEmpty ? String(localized: "Your day is clear.")
                : String(localized: "Here is what matters today.")
        }
        let clauses = parts.dropFirst().reduce(parts[0]) { String(localized: "\($0); \($1)") }
        return String(localized: "\(Self.sentenceCased(clauses)).", comment: "Only the full stop that ends a sentence.")
    }

    /// Capitalize only the leading character — the parts are written mid-sentence ("tomorrow
    /// includes…") and event titles keep their own casing.
    static func sentenceCased(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// Where the event is, or nil when it says nothing.
    private func place(_ event: MyDayCalendarEvent) -> String? {
        guard let location = event.location,
              !location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return location
    }

    private struct RankedItem {
        let rank: Int
        var secondaryRank: Int = 0
        let item: MyDayItem
    }
}

enum MyDaySpeechPolicy {
    /// A conservative deterministic ceiling for the normal iOS speech rate. Actual device timing
    /// remains a physical-device release check because installed voices and accessibility speech
    /// settings vary.
    static let maximumDuration: TimeInterval = 35
    static let wordsPerSecond = 2.4
    static let charactersPerSecond = 15.0
    static let maximumWords = Int(maximumDuration * wordsPerSecond)
    static let maximumCharacters = Int(maximumDuration * charactersPerSecond)

    static func estimatedDuration(for text: String) -> TimeInterval {
        let words = text.split(whereSeparator: { $0.isWhitespace }).count
        return max(
            Double(words) / wordsPerSecond,
            Double(text.count) / charactersPerSecond
        )
    }

    static func bounded(_ text: String) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        var result = words.prefix(maximumWords).joined(separator: " ")
        if result.count > maximumCharacters - 1 {
            result = String(result.prefix(maximumCharacters - 1))
            if let lastSpace = result.lastIndex(of: " ") {
                result = String(result[..<lastSpace])
            }
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.count < text.trimmingCharacters(in: .whitespacesAndNewlines).count else {
            return result
        }
        return result.trimmingCharacters(in: .punctuationCharacters) + "…"
    }
}

struct MyDaySpokenFormatter: Sendable {
    func format(_ snapshot: MyDaySnapshot) -> String {
        var candidates = [snapshot.headline]

        let unavailable = snapshot.sourceStates.filter { $0.availability != .available }
        if !unavailable.isEmpty {
            let names = unavailable.map { $0.source.displayName }
            let list = names.dropFirst().reduce(names[0]) { String(localized: "\($0) and \($1)") }
            candidates.append(names.count == 1
                ? String(localized: "\(list) is unavailable.", comment: "Spoken. One source of the day's list, such as Calendar.")
                : String(localized: "\(list) are unavailable.", comment: "Spoken. Two or more sources of the day's list, such as Calendar and Weather."))
        }

        candidates.append(contentsOf: snapshot.items.map { item in
            if let detail = item.detail, !detail.isEmpty {
                return String(localized: "\(item.title): \(detail).", comment: "Spoken: a row of the day's list, then its details.")
            }
            return String(localized: "\(item.title).", comment: "Only the full stop that ends a sentence.")
        })

        var result = ""
        for candidate in candidates {
            let proposed = result.isEmpty ? candidate : result + " " + candidate
            if MyDaySpeechPolicy.estimatedDuration(for: proposed) <= MyDaySpeechPolicy.maximumDuration {
                result = proposed
            } else if result.isEmpty {
                result = MyDaySpeechPolicy.bounded(candidate)
            } else {
                break
            }
        }
        return MyDaySpeechPolicy.bounded(result)
    }
}
