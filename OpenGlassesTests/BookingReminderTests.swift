import XCTest
@testable import OpenGlasses

/// Plan OK P2 — when a tour's bookings are reminded of, across time zones and clock changes, what the
/// phone's notifications are kept to, and a booking as a calendar event. Invented data only
/// (`TourBookingFixtures`).
final class BookingReminderScheduleTests: XCTestCase {

    private typealias F = TourBookingFixtures
    private let auckland = TimeZone(identifier: "Pacific/Auckland")!
    private let london = TimeZone(identifier: "Europe/London")!
    private let locale = Locale(identifier: "en_GB")

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, _ zone: String) -> Date {
        F.time(year, month, day, hour, minute, zone: zone).instant!
    }

    private func tour(_ bookings: [TourBooking], id: String = "tour", name: String = "Lowmere and back") -> BookingReminderTour {
        BookingReminderTour(id: id, name: name, bookings: bookings)
    }

    private func reminders(_ bookings: [TourBooking], settings: BookingReminderSettings = .init(),
                           phone: TimeZone? = nil) -> [BookingReminder] {
        BookingReminderSchedule.reminders(for: [tour(bookings)], settings: settings, phone: phone ?? auckland,
                                          airports: F.airports, locale: locale)
    }

    private func only(_ kind: BookingReminder.Kind, _ reminders: [BookingReminder],
                      file: StaticString = #filePath, line: UInt = #line) throws -> BookingReminder {
        let found = reminders.filter { $0.kind == kind }
        XCTAssertEqual(found.count, 1, "\(kind)", file: file, line: line)
        return try XCTUnwrap(found.first, file: file, line: line)
    }

    private let nz = "Pacific/Auckland"

    // MARK: - Flights

    func testAnInternationalFlightIsRemindedOfTheDayBeforeAndBeforeTheAirport() throws {
        let flight = F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: nz), lands: F.time(2026, 5, 12, 16, 0, zone: "Australia/Sydney"))
        let found = reminders([flight])
        XCTAssertEqual(found.map(\.kind), [.checkIn, .airport])

        let checkIn = try only(.checkIn, found)
        XCTAssertEqual(checkIn.fireAt, at(2026, 5, 11, 14, 5, nz))
        XCTAssertEqual(checkIn.text, "Check in for ZQ 481, leaving tomorrow at 14:05. Check your airline for changes.")

        // There by 12:05, reminded two hours before that.
        let airport = try only(.airport, found)
        XCTAssertEqual(airport.fireAt, at(2026, 5, 12, 10, 5, nz))
        XCTAssertEqual(airport.text, "ZQ 481 leaves today at 14:05. Be at Lowmere International by 12:05, and check your airline for changes.")
    }

    func testADomesticFlightUsesItsOwnMarginAndAnUnknownAirportTheLongerOne() throws {
        let leaves = F.time(2026, 5, 12, 14, 0, zone: nz)
        let domestic = try only(.airport, reminders([F.flight(to: "NZN", leaves: leaves)]))
        XCTAssertTrue(domestic.text.contains("by 13:00"), domestic.text)
        let unknown = try only(.airport, reminders([F.flight(to: F.unknownAirport, leaves: leaves)]))
        XCTAssertTrue(unknown.text.contains("by 12:00"), unknown.text)
    }

    func testTheWearersTimesAreUsed() throws {
        let settings = BookingReminderSettings(checkInHours: 30, internationalMinutes: 180)
        let found = reminders([F.flight(leaves: F.time(2026, 5, 12, 18, 0, zone: nz))], settings: settings)
        XCTAssertEqual(try only(.checkIn, found).fireAt, at(2026, 5, 11, 12, 0, nz))
        XCTAssertEqual(try only(.airport, found).fireAt, at(2026, 5, 12, 13, 0, nz))
    }

    func testTheReminderIsOnTheDepartureClockWhereverThePhoneIs() throws {
        let flight = F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: nz))
        let home = try only(.checkIn, reminders([flight], phone: auckland))
        let away = try only(.checkIn, reminders([flight], phone: london))
        XCTAssertEqual(home, away, "a known zone doesn't follow the phone")
        XCTAssertEqual(home.trigger.timeZone, TimeZone(identifier: "UTC"))
        XCTAssertEqual([home.trigger.day, home.trigger.hour, home.trigger.minute], [11, 2, 5])
    }

    func testATimeWithNoZoneIsRemindedOnWhicheverClockThePhoneIsOn() throws {
        let flight = F.flight(from: F.unknownAirport, leaves: F.time(2026, 5, 12, 14, 5))
        let reminder = try only(.checkIn, reminders([flight], phone: london))
        XCTAssertEqual(reminder.fireAt, at(2026, 5, 11, 14, 5, "Europe/London"))
        XCTAssertNil(reminder.trigger.timeZone)
        XCTAssertEqual([reminder.trigger.day, reminder.trigger.hour, reminder.trigger.minute], [11, 14, 5])
    }

    // MARK: - Clock changes

    func testTheWaitIsHoursWhenTheClocksGoForward() throws {
        // New Zealand's clocks go forward at 02:00 on 27 September 2026.
        let leaves = F.time(2026, 9, 27, 14, 5, zone: nz)
        let reminder = try only(.checkIn, reminders([F.flight(leaves: leaves)]))
        XCTAssertEqual(leaves.instant!.timeIntervalSince(reminder.fireAt), 24 * 3_600)
        XCTAssertEqual(reminder.fireAt, at(2026, 9, 26, 13, 5, nz), "an hour earlier on the clock")
        XCTAssertTrue(reminder.text.contains("tomorrow at 14:05"), reminder.text)
    }

    func testTheWaitIsHoursWhenTheClocksGoBack() throws {
        // And back at 03:00 on 5 April 2026.
        let leaves = F.time(2026, 4, 5, 14, 5, zone: nz)
        let reminder = try only(.checkIn, reminders([F.flight(leaves: leaves)]))
        XCTAssertEqual(leaves.instant!.timeIntervalSince(reminder.fireAt), 24 * 3_600)
        XCTAssertEqual(reminder.fireAt, at(2026, 4, 4, 15, 5, nz))
    }

    func testAMorningLineStaysAtItsTimeAcrossAClockChange() throws {
        let stay = F.stay(checkIn: F.time(2026, 9, 26, 15, 0, zone: nz))
        let found = reminders([stay])
        XCTAssertEqual(try only(.stayIn, found).fireAt, at(2026, 9, 26, 8, 0, nz))
        XCTAssertEqual(try only(.stayOut, found).fireAt, at(2026, 9, 28, 8, 0, nz))
    }

    // MARK: - Nights

    func testAnEarlyFlightIsRemindedOfInTheMorningAndTheEveningBefore() throws {
        let found = reminders([F.flight(leaves: F.time(2026, 5, 12, 6, 0, zone: nz))])
        XCTAssertEqual(try only(.checkIn, found).fireAt, at(2026, 5, 11, 7, 0, nz), "not at 06:00")
        let airport = try only(.airport, found)
        XCTAssertEqual(airport.fireAt, at(2026, 5, 11, 20, 0, nz), "not at 02:00")
        XCTAssertTrue(airport.text.contains("leaves tomorrow at 06:00") && airport.text.contains("by 04:00"), airport.text)
    }

    func testALateFlightsCheckInWaitsForTheMorning() throws {
        let found = reminders([F.flight(leaves: F.time(2026, 5, 12, 23, 30, zone: nz))])
        let checkIn = try only(.checkIn, found)
        XCTAssertEqual(checkIn.fireAt, at(2026, 5, 12, 7, 0, nz))
        XCTAssertTrue(checkIn.text.contains("today at 23:30"), checkIn.text)
    }

    func testAShortCheckInThatFallsInTheNightComesTheEveningBefore() throws {
        // Six hours before 08:00 is 02:00, and the morning would leave one hour.
        let found = reminders([F.flight(leaves: F.time(2026, 5, 12, 8, 0, zone: nz))], settings: .init(checkInHours: 6))
        XCTAssertEqual(try only(.checkIn, found).fireAt, at(2026, 5, 11, 20, 0, nz))
    }

    // MARK: - Connections, and what isn't known

    private var connection: [TourBooking] {
        [F.flight(leaves: F.time(2026, 5, 12, 9, 0, zone: nz), lands: F.time(2026, 5, 12, 10, 40, zone: "Australia/Sydney"), id: "first"),
         F.flight(("ZQ", "77"), from: "KVR", to: "TMB", leaves: F.time(2026, 5, 12, 13, 0, zone: "Australia/Sydney"), id: "second")]
    }

    func testAConnectingFlightHasNoAirportReminderAndNoCheckInOfItsOwn() {
        let found = reminders(connection)
        XCTAssertEqual(found.filter { $0.text.contains("ZQ 77") }, [])
        XCTAssertEqual(found.filter { $0.text.contains("ZQ 481") }.count, 2)
    }

    func testAConnectionOnAnotherReferenceIsStillCheckedInFor() {
        var flights = connection
        flights[1].reference = "OTHER1"
        XCTAssertEqual(reminders(flights).filter { $0.text.contains("ZQ 77") }.map(\.kind), [.checkIn])
    }

    func testTheFlightHomeDaysLaterIsNotAConnection() {
        let home = F.flight(("ZQ", "482"), from: "KVR", to: "LWM", leaves: F.time(2026, 5, 19, 13, 0, zone: "Australia/Sydney"), id: "home")
        XCTAssertEqual(reminders([connection[0], home]).filter { $0.text.contains("ZQ 482") }.count, 2)
    }

    func testAFlightWithADayAndNoTimeIsRemindedOfTheMorningBefore() {
        let found = reminders([F.flight(leaves: F.time(2026, 5, 12, zone: nz))])
        XCTAssertEqual(found.map(\.kind), [.checkIn], "no time to be at the airport by")
        XCTAssertEqual(found.first?.fireAt, at(2026, 5, 11, 8, 0, nz))
        XCTAssertEqual(found.first?.text, "Check in for ZQ 481, leaving tomorrow. Check your airline for changes.")
    }

    // MARK: - Stays

    func testAStayHasALineOnItsFirstAndLastMornings() throws {
        var stay = F.stay(checkIn: F.time(2026, 5, 12, 15, 0))
        guard case .stay(var details) = stay.details else { return XCTFail() }
        details.checkOut = F.time(2026, 5, 14, 10, 0)
        stay.details = .stay(details)
        let found = reminders([stay])
        XCTAssertEqual(try only(.stayIn, found).text, "Check in at The Gullhaven Inn today, from 15:00.")
        let out = try only(.stayOut, found)
        XCTAssertEqual(out.text, "Check out of The Gullhaven Inn today by 10:00.")
        XCTAssertEqual(out.fireAt, at(2026, 5, 14, 8, 0, nz))
    }

    func testACheckOutBeforeTheMorningLineIsSaidTheEveningBefore() throws {
        var stay = F.stay(checkIn: F.time(2026, 5, 12, 15, 0))
        guard case .stay(var details) = stay.details else { return XCTFail() }
        details.checkOut = F.time(2026, 5, 14, 7, 30)
        stay.details = .stay(details)
        let out = try only(.stayOut, reminders([stay]))
        XCTAssertEqual(out.fireAt, at(2026, 5, 13, 20, 0, nz))
        XCTAssertEqual(out.text, "Check out of The Gullhaven Inn tomorrow by 07:30.")
    }

    // MARK: - What a reminder says, and which are kept

    func testNoReminderHasAReferenceOrASeat() {
        let all = reminders([F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: nz)), F.stay(checkIn: F.time(2026, 5, 12, 15, 0))])
        XCTAssertEqual(all.count, 4)
        for reminder in all {
            for secret in ["QXT7RM", "14A", "GH4821"] { XCTAssertFalse(reminder.text.contains(secret), reminder.text) }
        }
    }

    func testSwitchedOffThereAreNoneAndNoLeaveBy() {
        let flight = F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: nz))
        let off = BookingReminderSettings(enabled: false)
        XCTAssertEqual(reminders([flight], settings: off), [])
        XCTAssertEqual(BookingReminderSchedule.travel(for: [tour([flight])], settings: off, now: at(2026, 5, 12, 9, 0, nz),
                                                      until: at(2026, 5, 13, 0, 0, nz), phone: auckland, airports: F.airports), TripTravel())
    }

    func testTheSameFlightOnTwoToursIsRemindedOfOnce() {
        let flight = F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: nz))
        let found = BookingReminderSchedule.reminders(for: [tour([flight]), tour([flight], id: "other", name: "Family")], settings: .init(),
                                                      phone: auckland, airports: F.airports, locale: locale)
        XCTAssertEqual(found.map(\.tourId), ["tour", "tour"])
    }

    func testOnlyTheNextOnesWaitAndOnlyJustDueOnesAreSpoken() {
        let flights = (1...28).map { F.flight(leaves: F.time(2026, 5, $0, 14, 5, zone: nz), id: "f\($0)") }
        let all = reminders(flights)
        let now = at(2026, 5, 11, 14, 6, nz)
        let waiting = BookingReminderSchedule.waiting(all, now: now)
        XCTAssertEqual(waiting.count, BookingReminderSchedule.waitingLimit)
        XCTAssertTrue(waiting.allSatisfy { $0.fireAt > now })
        XCTAssertEqual(BookingReminderSchedule.due(all, now: now).map(\.fireAt), [at(2026, 5, 11, 14, 5, nz)])
        XCTAssertEqual(BookingReminderSchedule.due(all, now: now.addingTimeInterval(3_600)), [], "an hour late is not said")
    }

    func testAChangedTimeIsADifferentNotification() {
        let before = reminders([F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: nz))])
        let after = reminders([F.flight(leaves: F.time(2026, 5, 12, 15, 5, zone: nz))])
        XCTAssertEqual(before.map(\.identifier), reminders([F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: nz))]).map(\.identifier))
        XCTAssertTrue(Set(before.map(\.identifier)).isDisjoint(with: after.map(\.identifier)))
    }

    // MARK: - Leave-by

    func testAFlightIsAnEventAtItsAirportStartingWhenToBeThere() throws {
        var flight = F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: nz))
        flight.calendarEventId = "event-1"
        let travel = BookingReminderSchedule.travel(for: [tour([flight])], settings: .init(), now: at(2026, 5, 12, 9, 0, nz),
                                                    until: at(2026, 5, 13, 0, 0, nz), phone: auckland, airports: F.airports)
        let event = try XCTUnwrap(travel.events.first)
        XCTAssertEqual(event.startDate, at(2026, 5, 12, 12, 5, nz))
        XCTAssertEqual(event.location, "Lowmere International Airport, Lowmere")
        XCTAssertEqual(event.title, "flight ZQ 481")

        // The same flight in the calendar starts at departure: leave-by works from the one above.
        let inCalendar = MyDayCalendarEvent(id: "event-1", title: "ZQ 481", startDate: at(2026, 5, 12, 14, 5, nz),
                                            endDate: at(2026, 5, 12, 16, 0, nz), isAllDay: false, location: "Lowmere International Airport")
        let lunch = MyDayCalendarEvent(id: "lunch", title: "Lunch", startDate: at(2026, 5, 12, 11, 0, nz),
                                       endDate: at(2026, 5, 12, 11, 30, nz), isAllDay: false, location: "Quay Row")
        XCTAssertEqual(travel.candidates(with: [inCalendar, lunch]).map(\.id), ["lunch", event.id])
    }

    func testAConnectionAndAFlightFurtherOffAreNotLeftFor() {
        let now = at(2026, 5, 12, 5, 0, nz)
        let travel = BookingReminderSchedule.travel(for: [tour(connection)], settings: .init(), now: now,
                                                    until: now.addingTimeInterval(48 * 3_600), phone: auckland, airports: F.airports)
        XCTAssertEqual(travel.events.map(\.id), ["trip-flight:first"])
        XCTAssertEqual(BookingReminderSchedule.travel(for: [tour(connection)], settings: .init(), now: now,
                                                      until: now.addingTimeInterval(3_600), phone: auckland, airports: F.airports).events, [])
    }

    // MARK: - Tours

    func testOnlyUsableToursWithBookingsAreRead() {
        var kept = Persona.makeTour(named: "Lowmere", modelId: "m", id: "kept")
        kept.tour?.addBookings([F.stay(checkIn: F.time(2026, 5, 12))])
        let empty = Persona.makeTour(named: "Kestrel", modelId: "m", id: "empty")
        var expired = kept
        expired.id = "expired"
        expired.tour?.provenance = TourProvenance(issuer: "Guide", tourId: "t", revision: 1, validForSeconds: 60,
                                                  activatedAt: .distantPast, lastSeenAt: .distantPast)
        XCTAssertEqual(BookingReminderTour.all(in: [kept, empty, expired]).map(\.id), ["kept"])
    }
}

/// The notifications the phone holds, and the taps on them.
@MainActor
final class BookingReminderSchedulerTests: XCTestCase {

    private typealias F = TourBookingFixtures

    private final class FakeCenter: BookingReminderCentering {
        var pending: [String] = ["my-day.check-in.2026-05-12.1260"]
        var allowed = true
        var asked: [Bool] = []
        func pendingIdentifiers() async -> [String] { pending }
        func add(_ reminder: BookingReminder) async { pending.append(reminder.identifier) }
        func remove(_ identifiers: [String]) { pending.removeAll(where: identifiers.contains) }
        func mayNotify(askIfNeeded: Bool) async -> Bool {
            asked.append(askIfNeeded)
            return allowed
        }
    }

    private let now = F.time(2026, 5, 1, 9, 0, zone: "Pacific/Auckland").instant!
    private var bookings: [TourBooking] = []

    private func scheduler(_ center: FakeCenter) -> BookingReminderScheduler {
        let scheduler = BookingReminderScheduler(center: center, airports: F.airports)
        scheduler.tours = { [unowned self] in [BookingReminderTour(id: "tour", name: "Lowmere", bookings: self.bookings)] }
        scheduler.settings = { BookingReminderSettings() }
        scheduler.phoneZone = { TimeZone(identifier: "Pacific/Auckland")! }
        scheduler.mayAsk = { true }
        return scheduler
    }

    private func flight(hour: Int) -> TourBooking {
        F.flight(leaves: F.time(2026, 5, 12, hour, 5, zone: "Pacific/Auckland"))
    }

    func testThePhoneHoldsExactlyWhatTheBookingsWant() async {
        let center = FakeCenter()
        let scheduler = scheduler(center)
        bookings = [flight(hour: 14)]
        await scheduler.reconcile(now: now)
        XCTAssertEqual(center.pending.count, 3)
        let first = center.pending

        await scheduler.reconcile(now: now)
        XCTAssertEqual(center.pending, first, "nothing is added twice")

        bookings = [flight(hour: 15)]
        await scheduler.reconcile(now: now)
        XCTAssertEqual(center.pending.count, 3)
        XCTAssertTrue(Set(center.pending).intersection(first) == ["my-day.check-in.2026-05-12.1260"], "the old times are gone")

        bookings = []
        await scheduler.reconcile(now: now)
        XCTAssertEqual(center.pending, ["my-day.check-in.2026-05-12.1260"], "another feature's notification is left alone")
    }

    func testPermissionIsAskedForWhenTheFirstBookingIsKeptAndNotAtLaunch() async {
        let atLaunch = FakeCenter()
        bookings = [flight(hour: 14)]
        await scheduler(atLaunch).reconcile(now: now)
        XCTAssertEqual(atLaunch.asked, [false])

        let kept = FakeCenter()
        let scheduler = scheduler(kept)
        bookings = []
        await scheduler.reconcile(now: now)
        XCTAssertEqual(kept.asked, [], "nothing to remind of, nothing asked")
        bookings = [flight(hour: 14)]
        await scheduler.reconcile(now: now)
        XCTAssertEqual(kept.asked, [true])
    }

    func testRefusedPermissionAddsNothing() async {
        let center = FakeCenter()
        center.allowed = false
        bookings = [flight(hour: 14)]
        await scheduler(center).reconcile(now: now)
        XCTAssertEqual(center.pending.count, 1)
    }

    func testATapOpensItsTour() {
        let scheduler = scheduler(FakeCenter())
        var opened: [String] = []
        let router = JobSendNotificationRouter(openTab: { _ in XCTFail("not a tab") })
        router.openTour = { opened.append($0) }
        router.handle(.tap, userInfo: [BookingReminderScheduler.tourInfoKey: "tour"])
        XCTAssertEqual(opened, ["tour"])

        let tour = Persona.makeTour(named: "Lowmere", modelId: "m", id: "tour")
        scheduler.openTour(id: "gone", in: [tour])
        XCTAssertNil(scheduler.openedTour)
        scheduler.openTour(id: "tour", in: [tour])
        XCTAssertEqual(scheduler.openedTour?.id, "tour")
    }

    func testTheOpenAppShowsATripReminder() {
        XCTAssertEqual(JobSendNotificationRouter.presentation(identifier: "trip-booking.airport.0a1b"), [.banner, .list, .sound])
    }

    func testAReminderDueIsHandedOverOnce() async {
        let service = ProactiveAlertService()
        let reminder = BookingReminder(kind: .checkIn, tourId: "tour", tourName: "Lowmere", text: "Check in", fireAt: Date(),
                                       trigger: DateComponents(), eventAt: Date().addingTimeInterval(3_600))
        var said: [String] = []
        service.bookingReminders = { _ in [reminder] }
        service.onBookingReminder = { said.append($0.text) }
        service.start()
        await service.checkForAlerts()
        await service.checkForAlerts()
        service.stop()
        XCTAssertEqual(said, ["Check in"])
    }
}

/// A booking as an event in the calendar.
@MainActor
final class BookingCalendarTests: XCTestCase {

    private typealias F = TourBookingFixtures
    private let london = TimeZone(identifier: "Europe/London")!

    private final class FakeCalendar: BookingCalendarStoring {
        var allowed = true
        var refuses = false
        var events: [String: BookingCalendarEntry] = [:]
        var requests = 0
        private var next = 0
        struct Refused: Error {}
        func requestCalendarAccess() async throws -> Bool { requests += 1; return allowed }
        func saveBookingEvent(_ entry: BookingCalendarEntry, replacing id: String?) throws -> String? {
            if refuses { throw Refused() }
            if let id, events[id] == nil { return nil }
            next += 1
            let saved = id ?? "event-\(next)"
            events[saved] = entry
            return saved
        }
        func removeBookingEvent(id: String) throws {
            if refuses { throw Refused() }
            events[id] = nil
        }
    }

    private func entry(_ booking: TourBooking) throws -> BookingCalendarEntry {
        try XCTUnwrap(BookingCalendarEntry(booking, tourName: "Lowmere and back", phone: london, airports: F.airports))
    }

    func testAFlightIsATimedEventInItsOwnZoneWithoutItsReference() throws {
        let leaves = F.time(2026, 5, 12, 14, 5, zone: "Pacific/Auckland")
        let lands = F.time(2026, 5, 12, 16, 0, zone: "Australia/Sydney")
        let made = try entry(F.flight(leaves: leaves, lands: lands))
        XCTAssertEqual(made.title, "ZQ 481 · LWM → KVR")
        XCTAssertEqual(made.location, "Lowmere International Airport, Lowmere")
        XCTAssertEqual(made.when, .timed(start: leaves.instant!, end: lands.instant!, zone: TimeZone(identifier: "Pacific/Auckland")))
        XCTAssertTrue(made.notes.contains("Lowmere and back"))
        for secret in ["QXT7RM", "14A"] { XCTAssertFalse("\(made)".contains(secret)) }
    }

    func testAFlightWithNoLandingTimeOrOneBeforeItLeavesIsAnHour() throws {
        let leaves = F.time(2026, 5, 12, 14, 5, zone: "Pacific/Auckland")
        let hour = BookingCalendarEntry.When.timed(start: leaves.instant!, end: leaves.instant!.addingTimeInterval(3_600), zone: leaves.timeZone)
        XCTAssertEqual(try entry(F.flight(leaves: leaves)).when, hour)
        XCTAssertEqual(try entry(F.flight(leaves: leaves, lands: F.time(2026, 5, 12, 9, 0, zone: "Pacific/Auckland"))).when, hour)
    }

    func testATimeWithNoZoneStaysThatTimeOnTheClock() throws {
        let ticket = TourBooking(id: "t", details: .ticket(.init(title: "Lighthouse night walk", place: "Gull Point",
                                                                 time: F.time(2026, 5, 13, 21, 0))), origin: .typed)
        let start = F.time(2026, 5, 13, 21, 0, zone: "Europe/London").instant!
        XCTAssertEqual(try entry(ticket).when, .timed(start: start, end: start.addingTimeInterval(3_600), zone: nil))
    }

    func testAStayIsItsWholeDaysWithItsTimesInTheNotes() throws {
        let made = try entry(F.stay(checkIn: F.time(2026, 5, 12, 15, 0)))
        let calendar = F.calendar("Europe/London")
        XCTAssertEqual(made.when, .allDay(first: F.day(2026, 5, 12, in: calendar), last: F.day(2026, 5, 14, in: calendar)))
        XCTAssertTrue(made.notes.contains("Check-in from 15:00"), made.notes)
        XCTAssertFalse(made.notes.contains("GH4821"))
    }

    func testAddingSkipsWhatIsAlreadyThereAndAsksOnce() async {
        let calendar = FakeCalendar()
        var added = F.stay(checkIn: F.time(2026, 5, 12), id: "there")
        added.calendarEventId = "event-9"
        let flight = F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: "Pacific/Auckland"))
        let outcome = await BookingCalendar.add([added, flight], tourName: "Lowmere", to: calendar, airports: F.airports)
        XCTAssertEqual(outcome.added, ["flight-1": "event-1"])
        XCTAssertNil(outcome.problem)
        XCTAssertEqual(calendar.requests, 1)
    }

    func testARefusalIsSaidAndNothingIsAdded() async {
        let calendar = FakeCalendar()
        calendar.allowed = false
        let flight = F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: "Pacific/Auckland"))
        let denied = await BookingCalendar.add([flight], tourName: "Lowmere", to: calendar, airports: F.airports)
        XCTAssertEqual(denied.added, [:])
        XCTAssertNotNil(denied.problem)

        calendar.allowed = true
        calendar.refuses = true
        let failed = await BookingCalendar.add([flight], tourName: "Lowmere", to: calendar, airports: F.airports)
        XCTAssertEqual(failed.failed, 1)
        XCTAssertNotNil(failed.problem)
    }

    func testAChangedBookingChangesItsEventAndADeletedEventIsNotPutBack() async {
        let calendar = FakeCalendar()
        var flight = F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: "Pacific/Auckland"))
        flight.calendarEventId = await BookingCalendar.add([flight], tourName: "Lowmere", to: calendar, airports: F.airports).added["flight-1"]
        let before = calendar.events["event-1"]

        guard case .flight(var details) = flight.details else { return XCTFail() }
        details.departure = F.time(2026, 5, 12, 15, 5, zone: "Pacific/Auckland")
        flight.details = .flight(details)
        let changed = await BookingCalendar.update(flight, tourName: "Lowmere", in: calendar, airports: F.airports)
        XCTAssertEqual(changed, .inStep)
        XCTAssertEqual(calendar.events.count, 1)
        XCTAssertNotEqual(calendar.events["event-1"], before)

        let removed = await BookingCalendar.remove(flight, from: calendar)
        XCTAssertTrue(removed)
        XCTAssertEqual(calendar.events, [:])
        let gone = await BookingCalendar.update(flight, tourName: "Lowmere", in: calendar, airports: F.airports)
        XCTAssertEqual(gone, .gone)
        XCTAssertEqual(calendar.events, [:])
    }

    func testChangingABookingByHandKeepsItsEvent() {
        var flight = F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: "Pacific/Auckland"))
        flight.calendarEventId = "event-1"
        XCTAssertEqual(BookingDraft(flight).booking(replacing: flight, airports: F.airports)?.calendarEventId, "event-1")

        var plan = TourPlan()
        plan.addBookings([flight])
        plan.setCalendarEvent(nil, forBooking: flight.id)
        XCTAssertNil(plan.bookings.first?.calendarEventId)
    }

    func testABookingSavedBeforeEventsDecodes() throws {
        let flight = F.flight(leaves: F.time(2026, 5, 12, 14, 5, zone: "Pacific/Auckland"))
        let data = try JSONEncoder().encode(flight)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("calendarEventId"))
        XCTAssertEqual(try JSONDecoder().decode(TourBooking.self, from: data), flight)
    }
}
