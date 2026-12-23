import Foundation

/// Where one tour stands against today (Plan OL P0).
///
/// The trip window is the one switch for travel help: everything Plan OL adds (rates fetched ahead,
/// forecasts kept, the checklist's offer) asks `TripWindow` and nothing else, so a wearer whose
/// tours are all outside their windows sees, fetches and runs nothing travel-shaped.
enum TripPhase: Equatable, Sendable {
    /// Outside the window: nothing in Plan OL runs for this tour.
    case none
    /// Inside the lead before the first dated stop's day. `daysToGo` counts calendar days in the
    /// wearer's calendar, so the day before the first stop is 1, whatever the clock says.
    case upcoming(daysToGo: Int)
    /// Today falls on or between the first and the last dated stop's days. For an undated tour,
    /// while it is the active project: it has no dates to be outside of, so being in use is the trip.
    case during
    /// The day after the last dated stop's day: the trip is over but its rates and places may still
    /// be asked about on the way home.
    case justEnded
    /// A dated tour that is the active project on a day its own dates put outside the window (a
    /// trip opened at home weeks ahead, or read again after it ended). The plan's window "covers any
    /// time a tour is the active project", so this is open, but it is kept apart from `.during`: a
    /// behaviour that depends on the dates (the once-per-tour offer, a forecast for a stop's day) can
    /// tell that the wearer chose the tour rather than the calendar bringing it round.
    case activeProject

    /// Whether the window is open: anything but `.none`.
    var isOpen: Bool { self != .none }
}

/// One tour's phase, keyed by its project id.
struct TripWindowEntry: Equatable, Sendable {
    let id: String
    let phase: TripPhase
}

/// The trip window, pure: tours, the active project, today and the wearer's calendar in; each tour's
/// `TripPhase` out.
///
/// - A dated tour (any stop with a date) opens at the start of the day `leadDays` before its first
///   dated stop's day and closes at the end of the day after its last dated stop's day. Days are the
///   wearer's calendar days (`calendar`'s time zone), never 24-hour steps, so a window that spans a
///   daylight-saving change still opens and closes at midnight.
/// - An undated tour is `.during` while it is the active project, otherwise `.none`.
/// - A dated tour that is the active project is never `.none`: its dates answer first, and on a day
///   they would say `.none` it is `.activeProject`.
/// - Stops need not be in date order; the earliest and latest dates are used. An undated stop among
///   dated ones does not move the window.
/// - Two tours can be open at once (a family's trip and one's own). Each is answered on its own;
///   `openTours` lists the active project first, since it wins when they disagree about where the
///   wearer is.
enum TripWindow {

    /// Days before the first dated stop that the window opens (decision 2, recommended; still open
    /// for the owner, so it stays a parameter everywhere).
    static let defaultLeadDays = 3

    /// The first and last dated stop's days, as the start of each day in `calendar`. Nil for a tour
    /// with no dated stop.
    static func datedSpan(of plan: TourPlan, calendar: Calendar) -> (first: Date, last: Date)? {
        let days = plan.stops.compactMap(\.date).map { calendar.startOfDay(for: $0) }
        guard let first = days.min(), let last = days.max() else { return nil }
        return (first, last)
    }

    /// The window of a dated tour as an interval: from the start of the lead's first day to the end
    /// of the day after the last stop (the start of the day after that, exclusive). Nil for an
    /// undated tour, whose window is the active project's choice, not a span of time.
    static func interval(of plan: TourPlan, calendar: Calendar,
                         leadDays: Int = defaultLeadDays) -> DateInterval? {
        guard let span = datedSpan(of: plan, calendar: calendar),
              let opens = calendar.date(byAdding: .day, value: -max(0, leadDays), to: span.first),
              let closes = calendar.date(byAdding: .day, value: 2, to: span.last) else { return nil }
        return DateInterval(start: opens, end: closes)
    }

    /// One tour's phase today.
    static func phase(of plan: TourPlan, isActiveProject: Bool, now: Date, calendar: Calendar,
                      leadDays: Int = defaultLeadDays) -> TripPhase {
        guard let span = datedSpan(of: plan, calendar: calendar) else {
            return isActiveProject ? .during : .none
        }
        let byDate = datedPhase(span: span, now: now, calendar: calendar, leadDays: max(0, leadDays))
        if byDate == .none && isActiveProject { return .activeProject }
        return byDate
    }

    /// Every tour's phase, in the order given.
    static func phases(tours: [(id: String, plan: TourPlan)], activeProjectId: String?, now: Date,
                       calendar: Calendar, leadDays: Int = defaultLeadDays) -> [TripWindowEntry] {
        tours.map { tour in
            TripWindowEntry(id: tour.id,
                            phase: phase(of: tour.plan, isActiveProject: tour.id == activeProjectId,
                                         now: now, calendar: calendar, leadDays: leadDays))
        }
    }

    /// The tours whose window is open: the active project first when it is one of them, then the
    /// rest in the order given.
    static func openTours(tours: [(id: String, plan: TourPlan)], activeProjectId: String?, now: Date,
                          calendar: Calendar, leadDays: Int = defaultLeadDays) -> [TripWindowEntry] {
        let open = phases(tours: tours, activeProjectId: activeProjectId, now: now,
                          calendar: calendar, leadDays: leadDays).filter { $0.phase.isOpen }
        let active = open.filter { $0.id == activeProjectId }
        return active + open.filter { $0.id != activeProjectId }
    }

    /// Whether any tour's window is open.
    static func anyOpen(tours: [(id: String, plan: TourPlan)], activeProjectId: String?, now: Date,
                        calendar: Calendar, leadDays: Int = defaultLeadDays) -> Bool {
        !openTours(tours: tours, activeProjectId: activeProjectId, now: now, calendar: calendar,
                   leadDays: leadDays).isEmpty
    }

    // MARK: - Calendar days

    /// The phase a dated tour's own dates give, ignoring the active project.
    private static func datedPhase(span: (first: Date, last: Date), now: Date, calendar: Calendar,
                                   leadDays: Int) -> TripPhase {
        let today = calendar.startOfDay(for: now)
        let toFirst = days(from: today, to: span.first, calendar: calendar)
        if toFirst > 0 {
            return toFirst <= leadDays ? .upcoming(daysToGo: toFirst) : .none
        }
        let sinceLast = days(from: span.last, to: today, calendar: calendar)
        if sinceLast <= 0 { return .during }
        return sinceLast == 1 ? .justEnded : .none
    }

    /// Whole calendar days between two starts of day. `dateComponents` counts calendar days, so a
    /// 23- or 25-hour day across a daylight-saving change is still one day.
    private static func days(from start: Date, to end: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }
}
