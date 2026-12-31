import XCTest
@testable import OpenGlasses

// Plan PS P0 — the morning briefing's notifications: a week of them waiting on the phone, one alert a
// morning, and a tap that says the briefing.

private func morningSettings(myDay: Bool = true, morning: Bool = true, minutes: Int = 8 * 60, speech: Bool = true,
                             quiet: Bool = true, quietStart: Int = 22 * 60, quietEnd: Int = 7 * 60,
                             checkIn: Bool = false) -> MyDayDeliverySettings {
    MyDayDeliverySettings(myDayEnabled: myDay, morningEnabled: morning, morningMinutes: minutes,
                          eveningEnabled: false, eveningMinutes: 19 * 60,
                          scheduledSpeechEnabled: speech, quietHoursEnabled: quiet,
                          quietStartMinutes: quietStart, quietEndMinutes: quietEnd,
                          checkInEnabled: checkIn, checkInMinutes: 21 * 60, fieldAssistOn: false)
}

// MARK: - The rules

final class MorningBriefingNotificationPolicyTests: XCTestCase {
    private typealias F = OpenLoopFixture
    private typealias Policy = MorningBriefingNotificationPolicy

    private func wanted(at now: Date = OpenLoopFixture.at(6), _ settings: MyDayDeliverySettings = morningSettings(),
                        lastDay: String = "") -> [MyDayNotificationRequest] {
        Policy.wanted(now: now, calendar: F.calendar, settings: settings, lastDayKey: lastDay)
    }

    func testNothingIsScheduledWhileItOrMyDayIsOff() {
        XCTAssertEqual(wanted(morningSettings(morning: false)), [])
        XCTAssertEqual(wanted(morningSettings(myDay: false)), [])
    }

    func testAWeekOfMorningsJustAfterTheTime() {
        let week = wanted()
        XCTAssertEqual(week.map(\.dayKey), (14...20).map { "2026-11-\($0)" })
        XCTAssertEqual(week.first?.identifier, "my-day.morning.2026-11-14.480")
        XCTAssertEqual(week.first?.fireAt.hour, 8)
        XCTAssertEqual(week.first?.fireAt.minute, 2, "a running app says it first")
    }

    func testTodayIsLeftOutOncePassedOrDelivered() {
        XCTAssertEqual(wanted(at: F.at(8, 2)).first?.dayKey, "2026-11-15")
        XCTAssertEqual(wanted(at: F.at(6), lastDay: "2026-11-14").first?.dayKey, "2026-11-15")
    }

    /// The running app holds a briefing until quiet hours end, so the notification does too.
    func testABriefingInQuietHoursComesWhenTheyEnd() {
        let early = wanted(at: F.at(3), morningSettings(minutes: 6 * 60 + 30))
        XCTAssertEqual(early.first?.identifier, "my-day.morning.2026-11-14.420")
        XCTAssertEqual(early.first?.fireAt.hour, 7)
        XCTAssertEqual(early.first?.fireAt.minute, 2)

        XCTAssertEqual(wanted(at: F.at(3), morningSettings(minutes: 5 * 60)).first?.fireAt.hour, 7,
                       "two hours is still inside the delivery window")
        XCTAssertEqual(wanted(at: F.at(3), morningSettings(minutes: 4 * 60 + 59)), [], "past it, the app gives up too")
        XCTAssertEqual(wanted(at: F.at(3), morningSettings(minutes: 23 * 60)), [], "quiet until the next day")
        XCTAssertEqual(wanted(at: F.at(3), morningSettings(minutes: 5 * 60, quiet: false)).first?.fireAt.hour, 5)
    }

    /// A moved end of quiet hours is a different notification, so the old time is replaced.
    func testMovingQuietHoursMovesTheNotification() {
        let before = wanted(at: F.at(3), morningSettings(minutes: 6 * 60))
        let after = wanted(at: F.at(3), morningSettings(minutes: 6 * 60, quietEnd: 6 * 60 + 30))
        let (add, remove) = Policy.reconcile(wanted: after, pending: before.map(\.identifier))
        XCTAssertEqual(add, after)
        XCTAssertEqual(Set(remove), Set(before.map(\.identifier)))
    }

    func testItAndTheCheckInNeverTouchEachOthers() {
        let morning = "my-day.morning.2026-11-14.480", evening = "my-day.check-in.2026-11-14.1260"
        XCTAssertFalse(Policy.owns(identifier: evening))
        XCTAssertFalse(CheckInNotificationPolicy.owns(identifier: morning))
        XCTAssertEqual(Policy.reconcile(wanted: [], pending: [morning, evening]).remove, [morning])
        XCTAssertNil(CheckInNotificationPolicy.dayKey(from: [Policy.dayKeyInfoKey: "2026-11-14"]))
        XCTAssertNotEqual(Policy.backgroundID, CheckInNotificationPolicy.backgroundID)
    }

    /// iOS keeps 64 for an app and drops the rest without a word.
    func testEverythingScheduledAheadFitsWhatIOSKeeps() {
        let settings = morningSettings(checkIn: true)
        let mornings = wanted(settings).count
        let evenings = CheckInNotificationPolicy.wanted(now: F.at(6), calendar: F.calendar, settings: settings,
                                                        lastDayKey: "").count
        XCTAssertEqual(mornings + evenings, 14)
        XCTAssertLessThanOrEqual(
            mornings + evenings + KeepAskingPlanner.budget + BookingReminderSchedule.waitingLimit, 64)
    }

    @MainActor
    func testTheNotificationNamesNothing() {
        XCTAssertEqual(Policy.title, "My Day")
        XCTAssertEqual(Policy.body, "Your morning briefing is ready.")
        XCTAssertEqual(AppState.myDayDeliveryNotificationBody(.morning), Policy.body)
    }

    @MainActor
    func testATapGoesToTheBriefingAndNotTheCheckIn() {
        var briefing: [String] = [], checkIn: [String] = []
        let router = JobSendNotificationRouter(openTab: { _ in XCTFail("no tab") }, routeAction: { _ in })
        router.openMorningBriefing = { briefing.append($0) }
        router.openCheckIn = { checkIn.append($0) }
        router.handle(.tap, userInfo: [Policy.dayKeyInfoKey: "2026-11-14"])
        XCTAssertEqual(briefing, ["2026-11-14"])
        XCTAssertEqual(checkIn, [])
    }
}

// MARK: - One alert a morning

@MainActor
final class MorningBriefingSchedulerTests: XCTestCase {
    private typealias F = OpenLoopFixture
    private let today = "my-day.morning.2026-11-14.480"

    private func scheduled(_ center: FakeMyDayCenter) async -> MyDayNotificationScheduler {
        let scheduler = MyDayNotificationScheduler(rules: MorningBriefingNotificationPolicy.self, center: center,
                                                   lastDayKey: { "" })
        scheduler.settings = { morningSettings() }
        scheduler.calendar = { F.calendar }
        scheduler.now = { F.at(6) }
        scheduler.mayAsk = { false }
        await scheduler.reconcile()
        return scheduler
    }

    func testSaidByTheRunningAppItsNotificationGoes() async {
        let center = FakeMyDayCenter()
        let scheduler = await scheduled(center)
        XCTAssertNotNil(center.pending[today])
        scheduler.now = { F.at(8, 1) }
        await scheduler.ran(dayKey: "2026-11-14", delivered: true, spoke: true)
        XCTAssertNil(center.pending[today])
        XCTAssertEqual(center.pending.count, 6, "the other mornings stay")
        XCTAssertTrue(center.postedNow.isEmpty)
    }

    func testReadyButNotSaidItAlertsOnceInTheScheduledOnesPlace() async {
        let center = FakeMyDayCenter()
        let scheduler = await scheduled(center)
        scheduler.now = { F.at(8, 1) }
        await scheduler.ran(dayKey: "2026-11-14", delivered: true, spoke: false)
        XCTAssertEqual(center.postedNow.map(\.identifier), [today])
        XCTAssertNil(center.pending[today])
    }

    func testAfterItWentOffNothingRingsAgain() async {
        let center = FakeMyDayCenter()
        let scheduler = await scheduled(center)
        scheduler.now = { F.at(8, 30) }
        center.pending[today] = nil
        center.delivered = [today]
        await scheduler.ran(dayKey: "2026-11-14", delivered: true, spoke: false)
        XCTAssertEqual(center.delivered, [today], "still there to tap")
        center.delivered = []
        await scheduler.ran(dayKey: "2026-11-14", delivered: true, spoke: false)
        XCTAssertTrue(center.postedNow.isEmpty, "tapped or swiped away: it had its alert")
    }
}

// MARK: - The tap

/// A day with nothing in it, whose calendar can be made to wait.
@MainActor
private final class HeldDaySources: CalendarDaySource, RemindersDaySource, WeatherDaySource {
    var holds = false
    private(set) var held: CheckedContinuation<Void, Never>?

    func loadEvents(from start: Date, to end: Date) async -> MyDaySourceLoad<[MyDayCalendarEvent]> {
        if holds {
            holds = false
            await withCheckedContinuation { held = $0 }
        }
        return .init(value: [], state: .available(.calendar))
    }
    func release() {
        held?.resume()
        held = nil
    }
    func loadReminders() async -> MyDaySourceLoad<[MyDayReminder]> { .init(value: [], state: .available(.reminders)) }
    func completeReminder(id: String) async throws -> String? { nil }
    func loadWeather() async -> MyDaySourceLoad<MyDayWeather?> { .init(value: nil, state: .available(.weather)) }
}

@MainActor
final class MorningBriefingTapTests: XCTestCase {
    private typealias F = OpenLoopFixture
    private let day = "2026-11-14"
    private var savedDay = ""

    override func setUp() {
        super.setUp()
        savedDay = Config.myDayLastMorningDeliveryDay
        Config.myDayLastMorningDeliveryDay = ""
    }

    override func tearDown() {
        Config.myDayLastMorningDeliveryDay = savedDay
        super.tearDown()
    }

    /// The app as it is after a night untouched: idle. Every delivery is recorded as spoken or not.
    private func delivery(_ settings: MyDayDeliverySettings = morningSettings(), maySpeak: Bool = true,
                          sources: HeldDaySources? = nil) -> (MyDayScheduledDeliveryService, () -> [Bool], () -> [Bool]) {
        let sources = sources ?? HeldDaySources()
        let myDay = MyDayService(calendarSource: sources, remindersSource: sources, weatherSource: sources,
                                 sourceSelection: { .init(calendar: true, reminders: true, weather: false,
                                                          travel: false, digest: false, goals: false) },
                                 calendarProvider: { F.calendar })
        let service = MyDayScheduledDeliveryService(myDayService: myDay, calendarProvider: { F.calendar })
        service.settings = { settings }
        service.presence = { .idle }
        service.power = { .normal }
        service.isOnline = { true }
        service.isBusy = { false }
        service.maySpeak = { maySpeak }
        service.sourceAccessReady = { true }
        service.protectedDataAvailable = { true }
        var delivered: [Bool] = [], ran: [Bool] = []
        service.onDelivery = { slot, _, speak, _ in
            XCTAssertEqual(slot, .morning)
            delivered.append(speak)
        }
        service.onMorningRan = { _, spoke in ran.append(spoke) }
        return (service, { delivered }, { ran })
    }

    func testATapSaysItAfterANightUntouched() async {
        let (service, delivered, ran) = delivery()
        await service.openTapped(.morning, dayKey: day, now: F.at(8, 20))
        XCTAssertEqual(delivered(), [true])
        XCTAssertEqual(ran(), [true])
        XCTAssertEqual(Config.myDayLastMorningDeliveryDay, day)
    }

    /// Coming to the front looks first, finds the wearer idle and delivers it in silence.
    func testATapStillSaysItWhenComingToTheFrontDeliveredItInSilence() async {
        let (service, delivered, _) = delivery()
        await service.evaluate(now: F.at(8, 20))
        XCTAssertEqual(delivered(), [false])
        await service.openTapped(.morning, dayKey: day, now: F.at(8, 20))
        XCTAssertEqual(delivered(), [false, true])
    }

    func testATapWaitsForTheLookThatIsRunning() async {
        let sources = HeldDaySources()
        sources.holds = true
        let (service, delivered, _) = delivery(sources: sources)
        let look = Task { await service.evaluate(now: F.at(8, 20)) }
        while sources.held == nil { await Task.yield() }
        let tap = Task { await service.openTapped(.morning, dayKey: self.day, now: F.at(8, 20)) }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(delivered(), [])
        sources.release()
        await look.value
        await tap.value
        XCTAssertEqual(delivered(), [false, true])
    }

    func testASecondTapDoesNotSayItAgain() async {
        let (service, delivered, _) = delivery()
        await service.openTapped(.morning, dayKey: day, now: F.at(8, 20))
        await service.openTapped(.morning, dayKey: day, now: F.at(8, 25))
        XCTAssertEqual(delivered(), [true])
    }

    func testATapSaysNothingWhenSpeechIsOffOrThePhoneMustStayQuiet() async {
        let (off, offDelivered, _) = delivery(morningSettings(speech: false))
        await off.openTapped(.morning, dayKey: day, now: F.at(8, 20))
        XCTAssertEqual(offDelivered(), [false], "ready on the page")

        Config.myDayLastMorningDeliveryDay = ""
        let (route, routeDelivered, _) = delivery(maySpeak: false)
        await route.openTapped(.morning, dayKey: day, now: F.at(8, 20))
        XCTAssertEqual(routeDelivered(), [false])
    }

    func testALateTapOrYesterdaysOnlyOpensThePage() async {
        let (service, delivered, _) = delivery()
        await service.openTapped(.morning, dayKey: day, now: F.at(15))
        XCTAssertEqual(delivered(), [], "hours later it would be stale")
        await service.openTapped(.morning, dayKey: "2026-11-13", now: F.at(6))
        XCTAssertEqual(delivered(), [])
    }
}
