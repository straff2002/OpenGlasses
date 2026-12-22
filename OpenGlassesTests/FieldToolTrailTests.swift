import XCTest
@testable import OpenGlasses

/// What the Activity trail says about the Field Assist tools: each row says what its call came to,
/// so a refusal or a question never reads as work done. Every call runs the real tool through the
/// real router. Every job, part, task and reading is invented.
@MainActor
final class FieldToolTrailTests: XCTestCase {

    private var root: URL!
    private var service: FieldSessionService!
    private var probe: TrailProbe!
    private var previousEntitlement: FieldAssistEntitlementProvider!
    /// What the technician said this turn, and which turn it was. Nil words are a turn with none.
    private var said: String?
    private var turn = 1

    override func setUp() {
        super.setUp()
        PolicyEnvelope.clear()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FieldToolTrailTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant(tier: .team)
        VaultRegistry.shared.resetCache()
        service = FieldSessionService(sessionsRoot: root.appendingPathComponent("sessions"))
        probe = TrailProbe()
        said = nil
        turn = 1
    }

    override func tearDown() {
        probe.cleanUp()
        try? FileManager.default.removeItem(at: root)
        PolicyEnvelope.clear()
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    // MARK: - Fixtures

    private func startJob() throws {
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil, jobReference: "1042")
    }

    /// Runs one call and checks its row's title; nil is no row.
    @discardableResult
    private func expect(_ title: String?, _ tool: any NativeTool, _ args: [String: Any], _ note: String = "",
                        file: StaticString = #filePath, line: UInt = #line) async -> String {
        let (reply, made) = await probe.run(tool, args, file: file, line: line)
        XCTAssertEqual(made, title, "\(tool.name) \(args) \(note): \(reply.prefix(200))", file: file, line: line)
        return reply
    }

    private func taskTool() -> TaskTool {
        TaskTool(sessionService: service, currentUtterance: { [unowned self] in self.said },
                 currentTurn: { [unowned self] in self.said == nil ? nil : self.turn }, previousReply: { nil })
    }

    private func say(_ words: String?) {
        said = words
        turn += 1
    }

    // MARK: - task

    private let taskUnchanged = "Didn't change a job task"

    func testATaskCallThatChangedNothingSaysSo() async throws {
        let tool = taskTool()
        await expect(taskUnchanged, tool, ["verb": "done"], "no job is open")
        try startJob()
        await expect(taskUnchanged, tool, [:], "no verb")
        await expect(taskUnchanged, tool, ["verb": "polish"], "not a verb")
        await expect(taskUnchanged, tool, ["verb": "add"], "no title")
        await expect(taskUnchanged, tool, ["verb": "accept"], "nothing to accept")
        await expect(taskUnchanged, tool, ["verb": "start"], "nothing to start")
        await expect(taskUnchanged, tool, ["verb": "done"], "nothing to close")
        XCTAssertEqual(service.activeSession?.tasks.count, 0)
    }

    /// A `done` that only asks which task, or finds the work isn't finished, closes nothing.
    func testADoneThatOnlyAsksIsNotAFinishedTask() async throws {
        try startJob()
        let tool = taskTool()
        let valve = try service.addOperatorTask(title: "Replace the zone valve")
        _ = try service.addOperatorTask(title: "Clean the drain trap", startImmediately: false)

        say("what pressure should I be seeing")
        await expect(taskUnchanged, tool, ["verb": "done", "task_id": valve.id], "not said to be finished")
        XCTAssertEqual(service.task(id: valve.id)?.status, .inProgress)

        say("I replaced the zone valve")
        await expect("Finished a job task", tool, ["verb": "done", "task_id": valve.id])
        XCTAssertEqual(service.task(id: valve.id)?.status, .done)
        await expect(taskUnchanged, tool, ["verb": "done"], "the same words again close nothing else")
        XCTAssertEqual(service.activeSession?.tasks.filter { $0.status == .done }.count, 1)
    }

    func testATaskThatChangedSaysWhatHappenedToIt() async throws {
        try startJob()
        let tool = taskTool()
        await expect("Added a task to the job", tool, ["verb": "add", "title": "Clean the drain trap"])
        await expect("Added a task to the job", tool, ["verb": "plan", "title": "Label the breaker"])
        await expect("Started a job task", tool, ["verb": "start", "task_id": "Label the breaker"])
        await expect(taskUnchanged, tool, ["verb": "start", "task_id": "Label the breaker"], "already started")
        await expect(taskUnchanged, tool, ["verb": "plan", "title": "Label the breaker"], "already on the job")
        await expect("Dropped a job task", tool, ["verb": "abandon", "task_id": "Label the breaker"])
        await expect("Finished a job task", tool, ["verb": "done", "task_id": "Clean the drain trap"])

        for (verb, title) in [("accept", "Accepted a job task"), ("decline", "Declined a job task"),
                              ("defer", "Put off a job task")] {
            let task = try service.proposeTask(title: "Check widget \(verb)", citation: "Invented Book A, page 4")
            await expect(title, tool, ["verb": verb, "task_id": task.id])
        }
        let queued = try service.proposeTask(title: "Swap the fan belt", citation: "Invented Book A, page 5")
        await expect("Accepted a job task", tool, ["verb": "plan", "title": queued.title], "planning a recommendation accepts it")
    }

    func testReadingTheJobBackMakesNoRow() async throws {
        try startJob()
        await expect(nil, taskTool(), ["read_back": true])
    }

    // MARK: - field_session

    private func sessionTool(flow: GuidedJobFlow? = nil) -> FieldSessionTool {
        FieldSessionTool(service: service, flow: flow, currentUtterance: { [unowned self] in self.said },
                         previousReply: { nil })
    }

    func testAJobSessionCallThatChangedNothingSaysSo() async throws {
        let tool = sessionTool()
        await expect("Didn't start a job session", tool, ["action": "start", "vault": "no-such-vault"])
        await expect("Didn't change the job number", tool, ["action": "set_job_reference", "job_reference": "1042"])
        await expect("Didn't move on to the next unit", tool, ["action": "next_unit"])
        await expect("Didn't pause your job session", tool, ["action": "pause"])
        await expect("Didn't resume your job session", tool, ["action": "resume"])
        await expect("Didn't end your job session", tool, ["action": "end"])
        await expect("Didn't escalate the job", tool, ["action": "escalate"])
        for action in ["set_job_details", "separate_earlier_work", "tidy_up"] {
            await expect("Didn't update your job session", tool, ["action": action])
        }
        await expect("Didn't update your job session", tool, [:], "no action")
        await expect("Didn't add an upcoming job", tool, ["action": "add_upcoming_job", "customer": "Example Cafe"])
        await expect("Didn't export the job record", tool, ["action": "export"])
        XCTAssertNil(service.activeSession)
    }

    func testAnOpenJobsRefusalsAreNotChanges() async throws {
        try startJob()
        let tool = sessionTool()
        await expect("Didn't start a job session", tool, ["action": "start", "vault": "refrigeration"], "one is open")
        await expect("Didn't change the job number", tool, ["action": "set_job_reference", "job_reference": "1042"], "the same number")
        await expect("Didn't change the job number", tool, ["action": "set_job_reference", "job_reference": " "])
        await expect("Didn't update your job session", tool, ["action": "set_job_details", "job_reference": "1042"])
        await expect("Didn't update your job session", tool, ["action": "separate_earlier_work"])
        await expect("Didn't end your job session", tool, ["action": "end", "outcome": "banana"])
        said = "what's the superheat"
        await expect("Didn't end your job session", tool, ["action": "end"], "nobody asked")
        XCTAssertNotNil(service.activeSession)
    }

    func testPausingAndResumingTwiceChangesNothingTheSecondTime() async throws {
        try startJob()
        let tool = sessionTool()
        await expect("Didn't resume your job session", tool, ["action": "resume"], "it was running")
        await expect("Paused your job session", tool, ["action": "pause"])
        await expect("Didn't pause your job session", tool, ["action": "pause"], "it was paused")
        await expect("Resumed your job session", tool, ["action": "resume"])
    }

    func testAJobSessionThatChangedSaysWhatHappened() async throws {
        let tool = sessionTool()
        await expect("Started a job session", tool, ["action": "start", "vault": "refrigeration"])
        await expect("Recorded the job number", tool, ["action": "set_job_reference", "job_reference": "1042"])
        await expect("Updated your job session", tool, ["action": "set_job_details", "name": "Example Cafe chiller"])
        await expect("Moved on to the next unit", tool, ["action": "next_unit"])
        await expect("Exported the job record", tool, ["action": "export", "format": "json"])
        await expect("Ended your job session", tool, ["action": "end", "outcome": "deferred"])
        XCTAssertNil(service.activeSession)
    }

    func testJobsAheadAreAddedOrNotAndABriefMakesNoRow() async throws {
        let flow = GuidedJobFlow(sessions: service, store: ConversationStore(directory: root.appendingPathComponent("store")),
                                 seams: .init(speak: { _ in }))
        flow.connectUpcoming(UpcomingJobStore(directory: root.appendingPathComponent("upcoming")))
        let tool = sessionTool(flow: flow)
        await expect(nil, tool, ["action": "brief_next_job"], "nothing to brief")
        await expect(nil, tool, ["action": "brief_more"])
        await expect("Didn't add an upcoming job", tool, ["action": "add_upcoming_job"], "nothing was said about it")
        await expect("Added a job to your upcoming jobs", tool, ["action": "add_upcoming_job", "job_reference": "1043"])
        await expect(nil, tool, ["action": "brief_next_job"])
    }

    func testReadingTheJobSessionMakesNoRow() async throws {
        try startJob()
        for action in ["status", "list", "vaults", "recall"] {
            await expect(nil, sessionTool(), ["action": action])
        }
    }

    // MARK: - parts_request

    private func partsTool() -> PartsRequestTool {
        PartsRequestTool(sessionService: service, vanStock: nil, settings: { DeliverySettings() }, resolveEmail: { _ in [] })
    }

    func testAPartIsRequestedOnlyWhenARequestWasFiled() async throws {
        let tool = partsTool()
        await expect("Didn't request a part", tool, ["part": "ZX-455"], "no job is open")
        try startJob()
        await expect("Didn't request a part", tool, [:], "no part")
        await expect("Didn't request a part", tool, ["part": "ZX-455", "quantity": 1.5])
        await expect("Didn't request a part", tool, ["part": "ZX-455", "task_id": "no-such-task"])
        XCTAssertEqual(service.activeSession?.partsRequests.count, 0)
        await expect("Requested a part for you", tool, ["part": "ZX-455"])
        XCTAssertEqual(service.activeSession?.partsRequests.count, 1)
    }

    /// The order waits on the phone for the technician's Send, so its row never says requested.
    func testAnOrderIsPreparedNeverSent() async throws {
        try startJob()
        let tool = partsTool()
        for action in ["send", "order", "email"] {
            await expect("Didn't prepare a parts order", tool, ["action": action], "nothing is waiting")
        }
        await expect("Requested a part for you", tool, ["part": "ZX-455"])
        await expect("Didn't prepare a parts order", tool, ["action": "send", "to": "Nobody Known"])
        XCTAssertNil(service.stagedDelivery)
        await expect("Prepared a parts order for you to send", tool, ["action": "send", "to": "office@example.com"])
        XCTAssertNotNil(service.stagedDelivery)
    }

    func testAnAnswerAboutAPartIsNotARequest() async throws {
        try startJob()
        let tool = partsTool()
        await expect("Didn't file an answer about a part", tool, ["answer": "Tomorrow"], "no request to answer")
        await expect("Requested a part for you", tool, ["part": "ZX-455"])
        await expect("Filed an answer about a part", tool, ["part": "ZX-455", "answer": "Tomorrow"])
        XCTAssertEqual(service.activeSession?.partsRequests.count, 1)
    }

    // MARK: - propose_task

    func testATaskIsSuggestedOnlyWhenOneWasRecorded() async throws {
        let tool = ProposeTaskTool(sessionService: service)
        let not = "Didn't suggest a task for the job"
        let good: [String: Any] = ["title": "Replace the zone valve", "citation": "Invented Book A, page 4"]
        await expect(not, tool, good, "no job is open")
        try startJob()
        await expect(not, tool, ["citation": "Invented Book A, page 4"], "no title")
        await expect(not, tool, ["title": "Replace the zone valve"], "no citation")
        await expect(not, tool, good.merging(["procedure_id": "no-such-procedure"]) { $1 })
        await expect("Suggested a task for the job", tool, good)
        await expect(not, tool, good, "already on the job")
        XCTAssertEqual(service.activeSession?.tasks.count, 1)
    }

    // MARK: - evidence

    func testTheRecordsPhotosChangeOnlyWhenThereAreSome() async throws {
        let tool = EvidenceTool(sessionService: service)
        let not = "Didn't change what goes in the work record"
        await expect(not, tool, ["action": "exclude_all"], "no job is open")
        try startJob()
        await expect(not, tool, ["action": "exclude"], "nothing on the job")
        XCTAssertNotNil(service.attachPhoto(Data([0xFF, 0xD8, 0xFF, 0xD9]), caption: nil, origin: .photoLog, filterWasOn: true))
        for action in ["exclude", "include"] {
            await expect(not, tool, ["action": action, "item": "no-such-photo"])
        }
        XCTAssertNil(service.activeSession?.evidenceSelection, "an unknown id decides nothing")
        await expect(not, tool, ["action": "shuffle"])
        await expect(not, tool, [:])
        for action in ["exclude", "include", "keep", "include_all", "exclude_all"] {
            await expect("Changed what goes in the work record", tool, ["action": action])
        }
    }

    // MARK: - procedure_runner

    func testAProcedureThatDidNotMoveSaysSo() async throws {
        let tool = ProcedureRunnerTool(sessionService: service)
        await expect("Didn't start a procedure", tool, ["action": "start", "procedure_id": "ph_check"], "no job is open")
        try startJob()
        await expect("Didn't start a procedure", tool, ["action": "start"], "no procedure named")
        await expect("Didn't start a procedure", tool, ["action": "start", "procedure_id": "no-such-procedure"])
        await expect("Didn't finish a procedure", tool, ["action": "complete"], "none is running")
        await expect("Didn't finish a procedure", tool, ["action": "finish"], "none is running")
        await expect("Didn't record an answer in a procedure", tool, ["action": "answer", "value": "4.1"])
        for action in ["next", "previous", "back", "wander"] {
            await expect("Didn't move through a procedure", tool, ["action": action], "none is running")
        }
        await expect("Didn't move through a procedure", tool, ["action": "override", "branch": "high"])
        await expect("Didn't move through a procedure", tool, [:])
    }

    func testAProceduresAnswersAndMovesAreTitledForWhatHappened() async throws {
        try startJob()
        let tool = ProcedureRunnerTool(sessionService: service)
        _ = try service.startProcedure(ProcedureAnswerFixtures.phProcedure())
        await expect("Didn't record an answer in a procedure", tool, ["action": "answer", "value": "purple"])
        await expect("Didn't move through a procedure", tool, ["action": "next"], "the answer is still owed")
        await expect("Didn't record an answer in a procedure", tool, ["action": "answer", "value": "4.1"],
                     "a critical answer is read back first")
        await expect("Didn't move through a procedure", tool, ["action": "next"], "the read-back is unanswered")
        await expect("Recorded an answer in a procedure", tool, ["action": "answer", "value": "4.1", "confirmed": true])
        await expect("Moved through a procedure", tool, ["action": "next"])
        await expect("Went back a step in a procedure", tool, ["action": "previous"])
        await expect("Moved through a procedure", tool, ["action": "next"])
        await expect("Moved through a procedure", tool, ["action": "next"], "the last step is reached, not finished")
        await expect("Finished a procedure", tool, ["action": "complete"])
    }

    func testReadingAProcedureMakesNoRow() async throws {
        try startJob()
        let tool = ProcedureRunnerTool(sessionService: service)
        for action in ["list", "status", "repeat"] { await expect(nil, tool, ["action": action]) }
    }

    // MARK: - capture_flow

    func testAChecklistIsTitledForWhatHappenedToIt() async throws {
        try startJob()
        let tool = CaptureFlowTool(service: CaptureFlowService(sessions: service))
        let start: [String: Any] = ["action": "start", "flow_id": "asset_inspection_v1"]
        await expect("Didn't start a checklist", tool, ["action": "start", "flow_id": "no-such-checklist"])
        await expect("Started a checklist", tool, start)
        await expect("Didn't start a checklist", tool, start, "one is running")
        await expect("Didn't go back a checklist question", tool, ["action": "back"], "at the first")
        await expect("Recorded an answer in a checklist", tool, ["action": "answer", "value": "UNIT-7"])
        await expect("Didn't record an answer in a checklist", tool, ["action": "answer", "value": "purple"])
        await expect("Went back a checklist question", tool, ["action": "back"])
        await expect("Recorded an answer in a checklist", tool, ["action": "answer", "value": "UNIT-7"])
        await expect("Didn't finish a checklist", tool, ["action": "finish"], "answers are missing")
        for value in ["70", "250", "good"] {
            await expect("Recorded an answer in a checklist", tool, ["action": "answer", "value": value])
        }
        await expect("Skipped a checklist question", tool, ["action": "skip"])
        await expect("Didn't skip a checklist question", tool, ["action": "skip"], "none is left")
        await expect("Didn't record an answer in a checklist", tool, ["action": "answer", "value": "9"], "none is left")
        await expect("Finished a checklist", tool, ["action": "finish"])
        await expect("Didn't finish a checklist", tool, ["action": "finish"], "already finished")
        await expect("Started a checklist", tool, start)
        await expect("Cancelled a checklist", tool, ["action": "cancel"])
    }

    /// The shared service has no job here, so every one of these is refused.
    func testAChecklistThatIsNotRunningRecordsNothing() async throws {
        XCTAssertNil(FieldSessionService.shared.activeSession, "the test needs no job open")
        let tool = CaptureFlowTool()
        await expect("Didn't start a checklist", tool, ["action": "start"], "no checklist named")
        await expect("Didn't start a checklist", tool, ["action": "start", "flow_id": "asset_inspection_v1"])
        await expect("Didn't record an answer in a checklist", tool, ["action": "answer"], "no answer")
        await expect("Didn't record an answer in a checklist", tool, ["action": "answer", "value": "12"])
        await expect("Didn't skip a checklist question", tool, ["action": "skip"])
        await expect("Didn't go back a checklist question", tool, ["action": "back"])
        await expect("Didn't go back a checklist question", tool, ["action": "previous"])
        await expect("Didn't finish a checklist", tool, ["action": "finish"])
        await expect("Didn't finish a checklist", tool, ["action": "complete"])
        await expect("Didn't cancel a checklist", tool, ["action": "cancel"])
        await expect("Didn't change a checklist", tool, [:])
        await expect(nil, tool, ["action": "list"])
        await expect(nil, tool, ["action": "status"])
    }

    // MARK: - team_learning

    func testATeamNoteIsSavedChangedOrWithdrawnOnlyWhenItWas() async throws {
        let learnings = LearningCandidateService(
            store: LearningCandidateStore(directory: root.appendingPathComponent("learnings")), sessions: service)
        learnings.authorName = { "Technician" }
        let tool = TeamLearningTool(service: learnings)
        let finding: [String: Any] = ["finding": "The drain trap freezes in a cold loft"]
        await expect("Didn't save a note for your team", tool, finding.merging(["action": "note"]) { $1 }, "no job is open")
        try startJob()
        await expect("Didn't save a note for your team", tool, ["action": "note"], "nothing to save")
        await expect("Didn't change a team note", tool, ["action": "amend", "fix": "Lag it"], "none is filed")
        await expect("Didn't withdraw a team note", tool, ["action": "withdraw"], "none is filed")
        await expect("Didn't change your team notes", tool, ["action": "polish"])
        await expect("Saved a note for your team", tool, finding.merging(["action": "note"]) { $1 })
        for action in ["list", "read", "status"] { await expect(nil, tool, ["action": action]) }
        await expect("Changed a team note", tool, ["action": "edit", "fix": "Lag it"])
        await expect("Withdrew a team note", tool, ["action": "delete"])
    }

    // MARK: - project_note

    func testAProjectNoteWithNoJobIsNotSaved() async throws {
        XCTAssertNil(FieldSessionService.shared.activeSession, "the test needs no job open")
        let tool = ProjectNoteTool()
        await expect("Didn't save a project note", tool, ["action": "save", "text": "Isolator is behind the panel"])
        await expect("Didn't clear your project notes", tool, ["action": "clear"])
        await expect(nil, tool, ["action": "list"])
        await expect(nil, tool, ["action": "show"])
        await expect(nil, tool, [:], "no action lists them")
    }

    // MARK: - manual_capture

    /// The simulator has no document camera, so nothing here opens one.
    func testAskingForAManualsPagesSavesNone() async throws {
        let tool = ManualCaptureTool()
        await expect("Didn't open the camera for a manual", tool, ["action": "start"])
        await expect("Didn't remove a photographed manual", tool, ["action": "discard"], "none named")
        await expect("Didn't remove a photographed manual", tool, ["action": "discard", "id": "no-such-manual"])
        await expect(nil, tool, ["action": "status"])
        await expect(nil, tool, ["action": "list"])
        await expect(nil, tool, [:])
    }

    // MARK: - A call that ended in no reply claims nothing

    private func title(_ outcome: ToolExecutionOutcome, tool: String, action: String?,
                       report: ActivityToolReport? = nil) -> String? {
        ActivityFeed.toolCall(tool: tool, actionKey: action, effectClass: .write, gate: .ran(approvalSummary: nil),
                              outcome: outcome, invocationOrigin: .model, scheduledTask: nil, plannedStep: nil,
                              operationID: "call-1", jobThreadID: nil, report: report,
                              at: Date(timeIntervalSince1970: 1_790_000_000))?.title
    }

    func testACallWithNoReplyClaimsNothing() {
        let calls: [(String, [String?])] = [
            ("task", [nil]), ("propose_task", [nil]), ("evidence", ["exclude", "keep"]),
            ("field_session", [nil, "start", "set_job_reference", "set_job_details", "next_unit", "separate_earlier_work",
                               "pause", "resume", "end", "escalate", "export", "add_upcoming_job"]),
            ("parts_request", [nil, "send", "order", "email"]),
            ("procedure_runner", ["start", "next", "previous", "answer", "override", "complete", "finish"]),
            ("capture_flow", ["start", "answer", "skip", "back", "previous", "finish", "complete", "cancel"]),
            ("rule_chain", ["start", "answer", "stop", "cancel", "keep", "save", "share"]),
            ("propose_chain", [nil, "propose", "change", "withdraw", "stop", "cancel"]),
            ("escalate_to_expert", ["request", "escalate", "call", "send", "send_it", "resolve", "cancel"]),
            ("team_learning", ["note", "file", "add", "amend", "edit", "withdraw", "delete"]),
            ("project_note", ["save", "add", "note", "clear"]), ("photo_log", [nil]), ("scan_badge", [nil]),
            ("refrigerant_gauges", [nil]), ("scan_assist", ["start", "stop", "pause", "resume", "set_side"]),
            ("manual_capture", ["start", "discard"]), ("manual_lookup", [nil]), ("equipment_lookup", [nil]),
        ]
        for (tool, actions) in calls {
            for action in actions {
                for outcome in [ToolExecutionOutcome.failedBeforeExecution(reason: "x"),
                                .outcomeUnknown(operationID: "call-1", message: "x")] {
                    // A report made before the call went wrong never titles it.
                    for report in [nil, ActivityToolReport.titled("Reported too soon")] {
                        let made = title(outcome, tool: tool, action: action, report: report)
                        XCTAssertEqual(made?.hasPrefix("Tried to "), true,
                                       "\(tool) \(action ?? "-") \(outcome): \(made ?? "no row")")
                    }
                }
            }
        }
    }
}
