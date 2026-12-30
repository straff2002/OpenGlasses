import XCTest
#if canImport(AlarmKit)
import AlarmKit
#endif
@testable import OpenGlasses

/// Plan JH — `set_alarm` rings a real alarm through AlarmKit and never lets the model call it
/// something it is not. A tester was told his alarm would be in the Clock app; it never was.
@MainActor
final class AlarmToolTests: XCTestCase {

    /// A backend that remembers what it was asked and answers what the test set.
    final class FakeScheduler: AlarmScheduler, @unchecked Sendable {
        var authorization: AlarmAuthorization
        var scheduled: [AlarmPlan] = []
        var scheduleError: Error?
        var listed: [ScheduledAlarm] = []
        /// Takes an alarm and does not keep it, or keeps it on other days.
        var forgets = false
        var keepsAs: AlarmRepeat?
        /// Looks at the list before an alarm that was just set appears in it.
        var looksBeforeItShows = 0
        var unreadable = false
        var refusesToCancel = false
        private var looks = 0

        init(authorization: AlarmAuthorization) { self.authorization = authorization }

        func authorize() async -> AlarmAuthorization { authorization }
        func schedule(_ plan: AlarmPlan) async throws -> String {
            if let scheduleError { throw scheduleError }
            scheduled.append(plan)
            let id = "id-\(ObjectIdentifier(self).hashValue)-\(scheduled.count)"
            if !forgets {
                listed.append(ScheduledAlarm(id: id, label: plan.label, date: plan.date, repeats: keepsAs ?? plan.repeats))
            }
            return id
        }
        func pending() async throws -> [ScheduledAlarm] {
            if unreadable { throw Boom() }
            looks += 1
            return looks > looksBeforeItShows ? listed : []
        }
        func cancel(id: String) async -> Bool {
            guard !refusesToCancel, listed.contains(where: { $0.id == id }) else { return false }
            listed.removeAll { $0.id == id }
            return true
        }
    }

    fileprivate struct Boom: Error {}

    /// A fixed "now": 2026-10-18 20:58 local, the tester's evening.
    private let now: Date = {
        var components = DateComponents()
        components.year = 2026; components.month = 10; components.day = 18
        components.hour = 20; components.minute = 58
        return Calendar.current.date(from: components)!
    }()

    private func tool(real: FakeScheduler?, fallback: FakeScheduler) -> AlarmTool {
        AlarmTool(realAlarm: real, fallback: fallback, now: { self.now }, pause: {})
    }

    private func alarm(_ id: String, _ label: String, hour: Int, minute: Int = 0, inDays days: Int = 1,
                       repeats: AlarmRepeat? = nil) -> ScheduledAlarm {
        let day = Calendar.current.date(byAdding: .day, value: days, to: now)!
        return ScheduledAlarm(id: id, label: label,
                              date: Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day)!,
                              repeats: repeats)
    }

    // MARK: - The real alarm

    func testAnAuthorizedRealAlarmIsScheduledAndDescribedAsOne() async throws {
        let real = FakeScheduler(authorization: .authorized)
        let fallback = FakeScheduler(authorization: .authorized)
        let result = try await tool(real: real, fallback: fallback)
            .execute(args: ["time": "7:00 AM", "label": "Wake up"])

        XCTAssertEqual(real.scheduled.count, 1)
        XCTAssertEqual(real.scheduled.first?.label, "Wake up")
        XCTAssertTrue(fallback.scheduled.isEmpty, "a real alarm needs no notification beside it")
        XCTAssertTrue(result.hasPrefix("Alarm set: Wake up at tomorrow at 7:00 AM"), result)
        XCTAssertTrue(result.contains("like a Clock alarm, even on silent"))
        XCTAssertTrue(result.contains(AlarmTool.Wording.notClockApp))
    }

    func testTheRealAlarmRingsAtTheResolvedMoment() async throws {
        let real = FakeScheduler(authorization: .authorized)
        _ = try await tool(real: real, fallback: FakeScheduler(authorization: .authorized))
            .execute(args: ["time": "7:00 AM"])
        let date = try XCTUnwrap(real.scheduled.first?.date)
        let parts = Calendar.current.dateComponents([.day, .hour, .minute], from: date)
        XCTAssertEqual(parts.day, 19, "7 AM has passed today, so tomorrow")
        XCTAssertEqual(parts.hour, 7)
        XCTAssertEqual(parts.minute, 0)
    }

    // MARK: - The fallback, and why

    func testARefusedPermissionFallsBackToTheNotificationAndSaysSo() async throws {
        let real = FakeScheduler(authorization: .denied)
        let fallback = FakeScheduler(authorization: .authorized)
        let result = try await tool(real: real, fallback: fallback).execute(args: ["time": "22:00"])

        XCTAssertTrue(real.scheduled.isEmpty)
        XCTAssertEqual(fallback.scheduled.count, 1)
        XCTAssertTrue(result.hasPrefix("Alarm set as a notification from this app"), result)
        XCTAssertTrue(result.contains("will not sound if the phone is on silent"))
        XCTAssertTrue(result.contains("the alarm permission for this app is off"))
        XCTAssertTrue(result.contains(AlarmTool.Wording.notClockApp))
    }

    func testADeviceWithoutARealAlarmFallsBackAndSaysSo() async throws {
        let fallback = FakeScheduler(authorization: .authorized)
        let result = try await tool(real: nil, fallback: fallback).execute(args: ["time": "22:00"])
        XCTAssertEqual(fallback.scheduled.count, 1)
        XCTAssertTrue(result.contains("cannot ring a real alarm"), result)
    }

    func testAnAlarmKitRefusalAfterAuthorizationFallsBack() async throws {
        let real = FakeScheduler(authorization: .authorized)
        real.scheduleError = Boom()
        let fallback = FakeScheduler(authorization: .authorized)
        let result = try await tool(real: real, fallback: fallback).execute(args: ["time": "22:00"])
        XCTAssertEqual(fallback.scheduled.count, 1)
        XCTAssertTrue(result.contains("could not be scheduled"), result)
    }

    func testNothingAllowedIsSaidPlainly() async throws {
        let result = try await tool(real: FakeScheduler(authorization: .denied),
                                    fallback: FakeScheduler(authorization: .denied))
            .execute(args: ["time": "22:00"])
        XCTAssertTrue(result.hasPrefix("Couldn't set the alarm"), result)
    }

    // MARK: - List and cancel

    func testListingNamesTheKindAndNeverTheClockApp() async throws {
        let real = FakeScheduler(authorization: .authorized)
        real.listed = [ScheduledAlarm(id: "a", label: "Wake up", date: now.addingTimeInterval(36_000))]
        let result = try await tool(real: real, fallback: FakeScheduler(authorization: .authorized))
            .execute(args: ["action": "list"])
        XCTAssertTrue(result.hasPrefix("1 alarm set in this app: Wake up:"), result)
        XCTAssertTrue(result.contains(AlarmTool.Wording.notClockApp))
    }

    func testListingFallsThroughToNotificationAlarms() async throws {
        let fallback = FakeScheduler(authorization: .authorized)
        fallback.listed = [ScheduledAlarm(id: "n", label: "Pills", date: now.addingTimeInterval(3_600))]
        let result = try await tool(real: FakeScheduler(authorization: .authorized), fallback: fallback)
            .execute(args: ["action": "list"])
        XCTAssertTrue(result.hasPrefix("1 notification alarm set in this app: Pills:"), result)
    }

    func testNothingSetIsSaidAsThisAppsAlarms() async throws {
        let result = try await tool(real: FakeScheduler(authorization: .authorized),
                                    fallback: FakeScheduler(authorization: .authorized))
            .execute(args: ["action": "list"])
        XCTAssertEqual(result, "No alarms set in this app.")
    }

    func testListingShowsBothKindsAndTheDaysOneRepeatsOn() async throws {
        let real = FakeScheduler(authorization: .authorized), fallback = FakeScheduler(authorization: .authorized)
        real.listed = [alarm("a", "Pills", hour: 7, minute: 30, repeats: .weekdaysOnly)]
        fallback.listed = [alarm("b", "Bins", hour: 9)]
        let result = try await tool(real: real, fallback: fallback).execute(args: ["action": "list"])
        XCTAssertTrue(result.contains("Pills: every weekday at 7:30 AM, next Monday 7:30 AM"), result)
        XCTAssertTrue(result.contains("1 notification alarm set in this app: Bins:"), result)
    }

    func testAlarmsThatCannotBeReadAreNotCalledNone() async throws {
        let real = FakeScheduler(authorization: .authorized)
        real.unreadable = true
        let tool = tool(real: real, fallback: FakeScheduler(authorization: .authorized))
        for action in ["list", "cancel", "cancel_all"] {
            let result = try await tool.execute(args: ["action": action])
            XCTAssertTrue(result.contains("could not be read just now"), "\(action): \(result)")
        }
    }

    func testCancelAllCountsBothBackends() async throws {
        let real = FakeScheduler(authorization: .authorized), fallback = FakeScheduler(authorization: .authorized)
        real.listed = [alarm("a", "Wake up", hour: 7), alarm("b", "Pills", hour: 8)]
        fallback.listed = [alarm("c", "Bins", hour: 9)]
        let result = try await tool(real: real, fallback: fallback).execute(args: ["action": "cancel_all"])
        XCTAssertEqual(result, "Cancelled 3 alarms.")
        XCTAssertTrue(real.listed.isEmpty && fallback.listed.isEmpty)
    }

    // MARK: - Cancelling one

    /// "Cancel my 7 am alarm" used to clear every alarm there was.
    func testCancellingOneLeavesTheOthers() async throws {
        let real = FakeScheduler(authorization: .authorized), fallback = FakeScheduler(authorization: .authorized)
        real.listed = [alarm("a", "Wake up", hour: 7), alarm("b", "Pills", hour: 8)]
        fallback.listed = [alarm("c", "Bins", hour: 9)]
        let tool = tool(real: real, fallback: fallback)
        // The model often fills the label with the word itself.
        let result = try await tool.execute(args: ["action": "cancel", "time": "7:00 AM", "label": "Alarm"])
        XCTAssertEqual(result, "Cancelled Wake up: Monday 7:00 AM. 2 other alarms are still set.")
        XCTAssertEqual(real.listed.map(\.id), ["b"])
        XCTAssertEqual(fallback.listed.map(\.id), ["c"])

        let bins = try await tool.execute(args: ["action": "cancel", "label": "the bins"])
        XCTAssertTrue(bins.hasPrefix("Cancelled Bins"), bins)
        let last = try await tool.execute(args: ["action": "cancel"])
        XCTAssertEqual(last, "Cancelled Pills: Monday 8:00 AM. No other alarms are set.")
        let none = try await tool.execute(args: ["action": "cancel"])
        XCTAssertEqual(none, "No alarms to cancel.")
    }

    func testCancelAsksWhichAndSaysWhenNothingMatches() async throws {
        let real = FakeScheduler(authorization: .authorized)
        real.listed = [alarm("a", "Wake up", hour: 7), alarm("b", "Pills", hour: 8), alarm("c", "Evening pills", hour: 20)]
        let tool = tool(real: real, fallback: FakeScheduler(authorization: .authorized))
        let which = try await tool.execute(args: ["action": "cancel"])
        XCTAssertTrue(which.hasPrefix("Nothing was cancelled yet: 3 alarms match."), which)
        let none = try await tool.execute(args: ["action": "cancel", "time": "6:00 AM"])
        XCTAssertTrue(none.hasPrefix("Nothing was cancelled: no alarm matches that."), none)
        let unread = try await tool.execute(args: ["action": "cancel", "time": "sevenish"])
        XCTAssertTrue(unread.hasPrefix("Nothing was cancelled: couldn't parse time"), unread)
        XCTAssertEqual(real.listed.count, 3)
        // The one called exactly that, not every one with the word in it.
        _ = try await tool.execute(args: ["action": "cancel", "label": "pills"])
        XCTAssertEqual(real.listed.map(\.id), ["a", "c"])
    }

    func testOneDayOfARepeatingAlarmIsAskedAbout() async throws {
        let real = FakeScheduler(authorization: .authorized)
        real.listed = [alarm("a", "Pills", hour: 7, repeats: .weekdaysOnly)]
        let tool = tool(real: real, fallback: FakeScheduler(authorization: .authorized))
        let asked = try await tool.execute(args: ["action": "cancel", "time": "7:00 AM", "date": "tomorrow"])
        XCTAssertTrue(asked.hasPrefix("Nothing was cancelled yet: Pills rings every weekday"), asked)
        XCTAssertEqual(real.listed.count, 1)
        let result = try await tool.execute(args: ["action": "cancel", "time": "7:00 AM"])
        XCTAssertTrue(result.hasPrefix("Cancelled Pills: every weekday at 7:00 AM"), result)
        XCTAssertTrue(real.listed.isEmpty)
    }

    func testTheSameAlarmSetTwiceIsCancelledWhole() async throws {
        let real = FakeScheduler(authorization: .authorized)
        real.listed = [alarm("a", "Pills", hour: 7), alarm("b", "pills", hour: 7), alarm("c", "Wake up", hour: 7)]
        _ = try await tool(real: real, fallback: FakeScheduler(authorization: .authorized))
            .execute(args: ["action": "cancel", "label": "Pills"])
        XCTAssertEqual(real.listed.map(\.id), ["c"])
    }

    func testAnAlarmTheSystemWouldNotCancelIsSaidToStillRing() async throws {
        let real = FakeScheduler(authorization: .authorized)
        real.listed = [alarm("a", "Wake up", hour: 7)]
        real.refusesToCancel = true
        let tool = tool(real: real, fallback: FakeScheduler(authorization: .authorized))
        for action in ["cancel", "cancel_all"] {
            let result = try await tool.execute(args: ["action": action])
            XCTAssertTrue(result.hasPrefix("Nothing was cancelled"), result)
            XCTAssertTrue(result.contains("may still ring"), result)
        }
    }

    // MARK: - Repeating

    func testARepeatingAlarmRingsNextOnOneOfItsDays() async throws {
        let real = FakeScheduler(authorization: .authorized)
        // Now is a Sunday evening.
        let result = try await tool(real: real, fallback: FakeScheduler(authorization: .authorized))
            .execute(args: ["time": "7:30 AM", "label": "Pills", "repeat": "Wednesday, Friday"])
        let plan = try XCTUnwrap(real.scheduled.first)
        XCTAssertEqual(plan.repeats, AlarmRepeat(weekdays: [4, 6]))
        XCTAssertEqual(Calendar.current.dateComponents([.day, .hour, .minute], from: plan.date),
                       DateComponents(day: 21, hour: 7, minute: 30))
        XCTAssertTrue(result.hasPrefix("Alarm set: Pills, every Wednesday and Friday at 7:30 AM, first ringing"), result)
    }

    func testDaysThatCannotBeReadSetNothing() async throws {
        let real = FakeScheduler(authorization: .authorized)
        let result = try await tool(real: real, fallback: FakeScheduler(authorization: .authorized))
            .execute(args: ["time": "7:30 AM", "repeat": "every other day"])
        XCTAssertTrue(result.hasPrefix("Couldn't set the alarm: it can repeat on days of the week"), result)
        XCTAssertTrue(real.scheduled.isEmpty)
    }

    func testARepeatThatWouldStartEarlySaysSo() async throws {
        let result = try await tool(real: FakeScheduler(authorization: .authorized),
                                    fallback: FakeScheduler(authorization: .authorized))
            .execute(args: ["time": "7:30 AM", "repeat": "every day", "date": "2026-10-25"])
        XCTAssertTrue(result.contains("cannot wait for a later start date"), result)
    }

    func testReadingTheDays() {
        let cases: [(Any?, AlarmRepeat.Reading)] = [
            (nil, .once), ("", .once), ("never", .once), (false, .once),
            ("weekdays", .days(.weekdaysOnly)), ("every week day", .days(.weekdaysOnly)),
            ("Mon-Fri", .days(.weekdaysOnly)), ("Monday to Friday", .days(.weekdaysOnly)),
            ("weekends", .days(.weekend)), ("daily", .days(.everyDay)), ("every day", .days(.everyDay)),
            ("Mondays and Thursdays", .days(AlarmRepeat(weekdays: [2, 5])!)),
            (["Saturday", "sun"], .days(.weekend)), ("Friday to Monday", .days(AlarmRepeat(weekdays: [6, 7, 1, 2])!)),
            ("weekly", .unreadable("weekly")), ("every other day", .unreadable("every other day")),
            ("weekdays except Friday", .unreadable("weekdays except Friday")), ("monthly", .unreadable("monthly")),
        ]
        for (argument, expected) in cases {
            XCTAssertEqual(AlarmRepeat.read(argument), expected, "\(String(describing: argument))")
        }
        XCTAssertEqual(AlarmRepeat.everyDay.phrase, "every day")
        XCTAssertEqual(AlarmRepeat(weekdays: [1, 2, 4])?.phrase, "every Monday, Wednesday and Sunday")
        XCTAssertNil(AlarmRepeat(weekdays: []))
    }

    /// iOS keeps 64 waiting notifications for an app, so every day is one and not seven.
    func testANotificationAlarmIsPutBackTogetherFromItsDays() {
        let ring = alarm("x", "Pills", hour: 7, minute: 30).date
        func requests(_ repeats: AlarmRepeat?) -> [(id: String, components: DateComponents)] {
            NotificationAlarmScheduler.requests(for: AlarmPlan(label: "Pills", date: ring, repeats: repeats), id: "alarm-1")
        }
        XCTAssertEqual(requests(nil).map(\.id), ["alarm-1"])
        XCTAssertNotNil(requests(nil).first?.components.year)
        XCTAssertEqual(requests(.everyDay).map(\.components), [DateComponents(hour: 7, minute: 30)])
        XCTAssertEqual(requests(.weekend).map(\.components.weekday), [1, 7])
        for repeats in [nil, .everyDay, .weekend, .weekdaysOnly] as [AlarmRepeat?] {
            let back = NotificationAlarmScheduler.alarms(from: requests(repeats).map { ($0.id, "Pills", ring) })
            XCTAssertEqual(back, [ScheduledAlarm(id: "alarm-1", label: "Pills", date: ring, repeats: repeats)])
        }
    }

    #if canImport(AlarmKit)
    func testAlarmKitIsGivenTheDaysAndReadsThemBack() throws {
        guard #available(iOS 26.1, *) else { throw XCTSkip("AlarmKit's alert-only alarm is new in 26.1") }
        let once = AlarmPlan(label: "Once", date: alarm("x", "", hour: 7).date)
        let pills = AlarmPlan(label: "Pills", date: alarm("x", "", hour: 7, minute: 30).date, repeats: .weekdaysOnly)
        for plan in [once, pills] {
            let ring = try XCTUnwrap(AlarmKitScheduler.reading(of: AlarmKitScheduler.schedule(for: plan), now: now))
            XCTAssertTrue(ScheduledAlarm(id: "x", label: "", date: ring.date, repeats: ring.repeats).isAsPlanned(plan))
        }
    }
    #endif

    // MARK: - Checking it is set

    func testAnAlarmTheSystemDidNotKeepIsNotSaidToBeSet() async throws {
        let real = FakeScheduler(authorization: .authorized), fallback = FakeScheduler(authorization: .authorized)
        real.forgets = true
        let result = try await tool(real: real, fallback: fallback).execute(args: ["time": "7:00 AM"])
        XCTAssertTrue(result.hasPrefix("Alarm set as a notification"), result)
        fallback.forgets = true
        let neither = try await tool(real: real, fallback: fallback).execute(args: ["time": "8:00 AM"])
        XCTAssertTrue(neither.hasPrefix("Couldn't set the alarm"), neither)
    }

    func testAnAlarmKeptOnOtherDaysIsTakenBack() async throws {
        let real = FakeScheduler(authorization: .authorized), fallback = FakeScheduler(authorization: .authorized)
        real.keepsAs = .weekend
        _ = try await tool(real: real, fallback: fallback).execute(args: ["time": "7:00 AM", "repeat": "weekdays"])
        XCTAssertTrue(real.listed.isEmpty, "it must not ring beside the one that replaced it")
        XCTAssertEqual(fallback.scheduled.first?.repeats, .weekdaysOnly)
    }

    func testAnAlarmThatShowsLateIsStillSet() async throws {
        let real = FakeScheduler(authorization: .authorized), fallback = FakeScheduler(authorization: .authorized)
        real.looksBeforeItShows = 2
        let result = try await tool(real: real, fallback: fallback).execute(args: ["time": "7:00 AM"])
        XCTAssertTrue(result.hasPrefix("Alarm set: "), result)
        XCTAssertTrue(fallback.scheduled.isEmpty)
    }

    func testAnAlarmThatCouldNotBeCheckedSaysSo() async throws {
        let real = FakeScheduler(authorization: .authorized), fallback = FakeScheduler(authorization: .authorized)
        real.unreadable = true
        let result = try await tool(real: real, fallback: fallback).execute(args: ["time": "7:00 AM"])
        XCTAssertTrue(result.contains("could not be read back to check"), result)
        XCTAssertTrue(fallback.scheduled.isEmpty)
    }

    // MARK: - The words the model reads

    func testTheDescriptionNeverLetsTheModelPromiseTheClockApp() {
        let description = AlarmTool().description
        XCTAssertTrue(description.contains(AlarmTool.Wording.notClockApp))
        XCTAssertTrue(description.contains("never say it is in the Clock app"))
        XCTAssertTrue(description.contains("ask Siri"))
    }

    /// The ready-made New Clock Alarm Shortcut can make one, so this tool must not say nothing can.
    func testTheDescriptionLeavesRoomForTheClockAlarmShortcut() {
        let description = AlarmTool().description
        XCTAssertTrue(description.contains("use a Shortcut tool that makes Clock alarms if you have one"))
        XCTAssertFalse(description.contains("you cannot"))
    }

    // MARK: - Resolving the moment

    func testResolveDateTakesTheNextOccurrenceAndTomorrow() {
        let calendar = Calendar.current
        if case .success(let date) = AlarmTool.resolveDate(time: "22:00", date: nil, now: now) {
            XCTAssertEqual(calendar.dateComponents([.day, .hour], from: date).day, 18, "still ahead today")
        } else { XCTFail() }
        if case .success(let date) = AlarmTool.resolveDate(time: "7:00 AM", date: "tomorrow", now: now) {
            XCTAssertEqual(calendar.dateComponents([.day, .hour], from: date).day, 19)
        } else { XCTFail() }
        XCTAssertEqual(AlarmTool.resolveDate(time: nil, date: nil, now: now), .failure(.noTime))
        XCTAssertEqual(AlarmTool.resolveDate(time: "sevenish", date: nil, now: now),
                       .failure(.unreadableTime("sevenish")))
    }

    /// "2 January", asked for on 31 December, was set for the January just gone.
    func testADateKeepsItsYearAndOneWithoutIsTheNext() throws {
        let calendar = Calendar.current
        let newYearsEve = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 10)))
        for text in ["2027-01-02", "Jan 2", "2 Jan"] {
            guard case .success(let date) = AlarmTool.resolveDate(time: "7:00 AM", date: text, now: newYearsEve) else {
                XCTFail(text); continue
            }
            XCTAssertEqual(calendar.dateComponents([.year, .month, .day, .hour], from: date),
                           DateComponents(year: 2027, month: 1, day: 2, hour: 7), text)
        }
        XCTAssertEqual(AlarmTool.resolveDate(time: "7:00 AM", date: "2026-12-30", now: newYearsEve), .failure(.alreadyPassed))
        XCTAssertEqual(AlarmTool.resolveDate(time: "7:00 AM", date: "soonish", now: newYearsEve),
                       .failure(.unreadableDate("soonish")))
        if case .success(let date) = AlarmTool.resolveDate(time: "7:00 AM", date: "Monday", now: newYearsEve) {
            XCTAssertEqual(calendar.dateComponents([.month, .day], from: date), DateComponents(month: 1, day: 4))
        } else { XCTFail("a weekday") }
    }

    // MARK: - The backend choice

    func testTheBackendChoiceFollowsAuthorization() {
        XCTAssertEqual(AlarmBackendChoice.decide(authorization: .authorized), .alarmKit)
        XCTAssertEqual(AlarmBackendChoice.decide(authorization: .denied), .notification(reason: .permissionDenied))
        XCTAssertEqual(AlarmBackendChoice.decide(authorization: .unavailable), .notification(reason: .unavailable))
    }

    // MARK: - The usage string AlarmKit requires

    func testTheCommittedInfoPlistCarriesTheAlarmKitUsageString() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("OpenGlasses/Info.plist"))
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let usage = try XCTUnwrap(plist["NSAlarmKitUsageDescription"] as? String,
                                  "AlarmKit refuses to schedule without NSAlarmKitUsageDescription")
        XCTAssertFalse(usage.isEmpty)
    }
}
