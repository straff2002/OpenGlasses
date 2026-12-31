import Foundation

// MARK: - A calendar event, as the calendar tool changes it
//
// EventKit-free, so finding, moving, deleting and undoing are all tested against a fake store.
// `EventKitDayStore` is the app's `CalendarEventStoring`.

/// One occurrence of an event.
///
/// EventKit gives every occurrence of a repeating event the same identifier, and looking that
/// identifier up returns the first of them. So an occurrence is the identifier and its own start,
/// both here and in the id the model is handed.
struct CalendarOccurrenceID: Equatable, Hashable, Sendable {
    let eventID: String
    let start: Date

    init(eventID: String, start: Date) {
        self.eventID = eventID
        self.start = start
    }

    /// The id as the model reads and gives it back: the identifier, a bar, the start in seconds.
    var text: String { "\(eventID)|\(Int(start.timeIntervalSince1970.rounded()))" }

    init?(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let bar = trimmed.lastIndex(of: "|"), bar != trimmed.startIndex,
              let seconds = Int(trimmed[trimmed.index(after: bar)...]) else { return nil }
        self.init(eventID: String(trimmed[..<bar]), start: Date(timeIntervalSince1970: TimeInterval(seconds)))
    }

    /// The same occurrence. The id carries whole seconds, so a fraction of one is not a difference.
    func isSame(as other: CalendarOccurrenceID) -> Bool {
        eventID == other.eventID && abs(start.timeIntervalSince(other.start)) < 1
    }
}

/// When an event's alarm goes off.
enum CalendarAlarm: Equatable, Sendable {
    /// Seconds from the start; negative is before it.
    case offset(TimeInterval)
    case at(Date)
}

/// One occurrence, with what a change needs to know about it and what putting it back needs.
struct CalendarEventDetails: Equatable, Sendable {

    /// Who called the meeting.
    enum Organizer: Equatable, Sendable {
        /// Nobody else is on it, or the wearer called it.
        case wearer
        /// The name is the calendar's own; nil when it gives none.
        case someoneElse(name: String?)
    }

    var occurrence: CalendarOccurrenceID
    var title: String
    var startDate: Date
    var endDate: Date
    var isAllDay = false
    var location: String?
    var notes: String?
    var url: URL?
    var alarms: [CalendarAlarm] = []
    var calendarID: String?
    var timeZoneID: String?
    var isRepeating = false
    var organizer: Organizer = .wearer
    /// Someone other than the wearer is invited, so the calendar may tell them about a change.
    var hasGuests = false
    /// False for a subscribed calendar, birthdays, or one shared to be read only.
    var calendarAllowsChanges = true
    /// False when the event is cancelled, declined by the wearer, or marked as free time.
    var takesTime = true

    /// The same event with nothing changed that the wearer would see. Alarms are left out: a
    /// calendar account may add its own after a save.
    func isUnchanged(from other: CalendarEventDetails) -> Bool {
        title == other.title && abs(startDate.timeIntervalSince(other.startDate)) < 1
            && abs(endDate.timeIntervalSince(other.endDate)) < 1 && isAllDay == other.isAllDay
            && location == other.location && notes == other.notes
            && url?.absoluteString == other.url?.absoluteString
    }
}

/// The fields a change can write, as they should be afterwards.
struct CalendarEventChange: Equatable, Sendable {
    var title: String
    var startDate: Date
    var endDate: Date
    var location: String?

    init(_ event: CalendarEventDetails) {
        title = event.title
        startDate = event.startDate
        endDate = event.endDate
        location = event.location
    }

    func changesNothing(in event: CalendarEventDetails) -> Bool { self == CalendarEventChange(event) }
}

/// An event to make: a new one, or a deleted one put back.
struct CalendarEventDraft: Equatable, Sendable {
    var title: String
    var startDate: Date
    var endDate: Date
    var isAllDay = false
    var location: String?
    var notes: String?
    var url: URL?
    var alarms: [CalendarAlarm] = []
    /// Nil for the calendar new events go in.
    var calendarID: String?
    var timeZoneID: String?

    init(title: String, startDate: Date, endDate: Date, location: String? = nil, alarms: [CalendarAlarm] = []) {
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.location = location
        self.alarms = alarms
    }

    /// A deleted event, to put back. The people invited and the repeat rule are not in it.
    init(restoring event: CalendarEventDetails) {
        self.init(title: event.title, startDate: event.startDate, endDate: event.endDate,
                  location: event.location, alarms: event.alarms)
        isAllDay = event.isAllDay
        notes = event.notes
        url = event.url
        calendarID = event.calendarID
        timeZoneID = event.timeZoneID
    }
}

/// How much of a repeating event a change reaches.
enum CalendarChangeScope: Equatable, Sendable {
    case thisOccurrence
    case thisAndLater
}

enum CalendarStoreError: LocalizedError {
    /// The occurrence is no longer in the calendar.
    case gone

    var errorDescription: String? {
        switch self {
        case .gone: return "that event is no longer in the calendar"
        }
    }
}

/// What the calendar tool needs from the calendar.
@MainActor
protocol CalendarEventStoring: AnyObject {
    func requestCalendarAccess() async throws -> Bool
    /// The events for reading out.
    func calendarEvents(from start: Date, to end: Date) -> [EventKitCalendarRecord]
    /// The events for finding, changing and checking for clashes, earliest first.
    func eventDetails(from start: Date, to end: Date) -> [CalendarEventDetails]
    /// That occurrence, not the first of its series; nil when it is no longer there.
    func eventDetails(_ id: CalendarOccurrenceID) -> CalendarEventDetails?
    /// The three writes return, or finish, only once the calendar has saved.
    func createEvent(_ draft: CalendarEventDraft) throws -> CalendarEventDetails
    func changeEvent(_ id: CalendarOccurrenceID, to change: CalendarEventChange,
                     scope: CalendarChangeScope) throws -> CalendarEventDetails
    func deleteEvent(_ id: CalendarOccurrenceID, scope: CalendarChangeScope) throws
}
