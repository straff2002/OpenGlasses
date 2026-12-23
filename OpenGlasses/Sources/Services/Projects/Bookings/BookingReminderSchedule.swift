import CryptoKit
import Foundation

/// When a tour's bookings are reminded of, and the margins the wearer sets (Plan OK P2, decision 4).
struct BookingReminderSettings: Equatable, Sendable {
    var enabled = true
    /// Hours before departure that checking in is reminded of.
    var checkInHours = 24
    /// How long before departure to be at the airport.
    var internationalMinutes = 120
    var domesticMinutes = 60
    /// Minutes after midnight for a stay's check-in and check-out line.
    var stayMinute = 8 * 60

    static let checkInChoices = [48, 36, 30, 24, 12, 6]
    static let airportChoices = [30, 45, 60, 90, 120, 150, 180, 240]

    static var current: BookingReminderSettings {
        BookingReminderSettings(enabled: Config.tripRemindersEnabled, checkInHours: Config.tripCheckInHours,
                                internationalMinutes: Config.tripInternationalMinutes,
                                domesticMinutes: Config.tripDomesticMinutes, stayMinute: Config.tripStayMinute)
    }
}

/// One tour as the schedule reads it.
struct BookingReminderTour: Equatable {
    let id: String
    let name: String
    let bookings: [TourBooking]

    /// Every saved tour that may be used and has bookings, in the order saved.
    static func all(in personas: [Persona], now: Date = Date()) -> [BookingReminderTour] {
        personas.compactMap { persona in
            guard let tour = persona.tour, !tour.bookings.isEmpty, TourLock.isUsable(tour, now: now) else { return nil }
            return BookingReminderTour(id: persona.id, name: persona.displayName, bookings: tour.bookings)
        }
    }
}

/// One reminder: when, and the sentence shown and said. Never a booking reference or a seat.
struct BookingReminder: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case checkIn = "check-in"
        case airport
        case stayIn = "stay-in"
        case stayOut = "stay-out"
    }

    let kind: Kind
    let tourId: String
    let tourName: String
    var text: String
    /// The moment it is due. For a time whose zone isn't known this is read on the phone's clock.
    let fireAt: Date
    /// What a notification fires on: a moment when the zone is known, else a time on whichever clock
    /// the phone is on when it comes round, which at the place is the local time as booked.
    let trigger: DateComponents
    /// When what it is about happens.
    let eventAt: Date

    /// Changes with the time or the words, so a changed booking replaces its waiting notification.
    var identifier: String {
        let parts = [trigger.year, trigger.month, trigger.day, trigger.hour, trigger.minute].map { String($0 ?? -1) }
        let seed = ([tourId, trigger.timeZone?.identifier ?? "local", text] + parts).joined(separator: "\u{1F}")
        let digest = SHA256.hash(data: Data(seed.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(BookingReminderSchedule.identifierPrefix)\(kind.rawValue).\(digest)"
    }
}

/// The timing of a tour's reminders. Pure: tours, settings, the phone's zone and the airport table in;
/// reminders out. What is due never depends on the time it is asked, so a reminder that has fired
/// can't come back at another time.
///
/// - **Check-in:** `checkInHours` before a flight's departure, counted as hours, so a clock change in
///   between moves the time on the clock and not the wait.
/// - **The airport:** the time to be there is the wearer's margin before departure; the reminder
///   comes `airportNotice` before that, so there is time to travel. An airport the table doesn't
///   have gets the international margin, the earlier of the two by default.
/// - **Stays:** a line in the morning of the check-in day and of the check-out day.
/// - **Nights are left alone.** A flight reminder that would fall between 22:00 and 07:00 where the
///   flight leaves waits until 07:00 (checking in) or comes at 20:00 the evening before (the airport,
///   and a check-in with too little time left by the morning).
/// - **Connections:** a flight leaving the airport another of the tour's flights has just landed at
///   has no airport reminder, and no check-in of its own when both are on one booking reference. A
///   flight for somebody else is never a connection.
/// - **Several travellers:** a reminder starts with who it is for, when that was typed. People on the
///   same flight have one reminder between them.
enum BookingReminderSchedule {

    static let identifierPrefix = "trip-booking."
    static let airportNotice: TimeInterval = 2 * 3_600
    /// A landing this long or less before a departure from the same airport is a connection.
    static let connectionWindow: TimeInterval = 8 * 3_600
    /// A check-in moved to the morning must still leave this long before departure.
    static let leastCheckInNotice: TimeInterval = 3 * 3_600
    /// How long after its time a reminder may still be spoken.
    static let spokenWindow: TimeInterval = 10 * 60
    /// Notifications waiting at once. The system keeps 64 for the whole app.
    static let waitingLimit = 20

    private static let nightStart = 22 * 60
    private static let nightEnd = 7 * 60
    private static let evening = 20 * 60

    // MARK: - What is due when

    /// Every reminder the tours' bookings have, past ones included, earliest first. The same flight on
    /// two tours is reminded of once.
    static func reminders(for tours: [BookingReminderTour], settings: BookingReminderSettings, phone: TimeZone,
                          airports: AirportTable = .bundled, locale: Locale = .current) -> [BookingReminder] {
        guard settings.enabled else { return [] }
        var all: [BookingReminder] = []
        var travellers: [String: [String?]] = [:]
        func key(_ reminder: BookingReminder) -> String {
            "\(reminder.kind.rawValue)|\(reminder.fireAt.timeIntervalSince1970)|\(reminder.text)"
        }
        for tour in tours {
            for booking in tour.bookings {
                let made: [BookingReminder]
                switch booking.details {
                case .flight(let flight):
                    made = flightReminders(booking, flight, tour: tour, settings: settings, phone: phone,
                                           airports: airports, locale: locale)
                case .stay(let stay):
                    made = stayReminders(stay, tour: tour, settings: settings, phone: phone, locale: locale)
                case .groundTransport, .ticket:
                    made = []
                }
                for reminder in made { travellers[key(reminder), default: []].append(booking.traveller) }
                all += made
            }
        }
        var seen: Set<String> = []
        return all.sorted { $0.fireAt != $1.fireAt ? $0.fireAt < $1.fireAt : $0.text < $1.text }
            .filter { seen.insert(key($0)).inserted }
            .map { reminder in
                var named = reminder
                named.text = BookingWording.forTraveller(who(travellers[key(reminder)] ?? []), reminder.text)
                return named
            }
    }

    /// The people one reminder is for, "Mum, Kids", or nil when one of its bookings doesn't say: that
    /// one is the wearer's own.
    private static func who(_ travellers: [String?]) -> String? {
        let named = travellers.compactMap { $0 }
        guard !named.isEmpty, named.count == travellers.count else { return nil }
        var seen: Set<String> = []
        return named.filter { seen.insert($0.lowercased()).inserted }.joined(separator: ", ")
    }

    /// The reminders a notification should be waiting for: the next ones, up to `waitingLimit`.
    static func waiting(_ reminders: [BookingReminder], now: Date) -> [BookingReminder] {
        Array(reminders.filter { $0.fireAt > now }.prefix(waitingLimit))
    }

    /// The reminders whose time has just come, to be spoken.
    static func due(_ reminders: [BookingReminder], now: Date) -> [BookingReminder] {
        reminders.filter { $0.fireAt <= now && now.timeIntervalSince($0.fireAt) < spokenWindow && $0.eventAt > now }
    }

    // MARK: - Flights

    private static func flightReminders(_ booking: TourBooking, _ flight: TourBooking.Flight, tour: BookingReminderTour,
                                        settings: BookingReminderSettings, phone: TimeZone, airports: AirportTable,
                                        locale: Locale) -> [BookingReminder] {
        let clock = Clock(flight.departure, phone: phone)
        let connection = connectingFlight(to: booking, in: tour, phone: phone)
        let sameReference = connection.map { $0.reference != nil && $0.reference == booking.reference } ?? false
        var found: [BookingReminder] = []

        guard let departs = clock.moment(flight.departure) else {
            // A day and no time: one check-in line, on the morning of the day before.
            guard !sameReference, let morning = clock.at(settings.stayMinute, on: flight.departure.addingDays(-1)),
                  let day = clock.at(23 * 60 + 59, on: flight.departure) else { return [] }
            return [reminder(.checkIn, tour, clock, at: morning, event: day,
                             text: checkInText(flight, from: morning, clock: clock, locale: locale))]
        }

        if !sameReference {
            let wanted = departs.addingTimeInterval(-TimeInterval(max(1, settings.checkInHours)) * 3_600)
            let fire = checkInTime(wanted, departs: departs, clock: clock)
            found.append(reminder(.checkIn, tour, clock, at: fire, event: departs,
                                  text: checkInText(flight, from: fire, clock: clock, locale: locale)))
        }
        if connection == nil {
            let beThere = arriveBy(flight, departs: departs, settings: settings, airports: airports)
            let wanted = beThere.addingTimeInterval(-airportNotice)
            let fire = clock.isNight(wanted) ? clock.evening(before: wanted) : wanted
            let place = airports.airport(flight.departureAirport)?.name ?? flight.departureAirport
            let leaves = when(flight.departure, from: fire, clock: clock, locale: locale)
            let by = clockText(clock.time(of: beThere), locale: locale)
            found.append(reminder(.airport, tour, clock, at: fire, event: departs, text: String(
                localized: "\(flight.designator) leaves \(leaves). Be at \(place) by \(by), and check your airline for changes.",
                comment: "Trip reminder. In order: flight number, when it leaves (\"today at 14:05\"), the airport, a time.")))
        }
        return found
    }

    /// When to be at the airport for a flight leaving at `departs`.
    static func arriveBy(_ flight: TourBooking.Flight, departs: Date, settings: BookingReminderSettings,
                         airports: AirportTable) -> Date {
        let domestic = airports.isDomestic(from: flight.departureAirport, to: flight.arrivalAirport) ?? false
        return departs.addingTimeInterval(-TimeInterval(domestic ? settings.domesticMinutes : settings.internationalMinutes) * 60)
    }

    private static func checkInTime(_ wanted: Date, departs: Date, clock: Clock) -> Date {
        guard clock.isNight(wanted) else { return wanted }
        let morning = clock.morning(after: wanted)
        return departs.timeIntervalSince(morning) >= leastCheckInNotice ? morning : clock.evening(before: wanted)
    }

    private static func checkInText(_ flight: TourBooking.Flight, from fire: Date, clock: Clock, locale: Locale) -> String {
        let leaves = when(flight.departure, from: fire, clock: clock, locale: locale)
        return String(localized: "Check in for \(flight.designator), leaving \(leaves). Check your airline for changes.",
                      comment: "Trip reminder. A flight number, then when it leaves (\"tomorrow at 14:05\").")
    }

    /// The tour's flight that lands where `booking` leaves from, shortly before it leaves.
    private static func connectingFlight(to booking: TourBooking, in tour: BookingReminderTour, phone: TimeZone) -> TourBooking? {
        guard let flight = booking.flight,
              let departs = Clock(flight.departure, phone: phone).moment(flight.departure) else { return nil }
        return tour.bookings.first { other in
            guard other.id != booking.id, other.isForSamePerson(as: booking), let before = other.flight, before.arrivalAirport == flight.departureAirport,
                  let arrival = before.arrival, let lands = Clock(arrival, phone: phone).moment(arrival) else { return false }
            let wait = departs.timeIntervalSince(lands)
            return wait >= 0 && wait <= connectionWindow
        }
    }

    // MARK: - Stays

    private static func stayReminders(_ stay: TourBooking.Stay, tour: BookingReminderTour, settings: BookingReminderSettings,
                                      phone: TimeZone, locale: Locale) -> [BookingReminder] {
        var found: [BookingReminder] = []
        let inClock = Clock(stay.checkIn, phone: phone)
        if let morning = inClock.at(settings.stayMinute, on: stay.checkIn), let end = inClock.at(23 * 60 + 59, on: stay.checkIn) {
            let text = clockTime(stay.checkIn, locale: locale).map {
                String(localized: "Check in at \(stay.name) today, from \($0).", comment: "Trip reminder. A hotel, then a time.")
            } ?? String(localized: "Check in at \(stay.name) today.", comment: "Trip reminder. A hotel.")
            found.append(reminder(.stayIn, tour, inClock, at: morning, event: end, text: text))
        }
        guard let checkOut = stay.checkOut else { return found }
        let outClock = Clock(checkOut, phone: phone)
        guard let morning = outClock.at(settings.stayMinute, on: checkOut),
              let end = outClock.moment(checkOut) ?? outClock.at(23 * 60 + 59, on: checkOut) else { return found }
        // Leaving before the morning line would come: said the evening before instead.
        let early = end <= morning
        let fire = early ? outClock.at(evening, on: checkOut.addingDays(-1)) ?? morning : morning
        let text: String
        switch (clockTime(checkOut, locale: locale), early) {
        case (let time?, false):
            text = String(localized: "Check out of \(stay.name) today by \(time).", comment: "Trip reminder. A hotel, then a time.")
        case (let time?, true):
            text = String(localized: "Check out of \(stay.name) tomorrow by \(time).", comment: "Trip reminder. A hotel, then a time.")
        case (nil, _):
            text = String(localized: "Check out of \(stay.name) today.", comment: "Trip reminder. A hotel.")
        }
        found.append(reminder(.stayOut, tour, outClock, at: fire, event: end, text: text))
        return found
    }

    // MARK: - Leaving for the airport (My Day's leave-by)

    /// The flights leaving between `now` and `end`, each as an event at its departure airport that
    /// starts when the wearer wants to be there, so My Day's leave-by works on it as on any event.
    static func travel(for tours: [BookingReminderTour], settings: BookingReminderSettings, now: Date, until end: Date,
                       phone: TimeZone, airports: AirportTable = .bundled) -> TripTravel {
        guard settings.enabled else { return TripTravel() }
        var travel = TripTravel()
        /// Everyone on each flight, and the flights already in the list: one flight is left for once.
        var travellers: [String: [String?]] = [:]
        var listed: Set<String> = []
        func key(_ flight: TourBooking.Flight) -> String {
            "\(flight.designator)|\(flight.departureAirport)|\(flight.departure.dayString)"
        }
        for booking in tours.flatMap(\.bookings) {
            if let flight = booking.flight { travellers[key(flight), default: []].append(booking.traveller) }
        }
        for tour in tours {
            for booking in tour.bookings {
                guard let flight = booking.flight else { continue }
                if let id = booking.calendarEventId { travel.calendarEventIds.insert(id) }
                guard connectingFlight(to: booking, in: tour, phone: phone) == nil,
                      let departs = Clock(flight.departure, phone: phone).moment(flight.departure) else { continue }
                let beThere = arriveBy(flight, departs: departs, settings: settings, airports: airports)
                guard beThere > now, beThere <= end, listed.insert(key(flight)).inserted else { continue }
                let people = who(travellers[key(flight)] ?? []).map { " (\($0))" } ?? ""
                travel.events.append(MyDayCalendarEvent(
                    id: "trip-flight:\(booking.id)",
                    title: String(localized: "flight \(flight.designator)", comment: "Follows \"Leave now for\". A flight number.") + people,
                    startDate: beThere, endDate: departs, isAllDay: false,
                    location: airports.airport(flight.departureAirport).map(place) ?? "\(flight.departureAirport) airport"))
            }
        }
        return travel
    }

    /// An airport as Maps finds it, "Lowmere International Airport, Lowmere".
    static func place(_ airport: AirportTable.Airport) -> String {
        let name = airport.name.localizedCaseInsensitiveContains("airport") ? airport.name : airport.name + " Airport"
        return airport.city.isEmpty ? name : "\(name), \(airport.city)"
    }

    // MARK: - Words

    /// "today at 14:05", "tomorrow at 14:05", "on Tue 12 May at 14:05", as heard at `fire`.
    private static func when(_ time: BookingTime, from fire: Date, clock: Clock, locale: Locale) -> String {
        let today = clock.time(of: fire)
        let at = clockTime(time, locale: locale)
        if time.dayString == today.dayString {
            return at.map { String(localized: "today at \($0)", comment: "Part of a trip reminder. A time.") }
                ?? String(localized: "today", comment: "Part of a trip reminder: leaving today.")
        }
        if time.dayString == today.addingDays(1).dayString {
            return at.map { String(localized: "tomorrow at \($0)", comment: "Part of a trip reminder. A time.") }
                ?? String(localized: "tomorrow", comment: "Part of a trip reminder: leaving tomorrow.")
        }
        var dayOnly = time
        dayOnly.hour = nil
        dayOnly.minute = nil
        let day = BookingWording.time(dayOnly, locale: locale)
        return at.map { String(localized: "on \(day) at \($0)", comment: "Part of a trip reminder. A day, then a time.") }
            ?? String(localized: "on \(day)", comment: "Part of a trip reminder. A day.")
    }

    private static func clockTime(_ time: BookingTime, locale: Locale) -> String? {
        time.hour == nil ? nil : clockText(time, locale: locale)
    }

    private static func clockText(_ time: BookingTime, locale: Locale) -> String {
        var plain = time
        plain.timeZoneId = "UTC"
        plain.utcOffsetMinutes = nil
        guard let date = plain.instant, let utc = TimeZone(identifier: "UTC") else { return BookingWording.clockTime(time) ?? "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: utc).hour().minute())
    }

    private static func reminder(_ kind: BookingReminder.Kind, _ tour: BookingReminderTour, _ clock: Clock, at fire: Date,
                                 event: Date, text: String) -> BookingReminder {
        BookingReminder(kind: kind, tourId: tour.id, tourName: tour.name, text: text, fireAt: fire,
                        trigger: clock.trigger(fire), eventAt: event)
    }

    // MARK: - The clock where it happens

    /// The clock a booking's time is on: the place's when its zone is known, else the phone's.
    private struct Clock {
        let calendar: Calendar
        let isKnown: Bool

        init(_ time: BookingTime, phone: TimeZone) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = time.timeZone ?? phone
            self.calendar = calendar
            isKnown = time.timeZone != nil
        }

        /// The moment of `time`, or nil without a time of day.
        func moment(_ time: BookingTime) -> Date? {
            time.hour.flatMap { at($0 * 60 + (time.minute ?? 0), on: time) }
        }

        func at(_ minute: Int, on day: BookingTime) -> Date? {
            calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                               hour: minute / 60, minute: minute % 60))
        }

        func time(of moment: Date) -> BookingTime {
            BookingTime.local(moment, in: calendar.timeZone)
        }

        func isNight(_ moment: Date) -> Bool {
            let minute = minuteOfDay(moment)
            return minute >= nightStart || minute < nightEnd
        }

        func morning(after moment: Date) -> Date {
            at(nightEnd, on: minuteOfDay(moment) >= nightStart ? time(of: moment).addingDays(1) : time(of: moment)) ?? moment
        }

        func evening(before moment: Date) -> Date {
            at(BookingReminderSchedule.evening,
               on: minuteOfDay(moment) >= nightStart ? time(of: moment) : time(of: moment).addingDays(-1)) ?? moment
        }

        /// A known zone's moment is given in UTC, so an hour a clock change repeats is never ambiguous.
        func trigger(_ moment: Date) -> DateComponents {
            guard isKnown, let utc = TimeZone(identifier: "UTC") else {
                return calendar.dateComponents([.year, .month, .day, .hour, .minute], from: moment)
            }
            var plain = Calendar(identifier: .gregorian)
            plain.timeZone = utc
            var parts = plain.dateComponents([.year, .month, .day, .hour, .minute], from: moment)
            parts.calendar = plain
            parts.timeZone = utc
            return parts
        }

        private func minuteOfDay(_ moment: Date) -> Int {
            let parts = calendar.dateComponents([.hour, .minute], from: moment)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

/// The tours' flights for My Day's leave-by, and the calendar events that are those same flights.
struct TripTravel: Equatable, Sendable {
    var events: [MyDayCalendarEvent] = []
    /// Flights the wearer added to the calendar start there at departure, too late to be the time to
    /// leave for, so leave-by works from `events` instead of them.
    var calendarEventIds: Set<String> = []

    func candidates(with calendar: [MyDayCalendarEvent]) -> [MyDayCalendarEvent] {
        calendar.filter { !calendarEventIds.contains($0.id) } + events
    }
}
