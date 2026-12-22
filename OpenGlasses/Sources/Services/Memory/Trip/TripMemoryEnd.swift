import Foundation

/// When a trip is over, and what was asked about its memory (Plan OK P3). The day after the trip's
/// last day, the wearer is asked once whether to keep the trip's facts with the tour or forget
/// them. Nothing is forgotten without that answer.
enum TripMemoryEnd {

    /// The trip's last day, "2026-05-14": the last dated stop's, or a booking's when one ends later
    /// (the flight home is still the trip). Nil for a tour with no dated stop and no booking, which
    /// has no end to notice.
    static func lastDay(of plan: TourPlan, calendar: Calendar = .current) -> String? {
        let stops = TripWindow.datedSpan(of: plan, calendar: calendar)
            .map { TourDay.string(from: $0.last, timeZone: calendar.timeZone) }
        let bookings = plan.bookings.map(lastDay(of:)).max()
        return [stops, bookings].compactMap { $0 }.max()
    }

    private static func lastDay(of booking: TourBooking) -> String {
        let ends: BookingTime?
        switch booking.details {
        case .flight(let flight): ends = flight.arrival
        case .stay(let stay): ends = stay.checkOut
        case .groundTransport(let transport): ends = transport.arrival
        case .ticket: ends = nil
        }
        return max(booking.startsAt.dayString, ends?.dayString ?? "")
    }

    /// What the wearer was asked, for which last day. A trip moved to later dates is a new end, and
    /// is asked about again.
    struct Answer: Equatable, Sendable {
        enum State: String, Sendable {
            /// Asked, and put off. The question stays on the tour's screen.
            case asked
            /// The facts stay with the tour.
            case kept
        }
        var lastDay: String
        var state: State
    }

    /// Whether the trip's facts wait for an answer: the trip is over, it has facts, and the wearer
    /// has not said to keep them.
    static func isWaiting(plan: TourPlan, factCount: Int, answer: Answer?, now: Date,
                          calendar: Calendar = .current) -> Bool {
        guard factCount > 0, let last = lastDay(of: plan, calendar: calendar),
              TourDay.string(from: now, timeZone: calendar.timeZone) > last else { return false }
        return answer?.lastDay != last || answer?.state != .kept
    }

    /// Whether to raise the notice itself: the facts wait, and it has not been shown for this end.
    static func isDue(plan: TourPlan, factCount: Int, answer: Answer?, now: Date,
                      calendar: Calendar = .current) -> Bool {
        isWaiting(plan: plan, factCount: factCount, answer: answer, now: now, calendar: calendar)
            && answer?.lastDay != lastDay(of: plan, calendar: calendar)
    }
}

/// The answers, by tour. A project id, a day and one word: no name, and nothing a tour holds.
enum TripMemoryAnswers {
    private static let key = "tripMemoryAnswers"

    static func answer(for tourId: String, in defaults: UserDefaults = .standard) -> TripMemoryEnd.Answer? {
        guard let pair = all(in: defaults)[tourId], pair.count == 2,
              let state = TripMemoryEnd.Answer.State(rawValue: pair[1]) else { return nil }
        return .init(lastDay: pair[0], state: state)
    }

    static func save(_ answer: TripMemoryEnd.Answer?, for tourId: String, in defaults: UserDefaults = .standard) {
        var stored = all(in: defaults)
        stored[tourId] = answer.map { [$0.lastDay, $0.state.rawValue] }
        defaults.set(stored, forKey: key)
    }

    private static func all(in defaults: UserDefaults) -> [String: [String]] {
        defaults.dictionary(forKey: key) as? [String: [String]] ?? [:]
    }
}
