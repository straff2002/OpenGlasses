import Foundation

/// Dating a whole trip at once (Plan OK): "Trip starts on" and "Move the trip". Pure, so each is
/// tested without a screen. Both write through `setDate`, which stays the only writer of a stop's
/// date. Neither touches a booking: a flight's date is the airline's.
extension TourPlan {

    /// What "Trip starts on" would do, for the person to see before it is applied.
    struct TripDating: Equatable {
        /// The tour with the new dates.
        let plan: TourPlan
        /// Every stop whose date the start gives, in the tour's order, with the date it would get.
        let proposed: [Proposal]
        /// Stops that already have a different date, set by the person. Each keeps its own date unless
        /// it was chosen in `replacing`.
        let handDated: [Proposal]

        struct Proposal: Equatable {
            let stopId: String
            let current: Date?
            let proposed: Date
        }
    }

    /// The tour with its stops dated from `start`.
    ///
    /// A stop whose title carries a day marker ("Day 0", "Day 3", "Night 2", read as an imported
    /// heading is) is dated by its number, the lowest number on the start day, so "Day 0" is the
    /// arrival day when there is one. A stop without one is dated the day after the stop before it,
    /// or on the start day when it comes first. A stop that already has a different date keeps it
    /// unless its id is in `replacing`, and is listed in `handDated` either way.
    func dated(startingOn start: Date, calendar: Calendar = .current, replacing: Set<String> = []) -> TripDating {
        let startDay = calendar.startOfDay(for: start)
        let numbers = stops.map { Self.dayNumber(in: $0.title) }
        let lowest = numbers.compactMap { $0 }.min() ?? 0
        var copy = self
        var proposed: [TripDating.Proposal] = []
        var handDated: [TripDating.Proposal] = []
        var previous: Date?
        for (stop, number) in zip(stops, numbers) {
            let day: Date?
            if let number {
                day = calendar.date(byAdding: .day, value: number - lowest, to: startDay)
            } else if let previous {
                day = calendar.date(byAdding: .day, value: 1, to: previous)
            } else {
                day = startDay
            }
            guard let day else { continue }
            previous = day
            let proposal = TripDating.Proposal(stopId: stop.id, current: stop.date, proposed: day)
            proposed.append(proposal)
            if let current = self.day(of: stop, timeZone: calendar.timeZone),
               current != TourDay.string(from: day, timeZone: calendar.timeZone) {
                handDated.append(proposal)
                guard replacing.contains(stop.id) else { continue }
            }
            copy.setDate(day, forStop: stop.id)
        }
        return TripDating(plan: copy, proposed: proposed, handDated: handDated)
    }

    /// The tour with every dated stop moved by `days` (back when negative). Undated stops stay
    /// undated, and bookings stay where the airline and the hotel put them.
    func shifted(byDays days: Int, calendar: Calendar = .current) -> TourPlan {
        var copy = self
        for stop in stops {
            // From the stop's day as `day(of:)` reads it, so a received date stays the file's day.
            guard let current = day(of: stop, timeZone: calendar.timeZone),
                  let date = TourDay.date(from: current, timeZone: calendar.timeZone),
                  let moved = calendar.date(byAdding: .day, value: days, to: date) else { continue }
            copy.setDate(moved, forStop: stop.id)
        }
        return copy
    }

    /// The day number a stop's title carries, "Day 3" or "Night 3" giving 3, or nil for none.
    static func dayNumber(in title: String) -> Int? {
        guard let marker = ExportSurvey.Heading(title)?.marker else { return nil }
        for prefix in ["day-", "night-"] where marker.hasPrefix(prefix) {
            return Int(marker.dropFirst(prefix.count))
        }
        return nil
    }
}
