import UserNotifications
import XCTest
@testable import OpenGlasses

@MainActor
final class FakeKeepAskingCenter: KeepAskingNotificationCentering {
    private(set) var pending: [String: UNNotificationRequest] = [:]
    var delivered: Set<String> = []
    var other: Set<String> = ["alarm.1", "checkin.2026-03-05"]
    var allowed = true
    private(set) var asked = 0
    /// Runs while the pending list is being fetched, as a press can.
    var whileReading: (() -> Void)?

    func pendingIdentifiers() async -> [String] {
        let ids = Array(pending.keys) + Array(other)
        let act = whileReading
        whileReading = nil
        act?()
        return ids
    }

    func deliveredIdentifiers() async -> [String] { Array(delivered) + Array(other) }

    func add(_ request: UNNotificationRequest) { pending[request.identifier] = request }

    func remove(pending gone: [String], delivered seen: [String]) {
        XCTAssertTrue((gone + seen).allSatisfy { $0.hasPrefix("keepasking.") }, "only its own are ever touched")
        gone.forEach { pending[$0] = nil }
        delivered.subtract(seen)
    }

    func mayNotify(askIfNeeded: Bool) async -> Bool {
        if askIfNeeded { asked += 1 }
        return allowed
    }

    func days() -> Set<String> { Set(pending.keys.compactMap { KeepAskingIdentity.parse(identifier: $0)?.day }) }
}

/// The service with a store on disk, a fake notification centre and a fixed clock.
@MainActor
final class KeepAskingWorld {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KeepAsking-\(UUID().uuidString)")
    let center = FakeKeepAskingCenter()
    let store: KeepAskingStore
    let service: KeepAskingService
    var now = KeepAskingFx.now

    init(_ reminders: [KeepAskingReminder] = []) {
        store = KeepAskingStore(directory: folder, backupDirectory: folder.appendingPathComponent("backup"))
        store.replace(with: reminders)
        service = KeepAskingService(store: store, center: center)
        service.now = { [unowned self] in self.now }
        service.calendar = { KeepAskingFx.calendar() }
        service.mayAskPermission = { true }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// A second service over the same file, as after a launch.
    func relaunched() -> KeepAskingService {
        let next = KeepAskingService(store: KeepAskingStore(directory: folder), center: center)
        next.now = { [unowned self] in self.now }
        next.calendar = { KeepAskingFx.calendar() }
        return next
    }
}

@MainActor
final class KeepAskingServiceTests: XCTestCase {
    private typealias Fx = KeepAskingFx
    private let today = "2026-03-05"

    // MARK: The window

    func testReconcileHoldsExactlyThePlanAndTouchesNothingElse() async {
        let world = KeepAskingWorld([Fx.tablets()])
        let changed = await world.service.reconcile()
        XCTAssertTrue(changed)
        XCTAssertEqual(world.center.pending.count, KeepAskingPlanner.budget)
        XCTAssertEqual(world.center.days().count, 7)
        let again = await world.service.reconcile()
        XCTAssertFalse(again)
        // Two days later the window has moved on.
        world.now = Fx.at("2026-03-09", 6)
        await world.service.reconcile()
        XCTAssertEqual(world.center.pending.count, KeepAskingPlanner.budget)
        XCTAssertFalse(world.center.days().contains(today))
        XCTAssertEqual(world.center.other.count, 2)
    }

    func testWithoutPermissionNothingIsScheduled() async {
        let world = KeepAskingWorld([Fx.tablets()])
        world.center.allowed = false
        await world.service.reconcile()
        XCTAssertTrue(world.center.pending.isEmpty)
    }

    func testDeletingTheListTakesItsNotificationsAway() async {
        let world = KeepAskingWorld([Fx.tablets()])
        await world.service.reconcile()
        world.store.deleteAll()
        await world.service.reconcile()
        XCTAssertTrue(world.center.pending.isEmpty)
    }

    func testAnAnswerWhileTheListIsBeingReadIsNotUndone() async {
        let reminder = Fx.tablets()
        let world = KeepAskingWorld([reminder])
        await world.service.reconcile()
        world.center.whileReading = { world.service.settle(reminder.id, day: "2026-03-05", as: .done) }
        await world.service.reconcile()
        XCTAssertFalse(world.center.days().contains(today))
        XCTAssertTrue(world.center.days().contains("2026-03-06"))
    }

    // MARK: The buttons

    private func press(_ index: Int, _ subject: String?) -> NotificationActionPress {
        NotificationActionPress(categoryID: NotificationActionCatalog.askUntilDone.id,
                                actionID: NotificationActionCatalog.askUntilDone.actions[index].id, subject: subject)
    }

    func testAPressWorksWithOnlyTheStoreAndEndsThatDayAlone() async throws {
        let reminder = Fx.tablets()
        let world = KeepAskingWorld([reminder])
        await world.service.reconcile()
        world.now = Fx.at(today, 7, 26)
        world.center.delivered = [KeepAskingIdentity.identifier(reminder.id, day: today, index: 0)]
        // The app was not running: a new process opens the store and takes the press through the hub.
        let service = world.relaunched()
        let hub = NotificationActionHub()
        service.registerActions(on: hub)
        let request = try XCTUnwrap(world.center.pending.values.first { $0.identifier.contains(today) })
        let subject = request.content.userInfo[NotificationActionCatalog.subjectKey] as? String
        XCTAssertTrue(hub.route(press(0, subject)))
        // All of it before the handler returned.
        XCTAssertFalse(world.center.days().contains(today))
        XCTAssertTrue(world.center.delivered.isEmpty)
        XCTAssertEqual(KeepAskingStore(directory: world.folder).reminders.first?.outcome(on: today), .done)
        await service.reconcile()
        XCTAssertTrue(world.center.days().contains("2026-03-06"), "tomorrow still asks")
        XCTAssertFalse(world.center.days().contains(today))
    }

    func testStopForTodayAndDoneAreRecordedApart() {
        let reminder = Fx.tablets()
        let world = KeepAskingWorld([reminder])
        world.service.handle(press(1, KeepAskingIdentity.subject(reminder.id, day: today)))
        XCTAssertEqual(world.store.reminders[0].outcome(on: today), .stopped)
        XCTAssertEqual(KeepAskingService.outcome(forAction: "avenkin.done"), .done)
        XCTAssertEqual(KeepAskingService.outcome(forAction: "avenkin.stop-today"), .stopped)
    }

    func testAPressForSomethingElseChangesNothing() {
        let world = KeepAskingWorld([Fx.tablets()])
        world.service.handle(press(0, nil))
        world.service.handle(press(0, "\(UUID().uuidString).\(today)"))
        world.service.handle(NotificationActionPress(categoryID: "avenkin.ask-until-done", actionID: "other",
                                                     subject: KeepAskingIdentity.subject(world.store.reminders[0].id, day: today)))
        XCTAssertEqual(world.store.reminders[0].outcomes, [])
    }

    // MARK: The notification

    func testTheNotificationHasItsButtonsAndCarriesNoWords() throws {
        let reminder = Fx.tablets()
        let calendar = Fx.calendar()
        let asks = KeepAskingPlanner.asks(reminder, on: Fx.now, calendar: calendar)
        let words = KeepAskingWords(now: Fx.now, calendar: calendar)
        let request = KeepAskingNotification.request(for: asks[0], of: reminder, words: words)
        XCTAssertEqual(request.identifier, asks[0].identifier)
        XCTAssertEqual(request.content.categoryIdentifier, NotificationActionCatalog.askUntilDone.id)
        XCTAssertEqual(request.content.title, "Take your tablets")
        XCTAssertTrue(request.content.body.contains("8:15") || request.content.body.contains("08:15"), request.content.body)
        XCTAssertEqual(request.content.userInfo as? [String: String],
                       [NotificationActionCatalog.subjectKey: KeepAskingIdentity.subject(reminder.id, day: today)])
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(trigger.dateComponents, DateComponents(year: 2026, month: 3, day: 5, hour: 7, minute: 15, second: 20))
        XCTAssertFalse(trigger.repeats)
        let last = KeepAskingNotification.request(for: asks[6], of: reminder, words: words)
        XCTAssertNotEqual(last.content.body, request.content.body)
        XCTAssertNil(KeepAskingNotification.request(for: asks[0], of: reminder, atOnce: true, words: words).trigger)
    }

    // MARK: Saying it

    func testAnAskThatIsSaidLosesItsNotificationAndIsNotSaidTwice() async {
        let reminder = Fx.tablets()
        let world = KeepAskingWorld([reminder])
        await world.service.reconcile()
        var lines: [String] = []
        world.service.start(canSay: { true }, say: { line, _ in lines.append(line) })
        world.now = Fx.at(today, 7, 15, 1)
        await world.service.askAloud()
        await world.service.askAloud()
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasPrefix("Take your tablets."))
        let slot = KeepAskingIdentity.identifier(reminder.id, day: today, index: 0)
        XCTAssertNil(world.center.pending[slot])
        await world.service.reconcile()
        XCTAssertNil(world.center.pending[slot], "refilling the window does not bring it back")
        XCTAssertNotNil(world.center.pending[KeepAskingIdentity.identifier(reminder.id, day: today, index: 1)])
    }

    func testAnAskThatCannotBeSaidIsLeftToItsNotification() async {
        let reminder = Fx.tablets()
        let world = KeepAskingWorld([reminder])
        await world.service.reconcile()
        world.service.start(canSay: { false }, say: { _, _ in XCTFail("nobody can hear it") })
        world.now = Fx.at(today, 7, 15, 1)
        await world.service.askAloud()
        await world.service.reconcile()
        XCTAssertNotNil(world.center.pending[KeepAskingIdentity.identifier(reminder.id, day: today, index: 0)])
    }

    func testAnAskFoundLateOrAlreadyAnsweredIsNotSaid() async {
        let reminder = Fx.tablets()
        let world = KeepAskingWorld([reminder])
        world.service.start(canSay: { true }, say: { _, _ in XCTFail("not to be said") })
        world.now = Fx.at(today, 7, 15, 40)
        await world.service.askAloud()
        world.service.settle(reminder.id, day: today, as: .stopped)
        world.now = Fx.at(today, 7, 25, 1)
        await world.service.askAloud()
    }

    func testTheRequestToPostInsteadIsTheSameAskAtOnce() async {
        let reminder = Fx.tablets()
        let world = KeepAskingWorld([reminder])
        var posted: [UNNotificationRequest] = []
        world.service.start(canSay: { true }, say: { _, request in posted.append(request) })
        world.now = Fx.at(today, 7, 15, 1)
        await world.service.askAloud()
        XCTAssertEqual(posted.map(\.identifier), [KeepAskingIdentity.identifier(reminder.id, day: today, index: 0)])
        XCTAssertNil(posted[0].trigger)
        XCTAssertEqual(posted[0].content.categoryIdentifier, NotificationActionCatalog.askUntilDone.id)
    }

    // MARK: The end of a day

    func testAMissedDayIsRecordedOnceHoweverOftenItIsLookedAt() async {
        let world = KeepAskingWorld([Fx.tablets()])
        world.now = Fx.at(today, 9)
        world.service.closeMissed()
        await world.service.reconcile()
        world.service.closeMissed()
        XCTAssertEqual(world.store.reminders[0].outcomes.map(\.kind), [.missed])
    }

    // MARK: The background wake

    func testTheBackgroundWakeRefillsAndIsNotAskedForWithNothingToAsk() async {
        let world = KeepAskingWorld()
        XCTAssertNil(world.service.nextBackgroundWake(now: world.now))
        world.store.replace(with: [Fx.tablets()])
        XCTAssertEqual(world.service.nextBackgroundWake(now: world.now), world.now)
        let participant = world.service.backgroundParticipant()
        let first = await participant.run(world.now.addingTimeInterval(20))
        XCTAssertEqual(first, .didWork)
        XCTAssertEqual(participant.nextWake(world.now), world.now.addingTimeInterval(12 * 60 * 60))
        let second = await participant.run(world.now.addingTimeInterval(20))
        XCTAssertEqual(second, .nothingToDo)
    }
}

@MainActor
final class KeepAskingStoreTests: XCTestCase {
    private typealias Fx = KeepAskingFx
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("KeepAskingStore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private var file: URL { folder.appendingPathComponent("keep-asking.json") }
    private func open() -> KeepAskingStore {
        KeepAskingStore(directory: folder, backupDirectory: folder.appendingPathComponent("backup"))
    }

    func testEverythingComesBack() {
        let list = [Fx.tablets(outcomes: [KeepAskingOutcome(day: "2026-03-04", kind: .missed, at: Fx.now)]),
                    Fx.tablets("Send the invoice", days: .once(day: "2026-03-06")),
                    Fx.tablets("Water", days: .weekly(weekdays: [2, 5], except: ["2026-03-09"]))]
        XCTAssertTrue(open().replace(with: list))
        XCTAssertEqual(open().reminders, list)
    }

    func testADamagedFileIsRefusedAndNeverWrittenOver() throws {
        XCTAssertTrue(open().replace(with: [Fx.tablets(), Fx.tablets("Water")]))
        let whole = try XCTUnwrap(String(data: Data(contentsOf: file), encoding: .utf8))
        for damaged in ["not json", "[{}]", whole.replacingOccurrences(of: "\"interval\":10", with: "\"interval\":0"),
                        String(whole.dropLast(5))] {
            try Data(damaged.utf8).write(to: file)
            let store = open()
            XCTAssertTrue(store.isUnreadable)
            XCTAssertTrue(store.reminders.isEmpty)
            XCTAssertFalse(store.replace(with: [Fx.tablets("New")]))
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), damaged)
            XCTAssertEqual(store.forget(matching: "new"), 0)
        }
        let store = open()
        store.deleteAll()
        XCTAssertFalse(store.isUnreadable)
        XCTAssertTrue(store.replace(with: [Fx.tablets("New")]))
    }

    func testAnUnreadableListLeavesWhatIsPending() async throws {
        let reminder = Fx.tablets()
        XCTAssertTrue(open().replace(with: [reminder]))
        let center = FakeKeepAskingCenter()
        let service = KeepAskingService(store: open(), center: center)
        service.now = { Fx.now }
        service.calendar = { Fx.calendar() }
        await service.reconcile()
        let held = center.pending.count
        try Data("not json".utf8).write(to: file)
        let after = KeepAskingService(store: open(), center: center)
        await after.reconcile()
        XCTAssertEqual(center.pending.count, held)
        // The day the wearer answers still goes quiet, though it can't be written down.
        XCTAssertFalse(after.settle(reminder.id, day: "2026-03-05", as: .done))
        XCTAssertFalse(center.days().contains("2026-03-05"))
    }

    func testForgettingAPersonDropsTheRemindersThatNameThem() {
        let store = open()
        store.replace(with: [Fx.tablets("Call Priya back"), Fx.tablets("Water the lawn")])
        XCTAssertEqual(store.forget(matching: "priya"), 1)
        XCTAssertEqual(store.forget(matching: "law"), 0, "a whole word, not part of one")
        XCTAssertEqual(open().reminders.map(\.title), ["Water the lawn"])
    }
}
