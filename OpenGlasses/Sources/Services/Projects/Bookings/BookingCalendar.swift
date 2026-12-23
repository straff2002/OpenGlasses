import EventKit
import Foundation

/// A booking as an event in the wearer's calendar (Plan OK P2, decision 3). Pure.
///
/// A calendar may be shared with other people, so the event has the flight or the place and its times,
/// and the tour's name, and never the booking reference or a seat. A stay and a car hire are all-day
/// events over their days, so they don't block the hours between.
struct BookingCalendarEntry: Equatable {
    enum When: Equatable {
        /// `zone` nil is a time whose place's zone isn't known: it stays that time on the clock
        /// wherever the phone is.
        case timed(start: Date, end: Date, zone: TimeZone?)
        /// The first and the last day, both included, as midnight on the phone's calendar.
        case allDay(first: Date, last: Date)
    }

    let title: String
    let location: String?
    let notes: String
    let when: When

    /// Nil only for a day the calendar doesn't have.
    init?(_ booking: TourBooking, tourName: String, phone: TimeZone = .current, airports: AirportTable = .bundled) {
        var lines = [tourName]
        var wholeDays = false
        let end: BookingTime?
        switch booking.details {
        case .flight(let flight):
            location = airports.airport(flight.departureAirport).map(BookingReminderSchedule.place)
            end = flight.arrival
        case .stay(let stay):
            location = stay.address ?? stay.name
            end = stay.checkOut
            wholeDays = true
            if let time = BookingWording.clockTime(stay.checkIn) { lines.append(String(localized: "Check-in from \(time)")) }
            if let time = stay.checkOut.flatMap(BookingWording.clockTime) { lines.append(String(localized: "Check-out by \(time)")) }
        case .groundTransport(let transport):
            location = transport.from
            end = transport.arrival
            if transport.mode == .carHire {
                wholeDays = true
                if let time = BookingWording.clockTime(transport.departure) { lines.append(String(localized: "Pick-up at \(time)")) }
                if let time = transport.arrival.flatMap(BookingWording.clockTime) { lines.append(String(localized: "Return by \(time)")) }
            }
        case .ticket(let ticket):
            location = ticket.place
            end = nil
        }
        title = BookingWording.named(booking)
        lines.append(String(localized: "Times are as booked."))
        notes = lines.joined(separator: "\n")

        let start = booking.startsAt
        if !wholeDays, let starts = Self.moment(start, phone: phone) {
            let ends = end.flatMap { Self.moment($0, phone: phone) }.flatMap { $0 > starts ? $0 : nil }
            when = .timed(start: starts, end: ends ?? starts.addingTimeInterval(3_600), zone: start.timeZone)
        } else {
            guard let first = Self.day(start, phone: phone) else { return nil }
            let last = wholeDays ? end.flatMap { Self.day($0, phone: phone) } ?? first : first
            when = .allDay(first: first, last: max(first, last))
        }
    }

    private static func moment(_ time: BookingTime, phone: TimeZone) -> Date? {
        guard time.timeZone == nil else { return time.instant }
        var local = time
        local.timeZoneId = phone.identifier
        return local.instant
    }

    private static func day(_ time: BookingTime, phone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = phone
        return calendar.date(from: DateComponents(year: time.year, month: time.month, day: time.day))
    }
}

/// What adding bookings needs from the calendar; the tests use a fake.
@MainActor
protocol BookingCalendarStoring: AnyObject {
    /// Asks for calendar access the first time, and only when called.
    func requestCalendarAccess() async throws -> Bool
    /// Saves `entry` as a new event, or over the event with `id`. Returns the event's id, or nil when
    /// there is no longer an event with `id`.
    func saveBookingEvent(_ entry: BookingCalendarEntry, replacing id: String?) throws -> String?
    func removeBookingEvent(id: String) throws
}

/// Adding a tour's bookings to the calendar, at a tap and never before (decision 3), and keeping an
/// added event in step with its booking.
@MainActor
enum BookingCalendar {

    struct Outcome: Equatable {
        /// Each booking added, with its event.
        var added: [String: String] = [:]
        var failed = 0
        var denied = false

        /// What to tell the wearer, or nil when everything asked for was added.
        var problem: String? {
            if denied {
                return String(localized: "Calendar access is off for Avenkin. Turn it on in the Settings app, then try again.")
            }
            guard failed > 0 else { return nil }
            return failed == 1 ? String(localized: "1 booking couldn't be added to your calendar.")
                : String(localized: "\(failed) bookings couldn't be added to your calendar.")
        }
    }

    /// Adds every booking in `bookings` that isn't in the calendar yet.
    static func add(_ bookings: [TourBooking], tourName: String, to store: BookingCalendarStoring,
                    airports: AirportTable = .bundled) async -> Outcome {
        var outcome = Outcome()
        guard (try? await store.requestCalendarAccess()) == true else {
            outcome.denied = true
            return outcome
        }
        for booking in bookings where booking.calendarEventId == nil {
            if let entry = BookingCalendarEntry(booking, tourName: tourName, airports: airports),
               let id = (try? store.saveBookingEvent(entry, replacing: nil)) ?? nil {
                outcome.added[booking.id] = id
            } else {
                outcome.failed += 1
            }
        }
        return outcome
    }

    enum Update: Equatable {
        /// The booking has no event, or its event now says what the booking does.
        case inStep
        /// The event is no longer in the calendar. It isn't put back: the wearer took it out.
        case gone
        case failed
    }

    static func update(_ booking: TourBooking, tourName: String, in store: BookingCalendarStoring,
                       airports: AirportTable = .bundled) async -> Update {
        guard let id = booking.calendarEventId else { return .inStep }
        guard (try? await store.requestCalendarAccess()) == true,
              let entry = BookingCalendarEntry(booking, tourName: tourName, airports: airports) else { return .failed }
        do {
            return try store.saveBookingEvent(entry, replacing: id) == nil ? .gone : .inStep
        } catch {
            return .failed
        }
    }

    /// What an update to the whole tour did to the calendar (Plan OK P5).
    struct InStep: Equatable {
        /// Bookings whose event the wearer had taken out of the calendar.
        var gone: [String] = []
        var failed = 0
    }

    /// Brings the events of changed bookings up to date, and takes removed bookings' events out.
    static func keepInStep(changed: [TourBooking], removed: [TourBooking], tourName: String,
                           in store: BookingCalendarStoring, airports: AirportTable = .bundled) async -> InStep {
        var result = InStep()
        for booking in changed {
            switch await update(booking, tourName: tourName, in: store, airports: airports) {
            case .inStep: break
            case .gone: result.gone.append(booking.id)
            case .failed: result.failed += 1
            }
        }
        for booking in removed where await !remove(booking, from: store) { result.failed += 1 }
        return result
    }

    /// Takes a booking's event out of the calendar. False when it couldn't be.
    static func remove(_ booking: TourBooking, from store: BookingCalendarStoring) async -> Bool {
        guard let id = booking.calendarEventId else { return true }
        guard (try? await store.requestCalendarAccess()) == true else { return false }
        return (try? store.removeBookingEvent(id: id)) != nil
    }
}
