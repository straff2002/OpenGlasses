import Foundation

/// Which stop a booking falls on (Plan OK P0): the stop dated on the booking's local day, at its
/// departure or check-in place. A flight leaving Lowmere at 23:30 on the 12th is on the 12th's stop
/// wherever the phone is, and one that crosses the date line is on the day it leaves. Pure.
enum BookingPlacement {

    /// The first stop dated on the booking's local day, or nil when no stop is.
    ///
    /// A stop's date is the day the person picked on this phone, so it is read in `calendar`, the
    /// phone's own; the booking's day is read on its own clock and never converted.
    static func stop(for booking: TourBooking, in plan: TourPlan, calendar: Calendar = .current) -> TourStop? {
        let day = booking.startsAt.dayString
        return plan.stops.first { stop in
            stop.date.map { TourDay.string(from: $0, timeZone: calendar.timeZone) == day } ?? false
        }
    }

    /// Each booking with the stop it falls on, nil for none, in the order the bookings start.
    static func placed(_ plan: TourPlan, calendar: Calendar = .current) -> [(booking: TourBooking, stopId: String?)] {
        plan.bookings.sorted(by: startsBefore).map { ($0, stop(for: $0, in: plan, calendar: calendar)?.id) }
    }

    /// The bookings no stop is dated for, as "Move the trip" lists after moving the stops.
    static func unplaced(_ plan: TourPlan, calendar: Calendar = .current) -> [TourBooking] {
        placed(plan, calendar: calendar).filter { $0.stopId == nil }.map { $0.booking }
    }

    /// The local day the trip could start on for an undated tour: the day the first flight lands,
    /// or the day it leaves when its landing day isn't known. Nil when there is no flight, or the
    /// tour already has a date.
    static func suggestedStart(for plan: TourPlan) -> BookingTime? {
        guard !plan.stops.contains(where: { $0.date != nil }) else { return nil }
        let first = plan.bookings.filter { $0.kind == .flight }.sorted(by: startsBefore).first?.flight
        guard let first else { return nil }
        return first.arrival ?? first.departure
    }

    /// Earlier first: by the moment when both have one, else by local day and time as written.
    static func startsBefore(_ a: TourBooking, _ b: TourBooking) -> Bool {
        if let left = a.startsAt.instant, let right = b.startsAt.instant, left != right { return left < right }
        let left = a.startsAt, right = b.startsAt
        return (left.year, left.month, left.day, left.hour ?? 0, left.minute ?? 0)
            < (right.year, right.month, right.day, right.hour ?? 0, right.minute ?? 0)
    }
}
