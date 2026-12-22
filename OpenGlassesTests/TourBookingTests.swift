import XCTest
@testable import OpenGlasses

/// Plan OK P0 — bookings on a tour, dating a whole trip, which stop a booking falls on, and that
/// bookings are not sent with a tour yet. Invented data only (`TourBookingFixtures`).
final class TourBookingTests: XCTestCase {

    private typealias F = TourBookingFixtures

    // MARK: - Stored with the tour

    func testATourSavedBeforeBookingsDecodesWithNone() throws {
        var plan = TourPlan()
        plan.addStop(title: "Day 1: Lowmere")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any])
        object.removeValue(forKey: "bookings")
        let old = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(TourPlan.self, from: old)
        XCTAssertEqual(decoded.bookings, [])
        XCTAssertEqual(decoded.stops.map(\.title), ["Day 1: Lowmere"])
    }

    func testAPersonaSavedBeforeBookingsStillDecodes() throws {
        var persona = Persona.makeTour(named: "Lowmere", modelId: "m", id: "p")
        persona.tour?.addStop(title: "Day 2")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(persona)) as? [String: Any])
        var tour = try XCTUnwrap(object["tour"] as? [String: Any])
        tour.removeValue(forKey: "bookings")
        object["tour"] = tour
        let decoded = try JSONDecoder().decode(Persona.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.tour?.bookings, [])
        XCTAssertEqual(decoded.tour?.stops.count, 2)
    }

    func testANullBookingsListDecodesAsNone() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(TourPlan())) as? [String: Any])
        object["bookings"] = NSNull()
        let decoded = try JSONDecoder().decode(TourPlan.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.bookings, [])
    }

    func testEveryKindOfBookingRoundTrips() throws {
        var plan = TourPlan()
        plan.addStop(title: "Day 0")
        plan.bookings = [
            F.flight(leaves: F.time(2026, 5, 12, 23, 30, zone: "Pacific/Auckland"),
                     lands: F.time(2026, 5, 12, 6, 10, zone: "Pacific/Honolulu")),
            F.stay(checkIn: F.time(2026, 5, 13, 15, 0)),
            TourBooking(id: "train", details: .groundTransport(.init(mode: .train, operatorName: "Vale Rail",
                                                                     service: "Coastline 12", from: "Lowmere Central",
                                                                     to: "Kestrel Vale", departure: F.time(2026, 5, 14, 8, 5),
                                                                     arrival: nil)), origin: .emailMarkup),
            TourBooking(id: "ticket", details: .ticket(.init(title: "Lighthouse night walk", place: "Gull Point",
                                                             time: BookingTime(year: 2026, month: 5, day: 15, hour: 20,
                                                                               minute: 0, utcOffsetMinutes: 600))),
                        origin: .typed),
        ]
        let decoded = try JSONDecoder().decode(TourPlan.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(decoded, plan)
        XCTAssertEqual(decoded.bookings.map(\.kind), [.flight, .stay, .groundTransport, .ticket])
        XCTAssertEqual(decoded.bookings.first?.documentId, "doc-pass")
    }

    func testABookingTimeIsKeptOnItsOwnClock() {
        let leaves = F.time(2026, 5, 12, 23, 30, zone: "Pacific/Auckland")
        XCTAssertEqual(leaves.dayString, "2026-05-12")
        // 23:30 in Lowmere in May (UTC+12) is 11:30 UTC the same day.
        XCTAssertEqual(leaves.instant, ISO8601DateFormatter().date(from: "2026-05-12T11:30:00Z"))
        // No zone and no offset: a local time, no moment.
        XCTAssertNil(F.time(2026, 5, 12, 23, 30).instant)
        XCTAssertFalse(F.time(2026, 2, 30).isValid)
        XCTAssertEqual(F.time(2026, 12, 31, 9, 0).addingDays(1).dayString, "2027-01-01")
    }

    // MARK: - Not sent yet (P5)

    private func tourWithBookings() -> TourPlan {
        var plan = TourPlan()
        plan.addStop(title: "Day 1: Lowmere", date: F.day(2026, 5, 12))
        plan.bookings = [F.flight(leaves: F.time(2026, 5, 12, 9, 0, zone: "Pacific/Auckland"), reference: "QXT7RM"),
                         F.stay(checkIn: F.time(2026, 5, 12, 15, 0))]
        return plan
    }

    func testATourFileCarriesNoBookings() throws {
        let plan = tourWithBookings()
        let sent = TourSending.file(name: "Lowmere", plan: plan,
                                    documents: [.init(id: "doc-pass", name: "Pass", sourceType: "file", text: "Boarding pass")],
                                    leavingOut: [], newId: { "id-\(UUID().uuidString.prefix(8))" })
        let data = try TourFileCodec.encode(sent.file)
        let json = String(decoding: data, as: UTF8.self)
        for word in ["QXT7RM", "GH4821", "Gullhaven", "booking", "ZQ"] {
            XCTAssertFalse(json.contains(word), "a sent tour file must not carry \(word)")
        }
        guard case .success(let read) = TourFileCodec.decode(data) else { return XCTFail("the file should read back") }
        XCTAssertEqual(ReceivedTour(read).plan(newIds: [:], asSecondCopy: false).bookings, [])
    }

    func testATourFileThatClaimsToCarryBookingsIsRefused() throws {
        let sent = TourSending.file(name: "Lowmere", plan: tourWithBookings(), documents: [], leavingOut: [])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: TourFileCodec.encode(sent.file)) as? [String: Any])
        object["bookings"] = [["reference": "QXT7RM"]]
        let data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(TourFileCodec.decode(data).failureValue, .unknownField("bookings"))
    }

    func testAProjectBundleCarriesNoBookings() throws {
        var persona = Persona.makeTour(named: "Lowmere", modelId: "m", id: "p")
        persona.tour = tourWithBookings()
        let bundle = ProjectBundle(persona: persona, documents: [])
        XCTAssertEqual(bundle.persona.tour?.bookings, [])
        let json = String(decoding: try ProjectBundleCodec.encode(bundle), as: UTF8.self)
        XCTAssertFalse(json.contains("QXT7RM"))
    }

    @MainActor
    func testBookingsInAReceivedProjectFileAreLeftBehind() async throws {
        var persona = Persona.makeTour(named: "Lowmere", modelId: "m", id: "p")
        persona.tour = tourWithBookings()
        // Written by hand, as a file from elsewhere could be: the bundle's own init would strip them.
        let object: [String: Any] = [
            "version": 1, "documents": [],
            "persona": try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(persona))),
        ]
        let bundle = try ProjectBundleCodec.decode(JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(bundle.persona.tour?.bookings.count, 2, "the forged file does carry them")

        guard case .success(let received) = ReceivedTour.fromOlderFile(bundle) else { return XCTFail("should read") }
        XCTAssertEqual(received.plan(newIds: [:], asSecondCopy: false).bookings, [])

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let imported = await ProjectExporter.importBundle(bundle, into: DocumentStore(directory: directory), newId: "n",
                                                          addPersona: { _ in })
        XCTAssertEqual(imported.tour?.bookings, [])
    }

    // MARK: - Trip starts on

    private func importedTour() -> TourPlan {
        var plan = TourPlan()
        for title in ["Day 0: Arrive in Lowmere", "Day 1: Old Harbour", "Rest day", "Day 3: Kestrel Vale", "Night 4"] {
            plan.addStop(title: title)
        }
        return plan
    }

    func testDayMarkersAreDatedByTheirNumberFromTheStart() {
        let calendar = F.calendar()
        let dating = importedTour().dated(startingOn: F.day(2026, 5, 10), calendar: calendar)
        let days = dating.plan.stops.map { $0.date.map { TourDay.string(from: $0, timeZone: calendar.timeZone) } }
        // Day 0 is the start; the unmarked "Rest day" follows the stop before it; Night 4 is day 4.
        XCTAssertEqual(days, ["2026-05-10", "2026-05-11", "2026-05-12", "2026-05-13", "2026-05-14"])
        XCTAssertEqual(dating.proposed.count, 5)
        XCTAssertTrue(dating.handDated.isEmpty)
    }

    func testTheLowestDayNumberFallsOnTheStartDay() {
        var plan = TourPlan()
        for title in ["Day 1 – Lowmere", "Day 2 – Gull Point", "Day 4 – Kestrel Vale"] { plan.addStop(title: title) }
        let calendar = F.calendar()
        let dated = plan.dated(startingOn: F.day(2026, 9, 1), calendar: calendar).plan
        XCTAssertEqual(dated.stops.map { TourDay.string(from: $0.date!, timeZone: calendar.timeZone) },
                       ["2026-09-01", "2026-09-02", "2026-09-04"])
    }

    func testStopsWithoutMarkersAreDatedInOrder() {
        var plan = TourPlan()
        for title in ["Lowmere", "Gull Point", "Kestrel Vale"] { plan.addStop(title: title) }
        let calendar = F.calendar()
        let dated = plan.dated(startingOn: F.day(2026, 12, 30), calendar: calendar).plan
        XCTAssertEqual(dated.stops.map { TourDay.string(from: $0.date!, timeZone: calendar.timeZone) },
                       ["2026-12-30", "2026-12-31", "2027-01-01"])
    }

    func testAStopDatedByHandIsReportedAndKeptUnlessChosen() {
        let calendar = F.calendar()
        var plan = importedTour()
        let handDated = plan.stops[1].id
        plan.setDate(F.day(2026, 6, 1), forStop: handDated)
        let sameDay = plan.stops[0].id
        plan.setDate(F.day(2026, 5, 10), forStop: sameDay)

        let kept = plan.dated(startingOn: F.day(2026, 5, 10), calendar: calendar)
        XCTAssertEqual(kept.handDated.map(\.stopId), [handDated], "a stop already on the proposed day isn't listed")
        XCTAssertEqual(kept.plan.stops[1].date, F.day(2026, 6, 1))
        // The stops after it follow the proposal, not the hand date.
        XCTAssertEqual(TourDay.string(from: kept.plan.stops[2].date!, timeZone: calendar.timeZone), "2026-05-12")

        let replaced = plan.dated(startingOn: F.day(2026, 5, 10), calendar: calendar, replacing: [handDated])
        XCTAssertEqual(TourDay.string(from: replaced.plan.stops[1].date!, timeZone: calendar.timeZone), "2026-05-11")
    }

    func testDatingNeverTouchesBookings() {
        var plan = importedTour()
        plan.bookings = [F.flight(leaves: F.time(2026, 5, 10, 9, 0, zone: "Pacific/Auckland"))]
        XCTAssertEqual(plan.dated(startingOn: F.day(2026, 7, 1)).plan.bookings, plan.bookings)
    }

    // MARK: - Move the trip

    func testMovingTheTripShiftsEveryDatedStopAndNoBooking() {
        let calendar = F.calendar()
        var plan = importedTour().dated(startingOn: F.day(2026, 5, 10), calendar: calendar).plan
        plan.addStop(title: "Someday")
        plan.bookings = [F.flight(leaves: F.time(2026, 5, 10, 9, 0, zone: "Pacific/Auckland"))]

        let moved = plan.shifted(byDays: 3, calendar: calendar)
        XCTAssertEqual(moved.stops.prefix(5).map { TourDay.string(from: $0.date!, timeZone: calendar.timeZone) },
                       ["2026-05-13", "2026-05-14", "2026-05-15", "2026-05-16", "2026-05-17"])
        XCTAssertNil(moved.stops.last?.date, "an undated stop stays undated")
        XCTAssertEqual(moved.bookings, plan.bookings, "a flight's date is the airline's")
        XCTAssertEqual(BookingPlacement.unplaced(moved, calendar: calendar).map(\.id), ["flight-1"])
        XCTAssertEqual(plan.shifted(byDays: -3, calendar: calendar).stops[0].date, F.day(2026, 5, 7))
    }

    func testMovingTheTripAcrossADaylightSavingChangeKeepsWholeDays() {
        // Lowmere's clocks go back on 5 April 2026.
        let calendar = F.calendar()
        var plan = TourPlan()
        plan.addStop(title: "Lowmere", date: F.day(2026, 4, 3))
        let moved = plan.shifted(byDays: 4, calendar: calendar)
        XCTAssertEqual(moved.stops[0].date, F.day(2026, 4, 7))
    }

    // MARK: - Which stop a booking falls on

    func testABookingFallsOnTheStopOfItsLocalDay() {
        let calendar = F.calendar()
        let plan = importedTour().dated(startingOn: F.day(2026, 5, 10), calendar: calendar).plan
        // Leaves Lowmere late on the 12th and lands in Harbourne on the 12th, across the date line.
        let late = F.flight(leaves: F.time(2026, 5, 12, 23, 30, zone: "Pacific/Auckland"),
                            lands: F.time(2026, 5, 12, 6, 10, zone: "Pacific/Honolulu"))
        XCTAssertEqual(BookingPlacement.stop(for: late, in: plan, calendar: calendar)?.title, "Rest day")
        let stay = F.stay(checkIn: F.time(2026, 5, 13, 15, 0))
        XCTAssertEqual(BookingPlacement.stop(for: stay, in: plan, calendar: calendar)?.title, "Day 3: Kestrel Vale")
        let later = F.flight(leaves: F.time(2026, 6, 1, 8, 0, zone: "Pacific/Auckland"), id: "later")
        XCTAssertNil(BookingPlacement.stop(for: later, in: plan, calendar: calendar))
    }

    func testABookingsDayIsNeverConvertedToThePhonesZone() {
        // The same trip dated on a phone in Harbourne, eleven hours of clock away from Lowmere.
        let calendar = F.calendar("Pacific/Honolulu")
        let plan = importedTour().dated(startingOn: F.day(2026, 5, 10, in: calendar), calendar: calendar).plan
        let late = F.flight(leaves: F.time(2026, 5, 12, 23, 30, zone: "Pacific/Auckland"))
        XCTAssertEqual(BookingPlacement.stop(for: late, in: plan, calendar: calendar)?.title, "Rest day")
    }

    func testAReceivedTourKeepsItsFilesDaysAfterThePhoneMoves() {
        // Received and saved in Lowmere; the phone is in Harbourne now, where Lowmere's midnight is
        // still the day before. The file's day is the one that counts, for placing and moving.
        let lowmere = F.calendar(), harbourne = F.calendar("Pacific/Honolulu")
        var plan = TourPlan()
        plan.addStop(title: "Lowmere", date: F.day(2026, 5, 12))
        var share = TourShare(tourId: "t", revision: 1, version: "v1", basedOn: nil, documentIds: [:])
        share.remember(TourVersion(version: "v1", plan: plan, shared: [], timeZone: lowmere.timeZone))
        plan.share = share

        let flight = F.flight(leaves: F.time(2026, 5, 12, 9, 0, zone: "Pacific/Auckland"))
        XCTAssertEqual(BookingPlacement.stop(for: flight, in: plan, calendar: harbourne)?.title, "Lowmere")
        let moved = plan.shifted(byDays: 1, calendar: harbourne)
        XCTAssertEqual(moved.day(of: moved.stops[0], timeZone: harbourne.timeZone), "2026-05-13")
        XCTAssertTrue(plan.dated(startingOn: F.day(2026, 5, 12, in: harbourne), calendar: harbourne).handDated.isEmpty,
                      "the day it already has is not a different one")
    }

    func testBookingsArePlacedInTheOrderTheyStart() {
        let calendar = F.calendar()
        var plan = importedTour().dated(startingOn: F.day(2026, 5, 10), calendar: calendar).plan
        plan.bookings = [F.stay(checkIn: F.time(2026, 5, 13, 15, 0)),
                         F.flight(leaves: F.time(2026, 5, 10, 7, 0, zone: "Pacific/Auckland"))]
        XCTAssertEqual(BookingPlacement.placed(plan, calendar: calendar).map { $0.booking.id }, ["flight-1", "stay-1"])
        XCTAssertTrue(BookingPlacement.unplaced(plan, calendar: calendar).isEmpty)
    }

    func testAnUndatedTourIsOfferedTheDayItsFirstFlightLands() {
        var plan = importedTour()
        plan.bookings = [F.flight(leaves: F.time(2026, 5, 9, 21, 0, zone: "Asia/Singapore"),
                                  lands: F.time(2026, 5, 10, 11, 40, zone: "Pacific/Auckland"))]
        XCTAssertEqual(BookingPlacement.suggestedStart(for: plan)?.dayString, "2026-05-10")
        plan.setDate(F.day(2026, 5, 10), forStop: plan.stops[0].id)
        XCTAssertNil(BookingPlacement.suggestedStart(for: plan), "a tour with a date is not offered one")
    }
}

private extension Result {
    var failureValue: Failure? {
        if case .failure(let failure) = self { return failure }
        return nil
    }
}
