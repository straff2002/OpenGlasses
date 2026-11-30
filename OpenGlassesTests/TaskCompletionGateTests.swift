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

    // MARK: - The task tool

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
