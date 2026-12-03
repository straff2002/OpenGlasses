import XCTest
@testable import OpenGlasses

/// Plan KR follow-up (build 808) — a job closed as failed is recorded as Unresolved.
///
/// The technician said "Close the job as failed"; the model passed `deferred`, the record said
/// Deferred and the spoken confirmation said "failed". An outcome the tool did not know was
/// recorded as resolved. Headless: every job, customer and phrase here is invented.
@MainActor
final class UnresolvedOutcomeTests: XCTestCase {

    private var tempRoot: URL!
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnresolvedOutcomeTests-\(UUID().uuidString)", isDirectory: true)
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

    private func session(_ id: String = "s1", outcome: FieldSession.Outcome, ended: Date? = OpenLoopFixture.at(12),
                         customer: String? = "Smith") -> FieldSession {
        var session = FieldSession(id: id, vaultId: "refrigeration", assetId: nil, mode: .aiOnly,
                                   startedAt: OpenLoopFixture.at(8), outcome: outcome, escalations: [],
                                   billableSeconds: 0)
        session.endedAt = ended
        if let customer { session.site = JobSite(customer: customer) }
        return session
    }

    // MARK: The outcome

    func testUnresolvedRoundTripsAndIsNamedUnresolved() throws {
        XCTAssertEqual(FieldSession.Outcome.unresolved.rawValue, "unresolved")
        XCTAssertEqual(FieldSession.Outcome.unresolved.displayName, "Unresolved")
        let data = try JSONEncoder().encode(session(outcome: .unresolved))
        let decoded = try JSONDecoder().decode(FieldSession.self, from: data)
        XCTAssertEqual(decoded.outcome, .unresolved)
    }

    func testAnOutcomeNobodyKnowsDecodesRatherThanLosingTheJob() throws {
        let data = try JSONEncoder().encode(session(outcome: .resolved))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["outcome"] = "handed_to_the_moon"
        let decoded = try JSONDecoder().decode(FieldSession.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.outcome, .unresolved, "the fallback claims neither a fix, a return nor a handover")
        XCTAssertEqual(decoded.outcome, FieldSession.Outcome.unknownValueFallback)
        XCTAssertEqual(decoded.id, "s1")
        // Every known value still reads as itself.
        for outcome in [FieldSession.Outcome.inProgress, .paused, .resolved, .escalated, .deferred, .cancelled, .unresolved] {
            let raw = try JSONEncoder().encode([outcome])
            XCTAssertEqual(try JSONDecoder().decode([FieldSession.Outcome].self, from: raw), [outcome])
        }
    }

    func testTheModelsWordsForUnresolvedAreUnderstood() {
        for raw in ["unresolved", "failed", "FAILED", "not_fixed", "Not Fixed", "not-fixed", "unsuccessful",
                    " Unsuccessful ", "fail", "failure", "not resolved"] {
            XCTAssertEqual(FieldSession.Outcome.closing(raw), .unresolved, raw)
        }
        XCTAssertEqual(FieldSession.Outcome.closing("Resolved"), .resolved)
        XCTAssertEqual(FieldSession.Outcome.closing("deferred"), .deferred)
        XCTAssertEqual(FieldSession.Outcome.closing("escalated"), .escalated)
        XCTAssertEqual(FieldSession.Outcome.closing("canceled"), .cancelled)
        for raw in ["in_progress", "paused", "banana", "done", "", "fixed-ish"] {
            XCTAssertNil(FieldSession.Outcome.closing(raw), raw)
        }
    }

    // MARK: The technician's words

    func testTheReportedPhraseAndItsNeighboursNameUnresolved() {
        for said in ["Close the job as failed", "close the job as failed.", "Close the job as a failure",
                     "the job failed, close it", "the job has failed, wrap it up", "Close the job, I couldn't fix it",
                     "close the job, it's not fixed", "wrap it up, unresolved", "finish the job, it wasn't resolved",
                     "close the job, unable to fix it", "close it, wasn't fully fixed", "close the job as unsuccessful"] {
            XCTAssertEqual(TechnicianRequest.statedOutcome(said), .unresolved, said)
        }
    }

    func testOtherNamedOutcomes() {
        XCTAssertEqual(TechnicianRequest.statedOutcome("close the job, I'll come back tomorrow"), .deferred)
        XCTAssertEqual(TechnicianRequest.statedOutcome("close it as deferred"), .deferred)
        XCTAssertEqual(TechnicianRequest.statedOutcome("not fixed, I'll come back tomorrow, close it"), .deferred,
                       "a return visit is the more specific outcome")
        XCTAssertEqual(TechnicianRequest.statedOutcome("close the job, it's been escalated"), .escalated)
        XCTAssertEqual(TechnicianRequest.statedOutcome("close the job, it's fixed"), .resolved)
        XCTAssertEqual(TechnicianRequest.statedOutcome("close the job as resolved"), .resolved)
        XCTAssertEqual(TechnicianRequest.statedOutcome("don't worry, it's fixed, close the job"), .resolved)
    }

    func testWordsThatNameNoOutcome() {
        for said in ["Close the job", "close the job.", "wrap it up", "the pressure test failed, close the job",
                     "close the job, the fault keeps coming back", "I'm not coming back, close the job",
                     "cancel the job, it wasn't fixed", "cancel the job as failed", "yes"] {
            XCTAssertNil(TechnicianRequest.statedOutcome(said), said)
        }
    }

    func testTheStatedOutcomeWinsAndUnknownValuesAreRefused() {
        XCTAssertEqual(FieldSessionTool.closingOutcome(argument: "deferred", said: "Close the job as failed"),
                       .close(.unresolved), "the technician's own word wins")
        XCTAssertEqual(FieldSessionTool.closingOutcome(argument: "resolved", said: "close it, I couldn't fix it"),
                       .close(.unresolved))
        XCTAssertEqual(FieldSessionTool.closingOutcome(argument: "failed", said: "close the job"), .close(.unresolved))
        XCTAssertEqual(FieldSessionTool.closingOutcome(argument: nil, said: "close the job"), .close(.resolved))
        XCTAssertEqual(FieldSessionTool.closingOutcome(argument: "cancelled", said: "cancel the job"), .close(.cancelled),
                       "cancelling stays with the cancel rules")
        XCTAssertEqual(FieldSessionTool.closingOutcome(argument: "deferred", said: nil), .close(.deferred))
        guard case .refuse(let why) = FieldSessionTool.closingOutcome(argument: "banana", said: "close the job") else {
            return XCTFail("an unknown value must be refused, never recorded as resolved")
        }
        XCTAssertTrue(why.hasPrefix("Not ended"), why)
        for valid in ["'resolved'", "'unresolved'", "'deferred'", "'escalated'", "'cancelled'"] {
            XCTAssertTrue(why.contains(valid), why)
        }
        XCTAssertEqual(FieldSessionTool.closingOutcome(argument: "banana", said: "close the job as failed"),
                       .close(.unresolved), "a named outcome stands even beside an unknown value")
    }

    func testTheEndedResultNamesUnresolved() {
        let result = FieldSessionTool.endedResult(outcome: .unresolved, billing: "45 min", said: "Close the job as failed")
        XCTAssertTrue(result.hasPrefix("Session ended. Status: Unresolved."), result)
        XCTAssertEqual(ToolTurnEnd.parse(result), .afterConfirming(summary: "Job closed: unresolved, 45 min billable."))
    }

    // MARK: Through the tool

    func testTheReportedCloseIsRecordedAsUnresolved() async throws {
        let service = FieldSessionService(sessionsRoot: tempRoot.appendingPathComponent("sessions"))
        let started = try service.startSession(vaultId: "refrigeration", assetId: nil, jobReference: "J-8080")
        let tool = FieldSessionTool(service: service, currentUtterance: { "Close the job as failed" },
                                    previousReply: { nil })
        let ended = try await tool.execute(args: ["action": "end", "outcome": "deferred"])
        XCTAssertTrue(ended.hasPrefix("Session ended. Status: Unresolved."), ended)
        guard case .afterConfirming(let summary)? = ToolTurnEnd.parse(ended) else {
            return XCTFail("the close should end the turn: \(ended)")
        }
        XCTAssertTrue(summary.hasPrefix("Job closed: unresolved, "), summary)
        XCTAssertNil(service.activeSession)
        let record = try XCTUnwrap(service.history.first { $0.id == started.id })
        XCTAssertEqual(record.outcome, .unresolved)
        XCTAssertNotNil(record.endedAt, "an unresolved job is closed")
    }

    func testAnUnknownOutcomeLeavesTheJobOpen() async throws {
        let service = FieldSessionService(sessionsRoot: tempRoot.appendingPathComponent("sessions"))
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil, jobReference: "J-8081")
        let tool = FieldSessionTool(service: service, currentUtterance: { "close the job" }, previousReply: { nil })
        let refused = try await tool.execute(args: ["action": "end", "outcome": "banana"])
        XCTAssertTrue(refused.hasPrefix("Not ended"), refused)
        XCTAssertNotNil(service.activeSession, "nothing was recorded, least of all as resolved")
        let ended = try await tool.execute(args: ["action": "end", "outcome": "not_fixed"])
        XCTAssertTrue(ended.hasPrefix("Session ended. Status: Unresolved."), ended)
    }

    // MARK: How the app treats it

    func testAnOwedCheckDoesNotStopAnUnresolvedClose() {
        for route in [JobCloseSequence.Route.voice, .screen] {
            let inputs = JobCloseSequence.Inputs(requestedOutcome: .unresolved, openVerifications: ["Verify: the ready code"],
                                                 evidenceCount: 0, evidenceDecided: true, signOff: .allowed,
                                                 route: route)
            XCTAssertEqual(JobCloseSequence.decide(inputs), .proceed(outcome: .unresolved), "\(route)")
        }
    }

    func testAJobClosedUnresolvedTodayIsAnOpenLoop() {
        let loops = OpenLoopJobLoops.loops(
            OpenLoopJobFacts(sessions: [OpenLoopJobSession(session: session(outcome: .unresolved), reportSent: true)],
                             queue: [], signOffRequired: false),
            now: OpenLoopFixture.now, calendar: OpenLoopFixture.calendar)
        XCTAssertEqual(loops.map(\.id), ["unresolved:s1"])
        XCTAssertEqual(loops.first?.source, .unresolvedJob)
        XCTAssertEqual(loops.first?.action, .open(.job(.pastJob(sessionId: "s1"))))
        if let loop = loops.first {
            XCTAssertEqual(OpenLoopPhraser.clause(loop), "the Smith job was closed unresolved")
            XCTAssertEqual(WaitingOnYouText.title(loop), "Closed unresolved")
            XCTAssertEqual(WaitingOnYouText.detail(loop), "Smith")
        }
        for outcome in [FieldSession.Outcome.resolved, .deferred, .escalated, .cancelled] {
            let none = OpenLoopJobLoops.unresolvedJobs([OpenLoopJobSession(session: session(outcome: outcome), reportSent: true)])
            XCTAssertTrue(none.isEmpty, "\(outcome)")
        }
    }

    func testAnUnresolvedJobIsAFinishedVisitNotAnOpenOne() {
        let closed = session(outcome: .unresolved)
        XCTAssertFalse(closed.isActive)
        let index = JobHistoryIndex(sessions: [closed])
        XCTAssertEqual(index.visits.map(\.outcomeLabel), ["Unresolved"])
    }
}
