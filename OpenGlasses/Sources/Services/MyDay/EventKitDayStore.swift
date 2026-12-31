import EventKit
import Foundation

struct EventKitCalendarRecord: Equatable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let location: String?
    let notes: String?
    /// The event's people (Plan KT §9.3), mapped by `CalendarAttendeeMapper`.
    var attendees: [CalendarPerson] = []
}

struct EventKitReminderRecord: Equatable {
    let id: String
    let title: String
    let dueDate: Date?
    let hasTime: Bool
    let priority: Int
    /// `EKReminder.calendar.title` — the Reminders list the item lives on.
    let listName: String?

    init(id: String, title: String, dueDate: Date?, hasTime: Bool, priority: Int,
         listName: String? = nil) {
        self.id = id
        self.title = title
        self.dueDate = dueDate
        self.hasTime = hasTime
        self.priority = priority
        self.listName = listName
    }
}

@MainActor
final class EventKitDayStore {
    private let eventStore: EKEventStore

    init(eventStore: EKEventStore = EKEventStore()) {
        self.eventStore = eventStore
    }

    var hasCalendarReadAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    var hasRemindersAccess: Bool {
        EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    /// Scheduled My Day must never trigger a first-use permission sheet. A denied/restricted
    /// source is still resolved: its adapter can report an honest partial-availability state.
    var calendarAuthorizationIsResolved: Bool {
        EKEventStore.authorizationStatus(for: .event) != .notDetermined
    }

    var remindersAuthorizationIsResolved: Bool {
        EKEventStore.authorizationStatus(for: .reminder) != .notDetermined
    }

    func requestCalendarAccess() async throws -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return true
        case .notDetermined: return try await eventStore.requestFullAccessToEvents()
        default: return false
        }
    }

    func requestRemindersAccess() async throws -> Bool {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: return true
        case .notDetermined: return try await eventStore.requestFullAccessToReminders()
        default: return false
        }
    }

    func calendarEvents(from start: Date, to end: Date) -> [EventKitCalendarRecord] {
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        return eventStore.events(matching: predicate)
            .map { event in
                EventKitCalendarRecord(
                    id: event.eventIdentifier ?? event.calendarItemIdentifier,
                    title: event.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled",
                    startDate: event.startDate,
                    endDate: event.endDate,
                    isAllDay: event.isAllDay,
                    location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                    notes: event.notes?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                    attendees: CalendarAttendeeMapper.people(
                        organizer: event.organizer.map(EventKitParticipantRecord.init),
                        attendees: (event.attendees ?? []).map(EventKitParticipantRecord.init))
                )
            }
            .sorted {
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                return $0.id < $1.id
            }
    }

    /// The calendar accounts iOS Calendar holds, for `GoogleCalendarPresence` (Plan KT §9.1).
    func calendarSources() -> [CalendarSourceRecord] {
        eventStore.sources.map { source in
            CalendarSourceRecord(title: source.title, kind: CalendarSourceRecord.Kind(source.sourceType))
        }
    }

    // MARK: - Changes made by voice (`CalendarEventStoring`)

    func eventDetails(from start: Date, to end: Date) -> [CalendarEventDetails] {
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        return eventStore.events(matching: predicate).map(Self.details)
            .sorted {
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                return $0.occurrence.eventID < $1.occurrence.eventID
            }
    }

    func eventDetails(_ id: CalendarOccurrenceID) -> CalendarEventDetails? {
        occurrence(id).map(Self.details)
    }

    func createEvent(_ draft: CalendarEventDraft) throws -> CalendarEventDetails {
        let event = EKEvent(eventStore: eventStore)
        // A deleted event goes back where it was, unless that calendar has gone or is read only now.
        let kept = draft.calendarID.flatMap { eventStore.calendar(withIdentifier: $0) }
        event.calendar = kept.flatMap { $0.allowsContentModifications ? $0 : nil }
            ?? eventStore.defaultCalendarForNewEvents
        event.title = draft.title
        event.isAllDay = draft.isAllDay
        if !draft.isAllDay, let zone = draft.timeZoneID.flatMap({ TimeZone(identifier: $0) }) { event.timeZone = zone }
        event.startDate = draft.startDate
        event.endDate = draft.endDate
        event.location = draft.location
        event.notes = draft.notes
        event.url = draft.url
        for alarm in draft.alarms {
            switch alarm {
            case .offset(let seconds): event.addAlarm(EKAlarm(relativeOffset: seconds))
            case .at(let date): event.addAlarm(EKAlarm(absoluteDate: date))
            }
        }
        try eventStore.save(event, span: .thisEvent, commit: true)
        return Self.details(event)
    }

    func changeEvent(_ id: CalendarOccurrenceID, to change: CalendarEventChange,
                     scope: CalendarChangeScope) throws -> CalendarEventDetails {
        guard let event = occurrence(id) else { throw CalendarStoreError.gone }
        // Only what differs is written, so the rest of the event keeps what the calendar app gave it.
        let current = CalendarEventChange(Self.details(event))
        if change.title != current.title { event.title = change.title }
        if change.location != current.location { event.location = change.location }
        if change.startDate != current.startDate { event.startDate = change.startDate }
        if change.endDate != current.endDate { event.endDate = change.endDate }
        do {
            try eventStore.save(event, span: Self.span(scope), commit: true)
        } catch {
            // The store keeps the edited copy otherwise, and would read it back as if it were saved.
            event.rollback()
            throw error
        }
        return Self.details(event)
    }

    func deleteEvent(_ id: CalendarOccurrenceID, scope: CalendarChangeScope) throws {
        guard let event = occurrence(id) else { throw CalendarStoreError.gone }
        try eventStore.remove(event, span: Self.span(scope), commit: true)
    }

    /// The occurrence itself. `event(withIdentifier:)` returns the first one of a repeating event,
    /// so this asks for the hours around the start and matches the identifier and the start.
    private func occurrence(_ id: CalendarOccurrenceID) -> EKEvent? {
        let predicate = eventStore.predicateForEvents(withStart: id.start.addingTimeInterval(-3600),
                                                      end: id.start.addingTimeInterval(3600), calendars: nil)
        return eventStore.events(matching: predicate).first { Self.occurrenceID($0).isSame(as: id) }
    }

    private static func span(_ scope: CalendarChangeScope) -> EKSpan {
        scope == .thisAndLater ? .futureEvents : .thisEvent
    }

    private static func occurrenceID(_ event: EKEvent) -> CalendarOccurrenceID {
        CalendarOccurrenceID(eventID: event.eventIdentifier ?? event.calendarItemIdentifier, start: event.startDate)
    }

    private static func details(_ event: EKEvent) -> CalendarEventDetails {
        let attendees = event.attendees ?? []
        let guests = attendees.filter { guest in
            !guest.isCurrentUser && guest.url != event.organizer?.url
        }
        var organizer = CalendarEventDetails.Organizer.wearer
        // An event nobody is invited to is the wearer's own, whatever its account calls the organiser:
        // some name the calendar there.
        if let person = event.organizer, !person.isCurrentUser, !attendees.isEmpty {
            organizer = .someoneElse(name: CalendarAttendeeMapper
                .people(organizer: EventKitParticipantRecord(person), attendees: []).first?.name)
        }
        let declined = attendees.contains { $0.isCurrentUser && $0.participantStatus == .declined }
        return CalendarEventDetails(
            occurrence: occurrenceID(event),
            title: event.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled",
            startDate: event.startDate,
            endDate: event.endDate,
            isAllDay: event.isAllDay,
            location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            notes: event.notes?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            url: event.url,
            alarms: (event.alarms ?? []).map { alarm in
                alarm.absoluteDate.map { CalendarAlarm.at($0) } ?? .offset(alarm.relativeOffset)
            },
            calendarID: event.calendar?.calendarIdentifier,
            timeZoneID: event.timeZone?.identifier,
            isRepeating: event.hasRecurrenceRules || event.isDetached,
            organizer: organizer,
            hasGuests: !guests.isEmpty,
            calendarAllowsChanges: event.calendar?.allowsContentModifications ?? false,
            takesTime: event.status != .canceled && !declined && event.availability != .free)
    }

    // MARK: - A tour's bookings (Plan OK P2)

    func saveBookingEvent(_ entry: BookingCalendarEntry, replacing id: String?) throws -> String? {
        let event: EKEvent
        if let id {
            guard let existing = eventStore.event(withIdentifier: id) else { return nil }
            event = existing
        } else {
            event = EKEvent(eventStore: eventStore)
            event.calendar = eventStore.defaultCalendarForNewEvents
        }
        event.title = entry.title
        event.location = entry.location
        event.notes = entry.notes
        switch entry.when {
        case .timed(let start, let end, let zone):
            event.isAllDay = false
            // Nil keeps the time on the clock wherever the phone is.
            event.timeZone = zone
            event.startDate = start
            event.endDate = end
        case .allDay(let first, let last):
            event.isAllDay = true
            event.startDate = first
            event.endDate = last
        }
        try eventStore.save(event, span: .thisEvent, commit: true)
        return event.eventIdentifier
    }

    func removeBookingEvent(id: String) throws {
        guard let event = eventStore.event(withIdentifier: id) else { return }
        try eventStore.remove(event, span: .thisEvent, commit: true)
    }

    func incompleteReminders() async -> [EventKitReminderRecord] {
        let calendars = eventStore.calendars(for: .reminder)
        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: nil,
            calendars: calendars
        )
        let reminders: [EKReminder] = await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: reminders ?? [])
            }
        }
        return reminders.map(Self.record(from:))
    }

    func saveReminder(title: String, dueDate: Date?, hasTime: Bool, notes: String? = nil) throws {
        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = title
        if let notes, !notes.isEmpty { reminder.notes = notes }
        reminder.calendar = eventStore.defaultCalendarForNewReminders()
        if let dueDate {
            var components = Calendar.autoupdatingCurrent.dateComponents([.year, .month, .day], from: dueDate)
            if hasTime {
                let time = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: dueDate)
                components.hour = time.hour
                components.minute = time.minute
                reminder.addAlarm(EKAlarm(absoluteDate: dueDate))
            }
            reminder.dueDateComponents = components
        }
        try eventStore.save(reminder, commit: true)
    }

    func completeReminder(id: String) async throws -> String? {
        let reminders = await incompleteEKReminders()
        guard let reminder = reminders.first(where: { $0.calendarItemIdentifier == id }) else { return nil }
        reminder.isCompleted = true
        try eventStore.save(reminder, commit: true)
        return reminder.title
    }

    private func incompleteEKReminders() async -> [EKReminder] {
        let calendars = eventStore.calendars(for: .reminder)
        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: nil,
            calendars: calendars
        )
        return await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: reminders ?? [])
            }
        }
    }

    private static func record(from reminder: EKReminder) -> EventKitReminderRecord {
        let components = reminder.dueDateComponents
        let date = components.flatMap { Calendar.autoupdatingCurrent.date(from: $0) }
        return EventKitReminderRecord(
            id: reminder.calendarItemIdentifier,
            title: reminder.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled",
            dueDate: date,
            hasTime: components?.hour != nil,
            priority: reminder.priority,
            listName: reminder.calendar?.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        )
    }
}

extension EventKitDayStore: BookingCalendarStoring {}
extension EventKitDayStore: CalendarEventStoring {}

extension EventKitParticipantRecord {
    /// Copies what the mapper needs out of EventKit.
    init(_ participant: EKParticipant) {
        let kind: Kind
        switch participant.participantType {
        case .person: kind = .person
        case .room: kind = .room
        case .resource: kind = .resource
        case .group: kind = .group
        default: kind = .unknown
        }
        let role: Role
        switch participant.participantRole {
        case .required: role = .required
        case .optional: role = .optional
        case .chair: role = .chair
        case .nonParticipant: role = .nonParticipant
        default: role = .unknown
        }
        let status: Status
        switch participant.participantStatus {
        case .accepted: status = .accepted
        case .declined: status = .declined
        case .tentative: status = .tentative
        case .pending: status = .pending
        case .delegated: status = .delegated
        case .completed: status = .completed
        case .inProcess: status = .inProcess
        default: status = .unknown
        }
        self.init(name: participant.name, url: participant.url, kind: kind, role: role,
                  status: status, isCurrentUser: participant.isCurrentUser)
    }
}

extension CalendarSourceRecord.Kind {
    init(_ type: EKSourceType) {
        switch type {
        case .local: self = .local
        case .exchange: self = .exchange
        case .calDAV: self = .calDAV
        case .mobileMe: self = .mobileMe
        case .subscribed: self = .subscribed
        case .birthdays: self = .birthdays
        @unknown default: self = .unknown
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
