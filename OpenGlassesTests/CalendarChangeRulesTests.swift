import XCTest
@testable import OpenGlasses

/// Finding, moving and clashing, without a calendar.
final class CalendarChangeRulesTests: XCTestCase {

    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        cal.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        return cal
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func event(_ title: String, _ start: Date, minutes: Int = 60, id: String? = nil,
                       allDay: Bool = false) -> CalendarEventDetails {
        CalendarEventDetails(occurrence: CalendarOccurrenceID(eventID: id ?? title, start: start), title: title,
                             startDate: start, endDate: start.addingTimeInterval(TimeInterval(minutes * 60)),
                             isAllDay: allDay)
    }

    // MARK: - Occurrences

    func testAnOccurrenceIdKeepsTheEventAndItsStart() {
        let id = CalendarOccurrenceID(eventID: "A|B:7", start: date(2027, 1, 5, 9))
        XCTAssertEqual(CalendarOccurrenceID(text: id.text), id)
        XCTAssertNil(CalendarOccurrenceID(text: "A"))
        XCTAssertNil(CalendarOccurrenceID(text: "|123"))
        XCTAssertNil(CalendarOccurrenceID(text: "A|soon"))
    }

    func testTwoOccurrencesOfOneEventAreNotTheSame() {
        let first = CalendarOccurrenceID(eventID: "standup", start: date(2027, 1, 5, 9))
        let second = CalendarOccurrenceID(eventID: "standup", start: date(2027, 1, 6, 9))
        XCTAssertFalse(first.isSame(as: second))
        XCTAssertTrue(first.isSame(as: CalendarOccurrenceID(eventID: "standup", start: first.start.addingTimeInterval(0.4))))
    }

    // MARK: - Words

    private func titles(_ words: String, _ events: [String]) -> [String] {
        CalendarEventFinder.matches(words, in: events.map { event($0, date(2027, 1, 5, 9)) }).map(\.title)
    }

    func testCaseAccentsAndArticlesAreFolded() {
        XCTAssertEqual(titles("the CAFE with zoe", ["Café with Zoë", "Lunch"]), ["Café with Zoë"])
        XCTAssertEqual(titles("my dentist", ["Dentist", "Gym"]), ["Dentist"])
        XCTAssertEqual(titles("dentist appointment", ["Dentist", "Gym"]), ["Dentist"])
    }

    func testAWholeTitleWinsOverATitleThatContainsIt() {
        XCTAssertEqual(titles("lunch", ["Lunch", "Lunch with Sam"]), ["Lunch"])
        XCTAssertEqual(titles("sam lunch", ["Lunch", "Lunch with Sam"]), ["Lunch with Sam"])
    }

    func testWordsThatFitNothingMatchNothing() {
        XCTAssertEqual(titles("vet", ["Dentist", "Lunch"]), [])
        XCTAssertEqual(titles("", ["Dentist"]), [])
        XCTAssertEqual(titles("the meeting", ["Dentist"]), [])
    }

    // MARK: - Days and times

    func testDays() {
        let now = date(2026, 12, 30, 14)   // a Wednesday
        func day(_ text: String) -> Date? { CalendarWhen.day(text, now: now, calendar: calendar) }
        XCTAssertEqual(day("today"), date(2026, 12, 30))
        XCTAssertEqual(day(" Tomorrow "), date(2026, 12, 31))
        XCTAssertEqual(day("Friday"), date(2027, 1, 1))
        XCTAssertEqual(day("on thursday"), date(2026, 12, 31))
        XCTAssertEqual(day("Wednesday"), date(2027, 1, 6), "today's own weekday is next week's")
        XCTAssertEqual(day("2027-01-15"), date(2027, 1, 15))
        XCTAssertEqual(day("2027-01-15T09:30"), date(2027, 1, 15))
        XCTAssertEqual(day("Jan 15"), date(2027, 1, 15))
        XCTAssertNil(day("someday"))
        XCTAssertNil(day(""))
    }

    func testTimes() {
        func time(_ text: String) -> String? { CalendarWhen.time(text).map { "\($0.hour):\($0.minute)" } }
        XCTAssertEqual(time("15:00"), "15:0")
        XCTAssertEqual(time("3pm"), "15:0")
        XCTAssertEqual(time("3 PM"), "15:0")
        XCTAssertEqual(time("3:30pm"), "15:30")
        XCTAssertEqual(time("3:30\u{202F}p.m."), "15:30")
        XCTAssertEqual(time("12am"), "0:0")
        XCTAssertEqual(time("12:15 pm"), "12:15")
        XCTAssertEqual(time("09:05:00"), "9:5")
        XCTAssertEqual(time("noon"), "12:0")
        XCTAssertEqual(time("2027-01-15T09:30"), "9:30")
        for bad in ["3", "25:00", "13pm", "9:75", "later", "", "0pm"] { XCTAssertNil(time(bad), bad) }
    }

    // MARK: - Moving

    private func target(_ event: CalendarEventDetails, day: Date? = nil, time: (hour: Int, minute: Int)? = nil,
                        minutes: Int? = nil, now: Date? = nil) -> CalendarMove.Target {
        CalendarMove.target(for: event, day: day, time: time, minutes: minutes, now: now ?? date(2026, 9, 1),
                            calendar: calendar)
    }

    func testADayAloneKeepsTheTimeAndTheLength() {
        XCTAssertEqual(target(event("A", date(2026, 9, 10, 15, 30), minutes: 45), day: date(2026, 9, 12)),
                       .to(start: date(2026, 9, 12, 15, 30), end: date(2026, 9, 12, 16, 15)))
    }

    func testATimeAloneKeepsTheDay() {
        XCTAssertEqual(target(event("A", date(2026, 9, 10, 15), minutes: 45), time: (9, 0)),
                       .to(start: date(2026, 9, 10, 9), end: date(2026, 9, 10, 9, 45)))
    }

    /// Clocks in Auckland go forward on 27 September 2026.
    func testAMoveOverAClockChangeKeepsTheClockTimeAndTheMinutes() {
        let before = event("A", date(2026, 9, 26, 9), minutes: 90)
        XCTAssertEqual(target(before, day: date(2026, 9, 28)),
                       .to(start: date(2026, 9, 28, 9), end: date(2026, 9, 28, 10, 30)))
        XCTAssertEqual(date(2026, 9, 28, 9).timeIntervalSince(date(2026, 9, 26, 9)), 47 * 3600)
        // Across the missing hour itself, the length is still 90 minutes.
        guard case .to(let start, let end) = target(before, day: date(2026, 9, 27), time: (1, 0)) else {
            return XCTFail("moved")
        }
        XCTAssertEqual(end.timeIntervalSince(start), 90 * 60)
    }

    func testAnAllDayEventTakesOnlyADay() {
        let day = event("Leave", date(2026, 9, 26), minutes: 24 * 60, allDay: true)
        XCTAssertEqual(target(day, day: date(2026, 9, 28)),
                       .to(start: date(2026, 9, 28), end: date(2026, 9, 29)))
        XCTAssertEqual(target(day, day: date(2026, 9, 28), time: (9, 0)), .refused(.allDayTakesOnlyADate))
        XCTAssertEqual(target(day, minutes: 30), .refused(.allDayTakesOnlyADate))
        XCTAssertEqual(target(day, day: date(2026, 9, 1), now: date(2026, 9, 2)), .refused(.past))
        XCTAssertEqual(target(day, day: date(2026, 9, 2), now: date(2026, 9, 2, 15)),
                       .to(start: date(2026, 9, 2), end: date(2026, 9, 3)), "today is not the past")
    }

    func testThePastIsRefusedOnlyForANewStart() {
        let now = date(2026, 9, 10, 12)
        let morning = event("A", date(2026, 9, 10, 11), minutes: 60)
        XCTAssertEqual(target(morning, time: (10, 0), now: now), .refused(.past))
        XCTAssertEqual(target(morning, minutes: 90, now: now),
                       .to(start: date(2026, 9, 10, 11), end: date(2026, 9, 10, 12, 30)))
    }

    // MARK: - Clashes

    func testTouchingEndsDoNotOverlap() {
        let moved = event("A", date(2026, 9, 10, 12))
        let others = [event("Before", date(2026, 9, 10, 11)), event("After", date(2026, 9, 10, 13)),
                      event("Over", date(2026, 9, 10, 12, 30)), event("Day", date(2026, 9, 10), allDay: true), moved]
        XCTAssertEqual(CalendarClash.overlapping(moved, in: others).map(\.title), ["Over"])
        var free = event("Free", date(2026, 9, 10, 12, 30))
        free.takesTime = false
        XCTAssertEqual(CalendarClash.overlapping(moved, in: [free]), [])
        let day = event("Leave", date(2026, 9, 10), allDay: true)
        XCTAssertEqual(CalendarClash.overlapping(day, in: others), [])
    }

    func testUndoLastsHalfAnHour() {
        let made = date(2026, 9, 10, 12)
        let undo = CalendarUndo(change: .cannotBeUndone, madeAt: made)
        XCTAssertTrue(undo.isLive(at: made.addingTimeInterval(1800)))
        XCTAssertFalse(undo.isLive(at: made.addingTimeInterval(1801)))
        XCTAssertFalse(undo.isLive(at: made.addingTimeInterval(-60)), "a clock put back doesn't revive it")
    }
}
