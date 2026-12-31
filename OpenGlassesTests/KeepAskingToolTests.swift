import XCTest
@testable import OpenGlasses

@MainActor
final class KeepAskingToolTests: XCTestCase {
    private typealias Fx = KeepAskingFx
    private var world: KeepAskingWorld!
    private var tool: KeepAskingTool { KeepAskingTool(service: world.service) }

    override func setUp() async throws { world = KeepAskingWorld() }
    override func tearDown() async throws { world = nil }

    private func run(_ args: [String: Any]) async throws -> String { try await tool.execute(args: args) }

    private var only: KeepAskingReminder? { world.store.reminders.count == 1 ? world.store.reminders[0] : nil }

    // MARK: Adding

    func testAWeekdayReminderWithADayLeftOut() async throws {
        let reply = try await run(["action": "add", "title": "Take your tablets.", "first_ask": "7:15", "interval_minutes": 10,
                                   "deadline": "8:15", "days": "weekdays", "except": "2026-03-06"])
        XCTAssertEqual(only?.title, "Take your tablets")
        XCTAssertEqual(only?.days, .weekly(weekdays: [2, 3, 4, 5, 6], except: ["2026-03-06"]))
        XCTAssertEqual(only?.askMinutes.count, 7)
        XCTAssertTrue(reply.hasPrefix("Set: Take your tablets, weekdays except"), reply)
        XCTAssertTrue(reply.contains("It next asks today at 07:15"), reply)
        XCTAssertFalse(world.center.pending.isEmpty, "scheduled before the reply")
        XCTAssertEqual(world.center.asked, 1)
    }

    func testWithNoTimeItStartsOneIntervalFromNowForAnHour() async throws {
        world.now = Fx.at("2026-03-05", 14, 3)
        _ = try await run(["action": "add", "title": "Send the invoice"])
        XCTAssertEqual(only?.firstAsk, 14 * 60 + 13)
        XCTAssertEqual(only?.deadline, 15 * 60 + 13)
        XCTAssertEqual(only?.days, .once(day: "2026-03-05"))
    }

    func testATimeThatHasPassedWithNoDayMeansTomorrow() async throws {
        world.now = Fx.at("2026-03-05", 21)
        let reply = try await run(["action": "add", "title": "Bins out", "first_ask": "7am"])
        XCTAssertEqual(only?.days, .once(day: "2026-03-06"))
        XCTAssertTrue(reply.contains("tomorrow"), reply)
    }

    func testTheLimitsAreAppliedAndSaid() async throws {
        let quick = try await run(["action": "add", "title": "Check", "first_ask": "7:15", "interval_minutes": "1", "deadline": "9:15"])
        XCTAssertEqual(only?.interval, 5)
        XCTAssertEqual(only?.askMinutes.count, 12)
        XCTAssertTrue(quick.contains("Every 5 minutes is as often as I can ask."), quick)
        XCTAssertTrue(quick.contains("12 times, the most in a day, so the last is at 08:10"), quick)
    }

    func testWhatCannotBeReadIsAskedBackAndNothingIsSet() async throws {
        let cases: [([String: Any], String)] = [
            (["title": ""], "What should I keep asking about?"),
            (["title": "X", "first_ask": "7"], "as a time"),
            (["title": "X", "first_ask": "7:15", "deadline": "7:00"], "later than the first ask"),
            (["title": "X", "days": "weekdays"], "What time"),
            (["title": "X", "first_ask": "7:15", "days": "sometimes"], "couldn't read the days"),
            (["title": "X", "first_ask": "7:15", "date": "someday"], "as a day"),
            (["title": "X", "first_ask": "7:15", "date": "2026-03-04"], "already passed"),
            (["title": "X", "first_ask": "7:15", "days": "weekdays", "except": "whenever"], "day to leave out"),
            (["title": "X", "interval_minutes": "often"], "how often"),
        ]
        for (args, expected) in cases {
            let reply = try await run(args.merging(["action": "add"]) { $1 })
            XCTAssertTrue(reply.contains(expected), "\(args): \(reply)")
        }
        XCTAssertTrue(world.store.reminders.isEmpty)
    }

    func testDaysAsAModelWritesThem() {
        XCTAssertEqual(KeepAskingRequest.readWeekdays(nil), .once)
        XCTAssertEqual(KeepAskingRequest.readWeekdays("once"), .once)
        XCTAssertEqual(KeepAskingRequest.readWeekdays("Every day"), .weekly([1, 2, 3, 4, 5, 6, 7]))
        XCTAssertEqual(KeepAskingRequest.readWeekdays("weekends"), .weekly([1, 7]))
        XCTAssertEqual(KeepAskingRequest.readWeekdays("Mondays and thursday"), .weekly([2, 5]))
        XCTAssertEqual(KeepAskingRequest.readWeekdays(["mon", "Wed"]), .weekly([2, 4]))
        XCTAssertEqual(KeepAskingRequest.readWeekdays("never"), .unreadable)
    }

    func testOneThatDoesNotFitIsRefusedWithTheReason() async throws {
        _ = try await run(["action": "add", "title": "Take your tablets", "first_ask": "7:15", "days": "weekdays"])
        let reply = try await run(["action": "add", "title": "Feed the cat", "first_ask": "7:20", "days": "weekdays"])
        XCTAssertTrue(reply.hasPrefix("Not set."), reply)
        XCTAssertTrue(reply.contains("Ask less often"), reply)
        XCTAssertEqual(only?.title, "Take your tablets")
    }

    func testNoMoreThanTheMostAreKept() async throws {
        let far = (0..<KeepAskingPlanner.mostReminders).map {
            Fx.tablets("Thing \($0)", deadline: 7 * 60 + 15, days: .once(day: String(format: "2026-04-%02d", $0 + 1)))
        }
        world.store.replace(with: far)
        let reply = try await run(["action": "add", "title": "Another", "first_ask": "7:15"])
        XCTAssertTrue(reply.hasPrefix("Not set."), reply)
        XCTAssertEqual(world.store.reminders.count, KeepAskingPlanner.mostReminders)
    }

    func testAddingItAgainChangesItsDaysAndKeepsTodaysAnswer() async throws {
        let args: [String: Any] = ["action": "add", "title": "Take your tablets", "first_ask": "7:15", "days": "weekdays"]
        _ = try await run(args)
        let id = only?.id
        _ = try await run(["action": "done"])
        let reply = try await run(args.merging(["except": "2026-03-09", "title": "take your TABLETS"]) { $1 })
        XCTAssertTrue(reply.hasPrefix("Changed:"), reply)
        XCTAssertEqual(only?.id, id)
        XCTAssertEqual(only?.outcome(on: "2026-03-05"), .done)
        XCTAssertFalse(world.center.days().contains("2026-03-09"))
    }

    func testTheSameWordsAtAnotherTimeAreASecondOneAndItSaysSo() async throws {
        _ = try await run(["action": "add", "title": "Take your tablets", "first_ask": "7:15", "days": "every day"])
        let reply = try await run(["action": "add", "title": "Take your tablets", "first_ask": "20:00", "days": "every day"])
        XCTAssertEqual(world.store.reminders.count, 2)
        XCTAssertTrue(reply.contains("There is also one with the same words from 07:15"), reply)
    }

    func testNotificationsSwitchedOffIsSaid() async throws {
        world.center.allowed = false
        let reply = try await run(["action": "add", "title": "Bins out", "first_ask": "7:15"])
        XCTAssertTrue(reply.contains(KeepAskingTool.notificationsOff), reply)
    }

    // MARK: Answering

    func testDoneTakesTheOneThatJustAsked() async throws {
        world.store.replace(with: [Fx.tablets(), Fx.tablets("Lock the back door", first: 21 * 60)])
        world.now = Fx.at("2026-03-05", 7, 17)
        let reply = try await run(["action": "done"])
        XCTAssertTrue(reply.hasPrefix("Done: Take your tablets."), reply)
        XCTAssertTrue(reply.contains("tomorrow at 07:15"), reply)
        XCTAssertEqual(world.store.reminders.map { $0.outcome(on: "2026-03-05") }, [.done, nil])
    }

    func testStopTodayStillAsksTheNextDay() async throws {
        world.store.replace(with: [Fx.tablets()])
        world.now = Fx.at("2026-03-05", 7, 17)
        let reply = try await run(["action": "stop_today", "title": "tablets"])
        XCTAssertTrue(reply.hasPrefix("Stopped for today"), reply)
        await world.service.reconcile()
        XCTAssertFalse(world.center.days().contains("2026-03-05"))
        XCTAssertTrue(world.center.days().contains("2026-03-06"))
    }

    func testSeveralWithNothingToTellThemApartAreListedAndLeftAlone() async throws {
        world.store.replace(with: [Fx.tablets("Feed the cat"), Fx.tablets("Feed the dog", first: 600)])
        let reply = try await run(["action": "done", "title": "feed"])
        XCTAssertTrue(reply.hasPrefix("Which one? Nothing was changed."), reply)
        XCTAssertTrue(world.store.reminders.allSatisfy(\.outcomes.isEmpty))
        let id = KeepAskingTool.id(world.store.reminders[1])
        XCTAssertTrue(reply.contains(id), reply)
        let settled = try await run(["action": "done", "id": id])
        XCTAssertTrue(settled.hasPrefix("Done: Feed the dog"), settled)
    }

    func testADayItDoesNotAskOnHasNothingToSettle() async throws {
        world.now = Fx.at("2026-03-07", 9)
        world.store.replace(with: [Fx.tablets()])
        let reply = try await run(["action": "done"])
        XCTAssertTrue(reply.contains("isn't one for today"), reply)
        XCTAssertFalse(world.store.reminders[0].outcomes.contains { $0.kind == .done })
    }

    func testAOneOffThatIsDoneNeverAsksAgain() async throws {
        world.store.replace(with: [Fx.tablets("Send the invoice", days: .once(day: "2026-03-06"))])
        let reply = try await run(["action": "done", "title": "invoice"])
        XCTAssertTrue(reply.contains("It won't ask again."), reply)
        await world.service.reconcile()
        XCTAssertTrue(world.center.pending.isEmpty)
    }

    // MARK: The rest

    func testRemoveTakesItAwayForGood() async throws {
        world.store.replace(with: [Fx.tablets()])
        await world.service.reconcile()
        let reply = try await run(["action": "remove", "title": "tablets"])
        XCTAssertTrue(reply.hasPrefix("Removed: Take your tablets."), reply)
        XCTAssertTrue(world.center.pending.isEmpty)
        let none = try await run(["action": "remove", "title": "tablets"])
        XCTAssertTrue(none.contains("nothing it keeps asking about"), none)
    }

    func testTheListSaysWhatHappenedTodayAndWhatIsNext() async throws {
        world.now = Fx.at("2026-03-05", 9)
        world.store.replace(with: [Fx.tablets()])
        let reply = try await run(["action": "list"])
        XCTAssertTrue(reply.contains("weekdays from 07:15 every 10 minutes until 08:15"), reply)
        XCTAssertTrue(reply.contains("Not answered today. It next asks tomorrow at 07:15."), reply)
    }

    func testAnUnreadableListChangesNothing() async throws {
        try Data("not json".utf8).write(to: world.folder.appendingPathComponent("keep-asking.json"))
        let service = world.relaunched()
        let reply = try await KeepAskingTool(service: service).execute(args: ["action": "add", "title": "X", "first_ask": "7:15"])
        XCTAssertEqual(reply, KeepAskingTool.unreadable)
    }

    func testTheDescriptionSendsOtherRequestsToTheirOwnTools() {
        for name in ["reminder", "set_alarm", "set_timer", "car_reminder", "calendar"] {
            XCTAssertTrue(KeepAskingTool().description.contains(name), name)
        }
        XCTAssertTrue(JSONSerialization.isValidJSONObject(KeepAskingTool().parametersSchema))
    }
}
