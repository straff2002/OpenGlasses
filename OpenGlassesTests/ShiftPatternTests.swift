import XCTest
@testable import OpenGlasses

// Plan PS P1 — the shift pattern, and the waking day it gives My Day. All dates are Auckland's, whose
// clocks go back on 4 April 2027 and forward on 26 September 2027.

private enum P1 {
    static let zone = TimeZone(identifier: "Pacific/Auckland")!
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    static let off = ShiftDay.off
    static let day = ShiftDay.shift(ShiftTimes(name: "days", startMinute: 7 * 60, endMinute: 19 * 60))
    static let night = ShiftDay.shift(ShiftTimes(name: "nights", startMinute: 19 * 60, endMinute: 7 * 60))

    /// Two days, two nights, four off, from Monday 4 January 2027.
    static func fourOnFourOff(anchor: String = "2027-01-04") -> ShiftPlan {
        ShiftPlan(pattern: ShiftPattern(days: [day, day, night, night, off, off, off, off], anchor: date(anchor)))
    }

    static func date(_ text: String) -> ShiftDate { ShiftDate(text)! }

    /// "2027-01-04 05:30", as the clock on the wall in Auckland reads.
    static func at(_ text: String) -> Date {
        let parts = text.split(separator: " ")
        let time = parts[1].split(separator: ":").map { Int($0)! }
        return calendar.date(bySettingHour: time[0], minute: time[1], second: 0,
                             of: date(String(parts[0])).at(minute: 12 * 60, in: zone))!
    }

    static func clock(_ date: Date?) -> String? {
        guard let date else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d-%02d-%02d %02d:%02d", parts.year!, parts.month!, parts.day!, parts.hour!, parts.minute!)
    }

    static func settings(_ plan: ShiftPlan? = fourOnFourOff(), morning: Bool = true, morningMinutes: Int = 8 * 60,
                         evening: Bool = false, checkIn: Bool = true, checkInMinutes: Int? = 21 * 60,
                         quiet: Bool = true, fieldAssist: Bool = false) -> MyDayDeliverySettings {
        MyDayDeliverySettings(myDayEnabled: true, morningEnabled: morning, morningMinutes: morningMinutes,
                              eveningEnabled: evening, eveningMinutes: 19 * 60, scheduledSpeechEnabled: true,
                              quietHoursEnabled: quiet, quietStartMinutes: 22 * 60, quietEndMinutes: 7 * 60,
                              checkInEnabled: checkIn, checkInMinutes: checkInMinutes,
                              fieldAssistOn: fieldAssist, shifts: plan)
    }

    static func days(_ plan: ShiftPlan = fourOnFourOff(), quiet: Bool = true, morningMinutes: Int = 8 * 60) -> WakingDays {
        WakingDays(plan: plan, settings: settings(plan, morningMinutes: morningMinutes, quiet: quiet), calendar: calendar)
    }

    static let context = MyDayDeliveryContext(presence: .active, power: .normal, isOnline: true, isBusy: false,
                                              sourceAccessReady: true, isProtectedDataAvailable: true)

    static func decide(_ now: String, _ settings: MyDayDeliverySettings, morning: String = "", evening: String = "",
                       checkIn: String = "") -> MyDayDeliveryDecision {
        MyDayDeliveryPolicy.decide(
            now: at(now), calendar: calendar, settings: settings,
            context: context,
            lastMorningDayKey: morning, lastEveningDayKey: evening, lastCheckInDayKey: checkIn)
    }
}

final class ShiftPatternTests: XCTestCase {

    func testAShiftDateIsReadOnlyFromARealDate() {
        XCTAssertEqual(ShiftDate("2028-02-29")?.text, "2028-02-29")
        for text in ["2027-02-29", "2027-13-01", "2027-1-4", "", "2027-01-04-01", "today"] {
            XCTAssertNil(ShiftDate(text), text)
        }
    }

    func testTheCycleRepeatsFromItsFirstDay() {
        let plan = P1.fourOnFourOff()
        let start = P1.date("2027-01-04")
        XCTAssertEqual((0..<9).map { plan.day(on: start.adding($0)) },
                       [P1.day, P1.day, P1.night, P1.night, P1.off, P1.off, P1.off, P1.off, P1.day])
        XCTAssertEqual(plan.day(on: start.adding(8 * 45 + 2)), P1.night)
        XCTAssertNil(plan.day(on: start.adding(-1)), "nothing is said about the days before it starts")
    }

    func testTheCycleHoldsAcrossBothClockChanges() {
        let plan = P1.fourOnFourOff()
        for change in ["2027-04-04", "2027-09-26"] {
            for offset in -10...10 {
                let date = P1.date(change).adding(offset)
                let expected = plan.pattern.days[date.days(since: plan.pattern.anchor) % 8]
                XCTAssertEqual(plan.day(on: ShiftDate(date.at(minute: 1, in: P1.zone), in: P1.zone)), expected)
                XCTAssertEqual(plan.day(on: ShiftDate(date.at(minute: 23 * 60 + 59, in: P1.zone), in: P1.zone)), expected)
            }
        }
    }

    func testAPlainWorkingWeekIsACycleOfSeven() {
        let plan = ShiftPlan(pattern: ShiftPattern(days: Array(repeating: P1.day, count: 5) + [P1.off, P1.off],
                                                   anchor: P1.date("2027-01-04")))
        XCTAssertEqual(plan.day(on: P1.date("2027-06-19")), P1.off, "a Saturday")
        XCTAssertEqual(plan.day(on: P1.date("2027-06-21")), P1.day, "a Monday")
    }

    func testASwapChangesOneDateAndNoOther() {
        var plan = P1.fourOnFourOff()
        plan.change(P1.date("2027-01-05"), to: P1.night)
        plan.change(P1.date("2027-01-05"), to: P1.off)
        XCTAssertEqual(plan.changes.count, 1, "a date holds one change")
        XCTAssertEqual(plan.day(on: P1.date("2027-01-05")), P1.off)
        XCTAssertEqual(plan.day(on: P1.date("2027-01-06")), P1.night)
        XCTAssertEqual(plan.day(on: P1.date("2027-01-13")), P1.day)
    }

    func testAPatternIsRefusedWhenItsLengthOrATimeIsOutOfRange() {
        let anchor = P1.date("2027-01-04")
        func valid(_ days: [ShiftDay]) -> Bool { ShiftPlan(pattern: ShiftPattern(days: days, anchor: anchor)).isValid }
        XCTAssertFalse(valid([]))
        XCTAssertFalse(valid(Array(repeating: P1.day, count: 57)))
        XCTAssertTrue(valid(Array(repeating: P1.day, count: 56)))
        XCTAssertFalse(valid([.shift(ShiftTimes(startMinute: 7 * 60, endMinute: 24 * 60))]))
    }
}

final class WakingDayTests: XCTestCase {

    // MARK: The table

    func testADayOffKeepsTheUsualTimes() {
        let day = P1.days().day(P1.date("2027-01-10"))
        XCTAssertEqual(P1.clock(day.briefing), "2027-01-10 08:00")
        XCTAssertEqual(P1.clock(day.checkIn), "2027-01-10 21:00")
        XCTAssertEqual(P1.clock(day.evening), "2027-01-10 19:00")
        XCTAssertFalse(P1.days().isQuiet(at: P1.at("2027-01-10 21:59")))
        XCTAssertTrue(P1.days().isQuiet(at: P1.at("2027-01-10 22:00")))
        XCTAssertFalse(P1.days().isQuiet(at: P1.at("2027-01-11 07:00")))
    }

    func testADayShiftIsBriefedNinetyMinutesBeforeAndCheckedInHalfAnHourBeforeTheEnd() {
        let day = P1.days().day(P1.date("2027-01-04"))
        XCTAssertEqual(P1.clock(day.briefing), "2027-01-04 05:30")
        XCTAssertEqual(P1.clock(day.checkIn), "2027-01-04 18:30")
    }

    func testADayShiftCutsTheUsualQuietHoursShort() {
        let days = P1.days()
        XCTAssertTrue(days.isQuiet(at: P1.at("2027-01-04 05:29")))
        XCTAssertFalse(days.isQuiet(at: P1.at("2027-01-04 05:30")))
        XCTAssertFalse(days.isQuiet(at: P1.at("2027-01-04 12:00")))
        XCTAssertTrue(days.isQuiet(at: P1.at("2027-01-04 23:00")))
    }

    func testANightShiftIsBriefedInTheAfternoonAndCheckedInTheNextMorning() {
        let day = P1.days().day(P1.date("2027-01-06"))
        XCTAssertEqual(P1.clock(day.briefing), "2027-01-06 17:30")
        XCTAssertEqual(P1.clock(day.checkIn), "2027-01-07 06:30")
        XCTAssertNil(day.evening)
    }

    func testANightShiftIsQuietForEightHoursFromAnHourAfterItEnds() {
        let days = P1.days()
        for awake in ["2027-01-06 22:30", "2027-01-07 03:00", "2027-01-07 07:59", "2027-01-07 16:00"] {
            XCTAssertFalse(days.isQuiet(at: P1.at(awake)), awake)
        }
        for asleep in ["2027-01-07 08:00", "2027-01-07 12:00", "2027-01-07 15:59"] {
            XCTAssertTrue(days.isQuiet(at: P1.at(asleep)), asleep)
        }
    }

    func testTheSleepAfterTheLastNightRunsIntoTheDayOff() {
        // The last night is 7 January; the 8th is off, and its usual 08:00 briefing is in the sleep.
        let days = P1.days()
        XCTAssertTrue(days.isQuiet(at: P1.at("2027-01-08 09:00")))
        let day = days.day(P1.date("2027-01-08"))
        XCTAssertEqual(P1.clock(day.briefing), "2027-01-08 16:00")
        XCTAssertTrue(day.briefingFollowsSleep)
        XCTAssertEqual(days.span(at: P1.at("2027-01-08 16:05")).period, .morning)
        XCTAssertEqual(days.span(at: P1.at("2027-01-08 20:00")).period, .evening)
    }

    /// The notification extension is given spells in place of the rule, so they have to agree with it,
    /// across both clock changes too.
    func testTheSpellsWorkedOutAheadAreTheRulesOwnQuietHours() {
        var still = P1.fourOnFourOff()
        still.quietHoursFollowShifts = false
        for (name, plan) in [("follows", P1.fourOnFourOff()), ("stays put", still)] {
            for start in ["2027-01-04", "2027-03-29", "2027-09-20"] {
                let days = P1.days(plan), first = P1.date(start)
                let spells = days.quietSpells(from: first, days: QuietSpells.days)
                XCTAssertFalse(spells.isEmpty)
                var moment = first.at(minute: 0, in: P1.zone)
                let end = first.adding(QuietSpells.days).at(minute: 0, in: P1.zone)
                var wrong: [String] = []
                while moment < end {
                    let isQuiet = spells.contains { $0.start <= moment && moment < $0.end }
                    if isQuiet != days.isQuiet(at: moment) { wrong.append(P1.clock(moment)!) }
                    moment += 300
                }
                XCTAssertEqual(wrong, [], "\(name) from \(start)")
            }
        }
    }

    func testSpellsAreGivenOnlyWithAPatternAndQuietHoursOn() {
        let now = P1.at("2027-01-06 12:00")
        XCTAssertNil(P1.settings(nil).quietSpells(now: now, calendar: P1.calendar))
        XCTAssertNil(P1.settings(quiet: false).quietSpells(now: now, calendar: P1.calendar))
        let spells = P1.settings().quietSpells(now: now, calendar: P1.calendar)
        XCTAssertEqual(P1.clock(spells?.until), "2027-01-20 00:00")
    }

    func testQuietHoursStayOffWhenTheyAreOffAndStayPutWhenToldTo() {
        XCTAssertFalse(P1.days(quiet: false).isQuiet(at: P1.at("2027-01-07 12:00")))
        var plan = P1.fourOnFourOff()
        plan.quietHoursFollowShifts = false
        XCTAssertFalse(P1.days(plan).isQuiet(at: P1.at("2027-01-07 12:00")))
        XCTAssertTrue(P1.days(plan).isQuiet(at: P1.at("2027-01-07 03:00")))
    }

    func testShiftsAcrossTheClockChangesKeepTheirWallClockTimes() {
        // Nights every night, so one runs across each change.
        let nights = ShiftPlan(pattern: ShiftPattern(days: [P1.night], anchor: P1.date("2027-01-04")))
        for (before, after, hours) in [("2027-04-03", "2027-04-04", 13.0), ("2027-09-25", "2027-09-26", 11.0)] {
            let day = P1.days(nights).day(P1.date(before))
            XCTAssertEqual(P1.clock(day.briefing), "\(before) 17:30")
            XCTAssertEqual(P1.clock(day.checkIn), "\(after) 06:30")
            XCTAssertEqual(day.shift?.duration, hours * 3600)
        }
    }

    func testASwapMovesThatDaysTimes() {
        var plan = P1.fourOnFourOff()
        plan.change(P1.date("2027-01-04"), to: P1.off)
        XCTAssertEqual(P1.clock(P1.days(plan).day(P1.date("2027-01-04")).briefing), "2027-01-04 08:00")
        XCTAssertEqual(P1.clock(P1.days(plan).day(P1.date("2027-01-05")).briefing), "2027-01-05 05:30")
    }

    func testAShiftThatStartsJustAfterMidnightIsBriefedTheEveningBefore() {
        let early = ShiftDay.shift(ShiftTimes(startMinute: 30, endMinute: 8 * 60 + 30))
        let plan = ShiftPlan(pattern: ShiftPattern(days: [early, P1.off], anchor: P1.date("2027-01-05")))
        XCTAssertEqual(P1.clock(P1.days(plan).day(P1.date("2027-01-05")).briefing), "2027-01-04 23:00")
        XCTAssertEqual(P1.decide("2027-01-04 23:05", P1.settings(plan, checkIn: false)),
                       .deliver(slot: .morning, dayKey: "2027-01-05", speak: true, alsoDelivers: nil))
        XCTAssertEqual(P1.decide("2027-01-05 08:05", P1.settings(plan, checkIn: false), morning: "2027-01-05"), .notDue,
                       "one shift, one briefing")
    }

    // MARK: What My Day covers

    func testANightShiftIsOneDayThroughMidnight() {
        let days = P1.days()
        for moment in ["2027-01-06 17:30", "2027-01-06 23:30", "2027-01-07 00:30", "2027-01-07 06:30"] {
            let span = days.span(at: P1.at(moment))
            XCTAssertEqual(days.date(at: P1.at(moment)), P1.date("2027-01-06"), moment)
            XCTAssertEqual(P1.clock(span.end), "2027-01-07 07:00", moment)
        }
        XCTAssertEqual(days.span(at: P1.at("2027-01-06 17:30")).period, .morning)
        XCTAssertEqual(days.span(at: P1.at("2027-01-07 06:30")).period, .daytime)
        XCTAssertEqual(days.date(at: P1.at("2027-01-07 07:00")), P1.date("2027-01-07"))
    }

    func testTheCheckInsTimeLastsUntilTheWearerSleeps() {
        let days = P1.days()
        XCTAssertFalse(days.isAfterCheckIn(P1.at("2027-01-06 21:30")), "21:00 is not a night shift's check-in")
        XCTAssertFalse(days.isAfterCheckIn(P1.at("2027-01-07 06:29")))
        XCTAssertTrue(days.isAfterCheckIn(P1.at("2027-01-07 06:30")))
        XCTAssertFalse(days.isAfterCheckIn(P1.at("2027-01-07 17:30")), "tonight's shift has not started")
        XCTAssertTrue(days.isAfterCheckIn(P1.at("2027-01-10 21:00")))
        XCTAssertFalse(days.isAfterCheckIn(P1.at("2027-01-11 00:30")))
    }
}

final class ShiftDeliveryTests: XCTestCase {

    func testANightShiftHasOneBriefingAndOneCheckInUnderOneKey() {
        let settings = P1.settings()
        XCTAssertEqual(P1.decide("2027-01-06 17:30", settings),
                       .deliver(slot: .morning, dayKey: "2027-01-06", speak: true, alsoDelivers: nil))
        XCTAssertEqual(P1.decide("2027-01-06 21:05", settings, morning: "2027-01-06"), .notDue)
        XCTAssertEqual(P1.decide("2027-01-07 06:35", settings, morning: "2027-01-06"),
                       .deliver(slot: .checkIn, dayKey: "2027-01-06", speak: true, alsoDelivers: nil))
        XCTAssertEqual(P1.decide("2027-01-07 07:30", settings, morning: "2027-01-06", checkIn: "2027-01-06"), .notDue)
        XCTAssertEqual(P1.decide("2027-01-07 17:35", settings, morning: "2027-01-06", checkIn: "2027-01-06"),
                       .deliver(slot: .morning, dayKey: "2027-01-07", speak: true, alsoDelivers: nil))
    }

    func testTheUsualBriefingTimeIsNotUsedOnAShiftDay() {
        XCTAssertEqual(P1.decide("2027-01-06 08:05", P1.settings()), .notDue)
        XCTAssertEqual(P1.decide("2027-01-04 05:35", P1.settings()),
                       .deliver(slot: .morning, dayKey: "2027-01-04", speak: true, alsoDelivers: nil))
        XCTAssertEqual(P1.decide("2027-01-04 08:05", P1.settings(), morning: "2027-01-04"), .notDue)
    }

    func testTheCheckInOnAFieldAssistDayFollowsTheShiftToo() {
        let settings = P1.settings(checkInMinutes: nil, fieldAssist: true)
        XCTAssertEqual(P1.decide("2027-01-04 17:05", settings, morning: "2027-01-04"), .notDue)
        XCTAssertEqual(P1.decide("2027-01-04 18:35", settings, morning: "2027-01-04"),
                       .deliver(slot: .checkIn, dayKey: "2027-01-04", speak: true, alsoDelivers: nil))
    }

    func testTheEveningBriefingJoinsACheckInThatIsClose() {
        // A day shift's check-in is at 18:30 and the evening briefing at 19:00.
        XCTAssertEqual(P1.decide("2027-01-04 18:35", P1.settings(evening: true), morning: "2027-01-04"),
                       .deliver(slot: .checkIn, dayKey: "2027-01-04", speak: true, alsoDelivers: .evening))
        XCTAssertEqual(P1.decide("2027-01-06 19:05", P1.settings(evening: true), morning: "2027-01-06"), .notDue,
                       "a night shift has no evening briefing")
    }

    func testTwoCheckInsCloseTogetherEachRunOnce() {
        // A night, then a short shift as soon as it ends: check-ins at 06:30 and 08:00.
        let short = ShiftDay.shift(ShiftTimes(startMinute: 7 * 60 + 30, endMinute: 8 * 60 + 30))
        let plan = ShiftPlan(pattern: ShiftPattern(days: [P1.night, short], anchor: P1.date("2027-01-04")))
        let settings = P1.settings(plan, morning: false)
        XCTAssertEqual(P1.decide("2027-01-05 08:05", settings, checkIn: "2027-01-04"),
                       .deliver(slot: .checkIn, dayKey: "2027-01-05", speak: true, alsoDelivers: nil))
        XCTAssertEqual(P1.decide("2027-01-05 08:06", settings, checkIn: "2027-01-05"), .notDue,
                       "the night's is not owed again once the later one has run")
    }

    func testNothingRunsUntilThePatternCanBeRead() {
        var settings = P1.settings(nil)
        settings.shiftsLocked = true
        XCTAssertEqual(P1.decide("2027-01-04 08:05", settings), .deferred(.protectedData))
    }

    /// Without a pattern a quarter-hour walk through two weeks, clock change included, decides what the
    /// times in Settings say and nothing else.
    func testWithoutAPatternEveryDecisionIsByTheUsualTimes() {
        let settings = P1.settings(nil, evening: true)
        var now = P1.at("2027-03-28 00:00")
        while now < P1.at("2027-04-11 00:00") {
            let minute = MyDayDeliveryPolicy.minuteOfDay(for: now, calendar: P1.calendar)
            let quiet = minute >= 22 * 60 || minute < 7 * 60
            XCTAssertEqual(MyDayDeliveryPolicy.isQuiet(at: now, calendar: P1.calendar, settings: settings), quiet)
            let text = P1.clock(now)!, key = String(text.prefix(10))
            let expected: MyDayDeliveryDecision
            switch minute {
            case 480...600: expected = .deliver(slot: .morning, dayKey: key, speak: true, alsoDelivers: nil)
            case 1140...1260: expected = .deliver(slot: .evening, dayKey: key, speak: true, alsoDelivers: nil)
            case 1261..<1320: expected = .deliver(slot: .checkIn, dayKey: key, speak: true, alsoDelivers: nil)
            case 1320...1380: expected = .deferred(.quietHours)
            default: expected = .notDue
            }
            XCTAssertEqual(MyDayDeliveryPolicy.decide(
                now: now, calendar: P1.calendar, settings: settings,
                context: P1.context,
                lastMorningDayKey: "", lastEveningDayKey: ""), expected, text)
            now += 15 * 60
        }
    }

    // MARK: Notifications

    private func fires(_ requests: [MyDayNotificationRequest]) -> [String] {
        requests.map { String(format: "%@ %02d-%02d %02d:%02d", $0.dayKey, $0.fireAt.month!, $0.fireAt.day!,
                              $0.fireAt.hour!, $0.fireAt.minute!) }
    }

    func testTheWeeksBriefingNotificationsEachHaveTheirOwnTime() {
        let requests = MorningBriefingNotificationPolicy.wanted(
            now: P1.at("2027-01-04 04:00"), calendar: P1.calendar, settings: P1.settings(), lastDayKey: "")
        let wait = MorningBriefingNotificationPolicy.delayMinutes
        XCTAssertEqual(fires(requests), [
            "2027-01-04 01-04 05:\(30 + wait)", "2027-01-05 01-05 05:\(30 + wait)",
            "2027-01-06 01-06 17:\(30 + wait)", "2027-01-07 01-07 17:\(30 + wait)",
            String(format: "2027-01-08 01-08 16:%02d", wait), String(format: "2027-01-09 01-09 08:%02d", wait),
            String(format: "2027-01-10 01-10 08:%02d", wait),
        ])
        XCTAssertEqual(Set(requests.map(\.identifier)).count, 7)
    }

    func testANightShiftsCheckInNotificationIsTheNextMorningUnderTheShiftsKey() {
        let wait = CheckInNotificationPolicy.delayMinutes
        let waiting = CheckInNotificationPolicy.wanted(
            now: P1.at("2027-01-07 01:00"), calendar: P1.calendar, settings: P1.settings(), lastDayKey: "2027-01-05")
        XCTAssertEqual(fires(waiting).first, "2027-01-06 01-07 06:\(30 + wait)")
        let ran = CheckInNotificationPolicy.wanted(
            now: P1.at("2027-01-07 06:31"), calendar: P1.calendar, settings: P1.settings(), lastDayKey: "2027-01-06")
        XCTAssertEqual(fires(ran).first, "2027-01-07 01-08 06:\(30 + wait)")
    }

    func testANightShiftsNotificationIsKnownToHaveGoneOff() {
        func wentOff(_ now: String) -> Bool {
            CheckInNotificationPolicy.wentOff(dayKey: "2027-01-06", now: P1.at(now), calendar: P1.calendar,
                                              settings: P1.settings(), pending: [], shown: [])
        }
        XCTAssertFalse(wentOff("2027-01-06 21:30"))
        XCTAssertTrue(wentOff("2027-01-07 06:59"))
    }

    func testTheIdentifierNamesTheSameMinuteWhenTheNotificationIsMadeAndWhenItIsTakenBack() {
        let settings = P1.settings()
        let made = CheckInNotificationPolicy.wanted(now: P1.at("2027-01-07 01:00"), calendar: P1.calendar,
                                                    settings: settings, lastDayKey: "2027-01-05")[0]
        let minutes = CheckInNotificationPolicy.identifierMinutes(dayKey: "2027-01-06", now: P1.at("2027-01-07 06:31"),
                                                                  calendar: P1.calendar, settings: settings)
        XCTAssertEqual(made.identifier, CheckInNotificationPolicy.identifier(dayKey: "2027-01-06", minutes: minutes))
    }

    // MARK: Waiting on you

    func testWaitingOnYouFollowsTheShift() {
        func shown(_ now: String, empty: Bool = false) -> Bool {
            WaitingOnYouSection.isVisible(settings: P1.settings(), isEmpty: empty, now: P1.at(now), calendar: P1.calendar)
        }
        XCTAssertFalse(shown("2027-01-06 21:30"), "at work, hours before the check-in")
        XCTAssertTrue(shown("2027-01-07 06:45"))
        XCTAssertTrue(shown("2027-01-10 18:00", empty: true), "a day off shows it all evening, as before")
    }
}

final class ShiftComposerTests: XCTestCase {

    private func event(_ title: String, _ start: String, _ end: String, allDay: Bool = false) -> MyDayCalendarEvent {
        MyDayCalendarEvent(id: title, title: title, startDate: P1.at(start), endDate: P1.at(end), isAllDay: allDay,
                           location: nil, attendees: [])
    }

    private func titles(_ events: [MyDayCalendarEvent], at now: String) -> (MyDayPeriod, [String]) {
        let composer = MyDayComposer(calendar: P1.calendar, locale: Locale(identifier: "en_NZ"))
        let inputs = MyDayInputs(events: events, reminders: [], weather: nil, sourceStates: [])
        let snapshot = composer.compose(inputs: inputs, now: P1.at(now), span: P1.days().span(at: P1.at(now)))
        return (snapshot.period, (snapshot.items + snapshot.overflowItems).map(\.title))
    }

    func testTheBriefingBeforeANightShiftIsAMorningThatCoversTheWholeNight() {
        let events = [event("Handover", "2027-01-06 19:00", "2027-01-06 19:30"),
                      event("Ward round", "2027-01-07 05:00", "2027-01-07 06:00"),
                      event("Dentist", "2027-01-07 15:00", "2027-01-07 16:00"),
                      event("Birthday", "2027-01-06 00:00", "2027-01-07 00:00", allDay: true)]
        let (period, shown) = titles(events, at: "2027-01-06 17:30")
        XCTAssertEqual(period, .morning)
        XCTAssertEqual(Set(shown), ["Handover", "Ward round", "Birthday"])
        XCTAssertEqual(titles(events, at: "2027-01-07 02:00").1, ["Ward round"])
    }

    @MainActor
    func testMyDayAsksForTheSpanEachTimeItIsRefreshed() async {
        let sources = NightSources(events: [event("Ward round", "2027-01-07 05:00", "2027-01-07 06:00")])
        let service = MyDayService(calendarSource: sources, remindersSource: sources, weatherSource: sources,
                                   sourceSelection: { .init(calendar: true, reminders: true, weather: false,
                                                            travel: false, digest: false, goals: false) },
                                   calendarProvider: { P1.calendar })
        service.shiftSpan = { now, _ in P1.days().span(at: now) }
        let snapshot = await service.refresh(now: P1.at("2027-01-06 17:30"), channel: nil)
        XCTAssertEqual(snapshot.period, .morning)
        XCTAssertEqual(snapshot.items.map(\.title), ["Ward round"])
    }
}

@MainActor
private final class NightSources: CalendarDaySource, RemindersDaySource, WeatherDaySource {
    let events: [MyDayCalendarEvent]
    init(events: [MyDayCalendarEvent]) { self.events = events }
    func loadEvents(from: Date, to: Date) async -> MyDaySourceLoad<[MyDayCalendarEvent]> {
        .init(value: events.filter { $0.startDate < to && $0.endDate > from }, state: .available(.calendar))
    }
    func loadReminders() async -> MyDaySourceLoad<[MyDayReminder]> { .init(value: [], state: .available(.reminders)) }
    func completeReminder(id: String) async throws -> String? { nil }
    func loadWeather() async -> MyDaySourceLoad<MyDayWeather?> { .init(value: nil, state: .available(.weather)) }
}

final class ShiftStoreTests: XCTestCase {

    private var directory: URL!
    private var file: URL { directory.appendingPathComponent("shifts.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shifts-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testNoFileIsNoPattern() {
        XCTAssertEqual(ShiftStore(directory: directory).reading, .none)
    }

    func testAPatternIsKeptAndReadBack() {
        var plan = P1.fourOnFourOff()
        plan.change(P1.date("2027-01-05"), to: P1.off)
        XCTAssertTrue(ShiftStore(directory: directory).save(plan, now: P1.at("2027-01-04 12:00"), zone: P1.zone))
        XCTAssertEqual(ShiftStore(directory: directory).reading, .plan(plan))
    }

    func testAChangeIsDroppedSixtyDaysAfterItsDate() {
        var plan = P1.fourOnFourOff()
        plan.change(P1.date("2027-01-05"), to: P1.off)
        XCTAssertEqual(plan.pruned(today: P1.date("2027-03-06")).changes.count, 1)
        XCTAssertEqual(plan.pruned(today: P1.date("2027-03-07")).changes.count, 0)
    }

    func testAnUnusablePatternIsNotKept() {
        let store = ShiftStore(directory: directory)
        XCTAssertFalse(store.save(ShiftPlan(pattern: ShiftPattern(days: [], anchor: P1.date("2027-01-04")))))
        XCTAssertEqual(store.reading, .none)
    }

    func testADamagedOrLaterFileIsLeftAloneUntilEverythingIsDeleted() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for text in ["{ not json", #"{"version":2,"plan":{}}"#] {
            try Data(text.utf8).write(to: file)
            let store = ShiftStore(directory: directory)
            XCTAssertEqual(store.reading, .none)
            XCTAssertFalse(store.save(P1.fourOnFourOff()))
            XCTAssertEqual(try Data(contentsOf: file), Data(text.utf8))
            store.deleteAll()
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            XCTAssertTrue(store.save(P1.fourOnFourOff()))
        }
    }

    func testALockedFileIsNotTakenForNoPattern() throws {
        XCTAssertTrue(ShiftStore(directory: directory).save(P1.fourOnFourOff()))
        var isLocked = true
        let store = ShiftStore(directory: directory) { url in
            if isLocked { throw CocoaError(.fileReadNoPermission) }
            return try Data(contentsOf: url)
        }
        XCTAssertEqual(store.reading, .locked)
        XCTAssertFalse(store.save(P1.fourOnFourOff()), "a pattern that can't be read is not written over")
        isLocked = false
        XCTAssertEqual(store.reading, .plan(P1.fourOnFourOff()))
    }

    func testTheFileIsKeptOutOfBackups() throws {
        XCTAssertTrue(ShiftStore(directory: directory).save(P1.fourOnFourOff()))
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }
}
