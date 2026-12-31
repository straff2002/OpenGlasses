import XCTest
@testable import OpenGlasses

/// Fixed clocks for the keep-asking tests. Thursday 5 March 2026, 06:00, in Auckland unless said.
enum KeepAskingFx {
    static func calendar(_ zone: String = "Pacific/Auckland") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }

    static func at(_ day: String, _ hour: Int, _ minute: Int = 0, _ second: Int = 0,
                   calendar: Calendar = calendar()) -> Date {
        let start = KeepAskingDay.start(of: day, calendar: calendar)!
        return calendar.date(bySettingHour: hour, minute: minute, second: second, of: start)!
    }

    static let now = at("2026-03-05", 6)

    /// 7:15 to 8:15 every ten minutes on weekdays: seven asks.
    static func tablets(_ title: String = "Take your tablets", first: Int = 7 * 60 + 15, interval: Int = 10,
                        deadline: Int? = nil, days: KeepAskingDays = .weekly(weekdays: KeepAskingDays.monToFri, except: []),
                        createdAt: Date = now, outcomes: [KeepAskingOutcome] = []) -> KeepAskingReminder {
        KeepAskingReminder(title: title, firstAsk: first, interval: interval, deadline: deadline, days: days,
                           createdAt: createdAt, outcomes: outcomes)
    }
}

final class KeepAskingPlannerTests: XCTestCase {
    private typealias Fx = KeepAskingFx
    private let calendar = KeepAskingFx.calendar()

    private func clock(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour!, parts.minute!)
    }

    // MARK: A day's asks

    func testAWeekdayMorningAsksEveryTenMinutesUpToTheDeadline() {
        let asks = KeepAskingPlanner.asks(Fx.tablets(), on: Fx.now, calendar: calendar)
        XCTAssertEqual(asks.map { clock($0.at) }, ["07:15", "07:25", "07:35", "07:45", "07:55", "08:05", "08:15"])
        XCTAssertEqual(asks.map(\.isLast), [false, false, false, false, false, false, true])
        XCTAssertEqual(Set(asks.map(\.day)), ["2026-03-05"])
    }

    func testTheDeadlineDefaultsToAnHourAndNeverPassesMidnight() {
        XCTAssertEqual(Fx.tablets().deadline, 8 * 60 + 15)
        XCTAssertEqual(Fx.tablets(first: 23 * 60 + 30).deadline, 23 * 60 + 59)
    }

    func testAtMostTwelveAsksADayAndNeverCloserThanFiveMinutes() {
        let eager = Fx.tablets(interval: 5, deadline: 12 * 60)
        XCTAssertEqual(eager.askMinutes.count, 12)
        XCTAssertTrue(eager.isCutShort)
        XCTAssertFalse(Fx.tablets().isCutShort)
        XCTAssertEqual(Fx.tablets(interval: 1).interval, 5)
        XCTAssertEqual(KeepAskingPlanner.asks(eager, on: Fx.now, calendar: calendar).last?.isLast, true)
    }

    func testWeekendsAndDaysLeftOutAreNotAsked() {
        let reminder = Fx.tablets(days: .weekly(weekdays: KeepAskingDays.monToFri, except: ["2026-03-06"]))
        let days = KeepAskingPlanner.upcomingDays(reminder, now: Fx.now, calendar: calendar, days: 3).compactMap(\.first?.day)
        XCTAssertEqual(days, ["2026-03-05", "2026-03-09", "2026-03-10"])
    }

    func testAsksFromBeforeItWasSetAreNotAsks() {
        let late = Fx.at("2026-03-05", 7, 40)
        let asks = KeepAskingPlanner.asks(Fx.tablets(createdAt: late), on: late, calendar: calendar)
        XCTAssertEqual(asks.map { clock($0.at) }, ["07:45", "07:55", "08:05", "08:15"])
        XCTAssertEqual(asks.first?.index, 3, "an ask keeps its number, so its notification keeps its id")
    }

    func testATimeTheClocksSkipIsAskedOnce() {
        // 29 March 2026: London's clocks go from 01:00 to 02:00.
        let london = Fx.calendar("Europe/London")
        let set = Fx.at("2026-03-28", 12, calendar: london)
        let reminder = Fx.tablets(first: 60, interval: 10, deadline: 125,
                                  days: .once(day: "2026-03-29"), createdAt: set)
        let asks = KeepAskingPlanner.asks(reminder, on: Fx.at("2026-03-29", 12, calendar: london), calendar: london)
        XCTAssertEqual(asks.map(\.at), asks.map(\.at).sorted())
        XCTAssertEqual(Set(asks.map(\.at)).count, asks.count)
        XCTAssertFalse(asks.isEmpty)
    }

    func testTheDayAfterTheClocksChangeAsksAtTheSameTimeOfDay() {
        // 5 April 2026: Auckland's clocks go back.
        let set = Fx.at("2026-04-03", 12)
        let reminder = Fx.tablets(days: .weekly(weekdays: KeepAskingDays.everyDay, except: []), createdAt: set)
        let firsts = KeepAskingPlanner.upcomingDays(reminder, now: set, calendar: calendar, days: 3).compactMap(\.first)
        XCTAssertEqual(firsts.map(\.day), ["2026-04-04", "2026-04-05", "2026-04-06"])
        XCTAssertEqual(firsts.map { clock($0.at) }, ["07:15", "07:15", "07:15"])
    }

    // MARK: The window

    func testTheNextSevenDaysAreAssuredBeforeTheRestIsFilledSoonestFirst() {
        let plan = KeepAskingPlanner.plan([Fx.tablets()], now: Fx.now, calendar: calendar)
        XCTAssertEqual(plan.count, 24)
        XCTAssertEqual(plan, plan.sorted { $0.at < $1.at })
        let byDay = Dictionary(grouping: plan, by: \.day).mapValues(\.count)
        // Seven firsts, then six more today, six on Friday and five on Monday.
        XCTAssertEqual(byDay, ["2026-03-05": 7, "2026-03-06": 7, "2026-03-09": 6, "2026-03-10": 1,
                               "2026-03-11": 1, "2026-03-12": 1, "2026-03-13": 1])
    }

    func testNoReminderIsCrowdedOutOfItsDays() {
        let two = [Fx.tablets(), Fx.tablets("Check the oven", first: 19 * 60)]
        let plan = KeepAskingPlanner.plan(two, now: Fx.now, calendar: calendar)
        XCTAssertEqual(plan.count, 24)
        for reminder in two {
            XCTAssertEqual(Set(plan.filter { $0.reminderID == reminder.id }.map(\.day)).count, 7)
        }
    }

    func testTheBudgetIsNeverPassed() {
        let many = (0..<10).map { Fx.tablets("Thing \($0)", first: 420 + $0, days: .weekly(weekdays: KeepAskingDays.everyDay, except: [])) }
        let plan = KeepAskingPlanner.plan(many, now: Fx.now, calendar: calendar)
        XCTAssertEqual(plan.count, KeepAskingPlanner.budget)
        XCTAssertEqual(Set(plan.map(\.identifier)).count, plan.count)
        XCTAssertEqual(Set(plan.filter { $0.day == "2026-03-05" }.map(\.reminderID)).count, 10, "each asks today")
    }

    func testOnceADayFillsTheWindowWithLaterDays() {
        let single = Fx.tablets(deadline: 7 * 60 + 15)
        let plan = KeepAskingPlanner.plan([single], now: Fx.now, calendar: calendar)
        XCTAssertEqual(Set(plan.map(\.day)).count, 24)
    }

    func testAnAskWhoseMinuteHasPassedIsKeptUntilItsNotificationIsDue() {
        let once = Fx.tablets(days: .once(day: "2026-03-05"))
        let onTheMinute = Fx.at("2026-03-05", 7, 15, 5), after = Fx.at("2026-03-05", 7, 15, 25)
        XCTAssertEqual(KeepAskingPlanner.plan([once], now: onTheMinute, calendar: calendar).count, 7)
        XCTAssertEqual(KeepAskingPlanner.plan([once], now: after, calendar: calendar).count, 6)
    }

    func testASettledDayLeavesTheWindowAndTheNextDayStays() {
        for kind in [KeepAskingOutcome.Kind.done, .stopped] {
            let reminder = Fx.tablets()
            let settled = KeepAskingBook.settling(reminder.id, day: "2026-03-05", as: kind, at: Fx.now, in: [reminder])
            let plan = KeepAskingPlanner.plan(settled, now: Fx.now, calendar: calendar)
            XCTAssertFalse(plan.contains { $0.day == "2026-03-05" })
            XCTAssertEqual(plan.first?.day, "2026-03-06")
        }
    }

    // MARK: Refusing one that can't be kept

    func testOneThatFitsIsTakenAndOneThatCannotGetItsFirstDayIsNot() {
        let morning = Fx.tablets(), evening = Fx.tablets("Lock the back door", first: 21 * 60)
        XCTAssertTrue(KeepAskingPlanner.fits(morning, beside: [], now: Fx.now, calendar: calendar))
        XCTAssertTrue(KeepAskingPlanner.fits(evening, beside: [morning], now: Fx.now, calendar: calendar))
        let beside = Fx.tablets("Feed the cat", first: 7 * 60 + 20)
        XCTAssertFalse(KeepAskingPlanner.fits(beside, beside: [morning], now: Fx.now, calendar: calendar),
                       "fourteen assured days leave ten places for the twelve others that morning")
        let gentler = Fx.tablets("Feed the cat", first: 7 * 60 + 20, interval: 30)
        XCTAssertTrue(KeepAskingPlanner.fits(gentler, beside: [morning], now: Fx.now, calendar: calendar))
    }

    func testOneThatCanNeverAskDoesNotFit() {
        let past = Fx.tablets(days: .once(day: "2026-03-04"))
        XCTAssertFalse(KeepAskingPlanner.fits(past, beside: [], now: Fx.now, calendar: calendar))
    }

    // MARK: How a day ends

    func testAMissedDayIsRecordedOnceAfterTheReplyWindow() {
        let reminder = Fx.tablets()
        let before = KeepAskingBook.closing([reminder], now: Fx.at("2026-03-05", 8, 24), calendar: calendar)
        XCTAssertEqual(before[0].outcomes, [])
        let after = KeepAskingBook.closing(before, now: Fx.at("2026-03-05", 8, 26), calendar: calendar)
        XCTAssertEqual(after[0].outcomes, [KeepAskingOutcome(day: "2026-03-05", kind: .missed, at: Fx.at("2026-03-05", 8, 25))])
        XCTAssertEqual(KeepAskingBook.closing(after, now: Fx.at("2026-03-05", 20), calendar: calendar), after)
    }

    func testDaysWithTheAppClosedAreEachRecorded() {
        let after = KeepAskingBook.closing([Fx.tablets()], now: Fx.at("2026-03-10", 6), calendar: calendar)
        XCTAssertEqual(after[0].outcomes.map(\.day), ["2026-03-05", "2026-03-06", "2026-03-09"])
    }

    func testDoneIsNeverUndoneAndCanStillAnswerAMissedDay() {
        let reminder = Fx.tablets()
        func settle(_ kinds: [KeepAskingOutcome.Kind]) -> KeepAskingOutcome.Kind? {
            kinds.reduce([reminder]) { KeepAskingBook.settling(reminder.id, day: "2026-03-05", as: $1, at: Fx.now, in: $0) }[0]
                .outcome(on: "2026-03-05")
        }
        XCTAssertEqual(settle([.done, .stopped]), .done)
        XCTAssertEqual(settle([.done, .missed]), .done)
        XCTAssertEqual(settle([.stopped, .missed]), .stopped)
        XCTAssertEqual(settle([.missed, .done]), .done)
        XCTAssertEqual(settle([.stopped, .done]), .done)
    }

    func testAOneOffLeavesTheListTwoDaysAfterItsDay() {
        let once = Fx.tablets(days: .once(day: "2026-03-05"))
        XCTAssertEqual(KeepAskingBook.closing([once], now: Fx.at("2026-03-06", 20), calendar: calendar).count, 1)
        XCTAssertEqual(KeepAskingBook.closing([once], now: Fx.at("2026-03-07", 6), calendar: calendar).count, 0)
    }

    func testAskingLastsFromTheFirstAskToTheEndOfTheReplyWindow() {
        let reminder = Fx.tablets()
        func asking(_ hour: Int, _ minute: Int) -> Bool {
            KeepAskingPlanner.isAsking(reminder, now: Fx.at("2026-03-05", hour, minute), calendar: calendar)
        }
        XCTAssertFalse(asking(7, 14))
        XCTAssertTrue(asking(7, 15))
        XCTAssertTrue(asking(8, 24))
        XCTAssertFalse(asking(8, 25))
    }

    // MARK: Ids and days

    func testIdentifiersCarryIdsOnlyAndComeBack() {
        let reminder = Fx.tablets()
        let ask = KeepAskingPlanner.asks(reminder, on: Fx.now, calendar: calendar)[2]
        XCTAssertFalse(ask.identifier.lowercased().contains("tablets"))
        XCTAssertEqual(KeepAskingIdentity.parse(identifier: ask.identifier)?.id, reminder.id)
        XCTAssertEqual(KeepAskingIdentity.parse(identifier: ask.identifier)?.day, "2026-03-05")
        XCTAssertTrue(KeepAskingIdentity.identifiers(reminder.id, day: "2026-03-05").contains(ask.identifier))
        for bad in [nil, "", "x.2026-03-05", "\(reminder.id)", "\(reminder.id).today", "\(reminder.id).2026-03-05.1"] {
            XCTAssertNil(KeepAskingIdentity.parse(subject: bad))
        }
        XCTAssertNil(KeepAskingIdentity.parse(identifier: "keepasking."))
        XCTAssertNil(KeepAskingIdentity.parse(identifier: "checkin.2026-03-05"))
    }

    func testDayKeysAreGregorianAndRefuseDaysThatDoNotExist() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        XCTAssertEqual(KeepAskingDay.key(for: Fx.now, calendar: buddhist), "2026-03-05")
        XCTAssertEqual(KeepAskingDay.start(of: "2026-03-05", calendar: buddhist), Fx.at("2026-03-05", 0))
        for bad in ["2026-02-30", "2026-3-5", "today", "", "2026-03-05T07"] {
            XCTAssertNil(KeepAskingDay.start(of: bad, calendar: calendar), bad)
        }
    }

    func testTitlesAreOneLineWithoutAClosingStop() {
        XCTAssertEqual(Fx.tablets("  Take your\ntablets. ").title, "Take your tablets")
        XCTAssertEqual(Fx.tablets(String(repeating: "a", count: 300)).title.count, KeepAskingReminder.titleLength)
        XCTAssertTrue(Fx.tablets("TAKE YOUR TABLETS!").hasSameSchedule(as: Fx.tablets()))
    }
}

final class KeepAskingReplyTests: XCTestCase {
    private typealias Fx = KeepAskingFx
    private let calendar = KeepAskingFx.calendar()

    private func decide(_ text: String, _ list: [KeepAskingReminder], at now: Date, jobOpen: Bool = false,
                        questionOpen: Bool = false) -> KeepAskingReply.Decision {
        KeepAskingReply.decide(text, reminders: list, now: now, calendar: calendar, jobOpen: jobOpen, questionOpen: questionOpen)
    }

    func testWholeUtterancesOnly() {
        for text in ["Done", "done.", "I've done it", "I\u{2019}ve done it!", "I've sent it", "Yes, done", "Okay, I have done it", "All done, thanks"] {
            XCTAssertEqual(KeepAskingReply.parse(text), .done, text)
        }
        for text in ["Stop asking", "Not today", "Skip it today", "stop asking me please"] {
            XCTAssertEqual(KeepAskingReply.parse(text), .stop, text)
        }
        for text in ["", "yes", "not done", "I'm done talking about it", "is the washing done", "stop", "stop the music",
                     "I haven't done it", "not today's weather", "done with that, what's the time"] {
            XCTAssertNil(KeepAskingReply.parse(text), text)
        }
    }

    func testOnlyInTheTenMinutesAfterAnAsk() {
        let reminder = Fx.tablets(deadline: 7 * 60 + 15)
        let settle = KeepAskingReply.Decision.settle(id: reminder.id, day: "2026-03-05", as: .done)
        XCTAssertEqual(decide("done", [reminder], at: Fx.at("2026-03-05", 7, 14)), .none)
        XCTAssertEqual(decide("done", [reminder], at: Fx.at("2026-03-05", 7, 15, 1)), settle)
        XCTAssertEqual(decide("done", [reminder], at: Fx.at("2026-03-05", 7, 25)), settle)
        XCTAssertEqual(decide("done", [reminder], at: Fx.at("2026-03-05", 7, 25, 1)), .none)
        XCTAssertEqual(decide("done", [], at: Fx.at("2026-03-05", 7, 16)), .none)
    }

    func testAnOpenJobAndAnOpenQuestionKeepTheirOwnDone() {
        let now = Fx.at("2026-03-05", 7, 16)
        XCTAssertEqual(decide("done", [Fx.tablets()], at: now, jobOpen: true), .none)
        XCTAssertEqual(decide("done", [Fx.tablets()], at: now, questionOpen: true), .none)
    }

    func testTwoThatAskedAreAskedAboutAndASettledOneIsNotCounted() {
        let tablets = Fx.tablets(), cat = Fx.tablets("Feed the cat", first: 7 * 60 + 20)
        let now = Fx.at("2026-03-05", 7, 21)
        XCTAssertEqual(decide("done", [tablets, cat], at: now), .askWhich(.done, titles: ["Feed the cat", "Take your tablets"]))
        let one = KeepAskingBook.settling(cat.id, day: "2026-03-05", as: .done, at: now, in: [tablets, cat])
        XCTAssertEqual(decide("not today", one, at: now), .settle(id: tablets.id, day: "2026-03-05", as: .stop))
    }

    func testAnAskJustBeforeMidnightIsAnsweredForItsOwnDay() {
        let late = Fx.tablets(first: 23 * 60 + 55, deadline: 23 * 60 + 55)
        XCTAssertEqual(decide("done", [late], at: Fx.at("2026-03-06", 0, 3)),
                       .settle(id: late.id, day: "2026-03-05", as: .done))
    }
}
