import XCTest
@testable import OpenGlasses

/// A tester's Lennox job (build 497): a measurement closed a repair, the repair was then recorded
/// twice, and the test run that proved it never reached the report.
///
/// Headless: the technician's words are injected, so each case replays the tester's own sentence.
@MainActor
final class TaskCompletionGateTests: XCTestCase {

    private var tempRoot: URL!
    /// The newest session's own folder: a service brings back the job left open in its folder.
    private var sessionsRoot: URL!
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskCompletionGateTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    private func liveSession() throws -> FieldSessionService {
        sessionsRoot = tempRoot.appendingPathComponent("sessions-\(UUID().uuidString)")
        let service = FieldSessionService(sessionsRoot: sessionsRoot)
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil, jobReference: "1027")
        return service
    }

    private let replace = "Replace the open hot-surface ignitor"

    // MARK: - The words

    func testAMeasurementIsNotARepair() {
        XCTAssertFalse(TaskCompletionStatement.states(
            "Measured the igniter and it shows me an open circuit", completing: replace))
        XCTAssertFalse(TaskCompletionStatement.states(
            "Igniter measurement shows me open circuit", completing: replace))
    }

    func testTheTestersRepairSentencesCloseIt() {
        XCTAssertTrue(TaskCompletionStatement.states("To test it out replaced", completing: replace))
        XCTAssertTrue(TaskCompletionStatement.states(
            "Igniter replaced what's the procedure to test it out", completing: replace))
        XCTAssertTrue(TaskCompletionStatement.states("swapped it for the new one", completing: replace))
        XCTAssertTrue(TaskCompletionStatement.states("put a new one in", completing: replace))
        XCTAssertTrue(TaskCompletionStatement.states("that's done", completing: replace))
        XCTAssertTrue(TaskCompletionStatement.states("checked it, all good",
                                                     completing: "Check the pressure switch tubing"))
    }

    func testDeniedOrFutureWorkDoesNotCloseIt() {
        XCTAssertFalse(TaskCompletionStatement.states("I haven't replaced it yet", completing: replace))
        XCTAssertFalse(TaskCompletionStatement.states("it needs to be replaced", completing: replace))
        XCTAssertFalse(TaskCompletionStatement.states("not done", completing: replace))
        XCTAssertFalse(TaskCompletionStatement.states("should I replace it", completing: replace))
    }

    func testPastFormsOfTitleVerbs() {
        XCTAssertTrue(TaskCompletionStatement.pastForms(of: "replace").contains("replaced"))
        XCTAssertTrue(TaskCompletionStatement.pastForms(of: "check").contains("checked"))
        XCTAssertTrue(TaskCompletionStatement.pastForms(of: "plug").contains("plugged"))
        XCTAssertTrue(TaskCompletionStatement.pastForms(of: "tidy").contains("tidied"))
        XCTAssertTrue(TaskCompletionStatement.pastForms(of: "tighten").contains("tightened"))
    }

    func testAPassedCheckNeedsAPass() {
        let said = "OK the test run bus just fine the furnace is working so prepare the report and close the job"
        XCTAssertTrue(TaskCompletionStatement.statesPassedCheck(said))
        XCTAssertTrue(TaskCompletionStatement.mentionsCheck(said))
        XCTAssertFalse(TaskCompletionStatement.statesPassedCheck("it's still not working"))
        XCTAssertFalse(TaskCompletionStatement.mentionsCheck("the customer is fine with the quote"))
    }

    func testTheTwoReplacementTitlesAreTheSameWork() {
        XCTAssertTrue(TaskTitleMatch.isSameWork(replace, "Replace hot-surface ignitor"))
        XCTAssertTrue(TaskTitleMatch.isSameWork("Replace the igniter", "Replaced ignitor"))
        XCTAssertFalse(TaskTitleMatch.isSameWork(replace, "Check the hot-surface ignitor"))
        XCTAssertFalse(TaskTitleMatch.isSameWork(replace, "Replace the flame sensor"))
    }

    /// Titles alike but for what they number are different work, in figures or in words.
    func testTitlesThatNumberDifferentThingsAreDifferentWork() {
        let different = [
            ("Replace the zone 1 valve", "Replace the zone 2 valve"), ("Replace zone one valve", "Replace the zone 2 valve"),
            ("Replace valve one", "Replace valve 2"), ("Replace contactor K1", "Replace contactor K2"),
            ("Service RTU-1", "Service RTU-2"), ("Check zone 1", "Check zone 2"),
            ("Replace the zone 1 valve on unit 2", "Replace the zone 2 valve on unit 1"),
            ("Replace valve 1", "Replace valves 1 and 2"), ("Replace the zone 1 valve", "Replace the zone 1 and zone 2 valves"),
            ("Replace the 45/5 capacitor", "Replace the 35/5 capacitor"),
            ("Replace the first-stage gas valve solenoid coil", "Replace the second-stage gas valve solenoid coil"),
        ]
        for (a, b) in different {
            XCTAssertFalse(TaskTitleMatch.isSameWork(a, b), "\(a) / \(b)")
            XCTAssertFalse(TaskTitleMatch.isSameWork(b, a), "\(b) / \(a)")
        }
    }

    /// The same number said another way, a number only one title gives, a spelling and a part's
    /// condition all still match.
    func testTheSameWorkSaidAnotherWayStillMatches() {
        let same = [
            ("Replace the zone two valve", "Replace the faulty zone 2 valve"), ("Replace zone one valve", "Replace the zone 1 valve"),
            ("Replace the zone twelve valve", "Replace the zone 12 valve"), ("Replace contactor K1", "Replace the K1 contactor"),
            ("Replace the zone 1 valve on unit 2", "Replace the unit 2 zone 1 valve"),
            ("Replace the 45/5 capacitor", "Replace the capacitor 45/5"), ("Replace the 45/5 capacitor", "Replace the capacitor"),
            ("Replace the 24V transformer", "Replace the 24 V transformer"), ("Replace filter 01", "Replace filter 1"),
            ("Replace one valve", "Replace the valve"), ("Replace the open ignitor", "Replace the igniter"),
            ("Replace the faulty flame sensor", "Replaced the flame sensor"),
        ]
        for (a, b) in same {
            XCTAssertTrue(TaskTitleMatch.isSameWork(a, b), "\(a) / \(b)")
            XCTAssertTrue(TaskTitleMatch.isSameWork(b, a), "\(b) / \(a)")
        }
    }

    func testATitleThatCouldBeEitherNumberedTaskMatchesBoth() {
        let zones = ["Replace the zone 1 valve", "Replace the zone 2 valve"]
        XCTAssertEqual(TaskTitleMatch.matches("Replace the zone valve", in: zones), [0, 1])
        XCTAssertEqual(TaskTitleMatch.matches("Replace the zone one valve", in: zones), [0])
        XCTAssertEqual(TaskTitleMatch.matches("Replace the zone 3 valve", in: zones), [])
        XCTAssertEqual(TaskTitleMatch.matches("Replace the zone valve", in: [zones[0], "Replace the faulty zone valve", zones[1]]),
                       [1], "one with no number either is the one meant")
        XCTAssertEqual(TaskTitleMatch.matches("Replace the zone 1 valve", in: [zones[0], "Replace the zone valve"]), [0])
        XCTAssertEqual(TaskTitleMatch.matches("Replace igniter", in: ["Replace the ignitor", "Replace the open igniter"]), [1])
    }

    // MARK: - The task tool

    func testASecondNumberedTaskIsAddedBesideTheFirst() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { nil })
        for verb in ["add", "plan"] {
            for zone in ["1", "2"] {
                let title = "\(verb == "add" ? "Replace" : "Clean") the zone \(zone) valve"
                let reply = try await tool.execute(args: ["verb": verb, "title": title])
                XCTAssertTrue(reply.hasPrefix("Added \(title)"), reply)
            }
        }
        let titles = ["Replace the zone 1 valve", "Replace the zone 2 valve", "Clean the zone 1 valve", "Clean the zone 2 valve"]
        XCTAssertEqual(service.activeSession?.tasks.map(\.title), titles)

        // Each is still itself when it is said again, and its status is its own.
        let again = try await tool.execute(args: ["verb": "add", "title": "Replace the faulty zone two valve"])
        XCTAssertTrue(again.hasPrefix("'Replace the zone 2 valve' is already on this job"), again)
        _ = try await tool.execute(args: ["verb": "done", "task_id": titles[0]])
        let finished = try await tool.execute(args: ["verb": "add", "title": "Replace the zone 1 valve"])
        XCTAssertTrue(finished.contains("already on this job as done"), finished)
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.done, .inProgress, .accepted, .accepted])
        XCTAssertEqual(service.activeSession?.tasks.map(\.title), titles)
    }

    /// "The zone valve" could be either one, so it starts, adds and recommends nothing.
    func testATitleThatCouldBeEitherTaskAsksAndChangesNothing() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { nil })
        for zone in ["1", "2"] {
            _ = try await tool.execute(args: ["verb": "plan", "title": "Replace the zone \(zone) valve"])
        }
        let before = service.activeSession?.tasks
        let both = "'Replace the zone valve' could be 'Replace the zone 1 valve' (accepted) or "
            + "'Replace the zone 2 valve' (accepted), already on this job."
        for verb in ["add", "plan"] {
            let reply = try await tool.execute(args: ["verb": verb, "title": "Replace the zone valve"])
            XCTAssertTrue(reply.hasPrefix(both), reply)
        }
        let proposed = try await ProposeTaskTool(sessionService: service)
            .execute(args: ["title": "Replace the zone valve", "citation": "Service Manual p. 1"])
        XCTAssertTrue(proposed.hasPrefix(both), proposed)
        XCTAssertEqual(service.activeSession?.tasks, before)
    }

    func testASecondNumberedRecommendationIsRecorded() async throws {
        let service = try liveSession()
        let propose = ProposeTaskTool(sessionService: service)
        for zone in ["1", "2"] {
            let reply = try await propose.execute(args: ["title": "Replace the zone \(zone) valve", "citation": "Service Manual p. 1"])
            XCTAssertTrue(reply.contains("I recommend Replace the zone \(zone) valve"), reply)
        }
        let repeated = try await propose.execute(args: ["title": "Replace the faulty zone 2 valve", "citation": "Service Manual p. 1"])
        XCTAssertTrue(repeated.contains("not recommended again"), repeated)
        XCTAssertEqual(service.activeSession?.tasks.map(\.title), ["Replace the zone 1 valve", "Replace the zone 2 valve"])
    }

    /// Closing a task that isn't on the job was told it was "already done" when only its number
    /// differed from the one just closed.
    func testClosingAnotherNumberedTaskIsNotARepeatOfTheLastClose() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "I replaced the zone 1 valve" }, currentTurn: { 1 })
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the zone 1 valve"])
        _ = try await tool.execute(args: ["verb": "done", "task_id": "Replace the zone 1 valve"])
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.done])

        let repeated = try await tool.execute(args: ["verb": "done", "task_id": "Replace zone 1 valve"])
        XCTAssertTrue(repeated.contains("closed earlier this turn"), repeated)
        let other = try await tool.execute(args: ["verb": "done", "task_id": "Replace the zone 2 valve"])
        XCTAssertFalse(other.contains("already done"), other)
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.done])
    }

    func testAConfirmedPlanIsQueuedOnceWithoutStartingWork() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "Correct" })
        let reply = try await tool.execute(args: ["verb": "plan", "title": "Replace the igniter"])
        XCTAssertTrue(reply.contains("as planned"), reply)
        _ = try await tool.execute(args: ["verb": "plan", "title": "Replace hot-surface ignitor"])
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.accepted])
        XCTAssertNil(service.activeTask)
        XCTAssertNil(service.activeSession?.tasks.first?.completedAt)

        _ = try await tool.execute(args: ["verb": "start"])
        XCTAssertEqual(service.activeTask?.status, .inProgress)
    }

    func testAReadingDoesNotCloseTheRepairButTheRepairDoes() async throws {
        let service = try liveSession()
        var said = "Measured the igniter and it shows me an open circuit"
        let tool = TaskTool(sessionService: service, currentUtterance: { said })
        _ = try await ProposeTaskTool(sessionService: service).execute(args: [
            "title": replace, "citation": "SLP99UHVK Service Manual, page 20"])
        _ = try await tool.execute(args: ["verb": "accept"])

        let refused = try await tool.execute(args: ["verb": "done",
                                                    "completion_note": "Replaced hot-surface ignitor"])
        XCTAssertTrue(refused.hasPrefix("Not closed"), refused)
        XCTAssertEqual(service.activeSession?.tasks.first?.status, .inProgress)
        XCTAssertNil(service.activeSession?.tasks.first?.completionNote)

        said = "To test it out replaced"
        let closed = try await tool.execute(args: ["verb": "done", "completion_note": "Replaced"])
        XCTAssertTrue(closed.hasPrefix("Closed"), closed)
        XCTAssertEqual(service.activeSession?.tasks.first?.status, .done)
    }

    func testNoWordsLeavesTheGateOutOfTheWay() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { nil })
        _ = try await tool.execute(args: ["verb": "add", "title": "Cleaned the condensate trap"])
        let closed = try await tool.execute(args: ["verb": "done"])
        XCTAssertTrue(closed.hasPrefix("Closed"), closed)
    }

    func testTheSameRepairIsNotAddedTwice() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "Igniter replaced" })
        _ = try await tool.execute(args: ["verb": "add", "title": replace])
        _ = try await tool.execute(args: ["verb": "done"])

        let reply = try await tool.execute(args: ["verb": "add", "title": "Replace hot-surface ignitor"])
        XCTAssertTrue(reply.contains("already on this job as done"), reply)
        XCTAssertEqual(service.activeSession?.tasks.count, 1)
    }

    func testAddingWorkAlreadyRecommendedStartsTheRecommendation() async throws {
        let service = try liveSession()
        _ = try await ProposeTaskTool(sessionService: service).execute(args: [
            "title": replace, "citation": "SLP99UHVK Service Manual, page 20"])
        let reply = try await TaskTool(sessionService: service, currentUtterance: { nil })
            .execute(args: ["verb": "add", "title": "Replace hot-surface ignitor"])
        XCTAssertTrue(reply.contains("started rather than added again"), reply)
        XCTAssertEqual(service.activeSession?.tasks.count, 1)
        XCTAssertEqual(service.activeSession?.tasks.first?.status, .inProgress)
    }

    func testTheSameRecommendationIsNotMadeTwice() async throws {
        let service = try liveSession()
        let propose = ProposeTaskTool(sessionService: service)
        _ = try await propose.execute(args: ["title": replace, "citation": "SLP99UHVK Service Manual, page 20"])
        let reply = try await propose.execute(args: ["title": "Replace hot-surface ignitor",
                                                     "citation": "SLP99UHVK Service Manual, page 20"])
        XCTAssertTrue(reply.contains("not recommended again"), reply)
        XCTAssertEqual(service.activeSession?.tasks.count, 1)
    }

    // MARK: - The same close twice (build 802)

    private static let alreadyDone = "'Replace the igniter' is already done: it was closed earlier this turn. "
        + "This call changed nothing. Do not ask whether it was finished."

    /// The work a repeat must leave exactly as it was, and what the job logged.
    private func snapshot(_ service: FieldSessionService) throws -> (tasks: [FieldSession.Task], log: String) {
        let session = try XCTUnwrap(service.activeSession)
        let log = try String(contentsOf: sessionsRoot.appendingPathComponent("\(session.id)/log.jsonl"),
                             encoding: .utf8)
        return (session.tasks, log)
    }

    private func propose(_ title: String, on service: FieldSessionService) async throws {
        _ = try await ProposeTaskTool(sessionService: service).execute(args: [
            "title": title, "citation": "Test Unit Service Manual, page 4"])
    }

    func testARepeatedDoneSaysTheTaskIsAlreadyDoneAndChangesNothing() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "I replaced the igniter" }, currentTurn: { 1 })
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        let closed = try await tool.execute(args: ["verb": "done", "completion_note": "New one fitted"])
        XCTAssertEqual(closed, "Closed Replace the igniter as done. Noted: New one fitted.")
        let before = try snapshot(service)
        let id = try XCTUnwrap(before.tasks.first?.id)

        let repeats: [[String: Any]] = [
            [:], ["completion_note": "Something else"], ["verified": true], ["task_id": id],
            ["task_id": "replace the igniter"], ["task_id": "Replace igniter"],
            ["task_id": "Replace the igniter", "verified": true],
        ]
        for repeated in repeats {
            let reply = try await tool.execute(args: repeated.merging(["verb": "done"]) { old, _ in old })
            XCTAssertEqual(reply, Self.alreadyDone, "\(repeated)")
        }
        let again = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        XCTAssertTrue(again.contains("already on this job as done"), again)
        let readBack = try await tool.execute(args: ["read_back": true])
        XCTAssertTrue(readBack.contains("Replace the igniter"), readBack)

        let after = try snapshot(service)
        XCTAssertEqual(after.tasks, before.tasks, "no new note, time or task")
        XCTAssertEqual(after.log, before.log, "no second event")
    }

    /// The serious one: the words that closed the first task pass for another, so a repeat marked
    /// a recommendation, a plan or other running work as done.
    func testARepeatedDoneNeverClosesAnotherTask() async throws {
        enum Waiting { case recommended, planned, running }
        let cases: [(Waiting, String, String)] = [
            (.recommended, "Replace the flame sensor", "I replaced the igniter"),
            (.recommended, "Check the flame sensor", "that's done"),
            (.recommended, "Check the flame sensor", "I replaced the igniter"),
            (.planned, "Replace the flame sensor", "I replaced the igniter"),
            (.planned, "Clean the trap", "that's done"),
            (.planned, "Clean the trap", "I replaced the igniter"),
            (.running, "Clean the trap", "that's done"),
        ]
        for (waiting, title, said) in cases {
            let service = try liveSession()
            let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { 1 })
            switch waiting {
            case .recommended: try await propose(title, on: service)
            case .planned: _ = try await tool.execute(args: ["verb": "plan", "title": title])
            case .running: _ = try await tool.execute(args: ["verb": "add", "title": title])
            }
            _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
            let closed = try await tool.execute(args: ["verb": "done"])
            XCTAssertEqual(closed, "Closed Replace the igniter as done.")
            let before = try snapshot(service)

            let status = switch waiting {
            case .recommended: "recommended"
            case .planned: "accepted"
            case .running: "in progress"
            }
            let repeats: [[String: Any]] = [["verb": "done"], ["verb": "done", "verified": true],
                                            ["verb": "done", "task_id": "Replace the igniter"]]
            for repeated in repeats {
                let reply = try await tool.execute(args: repeated)
                XCTAssertEqual(reply, Self.alreadyDone + " Still open: '\(title)' (\(status)). If the technician "
                               + "said the same of one of these, call 'done' with its title as task_id.",
                               "\(title), \(said), \(repeated)")
            }
            let after = try snapshot(service)
            XCTAssertEqual(after.tasks, before.tasks, "\(title), \(said)")
            XCTAssertEqual(after.log, before.log, "\(title), \(said)")
        }
    }

    func testTheOtherTaskClosesWhenItIsNamed() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "both of those are replaced" },
                            currentTurn: { 1 })
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the flame sensor"])
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        _ = try await tool.execute(args: ["verb": "done"])
        let closed = try await tool.execute(args: ["verb": "done", "task_id": "replace the flame sensor"])
        XCTAssertEqual(closed, "Closed Replace the flame sensor as done.")
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.done, .done])
    }

    func testWorkAddedOrStartedAfterTheCloseStillCloses() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service,
                            currentUtterance: { "replaced the igniter, cleaned the trap, checked the sensor" },
                            currentTurn: { 1 })
        try await propose("Check the flame sensor", on: service)
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        _ = try await tool.execute(args: ["verb": "done"])
        _ = try await tool.execute(args: ["verb": "add", "title": "Clean the trap"])
        let added = try await tool.execute(args: ["verb": "done"])
        XCTAssertEqual(added, "Closed Clean the trap as done.")
        _ = try await tool.execute(args: ["verb": "accept"])
        let started = try await tool.execute(args: ["verb": "done"])
        XCTAssertEqual(started, "Closed Check the flame sensor as done.")
    }

    func testALaterTurnsDoneIsNotARepeat() async throws {
        let service = try liveSession()
        var turn = 1
        var said = "I replaced the igniter"
        let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { turn })
        try await propose("Check the flame sensor", on: service)
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        _ = try await tool.execute(args: ["verb": "done"])

        turn = 2
        said = "I checked the flame sensor too"
        let next = try await tool.execute(args: ["verb": "done"])
        XCTAssertEqual(next, "Closed Check the flame sensor as done.")

        turn = 3
        let nothing = try await tool.execute(args: ["verb": "done"])
        XCTAssertTrue(nothing.contains("Nothing is in progress"), nothing)
    }

    /// The gate spoke first, so a task the record had as done was "not done: it stays done. Close
    /// it when they tell you the work is finished."
    func testATaskAlreadyClosedSaysSoWhateverWasSaid() async throws {
        let service = try liveSession()
        var said = "I replaced the igniter"
        var turn = 1
        let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { turn })
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        _ = try await tool.execute(args: ["verb": "done"])
        turn = 2
        said = "what's next"
        for verified in [false, true] {
            let reply = try await tool.execute(args: ["verb": "done", "task_id": "Replace the igniter",
                                                      "verified": verified])
            XCTAssertEqual(reply, "'Replace the igniter' is already done.")
        }
        _ = try await tool.execute(args: ["verb": "add", "title": "Clean the trap"])
        _ = try await tool.execute(args: ["verb": "abandon"])
        let abandoned = try await tool.execute(args: ["verb": "done", "task_id": "Clean the trap"])
        XCTAssertEqual(abandoned, "'Clean the trap' is already abandoned.")
    }

    func testARepeatStillSaysACheckIsOwedAndTheCheckStillCloses() async throws {
        for said in ["I replaced the igniter", "that's done"] {
            let service = try liveSession()
            let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { 1 })
            _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
            try service.requireVerification(taskId: try XCTUnwrap(service.activeTask?.id),
                                            VerificationRequirement(instruction: "Run a full heat cycle."))
            _ = try await tool.execute(args: ["verb": "done"])
            let reply = try await tool.execute(args: ["verb": "done"])
            XCTAssertEqual(reply, Self.alreadyDone + " Still to verify: Verify: run a full heat cycle. "
                           + VerificationRequirement.notYetVerified
                           + " When they say a check passed, call 'done' with its title as task_id and verified "
                           + "true.", said)
            let refused = try await tool.execute(args: ["verb": "done", "verified": true])
            XCTAssertTrue(refused.hasPrefix("Not closed"), refused)
            XCTAssertEqual(service.activeSession?.openVerifications.count, 1, said)
        }
        // The fix and its check in one turn: the second close is the check's.
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "replaced the igniter and it works" },
                            currentTurn: { 1 })
        try await propose("Replace the flame sensor", on: service)
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        try service.requireVerification(taskId: try XCTUnwrap(service.activeTask?.id),
                                        VerificationRequirement(instruction: "Run a full heat cycle."))
        _ = try await tool.execute(args: ["verb": "done"])
        let check = try await tool.execute(args: ["verb": "done", "verified": true])
        XCTAssertEqual(check, "Closed Verify: run a full heat cycle as done.")
        let again = try await tool.execute(args: ["verb": "done", "verified": true])
        XCTAssertTrue(again.hasPrefix("'Verify: run a full heat cycle' is already done"), again)
        XCTAssertEqual(service.latestRecommendation?.title, "Replace the flame sensor", "still waiting")
    }

    /// "It works", said of the igniter, passed an earlier repair's check when the close was
    /// repeated with `verified`, and closed other running work that had a check of its own.
    func testARepeatMarkedVerifiedPassesNoOtherCheck() async throws {
        for earlierFixIsDone in [true, false] {
            let service = try liveSession()
            let tool = TaskTool(sessionService: service,
                                currentUtterance: { "cleaned the coil, replaced the igniter and it works" },
                                currentTurn: { 1 })
            _ = try await tool.execute(args: ["verb": "add", "title": "Clean the coil"])
            try service.requireVerification(taskId: try XCTUnwrap(service.activeTask?.id),
                                            VerificationRequirement(instruction: "Check the frost pattern."))
            if earlierFixIsDone { _ = try await tool.execute(args: ["verb": "done"]) }
            _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
            _ = try await tool.execute(args: ["verb": "done"])
            let before = try snapshot(service)

            let reply = try await tool.execute(args: ["verb": "done", "verified": true])
            XCTAssertTrue(reply.hasPrefix(Self.alreadyDone + " Still to verify: "), reply)
            let after = try snapshot(service)
            XCTAssertEqual(after.tasks, before.tasks)
            XCTAssertEqual(after.log, before.log)
            XCTAssertEqual(service.activeSession?.openVerifications.count, 1)

            let check = try XCTUnwrap(service.activeSession?.openVerifications.first?.title)
            let named = try await tool.execute(args: ["verb": "done", "verified": true, "task_id": check])
            XCTAssertEqual(named, "Closed \(check) as done.")
        }
    }

    func testARepeatedAbandonGivesUpOneTaskAndIsNotDone() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "forget that one, the trap's done" },
                            currentTurn: { 1 })
        try await propose("Check the flame sensor", on: service)
        _ = try await tool.execute(args: ["verb": "add", "title": "Clean the trap"])
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        _ = try await tool.execute(args: ["verb": "abandon"])
        let reply = try await tool.execute(args: ["verb": "abandon"])
        XCTAssertTrue(reply.hasPrefix("'Replace the igniter' is already abandoned: it was closed earlier this turn. "
                                      + "This call changed nothing. It was given up, not done. Still open: "), reply)
        XCTAssertFalse(reply.contains("Do not ask"), reply)
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.recommended, .inProgress, .abandoned])
        // "Done" after it is another decision, about the work still running.
        let done = try await tool.execute(args: ["verb": "done"])
        XCTAssertEqual(done, "Closed Clean the trap as done.")
    }

    /// A refused close is no close: trying again is judged by the words, as before.
    func testARefusedCloseIsNotTakenForARepeat() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "the igniter is open" }, currentTurn: { 1 })
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        for _ in 0..<2 {
            let reply = try await tool.execute(args: ["verb": "done"])
            XCTAssertTrue(reply.hasPrefix("Not closed"), reply)
        }
        XCTAssertEqual(service.activeTask?.title, "Replace the igniter")
    }

    /// A live session has no captured words, so no gate and no turn to compare. Work that was
    /// already waiting has to be named, and nothing calls the second close a repeat.
    func testWithNoTurnTheSecondTaskHasToBeNamed() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { nil }, currentTurn: { nil })
        try await propose("Check the flame sensor", on: service)
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        _ = try await tool.execute(args: ["verb": "done"])
        let reply = try await tool.execute(args: ["verb": "done"])
        XCTAssertEqual(reply, "Nothing changed: no task was named, and 'Check the flame sensor' was already on this "
                       + "job (recommended) when 'Replace the igniter' was closed. If the technician means "
                       + "'Check the flame sensor', call 'done' with its title as task_id.")
        XCTAssertEqual(service.latestRecommendation?.title, "Check the flame sensor")
        let named = try await tool.execute(args: ["verb": "done", "task_id": "Check the flame sensor"])
        XCTAssertEqual(named, "Closed Check the flame sensor as done.")
        let nothing = try await tool.execute(args: ["verb": "done"])
        XCTAssertTrue(nothing.contains("Nothing is in progress"), nothing)
        let already = try await tool.execute(args: ["verb": "done", "task_id": "Replace the igniter"])
        XCTAssertEqual(already, "'Replace the igniter' is already done.")
    }

    /// Another job's close is no reason to hold this one's.
    func testACloseOnAnotherJobIsNotARepeat() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "that's done" }, currentTurn: { 1 })
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        _ = try await tool.execute(args: ["verb": "done"])
        _ = try service.endSession(outcome: .resolved)
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil, jobReference: "1028")
        let reply = try await tool.execute(args: ["verb": "done"])
        XCTAssertTrue(reply.contains("Nothing is in progress"), reply)
    }

    // MARK: - The task the words are about

    /// "I replaced the igniter" closed "Replace the flame sensor": the gate compared the verbs.
    func testWordsAboutAnotherPartCloseNoWaitingTask() async throws {
        for planned in [false, true] {
            for said in ["I replaced the igniter", "igniter replaced", "I replaced the igniter, that's done",
                         "put a new igniter in", "finished replacing the igniter",
                         "replaced the igniter and the flame sensor looks fine"] {
                for named in [false, true] {
                    let service = try liveSession()
                    let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { 1 })
                    if planned {
                        _ = try await tool.execute(args: ["verb": "plan", "title": "Replace the flame sensor"])
                    } else {
                        try await propose("Replace the flame sensor", on: service)
                    }
                    let before = try snapshot(service)
                    var args: [String: Any] = ["verb": "done", "completion_note": "Replaced"]
                    if named { args["task_id"] = "Replace the flame sensor" }
                    let reply = try await tool.execute(args: args)
                    XCTAssertEqual(reply, "Nothing changed: what the technician said doesn't name 'Replace the flame "
                                   + "sensor' (\(planned ? "accepted" : "recommended")). If it is other work, call "
                                   + "'add' with its title, then 'done'. If they may mean this task, ask only "
                                   + "whether they finished it, using its title, and call 'done' with its title as "
                                   + "task_id once they say so.", "\(said), named \(named)")
                    let after = try snapshot(service)
                    XCTAssertEqual(after.tasks, before.tasks, said)
                    XCTAssertEqual(after.log, before.log, said)
                }
            }
        }
    }

    func testTheWorkActuallyDoneIsAddedAndClosedInTheSameTurn() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "I replaced the igniter" }, currentTurn: { 1 })
        try await propose("Replace the flame sensor", on: service)
        _ = try await tool.execute(args: ["verb": "done"])
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        let closed = try await tool.execute(args: ["verb": "done"])
        XCTAssertEqual(closed, "Closed Replace the igniter as done.")
        XCTAssertEqual(service.latestRecommendation?.title, "Replace the flame sensor")
    }

    func testTheWordsPickTheTaskTheyName() async throws {
        enum Work { case planned, recommended, running }
        let cases: [([(Work, String)], String, String)] = [
            ([(.planned, "Replace the igniter"), (.planned, "Replace the flame sensor")],
             "I replaced the igniter", "Replace the igniter"),
            ([(.recommended, "Replace the igniter"), (.recommended, "Replace the flame sensor")],
             "igniter's replaced", "Replace the igniter"),
            ([(.recommended, "Replace the flame sensor"), (.running, "Replace the igniter")],
             "I replaced the flame sensor", "Replace the flame sensor"),
            ([(.running, "Clean the trap"), (.running, "Replace the igniter")],
             "I cleaned the trap, that's done", "Clean the trap"),
            // The task in progress is still the one when the words name it, or nothing.
            ([(.recommended, "Replace the flame sensor"), (.running, "Replace the igniter")],
             "replaced the igniter, then I looked at the flame sensor", "Replace the igniter"),
            ([(.recommended, "Replace the flame sensor"), (.running, "Replace the igniter")],
             "that's done", "Replace the igniter"),
            ([(.running, "Clean the trap"), (.running, "Replace the igniter")],
             "that's done", "Replace the igniter"),
        ]
        for (work, said, expected) in cases {
            let service = try liveSession()
            let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { 1 })
            for (kind, title) in work {
                switch kind {
                case .recommended: try await propose(title, on: service)
                case .planned: _ = try await tool.execute(args: ["verb": "plan", "title": title])
                case .running: _ = try await tool.execute(args: ["verb": "add", "title": title])
                }
            }
            let closed = try await tool.execute(args: ["verb": "done"])
            XCTAssertEqual(closed, "Closed \(expected) as done.", said)
            XCTAssertEqual(service.activeSession?.tasks.filter { $0.status == .done }.map(\.title), [expected], said)
        }
    }

    func testOneTaskClosesWithNoExtraStep() async throws {
        let sayings = [
            "that's done", "done mate", "all done", "job done", "put a new one in", "to test it out replaced",
            "I swapped it for the new one", "ignitor replaced", "replaced the hot surface igniter",
            "Igniter replaced what's the procedure to test it out", "the igniter has been replaced",
            "replaced the furnace igniter", "swapped out the igniter", "the igniter's done",
            "replaced the ignitor 47 ohms before", "replaced the igniter and the furnace fired right up",
            "I've finished replacing the igniter", "turned the power off and replaced it",
            "replaced the igniter this morning, what's next",
        ]
        for said in sayings {
            for kind in ["recommended", "planned", "running"] {
                let service = try liveSession()
                let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { 1 })
                switch kind {
                case "recommended": try await propose(replace, on: service)
                case "planned": _ = try await tool.execute(args: ["verb": "plan", "title": replace])
                default: _ = try await tool.execute(args: ["verb": "add", "title": replace])
                }
                let closed = try await tool.execute(args: ["verb": "done"])
                XCTAssertEqual(closed, "Closed \(replace) as done.", "\(said), \(kind)")
            }
        }
    }

    func testSeveralWaitingTasksAreAskedAboutAndTheAnswerCloses() async throws {
        let service = try liveSession()
        var said = "that's done"
        var turn = 1
        let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { turn })
        _ = try await tool.execute(args: ["verb": "plan", "title": "Clean the condensate trap"])
        try await propose("Replace the flame sensor", on: service)
        let before = try snapshot(service)
        for verb in ["abandon", "done"] {
            let reply = try await tool.execute(args: ["verb": verb])
            XCTAssertEqual(reply, "Nothing changed: it isn't clear which task this is. It could be 'Clean the "
                           + "condensate trap' (accepted), 'Replace the flame sensor' (recommended). Ask the "
                           + "technician which one they mean, then call '\(verb)' with its title as task_id.")
        }
        let after = try snapshot(service)
        XCTAssertEqual(after.tasks, before.tasks)
        XCTAssertEqual(after.log, before.log)

        // Only an answer that names it, and only in the next turn.
        turn = 2
        for answer in ["the trap is next", "not the trap", "the one on the left", "the trap or the sensor"] {
            said = answer
            let refused = try await tool.execute(args: ["verb": "done", "task_id": "Clean the condensate trap"])
            XCTAssertTrue(refused.hasPrefix("Not closed"), "\(answer): \(refused)")
        }
        said = "the trap"
        let other = try await tool.execute(args: ["verb": "done", "task_id": "Replace the flame sensor"])
        XCTAssertTrue(other.hasPrefix("Not closed"), other)
        turn = 3
        let late = try await tool.execute(args: ["verb": "done", "task_id": "Clean the condensate trap"])
        XCTAssertTrue(late.hasPrefix("Not closed"), late)
        turn = 2
        let closed = try await tool.execute(args: ["verb": "done"])
        XCTAssertEqual(closed, "Closed Clean the condensate trap as done.")
        XCTAssertEqual(service.latestRecommendation?.title, "Replace the flame sensor")
    }

    func testAPartTwoTasksShareIsAskedAbout() async throws {
        let service = try liveSession()
        var said = "I replaced the igniter"
        let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { 1 })
        _ = try await tool.execute(args: ["verb": "plan", "title": "Replace the left igniter"])
        _ = try await tool.execute(args: ["verb": "plan", "title": "Replace the right igniter"])
        let reply = try await tool.execute(args: ["verb": "done"])
        XCTAssertTrue(reply.hasPrefix("Nothing changed: it isn't clear which task this is."), reply)
        said = "I replaced the left igniter"
        let closed = try await tool.execute(args: ["verb": "done"])
        XCTAssertEqual(closed, "Closed Replace the left igniter as done.")
    }

    func testANamedTaskIsNotClosedOnWordsAboutAnother() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "I replaced the igniter" }, currentTurn: { 1 })
        try await propose("Replace the igniter", on: service)
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the flame sensor"])
        let id = try XCTUnwrap(service.activeTask?.id)
        for name in ["Replace the flame sensor", id] {
            let reply = try await tool.execute(args: ["verb": "done", "task_id": name])
            XCTAssertEqual(reply, "Not closed: what the technician said names 'Replace the igniter' (recommended), "
                           + "not 'Replace the flame sensor'. It stays in progress. Close the task they named. If "
                           + "it isn't clear, ask which one is finished.")
        }
        let closed = try await tool.execute(args: ["verb": "done", "task_id": "Replace the igniter"])
        XCTAssertEqual(closed, "Closed Replace the igniter as done.")
        // Once it is closed, the same words still aren't about the sensor.
        let after = try await tool.execute(args: ["verb": "done", "task_id": "Replace the flame sensor"])
        XCTAssertTrue(after.hasPrefix("Not closed: what the technician said names 'Replace the igniter' (done)"), after)
        XCTAssertEqual(service.activeTask?.title, "Replace the flame sensor")
    }

    /// The tool said the trap was started, and `done` closed the igniter: the active task is the
    /// newest one, not the last one started.
    func testAnOlderTaskStartedLastIsNotPassedOver() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "that's done" }, currentTurn: { 1 })
        _ = try await tool.execute(args: ["verb": "plan", "title": "Clean the trap"])
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        _ = try await tool.execute(args: ["verb": "start"])
        let reply = try await tool.execute(args: ["verb": "done"])
        XCTAssertTrue(reply.contains("It could be 'Clean the trap' (in progress), 'Replace the igniter' "
                                     + "(in progress)."), reply)
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.inProgress, .inProgress])
    }

    /// Nothing heard, so nothing to tell several waiting tasks apart. One still closes.
    func testWithNoWordsSeveralWaitingTasksAreAskedAbout() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { nil }, currentTurn: { nil })
        try await propose("Clean the trap", on: service)
        try await propose("Replace the flame sensor", on: service)
        let reply = try await tool.execute(args: ["verb": "done"])
        XCTAssertTrue(reply.hasPrefix("Nothing changed: it isn't clear"), reply)
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.recommended, .recommended])
        _ = try await tool.execute(args: ["verb": "decline", "task_id": "Clean the trap"])
        let closed = try await tool.execute(args: ["verb": "done"])
        XCTAssertEqual(closed, "Closed Replace the flame sensor as done.")
    }

    /// The task in progress closed on its own verb, whatever part it was said of, when no task
    /// had that part. A part the app doesn't know may be another name, so it asks.
    func testWordsAboutAnotherPartDoNotCloseTheRunningTask() async throws {
        for said in ["I replaced the flame sensor", "swapped the glow bar", "flame sensor replaced",
                     "I replaced the flame sensor, that's done", "put a new flame sensor in",
                     "installed the flame sensor and the furnace is fixed"] {
            for other in [false, true] {
                let service = try liveSession()
                let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { 1 })
                if other { try await propose("Clean the trap", on: service) }
                _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
                let id = try XCTUnwrap(service.activeTask?.id)
                let before = try snapshot(service)
                for name in ["", "Replace the igniter", id] {
                    let reply = try await tool.execute(args: ["verb": "done", "task_id": name,
                                                              "completion_note": "Replaced"])
                    XCTAssertEqual(reply, "Nothing changed: what the technician said doesn't name 'Replace the "
                                   + "igniter' (in progress). If it is other work, call 'add' with its title, then "
                                   + "'done'. If they may mean this task, ask only whether they finished it, using "
                                   + "its title, and call 'done' with its title as task_id once they say so.",
                                   "\(said), \(name)")
                }
                let after = try snapshot(service)
                XCTAssertEqual(after.tasks, before.tasks, said)
                XCTAssertEqual(after.log, before.log, said)
            }
        }
    }

    func testTheRunningTaskStillClosesOnGeneralWords() async throws {
        let cases = [
            (replace, ["that's done", "the furnace is fixed", "fixed the leak", "the leak's fixed",
                       "swapped it", "put a new one in", "it's fixed and the flame sensor looks fine",
                       "replaced the igniter and the wiring", "perfect, replaced", "ok perfect replaced",
                       "replaced about ten minutes ago", "replaced 10 minutes ago", "ignitor changed"]),
            ("Check the pressure switch tubing", ["checked it, all good", "checked the furnace",
                                                  "checked the tubing", "checked the pressure switch"]),
        ]
        for (title, sayings) in cases {
            for said in sayings {
                for named in [false, true] {
                    let service = try liveSession()
                    let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { 1 })
                    _ = try await tool.execute(args: ["verb": "add", "title": title])
                    let args: [String: Any] = named ? ["verb": "done", "task_id": title] : ["verb": "done"]
                    let closed = try await tool.execute(args: args)
                    XCTAssertEqual(closed, "Closed \(title) as done.", "\(said), named \(named)")
                }
            }
        }
    }

    // MARK: - A plain yes or no

    private final class Talk {
        var said = "I replaced the flame sensor"
        var turn = 1
        var reply: String?
    }

    /// A job whose `done` was just held: the words were about a sensor, the task is the igniter.
    private func heldJob(running: Bool = true, said: String = "I replaced the flame sensor",
                         title: String = "Replace the igniter")
        async throws -> (service: FieldSessionService, tool: TaskTool, talk: Talk) {
        let service = try liveSession()
        let talk = Talk()
        talk.said = said
        let tool = TaskTool(sessionService: service, currentUtterance: { talk.said }, currentTurn: { talk.turn },
                            previousReply: { talk.reply })
        if running {
            _ = try await tool.execute(args: ["verb": "add", "title": title])
        } else {
            try await propose(title, on: service)
        }
        let held = try await tool.execute(args: ["verb": "done"])
        XCTAssertTrue(held.hasPrefix("Nothing changed"), held)
        talk.turn = 2
        return (service, tool, talk)
    }

    func testAPlainYesClosesTheOneTaskAsked() async throws {
        let questions = ["Did you mean the igniter?", "Did you replace the igniter?",
                         "Did you finish replacing the igniter?", "Is 'Replace the igniter' done?",
                         "I haven't closed anything yet. Is the igniter what you replaced?",
                         "When you said glow bar, did you mean the igniter?",
                         "Have you finished replacing the igniter?"]
        let answers = ["yes", "Yeah, that's the one.", "yep", "yes it is", "correct", "that's the one, yes"]
        for running in [false, true] {
            for question in questions {
                for (index, answer) in answers.enumerated() {
                    let job = try await heldJob(running: running, said: "I swapped the glow bar")
                    job.talk.said = answer
                    job.talk.reply = question
                    let args: [String: Any] = index.isMultiple(of: 2)
                        ? ["verb": "done"] : ["verb": "done", "task_id": "Replace the igniter"]
                    let reply = try await job.tool.execute(args: args)
                    // It has to open with the yes.
                    if answer.hasPrefix("that's") {
                        XCTAssertTrue(reply.hasPrefix("Not closed"), reply)
                    } else {
                        XCTAssertEqual(reply, "Closed Replace the igniter as done.", "\(question) \(answer)")
                    }
                }
            }
        }
        // The title in full may hold a word ("open") the question can't otherwise use.
        let job = try await heldJob(running: false, said: "I swapped the glow bar", title: replace)
        job.talk.said = "yes"
        job.talk.reply = "Is the hot-surface ignitor open?"
        let refused = try await job.tool.execute(args: ["verb": "done", "task_id": replace])
        XCTAssertTrue(refused.hasPrefix("Not closed"), refused)
        job.talk.reply = "Is \u{201C}\(replace)\u{201D} finished?"
        let closed = try await job.tool.execute(args: ["verb": "done", "task_id": replace])
        XCTAssertEqual(closed, "Closed \(replace) as done.")
    }

    func testAnythingShortOfAPlainYesToThatQuestionClosesNothing() async throws {
        let asked = "Did you mean the igniter?"
        let cases: [(answer: String, reply: String?, turn: Int)] = [
            ("no", asked, 2), ("yes but not the sensor", asked, 2), ("yes, but the igniter is next", asked, 2),
            ("ok", asked, 2), ("okay I will check it", asked, 2), ("do it", asked, 2), ("go", asked, 2),
            ("yes please", asked, 2), ("yes?", asked, 2), ("not yet", asked, 2),
            ("yes", asked, 1), ("yes", asked, 3), ("yes", nil, 2), ("yes", "", 2),
            ("yes", "Shall I add the flame sensor as a new task?", 2),
            ("yes", "Shall I add the igniter as a new task?", 2),
            ("yes", "I can add the flame sensor. Did you mean the igniter?", 2),
            ("yes", "Should I record the flame sensor instead of the igniter?", 2),
            ("yes", "Did you mean the igniter or the flame sensor?", 2),
            ("yes", "Did you mean the igniter? Shall I add the flame sensor?", 2),
            ("yes", "Shall I add the flame sensor? Did you mean the igniter?", 2),
            ("yes", "Did you replace the flame sensor, not the igniter?", 2),
            ("yes", "Did you mean the igniter flame sensor?", 2),
            ("yes", "Did you mean the flame sensor igniter?", 2),
            ("yes", "Did you replace the flame sensor when you said the igniter?", 2),
            ("yes", "Did you replace the flame sensor?", 2),
            ("yes", "Is the igniter to be replaced?", 2), ("yes", "Is the igniter still open?", 2),
            ("yes", "Is the igniter next?", 2), ("yes", "Do you want to see the igniter page?", 2),
            ("yes", "Was the igniter replaced?", 2), ("yes", "Did you check the igniter?", 2),
            ("yes", "Did you mean something? You mean the igniter.", 2),
            ("yes", "Do you have the igniter?", 2), ("yes", "When did you replace the igniter?", 2),
            ("yes", "Did you say replace the igniter?", 2), ("yes", "Did that replace the igniter?", 2),
            ("yes", "You mean the igniter.", 2), ("yes", "Did you mean the igniter? I'll wait.", 2),
        ]
        for running in [false, true] {
            for (answer, reply, turn) in cases {
                for named in [false, true] {
                    let job = try await heldJob(running: running)
                    job.talk.said = answer
                    job.talk.reply = reply
                    job.talk.turn = turn
                    let before = try snapshot(job.service)
                    let args: [String: Any] = named ? ["verb": "done", "task_id": "Replace the igniter"]
                        : ["verb": "done"]
                    let result = try await job.tool.execute(args: args)
                    XCTAssertFalse(result.hasPrefix("Closed"), "\(answer), \(reply ?? "none"), \(turn): \(result)")
                    let after = try snapshot(job.service)
                    XCTAssertEqual(after.tasks, before.tasks, "\(answer), \(reply ?? "none")")
                    XCTAssertEqual(after.log, before.log, "\(answer), \(reply ?? "none")")
                }
            }
        }
    }

    /// "The switch" could be another one, so a yes to it isn't a yes to the limit switch.
    func testAPlainYesNeedsTheWholePartInTheQuestion() async throws {
        let job = try await heldJob(said: "I swapped the glow bar", title: "Replace the limit switch")
        job.talk.said = "yes"
        job.talk.reply = "Did you replace the switch?"
        let refused = try await job.tool.execute(args: ["verb": "done", "task_id": "Replace the limit switch"])
        XCTAssertTrue(refused.hasPrefix("Not closed"), refused)
        job.talk.reply = "Did you replace the limit switch?"
        let closed = try await job.tool.execute(args: ["verb": "done", "task_id": "Replace the limit switch"])
        XCTAssertEqual(closed, "Closed Replace the limit switch as done.")
    }

    /// An answer says which task, not that it is finished: the turn before has to have said that.
    func testAnAnswerNeedsTheWorkToHaveBeenSaidDone() async throws {
        let service = try liveSession()
        let talk = Talk()
        talk.said = "what's left to do"
        let tool = TaskTool(sessionService: service, currentUtterance: { talk.said }, currentTurn: { talk.turn })
        _ = try await tool.execute(args: ["verb": "plan", "title": "Clean the trap"])
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        _ = try await tool.execute(args: ["verb": "start"])
        let asked = try await tool.execute(args: ["verb": "done"])
        XCTAssertTrue(asked.hasPrefix("Nothing changed: it isn't clear"), asked)
        talk.turn = 2
        talk.said = "the trap"
        let refused = try await tool.execute(args: ["verb": "done", "task_id": "Clean the trap"])
        XCTAssertTrue(refused.hasPrefix("Not closed"), refused)
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.inProgress, .inProgress])
    }

    func testAPlainYesToSeveralTasksClosesNone() async throws {
        let service = try liveSession()
        let talk = Talk()
        let tool = TaskTool(sessionService: service, currentUtterance: { talk.said }, currentTurn: { talk.turn },
                            previousReply: { talk.reply })
        try await propose("Clean the trap", on: service)
        try await propose("Replace the igniter", on: service)
        // Asked about together, or one at a time in the same turn.
        for said in ["that's done", "I replaced the flame sensor and cleaned the coil"] {
            talk.said = said
            talk.turn += 1
            for title in ["Clean the trap", "Replace the igniter"] where said != "that's done" {
                _ = try await tool.execute(args: ["verb": "done", "task_id": title])
            }
            if said == "that's done" { _ = try await tool.execute(args: ["verb": "done"]) }
            talk.turn += 1
            talk.said = "yes"
            talk.reply = "Did you mean the igniter?"
            for name in ["", "Clean the trap", "Replace the igniter"] {
                let reply = try await tool.execute(args: ["verb": "done", "task_id": name])
                XCTAssertFalse(reply.hasPrefix("Closed"), "\(said), \(name): \(reply)")
            }
        }
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.recommended, .recommended])
    }

    /// Another unit's task can't be told apart by its part, so a yes about the part isn't enough.
    func testAPlainYesDoesNotCloseAnotherUnitsTask() async throws {
        let service = try liveSession()
        let talk = Talk()
        talk.said = "that's done"
        let tool = TaskTool(sessionService: service, currentUtterance: { talk.said }, currentTurn: { talk.turn },
                            previousReply: { talk.reply })
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        let id = try XCTUnwrap(service.activeTask?.id)
        service.startNextUnit(nil)
        _ = try await tool.execute(args: ["verb": "done", "task_id": "Replace the igniter"])
        talk.turn = 2
        talk.said = "yes"
        talk.reply = "Is the igniter done?"
        let reply = try await tool.execute(args: ["verb": "done", "task_id": id])
        XCTAssertTrue(reply.hasPrefix("Not closed"), reply)
        XCTAssertEqual(service.task(id: id)?.status, .inProgress)
    }

    /// "No" leaves the task alone, and the work first said to be done can be added and closed
    /// without saying so again.
    func testANoRecordsTheWorkFirstSaidAndLeavesTheRunningTaskOpen() async throws {
        for answer in ["no", "No, it wasn't that.", "no, the flame sensor", "the flame sensor"] {
            for running in [false, true] {
                let job = try await heldJob(running: running)
                job.talk.said = answer
                job.talk.reply = "Did you mean the igniter?"
                let refused = try await job.tool.execute(args: ["verb": "done", "task_id": "Replace the igniter"])
                XCTAssertTrue(refused.hasPrefix("Not closed"), "\(answer): \(refused)")
                _ = try await job.tool.execute(args: ["verb": "add", "title": "Replace the flame sensor"])
                let closed = try await job.tool.execute(args: ["verb": "done"])
                XCTAssertEqual(closed, "Closed Replace the flame sensor as done.", answer)
                XCTAssertEqual(job.service.activeSession?.tasks.map(\.status),
                               [running ? .inProgress : .recommended, .done], answer)
            }
        }
        // A no to some other question, or other work, says nothing of the kind.
        let others = [("no", "Did you replace the flame sensor?", "Replace the flame sensor"),
                      ("no", "Shall I add the flame sensor?", "Replace the flame sensor"),
                      ("not the flame sensor", "Did you mean the igniter?", "Replace the flame sensor"),
                      ("no", "Did you mean the igniter?", "Clean the trap")]
        for (answer, reply, title) in others {
            let job = try await heldJob()
            job.talk.said = answer
            job.talk.reply = reply
            _ = try await job.tool.execute(args: ["verb": "add", "title": title])
            let refused = try await job.tool.execute(args: ["verb": "done"])
            XCTAssertTrue(refused.hasPrefix("Not closed"), "\(answer), \(reply): \(refused)")
        }
    }

    /// Two open tasks with one title can't be told apart by naming the part.
    func testAnAnswerThatFitsTwoTasksEquallyClosesNeither() {
        XCTAssertFalse(StatedWork.answers("the filter", title: "Replace the filter", others: ["Replace the filter"]))
        XCTAssertTrue(StatedWork.answers("the fan", title: "Replace the fan", others: ["Replace the fan motor"]))
    }

    func testSameTurnAddRecordsTheOtherPartAndLeavesTheRunningTask() async throws {
        let job = try await heldJob()
        job.talk.turn = 1
        _ = try await job.tool.execute(args: ["verb": "add", "title": "Replace the flame sensor"])
        let closed = try await job.tool.execute(args: ["verb": "done"])
        XCTAssertEqual(closed, "Closed Replace the flame sensor as done.")
        // The question is settled, so a later yes is about something else.
        job.talk.turn = 2
        job.talk.said = "yes"
        job.talk.reply = "Did you mean the igniter?"
        let late = try await job.tool.execute(args: ["verb": "done"])
        XCTAssertTrue(late.hasPrefix("Not closed"), late)
        XCTAssertEqual(job.service.activeSession?.tasks.map(\.status), [.inProgress, .done])
    }

    // MARK: - Closing by title

    func testATitleMeansTheTaskOnThisUnit() async throws {
        for verb in ["done", "abandon"] {
            let service = try liveSession()
            let tool = TaskTool(sessionService: service, currentUtterance: { "that's done" }, currentTurn: { 1 })
            _ = try await tool.execute(args: ["verb": "add", "title": "Replace the filter"])
            let first = try XCTUnwrap(service.activeTask?.id)
            service.startNextUnit(nil)

            let elsewhere = try await tool.execute(args: ["verb": verb, "task_id": "Replace the filter"])
            XCTAssertTrue(elsewhere.hasPrefix("Nothing changed: this unit has no such task. On another unit: "
                                              + "'Replace the filter' (in progress, another unit, id \(first)). "
                                              + "If the technician means that one, call '\(verb)' with its id as "
                                              + "task_id."), elsewhere)
            XCTAssertEqual(service.task(id: first)?.status, .inProgress)

            _ = try await tool.execute(args: ["verb": "add", "title": "Replace the filter"])
            let second = try XCTUnwrap(service.activeTask?.id)
            _ = try await tool.execute(args: ["verb": verb, "task_id": "replace the filter"])
            XCTAssertEqual(service.task(id: first)?.status, .inProgress, verb)
            XCTAssertEqual(service.task(id: second)?.status, verb == "done" ? .done : .abandoned)

            _ = try await tool.execute(args: ["verb": verb, "task_id": first])
            XCTAssertEqual(service.task(id: first)?.status, verb == "done" ? .done : .abandoned, "by its id")
        }
    }

    func testATitleFinishedHereAndOpenElsewhereIsAskedAbout() async throws {
        let service = try liveSession()
        var turn = 1
        let tool = TaskTool(sessionService: service, currentUtterance: { "that's done" }, currentTurn: { turn })
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the filter"])
        let first = try XCTUnwrap(service.activeTask?.id)
        service.startNextUnit(nil)
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the filter"])
        _ = try await tool.execute(args: ["verb": "done"])
        turn = 2
        let reply = try await tool.execute(args: ["verb": "done", "task_id": "Replace the filter"])
        XCTAssertTrue(reply.contains("(done, id "), reply)
        XCTAssertTrue(reply.contains("(in progress, another unit, id \(first))"), reply)
        XCTAssertEqual(service.task(id: first)?.status, .inProgress)
    }

    func testAnOpenTaskIsFoundBehindAClosedOneWithItsTitle() async throws {
        let service = try liveSession()
        var turn = 1
        let tool = TaskTool(sessionService: service, currentUtterance: { "that's done" }, currentTurn: { turn })
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the filter"])
        _ = try await tool.execute(args: ["verb": "abandon"])
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the filter"])
        turn = 2
        let closed = try await tool.execute(args: ["verb": "done", "task_id": "Replace the filter"])
        XCTAssertEqual(closed, "Closed Replace the filter as done.")
        XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.abandoned, .done])
    }

    func testAnUnknownTitleListsTheWorkThatIsOpen() async throws {
        let service = try liveSession()
        let tool = TaskTool(sessionService: service, currentUtterance: { "that's done" }, currentTurn: { 1 })
        _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
        let reply = try await tool.execute(args: ["verb": "done", "task_id": "Grease the bearing"])
        XCTAssertEqual(reply, "Nothing changed: there is no task called 'Grease the bearing' on this job. Open on "
                       + "this unit: 'Replace the igniter' (in progress). If the technician means one of these, call "
                       + "'done' with its title as task_id. If it is other work, call 'add' with its title, then "
                       + "'done'.")
        XCTAssertEqual(service.activeTask?.title, "Replace the igniter")
    }

    // MARK: - Which check passed

    func testAPassedCheckIsThisUnitsAndTheRightOne() async throws {
        for said in ["it works", nil] as [String?] {
            let service = try liveSession()
            let tool = TaskTool(sessionService: service, currentUtterance: { said },
                                currentTurn: { said == nil ? nil : 1 })
            _ = try await tool.execute(args: ["verb": "add", "title": "Clean the coil"])
            try service.requireVerification(taskId: try XCTUnwrap(service.activeTask?.id),
                                            VerificationRequirement(instruction: "Check the frost pattern."))
            let first = try XCTUnwrap(service.activeTask?.id)
            service.startNextUnit(nil)
            _ = try await tool.execute(args: ["verb": "add", "title": "Replace the igniter"])
            let reply = try await tool.execute(args: ["verb": "done", "verified": true])
            XCTAssertTrue(reply.hasPrefix("Nothing changed: this unit has no such task."), reply)
            XCTAssertEqual(service.activeSession?.tasks.map(\.status), [.inProgress, .inProgress], "\(reply)")
            XCTAssertEqual(service.task(id: first)?.verification?.isVerified, false)
        }

        let service = try liveSession()
        var said = "it passed"
        var turn = 1
        let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { turn })
        for (title, check) in [("Clean the coil", "Check the frost pattern."),
                               ("Replace the igniter", "Run a full heat cycle.")] {
            _ = try await tool.execute(args: ["verb": "add", "title": title])
            try service.requireVerification(taskId: try XCTUnwrap(service.activeTask?.id),
                                            VerificationRequirement(instruction: check))
            try service.completeTask(id: try XCTUnwrap(service.activeTask?.id))
        }
        let reply = try await tool.execute(args: ["verb": "done", "verified": true])
        XCTAssertTrue(reply.hasPrefix("Nothing changed: it isn't clear which task this is."), reply)
        XCTAssertTrue(reply.contains("(and verified true for a check that passed)"), reply)
        XCTAssertEqual(service.activeSession?.openVerifications.count, 2)
        turn = 2
        said = "the heat cycle"
        let closed = try await tool.execute(args: ["verb": "done", "verified": true])
        XCTAssertEqual(closed, "Closed Verify: run a full heat cycle as done.")
        XCTAssertEqual(service.activeSession?.openVerifications.map(\.title), ["Verify: check the frost pattern"])
    }

    /// `verified` on a task with no check let "it works" stand in for "I replaced it".
    func testVerifiedDoesNotReplaceSayingTheWorkIsDone() async throws {
        let service = try liveSession()
        var said = "it works"
        let tool = TaskTool(sessionService: service, currentUtterance: { said }, currentTurn: { 1 })
        try await propose("Replace the flame sensor", on: service)
        let refused = try await tool.execute(args: ["verb": "done", "verified": true])
        XCTAssertTrue(refused.hasPrefix("Not closed"), refused)
        XCTAssertEqual(service.latestRecommendation?.title, "Replace the flame sensor")
        said = "I replaced it"
        let closed = try await tool.execute(args: ["verb": "done", "verified": true])
        XCTAssertEqual(closed, "Closed Replace the flame sensor as done.")
    }

    // MARK: - Reading which part was named

    func testWhichTitlesTheWordsName() {
        func named(_ said: String, _ titles: String...) -> Set<Int> { StatedWork.read(said, titles: titles).stated }
        XCTAssertEqual(named("replaced the fan motor", "Replace the fan belt", "Replace the fan motor"), [1])
        XCTAssertEqual(named("replaced the fan motor", "Replace the fan"), [], "a motor is not the fan")
        XCTAssertEqual(named("replaced the pressure switch", "Replace the limit switch"), [])
        XCTAssertEqual(named("replaced the left igniter", "Replace the right igniter"), [])
        XCTAssertEqual(named("replaced the zone two valve", "Replace the zone 1 valve", "Replace the zone 2 valve"), [1])
        XCTAssertEqual(named("replaced the igniter", "Check the igniter", "Replace the igniter"), [1])
        XCTAssertEqual(named("finished cleaning the igniter", "Replace the igniter", "Clean the igniter"), [1])
        XCTAssertEqual(named("replaced the igniter and the flame sensor",
                             "Replace the igniter", "Replace the flame sensor"), [0, 1])
        XCTAssertEqual(named("igniter and flame sensor replaced",
                             "Replace the igniter", "Replace the flame sensor"), [0, 1])
        XCTAssertEqual(named("I checked the trap and the igniter's replaced",
                             "Replace the igniter", "Replace the trap"), [0])
        XCTAssertEqual(named("haven't replaced the igniter", "Replace the igniter"), [])
        let shared = StatedWork.read("replaced the switch", titles: ["Replace the limit switch",
                                                                    "Replace the pressure switch"])
        XCTAssertEqual(shared.contested, [0, 1])
        XCTAssertEqual(shared.stated, [])
        XCTAssertEqual(StatedWork.read("cleaned the trap, that's done", titles: ["Replace the igniter"]).namesOther, [0])
        XCTAssertEqual(StatedWork.read("that's done", titles: ["Replace the igniter"]), StatedWork.Reading())
        XCTAssertEqual(StatedWork.read("", titles: ["Replace the igniter"]), StatedWork.Reading())
        XCTAssertEqual(StatedWork.read("that's done", titles: []), StatedWork.Reading())
    }

    // MARK: - The final check

    func testThePassedTestRunGoesOnTheJobAsItCloses() async throws {
        let service = try liveSession()
        let said = "OK the test run bus just fine the furnace is working so prepare the report and close the job"
        let task = TaskTool(sessionService: service, currentUtterance: { "Igniter replaced" })
        _ = try await task.execute(args: ["verb": "add", "title": replace])
        _ = try await task.execute(args: ["verb": "done"])

        let tool = FieldSessionTool(service: service, currentUtterance: { said })
        _ = try await tool.execute(args: ["action": "end", "outcome": "resolved"])

        let ended = try XCTUnwrap(service.history.first)
        let check = try XCTUnwrap(ended.tasks.first { $0.title == FieldSessionService.finalCheckTitle })
        XCTAssertEqual(check.status, .done)
        XCTAssertEqual(check.completionNote, said)
        XCTAssertEqual(check.verification?.isVerified, true)
        XCTAssertTrue(WorkRecord.line(for: check).contains("operational test"))
    }

    func testNoTestMentionedRecordsNoCheck() async throws {
        let service = try liveSession()
        let task = TaskTool(sessionService: service, currentUtterance: { "Igniter replaced" })
        _ = try await task.execute(args: ["verb": "add", "title": replace])
        _ = try await task.execute(args: ["verb": "done"])

        let tool = FieldSessionTool(service: service, currentUtterance: { "the customer is fine, close the job" })
        _ = try await tool.execute(args: ["action": "end"])
        XCTAssertFalse(try XCTUnwrap(service.history.first).tasks.contains { $0.isVerificationTask })
    }

    func testTheModelsTestResultIsUsedWhenTheWordsSayNothing() {
        XCTAssertEqual(FieldSessionTool.passedTest(stated: "heat cycle passed", said: "close the job"),
                       "heat cycle passed")
        XCTAssertNil(FieldSessionTool.passedTest(stated: "test failed", said: "close the job"))
    }
}
