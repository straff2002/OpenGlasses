import XCTest
@testable import OpenGlasses

// Plan PS P2 — shifts set, changed and asked about by voice, and the screen that shows them. It is
// 9:00 on Friday 1 January 2027 in Auckland unless a test says otherwise.

@MainActor
final class ShiftsToolTests: XCTestCase {
    private static let zone = TimeZone(identifier: "Pacific/Auckland")!
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shifts-tool-\(UUID().uuidString)")
    private lazy var store = ShiftStore(directory: folder)
    private var now = ShiftsToolTests.at("2027-01-01", 9)
    private var asked: [ShiftsTool.Question] = []
    private var answer = ConfirmationOutcome.approved
    private var whileAsked: () -> Void = {}
    private var morningOn = true, myDayOn = true

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private static func date(_ text: String) -> ShiftDate { ShiftDate(text)! }
    private static func at(_ day: String, _ hour: Int, _ minute: Int = 0) -> Date {
        date(day).at(minute: hour * 60 + minute, in: zone)
    }

    private var tool: ShiftsTool {
        var tool = ShiftsTool()
        tool.store = store
        tool.now = { self.now }
        tool.calendar = { Self.calendar }
        tool.settings = { MyDayDeliverySettings(
            myDayEnabled: self.myDayOn, morningEnabled: self.morningOn, morningMinutes: 8 * 60, eveningEnabled: false,
            eveningMinutes: 19 * 60, scheduledSpeechEnabled: true, quietHoursEnabled: true,
            quietStartMinutes: 22 * 60, quietEndMinutes: 7 * 60) }
        tool.confirm = { question in
            self.asked.append(question)
            self.whileAsked()
            return self.answer
        }
        return tool
    }

    /// The reply, with the narrow space some clocks put before AM and PM as a plain one.
    private func run(_ args: [String: Any]) async throws -> String { Self.plain(try await tool.execute(args: args)) }
    private static func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }

    private var plan: ShiftPlan? {
        if case .plan(let plan) = store.reading { return plan }
        return nil
    }

    private let nights = ShiftTimes(name: "nights", startMinute: 19 * 60, endMinute: 7 * 60)
    private let days = ShiftTimes(name: "days", startMinute: 7 * 60, endMinute: 19 * 60)
    private let rotating: [String: Any] = ["action": "set", "starts_on": "2027-01-04",
                                           "cycle": "4 nights 19:00-07:00, 4 off, 4 days 07:00-19:00, 4 off"]

    private func setRotating() async throws {
        _ = try await run(rotating)
        XCTAssertNotNil(plan)
        asked = []
    }

    // MARK: Setting

    func testAPatternIsReadBackAndSavedOnYes() async throws {
        whileAsked = { XCTAssertNil(self.plan, "nothing is saved before the yes") }
        let reply = try await run(rotating)
        XCTAssertEqual(asked.map { Self.plain($0.text) }, [
            "From Monday, January 4: nights, 7:00 PM to 7:00 AM, for 4 days; 4 days off; "
                + "days, 7:00 AM to 7:00 PM, for 4 days; 4 days off. Then it repeats. Is that right?",
        ])
        XCTAssertEqual(asked[0].spoken, asked[0].text)
        XCTAssertFalse(asked[0].losesShifts)
        let off = Array(repeating: ShiftDay.off, count: 4)
        XCTAssertEqual(plan?.pattern, ShiftPattern(
            days: Array(repeating: .shift(nights), count: 4) + off + Array(repeating: .shift(days), count: 4) + off,
            anchor: Self.date("2027-01-04")))
        XCTAssertEqual(reply, "Saved. Next shift: Monday, January 4: nights, 7:00 PM to 7:00 AM. "
            + "Next off: Friday, January 8, 4 days, back on Tuesday, January 12. The shift before ends at 7:00 AM that day. "
            + "The briefing for that shift comes on Monday, January 4 at 5:30 PM.")
    }

    func testAWorkingWeekIsReadBackAsOne() async throws {
        _ = try await run(["action": "set", "week": "monday to wednesday 7:00-15:00; thursday and friday 14:00-22:00"])
        XCTAssertEqual(asked.map { Self.plain($0.text) }, [
            "Every week from Friday, January 1: Monday to Wednesday, 7:00 AM to 3:00 PM; "
                + "Thursday and Friday, 2:00 PM to 10:00 PM. Is that right?",
        ])
        XCTAssertEqual(plan?.day(on: Self.date("2027-01-01"))?.times?.startMinute, 14 * 60, "a Friday")
        XCTAssertEqual(plan?.day(on: Self.date("2027-01-02")), .off)
        XCTAssertEqual(plan?.day(on: Self.date("2027-01-06"))?.times?.startMinute, 7 * 60, "a Wednesday")
    }

    func testAnythingButYesSavesNothing() async throws {
        for (outcome, words) in [(ConfirmationOutcome.declined, "said no"), (.busy, "Nothing was done")] {
            answer = outcome
            let reply = try await run(rotating)
            XCTAssertTrue(reply.contains(words), reply)
            XCTAssertNil(plan)
        }
        answer = .declined
        whileAsked = { self.now += ShiftsTool.answerWithin }
        let late = try await run(rotating)
        XCTAssertTrue(late.contains("didn't answer in time"), late)

        var mute = tool
        mute.confirm = nil
        let unasked = try await mute.execute(args: rotating)
        XCTAssertTrue(unasked.contains("needs the user's confirmation"), unasked)
        XCTAssertNil(plan)
    }

    func testReplacingSaysSoKeepsTheSettingsAndDropsTheChangedDays() async throws {
        try await setRotating()
        var kept = try XCTUnwrap(plan)
        kept.briefingLeadMinutes = 45
        kept.quietHoursFollowShifts = false
        kept.change(Self.date("2027-01-05"), to: .off)
        XCTAssertTrue(store.save(kept, now: now, zone: Self.zone))
        _ = try await run(["action": "set", "week": "monday to friday 9am to 5pm"])
        XCTAssertTrue(asked[0].text.contains("This replaces the shifts you have now."), asked[0].text)
        XCTAssertTrue(asked[0].losesShifts)
        XCTAssertEqual(plan?.briefingLeadMinutes, 45)
        XCTAssertEqual(plan?.quietHoursFollowShifts, false)
        XCTAssertEqual(plan?.changes, [])
    }

    func testTheSamePatternAgainAsksNothing() async throws {
        try await setRotating()
        let reply = try await run(rotating)
        XCTAssertTrue(reply.hasPrefix("Those are already the user's shifts."), reply)
        XCTAssertTrue(asked.isEmpty)
    }

    func testShiftsChangedOnTheScreenWhileAskingAreKept() async throws {
        try await setRotating()
        whileAsked = {
            var changed = self.plan!
            changed.change(Self.date("2027-01-05"), to: .off)
            XCTAssertTrue(self.store.save(changed, now: self.now, zone: Self.zone))
        }
        let reply = try await run(["action": "clear"])
        XCTAssertTrue(reply.contains("changed while the user was being asked"), reply)
        XCTAssertEqual(plan?.changes.count, 1)
    }

    func testWhatCannotBeReadIsAskedAboutAndNeverGuessed() async throws {
        let cases: [(String, [String: Any], String)] = [
            ("nothing", [:], "How do the shifts run"),
            ("no start", ["cycle": "4 nights 19:00-07:00, 4 off"], "Which date"),
            ("no count", ["cycle": "nights 19:00-07:00, 4 off", "starts_on": "2027-01-04"], "how many days"),
            ("a time first", ["cycle": "7 pm to 7 am, 4 off", "starts_on": "2027-01-04"], "how many days"),
            ("bare hours", ["cycle": "4 nights 7-7, 4 off", "starts_on": "2027-01-04"], "as times"),
            ("no times", ["cycle": "4 nights, 4 off", "starts_on": "2027-01-04"], "Give its times"),
            ("only days off", ["cycle": "4 off", "starts_on": "2027-01-04"], "only days off"),
            ("too long", ["cycle": "50 days 9:00-17:00, 7 off", "starts_on": "2027-01-04"], "57 days"),
            ("a wrong year", ["cycle": "4 days 9:00-17:00, 4 off", "starts_on": "2025-01-04"], "more than a year"),
            ("unreadable date", ["cycle": "4 days 9:00-17:00, 4 off", "starts_on": "soonish"], "as a day"),
            ("both", ["cycle": "4 off", "week": "monday 9:00-17:00", "starts_on": "2027-01-04"], "not both"),
            ("a day twice", ["week": "monday to friday 9:00-17:00; friday 14:00-22:00"], "given twice"),
            ("no weekdays", ["week": "9:00-17:00"], "couldn't read the days"),
            ("left over", ["week": "monday 9:00-17:00; saturday mornings"], "saturday mornings"),
        ]
        for (name, args, words) in cases {
            let reply = try await run(args.merging(["action": "set"]) { $1 })
            XCTAssertTrue(reply.hasPrefix("Nothing was changed. "), "\(name): \(reply)")
            XCTAssertTrue(reply.contains(words), "\(name): \(reply)")
        }
        XCTAssertTrue(asked.isEmpty)
        XCTAssertNil(plan)
    }

    func testTheWaysAPatternIsWritten() async throws {
        let same = ["4 nights 19:00-07:00, 4 off", "4 nights 7pm-7am; 4 days off", "4 x nights from 7 p.m. to 7 a.m. then 4 rest",
                    "4 nights (19.00 – 07.00) and then 4 off"]
        for cycle in same {
            store.deleteAll()
            let reply = try await run(["action": "set", "cycle": cycle, "starts_on": "monday"])
            XCTAssertEqual(plan?.pattern, ShiftPattern(days: Array(repeating: .shift(nights), count: 4)
                + Array(repeating: .off, count: 4), anchor: Self.date("2027-01-04")), "\(cycle): \(reply)")
        }
        store.deleteAll()
        _ = try await run(["action": "set", "cycle": "2 PM 14:00-22:00, 1 off", "starts_on": "today"])
        XCTAssertEqual(plan?.pattern.days.first?.times, ShiftTimes(name: "PM", startMinute: 14 * 60, endMinute: 22 * 60))
        XCTAssertEqual(plan?.pattern.days.count, 3)
    }

    func testALongRosterIsReadOnThePhoneNotAloud() async throws {
        let cycle = (1...5).map { "1 early 0\($0):00-12:00, 1 off" }.joined(separator: ", ")
        _ = try await run(["action": "set", "cycle": cycle, "starts_on": "2027-01-04"])
        XCTAssertEqual(asked.first?.spoken, "Your shifts repeat every 10 days from Monday, January 4. "
            + "They're on your phone to check. Are they right?")
        XCTAssertTrue(asked.first?.text.contains("early") == true)
    }

    func testTheReplySaysWhenNoBriefingWillCome() async throws {
        morningOn = false
        let off = try await run(rotating)
        XCTAssertTrue(off.contains("The morning briefing is off"), off)
        store.deleteAll()
        myDayOn = false
        let none = try await run(rotating)
        XCTAssertTrue(none.contains("My Day is off"), none)
    }

    // MARK: Days that differ

    func testASwapTradesTwoDaysAndNothingElse() async throws {
        try await setRotating()
        let before = try XCTUnwrap(plan)
        let reply = try await run(["action": "swap", "date": "2027-01-07", "with_date": "2027-01-09"])
        XCTAssertEqual(reply, "Swapped. Thursday, January 7: off (changed from the pattern). "
            + "Saturday, January 9: nights, 7:00 PM to 7:00 AM (changed from the pattern).")
        XCTAssertTrue(asked.isEmpty)
        let after = try XCTUnwrap(plan)
        for offset in 0..<32 {
            let date = Self.date("2027-01-04").adding(offset)
            guard !["2027-01-07", "2027-01-09"].contains(date.text) else { continue }
            XCTAssertEqual(after.day(on: date), before.day(on: date), date.text)
        }
        _ = try await run(["action": "swap", "date": "2027-01-07", "with_date": "2027-01-09"])
        XCTAssertEqual(plan, before, "swapped back, nothing differs")
    }

    func testASwapThatCannotBeMadeChangesNothing() async throws {
        try await setRotating()
        let before = plan
        for (args, words) in [
            (["date": "2027-01-04", "with_date": "2027-01-05"], "Both days are the same"),
            (["date": "2027-01-04", "with_date": "2027-01-04"], "Which day is the other"),
            (["date": "2027-01-04"], "Swapped for which day"),
            (["date": "2027-01-02", "with_date": "2027-01-04"], "only start on Monday, January 4"),
            (["date": "2026-12-20", "with_date": "2027-01-04"], "has passed"),
        ] as [([String: Any], String)] {
            let reply = try await run(args.merging(["action": "swap"]) { $1 })
            XCTAssertTrue(reply.hasPrefix("Nothing was changed. ") && reply.contains(words), reply)
        }
        XCTAssertEqual(plan, before)
    }

    func testLeaveOtherTimesANamedShiftAndBackToUsual() async throws {
        try await setRotating()
        let leave = try await run(["action": "change", "date": "2027-01-05", "until_date": "2027-01-06", "shift": "off"])
        XCTAssertEqual(leave, "Changed. Tuesday, January 5: off (changed from the pattern). "
            + "Wednesday, January 6: off (changed from the pattern).")
        _ = try await run(["action": "change", "date": "2027-01-08", "shift": "9:00-13:00"])
        XCTAssertEqual(plan?.day(on: Self.date("2027-01-08")), .shift(ShiftTimes(startMinute: 9 * 60, endMinute: 13 * 60)))
        _ = try await run(["action": "change", "date": "2027-01-09", "shift": "Day shift"])
        XCTAssertEqual(plan?.day(on: Self.date("2027-01-09")), .shift(days))
        _ = try await run(["action": "change", "date": "2027-01-05", "until_date": "2027-01-09", "shift": "usual"])
        XCTAssertEqual(plan?.changes, [])
        let again = try await run(["action": "change", "date": "2027-01-05", "shift": "usual"])
        XCTAssertTrue(again.hasPrefix("Nothing needed changing."), again)
        for args in [["date": "2027-01-05"], ["date": "2027-01-05", "shift": "late"], ["shift": "off"],
                     ["date": "2027-01-09", "until_date": "2027-01-05", "shift": "off"],
                     ["date": "2027-01-05", "until_date": "2027-06-05", "shift": "off"]] {
            let reply = try await run(args.merging(["action": "change"]) { $1 })
            XCTAssertTrue(reply.hasPrefix("Nothing was changed. "), "\(args): \(reply)")
        }
        XCTAssertEqual(plan?.changes, [])
    }

    // MARK: Answers

    func testWhenAmINextOff() async throws {
        try await setRotating()
        now = Self.at("2027-01-06", 2)
        let working = try await run(["action": "next"])
        XCTAssertEqual(working, "On shift now, until 7:00 AM. Next shift: Wednesday, January 6: nights, 7:00 PM to 7:00 AM. "
            + "Next off: Friday, January 8, 4 days, back on Tuesday, January 12. The shift before ends at 7:00 AM that day.")
        now = Self.at("2027-01-08", 10)
        let off = try await run([:])
        XCTAssertEqual(off, "Off today, Friday, January 8. Next shift: Tuesday, January 12: days, 7:00 AM to 7:00 PM. "
            + "Next off: Saturday, January 16, 4 days, back on Wednesday, January 20.")
    }

    func testWhatAmIOnThatDay() async throws {
        try await setRotating()
        let friday = try await run(["action": "on_date", "date": "friday"])
        XCTAssertEqual(friday, "Friday, January 8: off.")
        let early = try await run(["action": "on_date", "date": "2027-01-02"])
        XCTAssertEqual(early, "Saturday, January 2: nothing set.")
        let long = try await run(["action": "on_date", "date": "2027-01-04", "until_date": "2027-02-04"])
        XCTAssertTrue(long.hasSuffix("That is the first 14 days; ask for the rest separately."), long)
        let unread = try await run(["action": "on_date", "date": "soonish"])
        XCTAssertFalse(unread.contains("Nothing was changed"), unread)
    }

    // MARK: No pattern, a locked phone and a damaged file

    func testWithoutAPatternEveryOtherActionSaysSo() async throws {
        for action in ["change", "swap", "clear", "next", "on_date"] {
            let reply = try await run(["action": action, "date": "today"])
            XCTAssertEqual(reply, ShiftsTool.none, action)
        }
    }

    func testClearingAsksAndRemoves() async throws {
        try await setRotating()
        let reply = try await run(["action": "clear"])
        XCTAssertEqual(asked.map(\.losesShifts), [true])
        XCTAssertTrue(reply.hasPrefix("Removed."), reply)
        XCTAssertEqual(store.reading, .none)
    }

    func testADamagedFileIsNotReplaced() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("shifts.json")
        try Data("not json".utf8).write(to: file)
        let reply = try await run(rotating)
        XCTAssertEqual(reply, ShiftsTool.damaged)
        XCTAssertTrue(asked.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data("not json".utf8))
        let screen = ShiftsScreenModel(store: store)
        XCTAssertTrue(screen.isDamaged)
        screen.removeAll()
        XCTAssertFalse(screen.isDamaged)
        _ = try await run(rotating)
        XCTAssertNotNil(plan)
    }

    // MARK: The screen

    private func screen() -> ShiftsScreenModel {
        ShiftsScreenModel(store: store, now: { self.now }, calendar: { Self.calendar })
    }

    func testTheScreenListsTwoWeeksAndMarksAChangedDay() async throws {
        try await setRotating()
        let screen = screen()
        XCTAssertEqual(screen.rows.count, 14)
        XCTAssertEqual(screen.rows.prefix(4).map(\.title), ["Today", "Tomorrow", "Sun, Jan 3", "Mon, Jan 4"])
        XCTAssertEqual(screen.rows.prefix(4).map { Self.plain($0.detail) },
                       ["Not started", "Not started", "Not started", "nights, 7:00 PM to 7:00 AM"])
        let monday = Self.date("2027-01-04")
        XCTAssertTrue(screen.set(monday, to: .off))
        XCTAssertEqual(screen.rows.filter(\.isChanged).map(\.date), [monday])
        XCTAssertEqual(plan?.day(on: monday), .off)
        XCTAssertTrue(screen.restore(monday))
        XCTAssertEqual(plan?.changes, [])
    }

    /// The screen was drawn before a voice command changed another day: both are kept.
    func testAnEditOnTheScreenKeepsWhatWasSaidMeanwhile() async throws {
        try await setRotating()
        let screen = screen()
        _ = try await run(["action": "change", "date": "2027-01-05", "shift": "off"])
        XCTAssertTrue(screen.set(Self.date("2027-01-06"), to: .off))
        screen.setLead(60)
        screen.setQuietHoursFollow(false)
        XCTAssertEqual(plan?.changes.map(\.date.text).sorted(), ["2027-01-05", "2027-01-06"])
        XCTAssertEqual(plan?.briefingLeadMinutes, 60)
        XCTAssertEqual(plan?.quietHoursFollowShifts, false)
    }

    func testAnEditAfterThePatternWasRemovedIsNotSaved() async throws {
        try await setRotating()
        let screen = screen()
        store.deleteAll()
        XCTAssertFalse(screen.set(Self.date("2027-01-06"), to: .off))
        XCTAssertNil(screen.plan)
        XCTAssertEqual(store.reading, .none)
    }

    func testADaysChoiceIsOffAShiftOfThePatternOrOtherTimes() async throws {
        try await setRotating()
        let other = ShiftDay.shift(ShiftTimes(startMinute: 9 * 60, endMinute: 13 * 60))
        XCTAssertEqual(ShiftDayChoice(.off, in: plan), .off)
        XCTAssertEqual(ShiftDayChoice(.shift(days), in: plan), .pattern(1))
        XCTAssertEqual(ShiftDayChoice(other, in: plan), .other)
        XCTAssertEqual(ShiftDayChoice.pattern(1).day(in: plan, start: 0, end: 0), .shift(days))
        XCTAssertEqual(ShiftDayChoice.other.day(in: plan, start: 9 * 60, end: 13 * 60), other)
    }

    func testTheLeadChoicesKeepOneSetAnotherWay() {
        XCTAssertEqual(ShiftsScreenModel.leads(including: 90), [30, 45, 60, 90, 120, 180])
        XCTAssertEqual(ShiftsScreenModel.leads(including: 75), [30, 45, 60, 75, 90, 120, 180])
    }
}
