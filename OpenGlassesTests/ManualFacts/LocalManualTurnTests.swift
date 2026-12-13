import XCTest
@testable import OpenGlasses

/// Plan MV P1: a manual question told apart from a job action, and how each is answered.
@MainActor
final class LocalManualTurnTests: XCTestCase {

    private func kind(_ turn: String, procedure: Bool = false) -> LocalManualTurn.Kind {
        LocalManualTurn.kind(of: turn, routing: ManualFactSupport.routing(procedure: procedure))
    }

    // MARK: - Which turns

    func testQuestions() {
        for turn in [
            "What should the manifold be on low fire, natural gas?", "how do I clean the flame sensor",
            "when does the blower start", "why is the manifold pressure high", "can I open the gas valve by hand?",
            "what does it mean if the pressure switch stays closed", "where's the flame sensor",
        ] {
            XCTAssertEqual(kind(turn), .question, turn)
        }
    }

    func testAValueNamedOrAnAnswerToAQuestionIsNotAQuestion() {
        for turn in ["low fire manifold pressure on natural gas", "natural gas", "high fire", "090XV60C", "E223",
                     "What does E223 mean?"] {
            XCTAssertEqual(kind(turn), .mayName, turn)
        }
    }

    /// Each of these does something on the job, or in the app, however like a question it sounds.
    func testActionsAndNearMissesAreNeverManualQuestions() {
        for turn in [
            "log manifold pressure 0.6 inches of water column", "can you log the manifold pressure",
            "record low fire manifold as 0.6", "the manifold pressure is 0.6", "manifold pressure 0.6", "0.6",
            "no, 0.6 not 0.5", "sorry, I meant the manifold pressure", "add a note that the flame sensor is dirty",
            "can you note the manifold pressure", "could you start the job", "end the job", "pause the job",
            "what job is this", "what's the status of the job", "next unit", "open a job for the Lennox furnace",
            "take a photo of the gas valve", "can you take a picture of the nameplate", "attach that photo",
            "show me the manifold table", "show me the page", "where does it say that", "open the page on manifold pressure",
            "calculate the superheat", "what's the voltage drop on 50 feet of 14 gauge", "work out the subcooling",
            "order a flame sensor", "can you order the part", "I need you to order a flame sensor",
            "text the customer the manifold pressure", "email the customer", "remind me to check the gas valve",
            "set a timer for five minutes", "set a timer for 5 minutes", "what time is it", "what's the weather",
            "start the pressure switch procedure", "close the job", "what stock do I have", "call the gas supplier",
            "and the other one?", "I want to update the equipment", "please mark it done",
        ] {
            XCTAssertEqual(kind(turn), .other, turn)
        }
    }

    /// While a step is running a short remark is its answer. A question is still a question.
    func testARunningProcedureTakesItsOwnAnswers() {
        for turn in ["low fire", "natural gas", "closed", "low fire manifold pressure on natural gas", "next", "repeat that"] {
            XCTAssertEqual(kind(turn, procedure: true), .other, turn)
        }
        XCTAssertEqual(kind("What should the manifold be on low fire, natural gas?", procedure: true), .question)
    }

    // MARK: - How each is answered

    private func plan(_ turn: String, on model: String? = nil, state: ManualFactSupport.TurnState? = nil, number: Int? = 1,
                      passages: [VaultRetriever.Passage] = []) throws -> LocalManualPlan {
        let source = ManualFactSupport.source(try ManualFactSupport.lennoxBook(),
                                              equipment: try model.map(ManualFactSupport.lennoxUnit),
                                              state: state ?? ManualFactSupport.TurnState(), passages: passages)
        return LocalManualPlan.make(for: turn, turn: number, source: source, contextWindow: 4096)
    }

    private func said(_ plan: LocalManualPlan) -> String? {
        if case .say(let reply) = plan { return reply.text }
        return nil
    }

    func testAFactIsSaidWithNoModelAndOnlyTheUnitsRow() throws {
        let turn = "What should the manifold be on low fire, natural gas?"
        let its = try XCTUnwrap(said(try plan(turn, on: "090XV60C")))
        XCTAssertTrue(its.hasPrefix("Low fire, natural gas, on the 090XV60C: manifold pressure 0.30 to 0.85"), its)
        XCTAssertFalse(its.contains("0.40"))
        let others = try XCTUnwrap(said(try plan(turn, on: "070XV36B")))
        XCTAssertTrue(others.contains("manifold pressure 0.40 to 0.95"), others)
        XCTAssertFalse(others.contains("0.30"))
        XCTAssertFalse(others.contains("0.85"))
    }

    func testAQuestionIsAskedBackAndItsAnswerIsTheValue() throws {
        let state = ManualFactSupport.TurnState()
        XCTAssertEqual(said(try plan("low fire manifold", on: "090XV60C", state: state, number: 1)), "Natural gas or LP?")
        let answer = try XCTUnwrap(said(try plan("natural gas", on: "090XV60C", state: state, number: 2)))
        XCTAssertTrue(answer.contains("0.30 to 0.85"), answer)
        XCTAssertEqual(try plan("natural gas", on: "090XV60C", state: state, number: 3), .today)
    }

    func testAnOldQuestionNeverTakesAnotherJobsTurn() throws {
        let state = ManualFactSupport.TurnState()
        XCTAssertEqual(said(try plan("low fire manifold", on: "090XV60C", state: state, number: 1)), "Natural gas or LP?")
        state.job = "another job"
        XCTAssertEqual(try plan("natural gas", on: "090XV60C", state: state, number: 2), .today)
    }

    /// A question with something more in it than one printed value gets no value, and never goes to
    /// the reader: the nameplate's figure for minimum input isn't a low fire manifold pressure.
    func testAQuestionAboutAPrintedQuantityNeverGoesToTheReader() throws {
        for turn in [
            "what's the nameplate manifold pressure on low fire, natural gas?", "what's the manifold on the low side?",
            "why is the manifold pressure high?", "what's the manifold pressure at minimum input?",
            "what should the manifold be at 8,000 feet?",
        ] {
            let reply = try XCTUnwrap(said(try plan(turn, on: "090XV60C")), turn)
            XCTAssertTrue(reply.hasSuffix("The manual prints manifold pressure here: Table 39, service manual page 67."), reply)
            for value in ["0.3", "0.5", "3.5", "0.85"] { XCTAssertFalse(reply.contains(value), reply) }
        }
        let missing = try XCTUnwrap(said(try plan("what's the CO2 at low fire on LP?", on: "090XV60C")))
        XCTAssertTrue(missing.hasPrefix("The manual doesn't print that value for those conditions."), missing)
    }

    func testAQuestionAboutWhatACardSaysIsRead() throws {
        guard case .read(let read) = try plan("how do I remove the flame sensor from the burner?", on: "090XV60C") else {
            return XCTFail("not read")
        }
        XCTAssertEqual(read.unit?.name, try ManualFactSupport.lennox().models.model(
            of: ManualFactSupport.lennoxUnit("090XV60C"))?.name)
        XCTAssertFalse(read.sources.isEmpty)
        XCTAssertLessThanOrEqual(read.sources.count, 2)
        guard case .card(let card)? = read.sources.first else { return XCTFail("no card") }
        XCTAssertTrue(card.body.contains("flame sensor"), card.body)
    }

    func testAnythingElseStaysOnTodaysPath() throws {
        for turn in ["how are you today?", "what's the capital of France?", "thanks, that's great", "I'm back from lunch",
                     "what's 12 times 9?", "log manifold pressure 0.6 inches of water column"] {
            XCTAssertEqual(try plan(turn, on: "090XV60C"), .today, turn)
        }
    }

    func testAnotherMachineGetsTheVaultsOwnRefusal() throws {
        let state = ManualFactSupport.TurnState()
        state.refusal = "These manuals aren't for that machine."
        XCTAssertEqual(said(try plan("what's the manifold pressure on the 58MVB080?", on: "090XV60C", state: state)),
                       "These manuals aren't for that machine.")
        XCTAssertEqual(try plan("what's the capital of France?", on: "090XV60C", state: state), .today)
    }

    /// A unit the vault doesn't cover is never read another unit's text.
    func testAnUncoveredUnitIsNotReadTo() throws {
        let unit = EquipmentRecognition.identity(stated: "58MVB080", resolution: .unmatched, source: .spoken)
        let book = try ManualFactSupport.lennoxBook()
        let source = ManualFactSupport.source(book, equipment: unit, state: ManualFactSupport.TurnState())
        XCTAssertEqual(LocalManualPlan.make(for: "how do I remove the flame sensor from the burner?", turn: 1, source: source,
                                            contextWindow: 4096), .say(.init(book.miss(.unitNotCovered))))
    }

    /// A vault with no tables has no values to give, and its text can still be read.
    func testAVaultWithNoFactsFileOrTablesStillReads() throws {
        let book = try ManualFactSupport.book([
            ("notes.md", "# Notes\n\n## Air filter\n\nThe air filter slides out to the left of the cabinet.\n"),
        ])
        let source = ManualFactSupport.source(book, state: ManualFactSupport.TurnState())
        guard case .read(let read) = LocalManualPlan.make(for: "which side does the air filter slide out of?", turn: 1,
                                                          source: source, contextWindow: 4096) else {
            return XCTFail("not read")
        }
        XCTAssertEqual(read.sources.count, 1)
    }
}
