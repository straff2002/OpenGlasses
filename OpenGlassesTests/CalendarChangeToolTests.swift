import XCTest
@testable import OpenGlasses

/// The calendar tool's changes against a calendar held in memory, at a fixed time and place.
@MainActor
final class CalendarChangeToolTests: XCTestCase {

    /// A calendar the way EventKit behaves: every occurrence of a repeating event has the same
    /// identifier, a change can reach one or that one and the later ones, and a save can fail.
    final class FakeCalendar: CalendarEventStoring {
        struct Refused: LocalizedError { var errorDescription: String? { "the account refused it" } }

        var events: [CalendarEventDetails] = []
        var access = true
        var failsToSave = false
        var writes = 0
        private var made = 0

        func requestCalendarAccess() async throws -> Bool { access }

        func calendarEvents(from start: Date, to end: Date) -> [EventKitCalendarRecord] {
            eventDetails(from: start, to: end).map {
                EventKitCalendarRecord(id: $0.occurrence.eventID, title: $0.title, startDate: $0.startDate,
                                       endDate: $0.endDate, isAllDay: $0.isAllDay, location: $0.location, notes: $0.notes)
            }
        }

        func eventDetails(from start: Date, to end: Date) -> [CalendarEventDetails] {
            events.filter { $0.startDate < end && $0.endDate > start }.sorted { $0.startDate < $1.startDate }
        }

        func eventDetails(_ id: CalendarOccurrenceID) -> CalendarEventDetails? {
            events.first { $0.occurrence.isSame(as: id) }
        }

        func createEvent(_ draft: CalendarEventDraft) throws -> CalendarEventDetails {
            if failsToSave { throw Refused() }
            writes += 1
            made += 1
            let event = CalendarEventDetails(
                occurrence: CalendarOccurrenceID(eventID: "new-\(made)", start: draft.startDate), title: draft.title,
                startDate: draft.startDate, endDate: draft.endDate, isAllDay: draft.isAllDay, location: draft.location,
                notes: draft.notes, url: draft.url, alarms: draft.alarms, calendarID: draft.calendarID)
            events.append(event)
            return event
        }

        func changeEvent(_ id: CalendarOccurrenceID, to change: CalendarEventChange,
                         scope: CalendarChangeScope) throws -> CalendarEventDetails {
            if failsToSave { throw Refused() }
            guard let target = eventDetails(id) else { throw CalendarStoreError.gone }
            writes += 1
            let shift = change.startDate.timeIntervalSince(target.startDate)
            let length = change.endDate.timeIntervalSince(change.startDate)
            var result = target
            for index in events.indices where reaches(events[index], from: id, scope) {
                let isTarget = events[index].occurrence.isSame(as: id)
                events[index].title = change.title
                events[index].location = change.location
                events[index].startDate += shift
                events[index].endDate = events[index].startDate + length
                events[index].occurrence = CalendarOccurrenceID(eventID: id.eventID, start: events[index].startDate)
                if isTarget { result = events[index] }
            }
            return result
        }

        func deleteEvent(_ id: CalendarOccurrenceID, scope: CalendarChangeScope) throws {
            if failsToSave { throw Refused() }
            guard eventDetails(id) != nil else { throw CalendarStoreError.gone }
            writes += 1
            events.removeAll { reaches($0, from: id, scope) }
        }

        private func reaches(_ event: CalendarEventDetails, from id: CalendarOccurrenceID, _ scope: CalendarChangeScope) -> Bool {
            event.occurrence.isSame(as: id)
                || (scope == .thisAndLater && event.occurrence.eventID == id.eventID && event.startDate >= id.start)
        }
    }

    private final class Clock: @unchecked Sendable {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        cal.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        return cal
    }()

    private var store: FakeCalendar!
    private var clock: Clock!
    private var tool: CalendarTool!
    private var asked: [String] = []
    private var kinds: [CalendarQuestion.Kind] = []
    private var answer: ConfirmationOutcome = .approved

    override func setUp() async throws {
        store = FakeCalendar()
        let clock = Clock(date(6, 10))   // Wednesday 6 January 2027, 10:00
        self.clock = clock
        tool = CalendarTool(eventStore: store, calendar: calendar, now: { clock.now })
        asked = []
        kinds = []
        answer = .approved
        tool.confirm = { [weak self] question in
            self?.asked.append(question.text)
            self?.kinds.append(question.kind)
            return self?.answer ?? .declined
        }
    }

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
    }

    @discardableResult
    private func add(_ title: String, _ start: Date, minutes: Int = 60, id: String? = nil,
                     _ edit: (inout CalendarEventDetails) -> Void = { _ in }) -> CalendarEventDetails {
        var event = CalendarEventDetails(
            occurrence: CalendarOccurrenceID(eventID: id ?? title.lowercased(), start: start), title: title,
            startDate: start, endDate: start.addingTimeInterval(TimeInterval(minutes * 60)))
        edit(&event)
        store.events.append(event)
        return event
    }

    private func addStandup() {
        for day in [7, 8, 9] { add("Standup", date(day, 9), minutes: 15, id: "standup") { $0.isRepeating = true } }
    }

    private func run(_ args: [String: Any]) async throws -> String { try await tool.execute(args: args) }

    private func event(_ title: String) -> CalendarEventDetails? { store.events.first { $0.title == title } }

    // MARK: - Finding

    func testAnEventIsMovedByWordsFromItsTitle() async throws {
        add("Dentist", date(8, 15), minutes: 45)
        add("Lunch", date(8, 12))
        let reply = try await run(["action": "move", "search": "the dentist", "date": "2027-01-11"])
        XCTAssertEqual(event("Dentist")?.startDate, date(11, 15))
        XCTAssertEqual(event("Dentist")?.endDate, date(11, 15, 45))
        XCTAssertTrue(reply.hasPrefix("Moved 'Dentist' to Monday, Jan 11 at 3:00 PM (45 min)."), reply)
        XCTAssertEqual(asked, [], "an event with only the wearer on it is not asked about")
    }

    func testNoMatchChangesNothingAndSaysSo() async throws {
        add("Dentist", date(8, 15))
        let reply = try await run(["action": "delete", "search": "vet"])
        XCTAssertEqual(reply, "Nothing was changed. No event in the next 90 days matches 'vet'.")
        XCTAssertEqual(store.writes, 0)
    }

    func testSeveralMatchesAreListedWithIdsAndNothingChanges() async throws {
        for day in 7...12 { add("Gym", date(day, 18), id: "gym-\(day)") }
        let reply = try await run(["action": "delete", "search": "gym"])
        XCTAssertTrue(reply.hasPrefix("Nothing was changed. 6 events fit"), reply)
        XCTAssertTrue(reply.contains("'Gym' Thursday, Jan 7 at 6:00 PM"), reply)
        XCTAssertTrue(reply.contains("[event_id \(CalendarOccurrenceID(eventID: "gym-7", start: date(7, 18)).text)]"), reply)
        XCTAssertTrue(reply.hasSuffix("; and 1 more."), reply)
        XCTAssertEqual(store.writes, 0)
    }

    func testTheDayItIsOnNowNarrowsAndIsNotTheNewDay() async throws {
        for day in 7...9 { add("Gym", date(day, 18), id: "gym-\(day)") }
        _ = try await run(["action": "move", "search": "gym", "current_date": "Friday", "date": "2027-01-15"])
        XCTAssertEqual(store.events.map(\.startDate), [date(7, 18), date(15, 18), date(9, 18)])
    }

    func testADayWithOneEventNeedsNoWords() async throws {
        add("Dentist", date(8, 15))
        _ = try await run(["action": "delete", "current_date": "2027-01-08"])
        XCTAssertEqual(store.events, [])
        let reply = try await run(["action": "delete"])
        XCTAssertTrue(reply.contains("Which event?"), reply)
    }

    func testPastEventsAndEventsAfterNinetyDaysAreNotFound() async throws {
        add("Dentist", date(5, 15))
        add("Checkup", calendar.date(byAdding: .day, value: 92, to: date(6, 9))!)
        for words in ["dentist", "checkup"] {
            let reply = try await run(["action": "delete", "search": words])
            XCTAssertTrue(reply.hasPrefix("Nothing was changed."), reply)
        }
        XCTAssertEqual(store.writes, 0)
    }

    // MARK: - Repeating events

    func testAnIdNamesTheOccurrenceNotTheFirstOfTheSeries() async throws {
        addStandup()
        let id = CalendarOccurrenceID(eventID: "standup", start: date(8, 9)).text
        let reply = try await run(["action": "move", "event_id": id, "start_time": "10:30"])
        XCTAssertEqual(store.events.map(\.startDate), [date(7, 9), date(8, 10, 30), date(9, 9)])
        XCTAssertTrue(reply.contains("Only that one changed; the rest of the repeating event is as it was."), reply)
    }

    func testScopeFutureReachesTheLaterOnesOnly() async throws {
        addStandup()
        let id = CalendarOccurrenceID(eventID: "standup", start: date(8, 9)).text
        let reply = try await run(["action": "move", "event_id": id, "start_time": "10:30", "scope": "future"])
        XCTAssertEqual(store.events.map(\.startDate), [date(7, 9), date(8, 10, 30), date(9, 10, 30)])
        XCTAssertTrue(reply.contains("Every later one changed too"), reply)
        _ = try await run(["action": "undo"])
        XCTAssertEqual(store.events.map(\.startDate), [date(7, 9), date(8, 9), date(9, 9)])
    }

    func testScopeFutureWithWordsStartsFromTheNextOne() async throws {
        addStandup()
        _ = try await run(["action": "delete", "search": "standup", "scope": "future"])
        XCTAssertEqual(store.events, [])
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked[0].contains("can't be undone"), asked[0])
        let undo = try await run(["action": "undo"])
        XCTAssertEqual(undo, "Nothing was changed. The last calendar change can't be undone.")
    }

    func testAnIdWhoseOccurrenceHasGoneIsNotAnswered() async throws {
        addStandup()
        let reply = try await run(["action": "delete", "event_id": "standup|1"])
        XCTAssertTrue(reply.hasPrefix("Nothing was changed. No event has that id"), reply)
        XCTAssertEqual(store.events.count, 3)
    }

    // MARK: - What a move takes

    func testAllDayTakesADateOnly() async throws {
        add("Leave", date(8), minutes: 24 * 60) { $0.isAllDay = true }
        let refused = try await run(["action": "move", "search": "leave", "start_time": "9:00"])
        XCTAssertTrue(refused.contains("all-day event"), refused)
        let reply = try await run(["action": "move", "search": "leave", "date": "2027-01-12"])
        XCTAssertTrue(reply.contains("Tuesday, Jan 12, all day"), reply)
        XCTAssertEqual(event("Leave")?.startDate, date(12))
        XCTAssertEqual(event("Leave")?.isAllDay, true)
    }

    func testThePastIsRefused() async throws {
        add("Dentist", date(8, 15))
        for args in [["date": "2027-01-05"], ["date": "today", "start_time": "9:00"]] {
            let reply = try await run(args.merging(["action": "move", "search": "dentist"]) { $1 })
            XCTAssertEqual(reply, "Nothing was changed. That time has already passed.")
        }
        XCTAssertEqual(store.writes, 0)
    }

    func testAnUnreadableDayOrTimeIsNotGuessed() async throws {
        add("Dentist", date(8, 15))
        for args in [["date": "whenever"], ["start_time": "3"], ["date": "tomorrow", "start_time": "soonish"]] {
            let reply = try await run(args.merging(["action": "move", "search": "dentist"]) { $1 })
            XCTAssertTrue(reply.contains("can be read"), reply)
            let created = try await run(args.merging(["action": "create", "title": "X"]) { $1 })
            XCTAssertTrue(created.hasPrefix("Nothing was added."), created)
        }
        let nowhere = try await run(["action": "move", "search": "dentist"])
        XCTAssertTrue(nowhere.contains("When should it move to?"), nowhere)
        XCTAssertEqual(store.writes, 0)
    }

    func testSynonymsReachTheSameActions() async throws {
        add("Dentist", date(8, 15))
        _ = try await run(["action": "reschedule", "title": "dentist", "start_time": "4pm"])
        XCTAssertEqual(event("Dentist")?.startDate, date(8, 16))
        _ = try await run(["action": "edit", "search": "dentist", "title": "Hygienist", "duration_minutes": 30.0])
        XCTAssertEqual(event("Hygienist")?.endDate, date(8, 16, 30))
        _ = try await run(["action": "cancel", "search": "hygienist"])
        XCTAssertEqual(store.events, [])
    }

    // MARK: - Updating

    func testTitlePlaceAndLengthChange() async throws {
        add("Dentist", date(8, 15)) { $0.location = "Old street" }
        let reply = try await run(["action": "update", "search": "dentist", "title": "Dr Kim", "location": "12 High St",
                                   "duration_minutes": 30])
        XCTAssertEqual(event("Dr Kim")?.location, "12 High St")
        XCTAssertEqual(event("Dr Kim")?.endDate, date(8, 15, 30))
        XCTAssertTrue(reply.contains("It's now called 'Dr Kim'. The place is now 12 High St."), reply)
        _ = try await run(["action": "update", "search": "dr kim", "location": ""])
        XCTAssertNil(event("Dr Kim")?.location)
        for bad: Any in [0, -5, "long", 60 * 24 * 15] {
            let refused = try await run(["action": "update", "search": "dr kim", "duration_minutes": bad])
            XCTAssertTrue(refused.hasPrefix("Nothing was changed. The length"), refused)
        }
    }

    func testAnUpdateThatSaysNothingOrTheSameChangesNothing() async throws {
        add("Dentist", date(8, 15))
        let nothing = try await run(["action": "update", "search": "dentist"])
        XCTAssertTrue(nothing.contains("Say what should be different"), nothing)
        let same = try await run(["action": "move", "search": "dentist", "start_time": "3pm"])
        XCTAssertTrue(same.contains("already like that"), same)
        XCTAssertEqual(store.writes, 0)
    }

    // MARK: - What can't be changed

    func testAReadOnlyCalendarIsRefused() async throws {
        add("Waitangi Day", date(8)) { $0.calendarAllowsChanges = false }
        let reply = try await run(["action": "delete", "search": "waitangi"])
        XCTAssertTrue(reply.contains("can only be read"), reply)
        XCTAssertEqual(store.writes, 0)
    }

    func testSomeoneElsesEventIsRefusedByNameWhenThereIsOne() async throws {
        add("Review", date(8, 15)) { $0.organizer = .someoneElse(name: "Priya"); $0.hasGuests = true }
        add("Planning", date(9, 15)) { $0.organizer = .someoneElse(name: nil); $0.hasGuests = true }
        let named = try await run(["action": "move", "search": "review", "date": "2027-01-11"])
        XCTAssertEqual(named, "Nothing was changed. Priya organised that, so only they can move it.")
        let unnamed = try await run(["action": "cancel", "search": "planning"])
        XCTAssertEqual(unnamed, "Nothing was changed. Someone else organised that, so only they can cancel it.")
        XCTAssertEqual(asked, [])
        XCTAssertEqual(store.writes, 0)
    }

    // MARK: - Guests

    func testChangingAnEventWithGuestsAsksAndSaysTheyMayBeTold() async throws {
        add("Review", date(8, 15)) { $0.hasGuests = true }
        answer = .declined
        let declined = try await run(["action": "move", "search": "review", "date": "2027-01-11"])
        XCTAssertEqual(declined, "Okay, nothing was changed.")
        XCTAssertEqual(store.writes, 0)
        XCTAssertTrue(asked[0].contains("Review") && asked[0].contains("The people invited may be told."), asked[0])

        answer = .approved
        _ = try await run(["action": "move", "search": "review", "date": "2027-01-11"])
        XCTAssertEqual(event("Review")?.startDate, date(11, 15))
        _ = try await run(["action": "undo"])
        XCTAssertEqual(event("Review")?.startDate, date(8, 15))
        XCTAssertEqual(asked.count, 3, "putting it back can tell them too")
    }

    func testDeletingAnEventWithGuestsAsksAndUndoSaysTheyAreNotOnIt() async throws {
        add("Review", date(8, 15)) { $0.hasGuests = true }
        let reply = try await run(["action": "delete", "search": "review"])
        XCTAssertTrue(asked[0].contains("Undoing it won't invite them again."), asked[0])
        XCTAssertTrue(reply.contains("without the people who were invited"), reply)
        let undo = try await run(["action": "undo"])
        XCTAssertTrue(undo.contains("The people who were invited are not on it."), undo)
        XCTAssertEqual(event("Review")?.startDate, date(8, 15))
    }

    func testWithNoWayToAskAGuestsEventIsLeftAlone() async throws {
        add("Review", date(8, 15)) { $0.hasGuests = true }
        tool.confirm = nil
        let reply = try await run(["action": "delete", "search": "review"])
        XCTAssertTrue(reply.contains("needs the user's confirmation"), reply)
        tool.confirm = { _ in .busy }
        let busy = try await run(["action": "delete", "search": "review"])
        XCTAssertEqual(busy, ConfirmationOutcome.busyToolResult)
        XCTAssertEqual(store.writes, 0)
    }

    func testAnEventThatChangedDuringTheQuestionIsLeftAlone() async throws {
        add("Review", date(8, 15)) { $0.hasGuests = true }
        let store = self.store!
        tool.confirm = { _ in
            store.events[0].title = "Review, postponed"
            return .approved
        }
        let reply = try await run(["action": "delete", "search": "review"])
        XCTAssertTrue(reply.contains("changed while you were being asked"), reply)
        XCTAssertEqual(store.events.count, 1)
    }

    func testAYesGivenTooLateChangesNothing() async throws {
        add("Review", date(8, 15)) { $0.hasGuests = true }
        let clock = self.clock!
        var given: TimeInterval?
        tool.confirm = { question in
            given = question.answerWithin
            clock.now += CalendarTool.answerWithin
            return .approved
        }
        let reply = try await run(["action": "delete", "search": "review"])
        XCTAssertTrue(reply.contains("didn't answer in time"), reply)
        XCTAssertEqual(store.writes, 0)
        XCTAssertEqual(given, CalendarTool.answerWithin)
        XCTAssertLessThan(CalendarTool.answerWithin, tool.executionSemantics.timeout.resolved(default: 30))
    }

    func testEachQuestionSaysWhatItsAlwaysCovers() async throws {
        add("Review", date(8, 15)) { $0.hasGuests = true }
        addStandup()
        answer = .declined
        _ = try await run(["action": "move", "search": "review", "date": "2027-01-11"])
        _ = try await run(["action": "delete", "search": "review"])
        _ = try await run(["action": "delete", "search": "standup", "scope": "future"])
        XCTAssertEqual(kinds, [.changeWithGuests, .deleteWithGuests, .deleteLater])
        let options = CalendarQuestion.Kind.allCases.map(StandingApprovalPolicy.calendar)
        XCTAssertEqual(Set(options.map(\.key)).count, options.count)
        XCTAssertEqual(Set(options.map(\.title)).count, options.count)
    }

    // MARK: - Clashes

    func testAClashNamesOneAndCountsTheRest() async throws {
        add("Lunch", date(8, 12, 30))
        add("Call", date(8, 12, 45))
        add("Dentist", date(9, 12))
        let moved = try await run(["action": "move", "search": "dentist", "date": "2027-01-08"])
        XCTAssertTrue(moved.hasSuffix("That overlaps with Lunch at 12:30 PM, and 1 more."), moved)
        let created = try await run(["action": "create", "title": "Walk", "date": "2027-01-08", "start_time": "13:45"])
        XCTAssertFalse(created.contains("overlaps"), "touching ends don't overlap: \(created)")
        let other = try await run(["action": "create", "title": "Read", "date": "2027-01-08", "start_time": "12:00",
                                   "duration_minutes": 45])
        XCTAssertTrue(other.hasSuffix("That overlaps with Dentist at 12:00 PM, and 1 more."), other)
    }

    // MARK: - Undo

    func testUndoingACreatedEventTakesItOff() async throws {
        _ = try await run(["action": "create", "title": "Walk", "date": "tomorrow", "start_time": "7am"])
        XCTAssertEqual(store.events.map(\.startDate), [date(7, 7)])
        XCTAssertEqual(store.events[0].alarms, [.offset(-900)])
        let reply = try await run(["action": "undo"])
        XCTAssertEqual(store.events, [])
        XCTAssertTrue(reply.hasPrefix("Undone."), reply)
        let again = try await run(["action": "undo"])
        XCTAssertTrue(again.hasPrefix("Nothing was changed. There is no calendar change"), again)
    }

    func testUndoingAnUpdatePutsEverythingBack() async throws {
        let before = add("Dentist", date(8, 15)) { $0.location = "Old street"; $0.notes = "bring card" }
        _ = try await run(["action": "update", "search": "dentist", "title": "Dr Kim", "location": "", "duration_minutes": 20])
        _ = try await run(["action": "undo"])
        XCTAssertEqual(store.events, [before])
    }

    func testUndoingADeleteBringsTheWholeEventBack() async throws {
        add("Dentist", date(8, 15)) {
            $0.location = "12 High St"
            $0.notes = "bring card"
            $0.url = URL(string: "https://example.com/visit")
            $0.alarms = [.offset(-3600), .at(self.date(7, 20))]
            $0.calendarID = "home"
        }
        _ = try await run(["action": "delete", "search": "dentist"])
        XCTAssertEqual(store.events, [])
        _ = try await run(["action": "undo"])
        let back = try XCTUnwrap(event("Dentist"))
        XCTAssertEqual(back.startDate, date(8, 15))
        XCTAssertEqual(back.endDate, date(8, 16))
        XCTAssertEqual(back.location, "12 High St")
        XCTAssertEqual(back.notes, "bring card")
        XCTAssertEqual(back.url?.absoluteString, "https://example.com/visit")
        XCTAssertEqual(back.alarms, [.offset(-3600), .at(date(7, 20))])
        XCTAssertEqual(back.calendarID, "home")
    }

    func testUndoingOneDeletedOccurrenceMakesASingleEvent() async throws {
        addStandup()
        let id = CalendarOccurrenceID(eventID: "standup", start: date(8, 9)).text
        let deleted = try await run(["action": "delete", "event_id": id])
        XCTAssertTrue(deleted.contains("as a single event of its own"), deleted)
        XCTAssertEqual(store.events.count, 2)
        let undo = try await run(["action": "undo"])
        XCTAssertTrue(undo.contains("a single event now"), undo)
        XCTAssertEqual(store.events.last?.isRepeating, false)
    }

    func testUndoLeavesAnEventThatHasChangedSince() async throws {
        add("Dentist", date(8, 15))
        _ = try await run(["action": "move", "search": "dentist", "date": "2027-01-11"])
        store.events[0].location = "Moved clinic"
        let reply = try await run(["action": "undo"])
        XCTAssertTrue(reply.contains("has been changed or removed since"), reply)
        XCTAssertEqual(store.events[0].startDate, date(11, 15))
    }

    func testUndoFindsAnEventTheAccountGaveAnotherIdentifier() async throws {
        add("Dentist", date(8, 15))
        _ = try await run(["action": "move", "search": "dentist", "date": "2027-01-11"])
        store.events[0].occurrence = CalendarOccurrenceID(eventID: "synced", start: store.events[0].startDate)
        _ = try await run(["action": "undo"])
        XCTAssertEqual(store.events[0].startDate, date(8, 15))
    }

    func testUndoExpiresAfterHalfAnHour() async throws {
        add("Dentist", date(8, 15))
        _ = try await run(["action": "delete", "search": "dentist"])
        clock.now += 31 * 60
        let reply = try await run(["action": "undo"])
        XCTAssertTrue(reply.contains("no calendar change from the last 30 minutes"), reply)
        XCTAssertEqual(store.events, [])
    }

    // MARK: - Honest about failing

    func testAFailedSaveNeverSaysItWorked() async throws {
        add("Dentist", date(8, 15))
        store.failsToSave = true
        for args in [["action": "move", "search": "dentist", "date": "2027-01-11"], ["action": "delete", "search": "dentist"]] {
            let reply = try await run(args)
            XCTAssertTrue(reply.hasPrefix("Nothing was changed. The calendar didn't"), reply)
            XCTAssertTrue(reply.contains("the account refused it"), reply)
        }
        let created = try await run(["action": "create", "title": "Walk"])
        XCTAssertTrue(created.hasPrefix("Couldn't create event"), created)
        let undo = try await run(["action": "undo"])
        XCTAssertTrue(undo.contains("no calendar change"), "nothing was saved, so nothing is remembered: \(undo)")
    }

    func testNoAccessIsSaidBeforeAnythingElse() async throws {
        store.access = false
        let reply = try await run(["action": "delete", "search": "dentist"])
        XCTAssertTrue(reply.hasPrefix("Calendar access denied."), reply)
    }

    // MARK: - Reading uses the same clock and place

    func testReadsUseTheInjectedDayAndZone() async throws {
        add("Breakfast", date(6, 11))
        add("Dentist", date(7, 15)) { $0.location = "12 High St" }
        let today = try await run(["action": "today"])
        XCTAssertEqual(today, "Today's schedule (1 event): 11:00 AM: Breakfast.")
        let tomorrow = try await run(["action": "tomorrow"])
        XCTAssertEqual(tomorrow, "Tomorrow's schedule (1 event): 3:00 PM: Dentist at 12 High St.")
        let next = try await run(["action": "next"])
        XCTAssertEqual(next, "Next up: Breakfast at 11:00 AM (in 1h).")
        let upcoming = try await run(["action": "upcoming"])
        XCTAssertEqual(upcoming, "Upcoming (2 events): Today 11:00 AM: Breakfast. Tomorrow 3:00 PM: Dentist.")
    }
}
