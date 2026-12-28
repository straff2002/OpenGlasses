import XCTest
@testable import OpenGlasses

/// Plan NT P2: a practice run and the one question it ends with, as the phone and the lens drive it.
@MainActor
final class PracticeRunTests: XCTestCase {

    private func atTheQuestion() throws -> PracticeRun {
        var run = try XCTUnwrap(PracticeRun(PracticeWalkthrough.readingALabel))
        for _ in run.procedure.steps { run.advance() }
        XCTAssertEqual(run.phase, .question)
        return run
    }

    private func check(options: [StepAnswer.Option] = [.init(id: "a", label: "A"), .init(id: "b", label: "B")],
                       answer: String = "a", revisit: String? = nil) -> KnowledgeCheck {
        KnowledgeCheck(question: "Which?", options: options, answer: answer, explanation: "Because.",
                       revisitStep: revisit)
    }

    private func procedure(_ check: KnowledgeCheck?) -> Procedure {
        Procedure(id: "p", title: "P", version: "1", steps: [
            .init(id: "look", title: "Look", instruction: "Look.",
                  branches: [.init(id: "wet", condition: "It is wet", next: "dry_it"),
                             .init(id: "dry", condition: "It is dry", next: "end")]),
            .init(id: "dry_it", title: "Dry it", instruction: "Dry it.", defaultNext: "end"),
            .init(id: "end", title: "End", instruction: "Done.", terminal: true),
        ], knowledgeCheck: check)
    }

    func testAWrongAnswerKeepsThePracticeOpenAndCanBeRetried() throws {
        var run = try atTheQuestion()
        run.answer("voltage")
        XCTAssertEqual(run.phase, .wrong(optionId: "voltage"))
        run.answer("current")
        XCTAssertEqual(run.phase, .wrong(optionId: "voltage"), "a second press grades nothing")
        run.advance()
        XCTAssertEqual(run.phase, .question)
        run.answer("current")
        XCTAssertEqual(run.phase, .passed)
        XCTAssertEqual(run.wrongAnswers, 1)
    }

    func testARightAnswerFinishesOnce() throws {
        var run = try atTheQuestion()
        run.answer("current")
        run.advance()
        XCTAssertEqual(run.phase, .finished)
        let finished = run
        run.advance(); run.back(); run.answer("voltage"); run.revisit()
        XCTAssertEqual(run, finished)
    }

    func testRevisitingGoesToTheStepThatTeachesItThenBackToTheQuestion() throws {
        var run = try atTheQuestion()
        run.answer("voltage")
        run.revisit()
        XCTAssertEqual(run.phase, .step)
        XCTAssertEqual(run.step?.id, "read_ratings")
        run.advance()
        XCTAssertEqual(run.phase, .question)
    }

    func testRevisitingAStepThePathMissedStillLeadsToTheQuestion() throws {
        var run = try XCTUnwrap(PracticeRun(procedure(check(revisit: "dry_it"))))
        run.take(route: "dry"); run.advance(); run.answer("b"); run.revisit()
        XCTAssertEqual(run.step?.id, "dry_it")
        run.advance(); run.advance()
        XCTAssertEqual(run.phase, .question)
    }

    func testBackLeavesTheQuestionForTheLastStep() throws {
        var run = try atTheQuestion()
        run.back()
        XCTAssertEqual(run.phase, .step)
        XCTAssertEqual(run.step?.id, "read_ratings")
        run.back()
        XCTAssertEqual(run.step?.id, "read_serial")
    }

    func testAStepWithRoutesWaitsForAChoice() throws {
        var run = try XCTUnwrap(PracticeRun(procedure(nil)))
        run.advance()
        XCTAssertEqual(run.step?.id, "look")
        run.take(route: "wet")
        XCTAssertEqual(run.step?.id, "dry_it")
        run.advance(); run.advance()
        XCTAssertEqual(run.phase, .finished, "no question: the last step is the end")
    }

    func testAQuestionThatCannotBeAskedIsNotAsked() throws {
        var run = try XCTUnwrap(PracticeRun(procedure(check(answer: "z"))))
        run.take(route: "dry"); run.advance()
        XCTAssertEqual(run.phase, .finished)
    }

    // MARK: - Lens

    func testTheLensCardCarriesTheQuestionTheHintAndTheExplanation() async throws {
        let source = PracticeSession(PracticeWalkthrough.readingALabel)
        for _ in PracticeWalkthrough.readingALabel.steps {
            XCTAssertFalse(source.current?.instruction?.isEmpty ?? true, "every step reads without a clip")
            await source.complete()
        }
        XCTAssertEqual(source.choices.map(\.id), ["voltage", "current", "frequency"])
        await source.complete()
        XCTAssertEqual(source.run?.phase, .question, "Done doesn't answer it")
        await source.choose("frequency")
        XCTAssertEqual(source.current?.instruction, source.run?.check?.hint)
        XCTAssertEqual(source.choices.map(\.id), [PracticeSession.retryId, PracticeSession.revisitId])
        await source.choose(PracticeSession.retryId)
        await source.choose("current")
        XCTAssertEqual(source.current?.instruction, source.run?.check?.explanation)
        await source.complete()
        XCTAssertNil(source.current)
    }

    // MARK: - Format

    func testTheShippedWalkthroughIsValid() {
        XCTAssertEqual(VaultValidator.validateProcedureGraph(PracticeWalkthrough.readingALabel), [])
        XCTAssertNotNil(PracticeWalkthrough.readingALabel.askableCheck)
    }

    func testTheImporterRefusesABadQuestion() {
        let bad = [check(answer: "z"), check(revisit: "nowhere"), check(options: [.init(id: "a", label: "A")]),
                   check(options: [.init(id: "a", label: "A"), .init(id: "a", label: "B")])]
        for question in bad {
            XCTAssertEqual(VaultValidator.validateProcedureGraph(procedure(question)).count, 1, "\(question)")
        }
        XCTAssertEqual(VaultValidator.validateProcedureGraph(procedure(check())), [])
    }

    func testTheQuestionRoundTripsAndItsAbsenceIsLeftOut() throws {
        let with = procedure(check(revisit: "end"))
        XCTAssertEqual(try JSONDecoder().decode(Procedure.self, from: JSONEncoder().encode(with)), with)
        let without = try JSONEncoder().encode(procedure(nil))
        XCTAssertFalse(String(decoding: without, as: UTF8.self).contains("knowledge_check"))
    }

    func testAHalfWrittenQuestionDoesNotLoseTheProcedure() throws {
        let json = #"{"id":"p","title":"P","version":"1","safety_notes":[],"knowledge_check":{"question":"Which?"},"#
            + #""steps":[{"id":"a","title":"A","instruction":"Look.","terminal":true}]}"#
        let decoded = try JSONDecoder().decode(Procedure.self, from: Data(json.utf8))
        XCTAssertNil(decoded.askableCheck)
    }

    func testEditingAStepKeepsTheQuestion() {
        let original = procedure(check())
        XCTAssertEqual(original.with(steps: original.steps), original)
    }

    // MARK: - Out of the job record

    /// A job's run ends at its last step: the question is never asked and the log never names it.
    func testAJobRunNeverAsksOrRecordsTheQuestion() throws {
        let root = ProcedureAnswerFixtures.temporaryRoot("PracticeRunTests")
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = try ProcedureRunner(starting: procedure(check()),
                                         logger: ProcedureAnswerFixtures.makeLogger(root: root))
        try runner.advance(choice: "dry")
        guard case .completed = try runner.advance(choice: nil) else { return XCTFail("the last step completes it") }
        XCTAssertFalse(runner.promptContext().contains("Which?"))
        XCTAssertNil(runner.captureRecord(sessionId: "s"))
    }
}
