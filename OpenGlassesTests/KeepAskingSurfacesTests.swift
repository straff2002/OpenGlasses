import XCTest
@testable import OpenGlasses

/// Where the keep-asking reminders meet the rest of the app (Plan LG): a press that launches the
/// app, the evening check-in, the screen's rows, and the tables `keep_asking` is entered in.
@MainActor
final class KeepAskingSurfacesTests: XCTestCase {
    private typealias Fx = KeepAskingFx
    private let today = "2026-03-05"

    // MARK: A press that launches the app

    private func press(_ category: String = NotificationActionCatalog.askUntilDone.id,
                       subject: String? = nil) -> NotificationActionResponse {
        .press(NotificationActionPress(categoryID: category, actionID: "avenkin.done", subject: subject))
    }

    func testAPressIsTakenBeforeThereIsARouter() {
        let reminder = Fx.tablets()
        let world = KeepAskingWorld([reminder])
        let hub = NotificationActionHub()
        world.service.registerActions(on: hub)
        let delegate = LaunchNotificationDelegate(hub: hub)
        delegate.receive(press(subject: KeepAskingIdentity.subject(reminder.id, day: today)), userInfo: [:], identifier: "a")
        XCTAssertEqual(world.store.reminders[0].outcome(on: today), .done)

        // And not a second time when the router comes.
        var routed = 0
        delegate.handOver(to: JobSendNotificationRouter(openTab: { _ in }, routeAction: { _ in routed += 1 }))
        XCTAssertEqual(routed, 0)
    }

    func testWhatItCannotTakeWaitsForTheRouter() {
        let delegate = LaunchNotificationDelegate(hub: NotificationActionHub())
        let tab: [AnyHashable: Any] = [JobSendNotifications.openTabKey: MainTab.job.rawValue]
        delegate.receive(.tap, userInfo: tab, identifier: "a")
        delegate.receive(press("avenkin.something-else"), userInfo: [:], identifier: "b")
        var tabs: [MainTab] = []
        var routed: [String] = []
        let router = JobSendNotificationRouter(openTab: { tabs.append($0) }, routeAction: { routed.append($0.categoryID) })
        delegate.handOver(to: router)
        XCTAssertEqual(tabs, [.job])
        XCTAssertEqual(routed, ["avenkin.something-else"])
        // Handed over once; anything later goes straight on.
        delegate.handOver(to: router)
        XCTAssertEqual(tabs, [.job])
        delegate.receive(.tap, userInfo: tab, identifier: "c")
        XCTAssertEqual(tabs, [.job, .job])
    }

    /// iOS gives the press that launched the app only to a delegate set before launch finishes.
    func testTheButtonsAreTakenInTheLaunchCallback() throws {
        let app = try source("OpenGlasses/Sources/App/OpenGlassesApp.swift")
        let launch = try XCTUnwrap(app.range(of: "didFinishLaunchingWithOptions"))
        let after = app[launch.upperBound...].prefix(1_500)
        XCTAssertTrue(after.contains("KeepAskingService.shared.registerActions(on: .shared)"))
        XCTAssertTrue(after.contains("LaunchNotificationDelegate.shared.install()"))
        XCTAssertTrue(after.contains("KeepAskingService.shared.backgroundParticipant()"))
    }

    // MARK: A spoken answer

    /// The app's own questions, a procedure and the task card come first; "intent-ignore" would drop
    /// a bare "done".
    func testASpokenAnswerComesAfterTheAppsQuestionsAndBeforeTheAssistant() throws {
        let app = try source("OpenGlasses/Sources/App/OpenGlassesApp.swift")
        let handler = try XCTUnwrap(app.range(of: #"VoiceCommandHandler(label: "keep-asking")"#)).lowerBound
        for earlier in ["procedure-no-model", "hud-launcher-select"] {
            XCTAssertLessThan(try XCTUnwrap(app.range(of: "VoiceCommandHandler(label: \"\(earlier)\")")).lowerBound, handler, earlier)
        }
        XCTAssertGreaterThan(try XCTUnwrap(app.range(of: #"VoiceCommandHandler(label: "intent-ignore")"#)).lowerBound, handler)
    }

    func testWhatIsSaidBackNamesTheReminder() {
        XCTAssertEqual(KeepAskingReply.acknowledgement(.done, title: "Take your tablets"), "Done: Take your tablets.")
        XCTAssertEqual(KeepAskingReply.acknowledgement(.stop, title: "Take your tablets"),
                       "I won't ask again today: Take your tablets.")
        let which = KeepAskingReply.which(["Take your tablets", "Send the invoice"])
        XCTAssertTrue(which.contains("Take your tablets") && which.contains("Send the invoice") && which.hasSuffix("?"), which)
    }

    // MARK: The evening check-in

    func testOnlyADayMissedInTheLastDayIsAnOpenLoop() {
        let evening = Fx.at(today, 21)
        func reminder(_ title: String, _ outcomes: [(String, KeepAskingOutcome.Kind, Date)]) -> KeepAskingReminder {
            Fx.tablets(title, outcomes: outcomes.map { KeepAskingOutcome(day: $0.0, kind: $0.1, at: $0.2) })
        }
        let missed = reminder("Take your tablets", [("2026-03-04", .missed, Fx.at("2026-03-04", 8, 25)),
                                                    (today, .missed, Fx.at(today, 8, 25))])
        let loops = OpenLoopKeepAsking.loops([
            missed, reminder("Water", [(today, .done, Fx.at(today, 7, 20))]),
            reminder("Invoice", [(today, .stopped, Fx.at(today, 7, 20))]), reminder("Bins", []),
        ], now: evening)
        XCTAssertEqual(loops.map(\.title), ["Take your tablets"])
        XCTAssertEqual(loops.map(\.source), [.askAgain])
        XCTAssertEqual(loops.map(\.action), [.dismiss])
        XCTAssertEqual(loops.map(\.since), [Fx.at(today, 8, 25)])
        XCTAssertEqual(loops.map(\.id), [OpenLoopKeepAsking.id(for: missed.id, day: today)])
        XCTAssertEqual(WaitingOnYouText.detail(loops[0]), "Not confirmed")
    }

    func testTheReaderRecordsAMissTheAppWasClosedForAndSaysWhenItCannotRead() async throws {
        let world = KeepAskingWorld([Fx.tablets()])
        world.now = Fx.at(today, 21)
        let reader = KeepAskingLoopReader(service: { world.service })
        let reading = await reader.readOpenLoops(now: world.now, calendar: Fx.calendar())
        guard case .read(let loops) = reading else { return XCTFail("expected a reading") }
        XCTAssertEqual(loops.map(\.title), ["Take your tablets"])

        try Data("not json".utf8).write(to: world.folder.appendingPathComponent("keep-asking.json"))
        let service = world.relaunched()
        let broken = await KeepAskingLoopReader(service: { service }).readOpenLoops(now: world.now, calendar: Fx.calendar())
        XCTAssertEqual(broken, .unavailable)
    }

    // MARK: The screen

    func testARowSaysWhenItNextAsksAndOffersTheAnswersOnlyWhileAsking() {
        let calendar = Fx.calendar()
        let before = KeepAskingRow(Fx.tablets(), now: Fx.now, calendar: calendar)
        XCTAssertFalse(before.isAsking)
        XCTAssertTrue(before.schedule.hasPrefix("Weekdays, "), before.schedule)
        XCTAssertTrue(before.status.hasPrefix("Next: Today, "), before.status)
        let during = KeepAskingRow(Fx.tablets(), now: Fx.at(today, 7, 30), calendar: calendar)
        XCTAssertTrue(during.isAsking)
        XCTAssertEqual(during.today, today)
        XCTAssertEqual(during.status, "Asking now")
        let answered = Fx.tablets(outcomes: [KeepAskingOutcome(day: today, kind: .done, at: Fx.at(today, 7, 20))])
        let after = KeepAskingRow(answered, now: Fx.at(today, 7, 30), calendar: calendar)
        XCTAssertFalse(after.isAsking)
        XCTAssertTrue(after.status.hasPrefix("Next: Tomorrow, "), after.status)
    }

    func testAFinishedOneOffSaysHowItEnded() {
        func row(_ kind: KeepAskingOutcome.Kind) -> KeepAskingRow {
            KeepAskingRow(Fx.tablets(days: .once(day: today), outcomes: [KeepAskingOutcome(day: today, kind: kind, at: Fx.now)]),
                          now: Fx.at(today, 12), calendar: Fx.calendar())
        }
        XCTAssertEqual(row(.done).status, "Done")
        XCTAssertEqual(row(.missed).status, "Not confirmed")
        XCTAssertEqual(row(.stopped).status, "Finished")
        XCTAssertTrue(row(.done).schedule.hasPrefix("Today, "))
    }

    // MARK: The tables

    func testTheToolIsRegisteredForEveryone() throws {
        let registry = NativeToolRegistry(locationService: LocationService())
        let tool = try XCTUnwrap(registry.tool(named: "keep_asking"))
        XCTAssertNotEqual(ToolEffectClassifier.nativeClass(name: tool.name, args: ["action": "add"],
                                                           semantics: tool.executionSemantics), .readOnly)
        XCTAssertTrue(ToolEffectClassifier.isReadAction(tool: "keep_asking", args: ["action": "list"]))
        for action in ["add", "done", "stop_today", "remove"] {
            XCTAssertFalse(ToolEffectClassifier.isReadAction(tool: "keep_asking", args: ["action": action]), action)
        }
    }

    /// Medical mode, a job held to its manuals, a private conversation and no signal: as `reminder`.
    func testItIsGatedAsTheReminderToolIs() {
        XCTAssertEqual(Config.hipaaDisabledTools.contains("keep_asking"), Config.hipaaDisabledTools.contains("reminder"))
        XCTAssertEqual(VaultOnlyPolicy.isSealed(tool: "keep_asking"), VaultOnlyPolicy.isSealed(tool: "reminder"))
        XCTAssertEqual(FieldToolProfile.names.contains("keep_asking"), FieldToolProfile.names.contains("reminder"))
        XCTAssertEqual(PrivateToolRule.kinds["keep_asking"], PrivateToolRule.kinds["reminder"])
        XCTAssertEqual(OfflineToolPolicy.availability(of: "keep_asking"), .local)
        XCTAssertEqual(PrivateSpanCheck.privateOutputTools["keep_asking"], .reminders)
        XCTAssertFalse(Config.internetRequiringTools.contains("keep_asking"))
    }

    func testTheTrailSaysWhatWasTried() {
        XCTAssertEqual(ActivityTitler.title(tool: "keep_asking", actionKey: "done", effectClass: .write)?.title,
                       "Tried to mark something done and stop asking")
        XCTAssertNil(ActivityTitler.title(tool: "keep_asking", actionKey: "list", effectClass: .write))
    }

    func testTheWordsForItReachTheSmallerModels() {
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "Keep reminding me until I've sent it").first, "keep_asking")
        XCTAssertTrue(AppleEverydayAction.isAsked(tool: "keep_asking", isRead: false, turn: "I've done it"))
        XCTAssertFalse(AppleEverydayAction.isAsked(tool: "keep_asking", isRead: false, turn: "Good morning"))
        XCTAssertTrue(LLMService.localSafeTools.contains("keep_asking"))
    }

    /// "I'll keep reminding you" is kept when this tool made it true, and a refusal backs nothing.
    func testARefusalIsNotTakenForASavedReminder() {
        for refusal in ["Not set. It couldn't be saved on this phone.", "What time should I first ask?",
                        "Which one? Nothing was changed. A (id 1).", KeepAskingTool.unreadable] {
            XCTAssertTrue(CloudActionClaim.isRefusal(.init(name: "keep_asking", ran: true, resultText: refusal)), refusal)
        }
        XCTAssertFalse(CloudActionClaim.isRefusal(.init(name: "keep_asking", ran: true, resultText: "Set: Take your tablets.")))
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(path), encoding: .utf8)
    }
}
