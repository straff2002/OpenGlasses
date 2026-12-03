import XCTest
@testable import OpenGlasses

/// A tool round whose words end on a question to the technician ends the turn (`RoundQuestion`).
/// Invented equipment and manual throughout.
@MainActor
final class RoundQuestionTests: XCTestCase {

    // MARK: - What counts as a question

    func testAQuestionBeforeItsCitationAsksTheTechnician() {
        XCTAssertTrue(RoundQuestion.asksTechnician(
            "The widget starts from the ready code. Is the display showing the ready code now? "
                + "Source: Invented Widget Manual, PDF p. 40 (printed p. 37)."))
        XCTAssertTrue(RoundQuestion.asksTechnician(
            "Is the fan running? Source: Invented Widget Manual, p. 12. Source: notes.md."),
                      "several citations are all trailers")
        XCTAssertTrue(RoundQuestion.asksTechnician("Is the checklist complete?\n\nSources: Invented Widget Manual, p. 12"))
        XCTAssertTrue(RoundQuestion.asksTechnician("Is the checklist complete? Source : notes.md"), "a spaced colon")
        XCTAssertTrue(RoundQuestion.asksTechnician("¿Está encendido el ventilador? Fuente: manual del widget, p. 12."))
        XCTAssertTrue(RoundQuestion.asksTechnician("**Is the fan running?**"), "emphasis around it")
        XCTAssertTrue(RoundQuestion.asksTechnician("Which model is on the nameplate, the A or the B?\n"))
        XCTAssertTrue(RoundQuestion.asksTechnician("Source: notes.md. Is the fan running?"), "a citation before the question")
    }

    func testAStatementOrAQuestionInTheMiddleAsksNothing() {
        XCTAssertFalse(RoundQuestion.asksTechnician("I'll check the manual for the start sequence."))
        XCTAssertFalse(RoundQuestion.asksTechnician("Is it the ready code? I'll check the manual."))
        XCTAssertFalse(RoundQuestion.asksTechnician(""))
        XCTAssertFalse(RoundQuestion.asksTechnician("Is the valve open? Resource: see the notes."),
                       "a word ending in a label is not a citation")
    }

    func testAFollowUpTailIsNotTheAnswer() {
        XCTAssertFalse(RoundQuestion.asksTechnician("The fan is wired to terminal 4. <next>Want the wiring diagram?"))
        XCTAssertTrue(RoundQuestion.asksTechnician("Is the fan wired? <next>Want the wiring diagram?"))
    }

    func testOnlyARoundWhoseCallsAllCompletedEndsTheTurn() {
        let call = ToolInvocation(id: "1", name: "manual_lookup", arguments: [:])
        let done = ToolDispatchOutcome(invocation: call, outcome: .completed("passages"), yieldReason: nil)
        let refused = ToolDispatchOutcome(invocation: call, outcome: .rejected(reason: "no"), yieldReason: nil)
        XCTAssertTrue(RoundQuestion.endsTurn(text: "Is the fan running?", outcomes: [done]))
        XCTAssertFalse(RoundQuestion.endsTurn(text: "Is the fan running?", outcomes: [done, refused]))
        XCTAssertFalse(RoundQuestion.endsTurn(text: "Is the fan running?", outcomes: []))
        XCTAssertFalse(RoundQuestion.endsTurn(text: "The fan is running.", outcomes: [done]))
    }

    // MARK: - In the tool loop

    private func adapter(turns: [AssistantTurn], endsOnQuestion: Bool = true,
                         execute: @escaping (String) -> ToolExecutionOutcome = { .completed("ok:\($0)") },
                         requests: Box<Int>, history: Box<[String]>) -> ProviderLoopAdapter {
        var adapter = ProviderLoopAdapter(
            label: "Test",
            dispatcher: ToolDispatcher(execute: { name, _, _, _ in execute(name) }, onStatus: { _ in }),
            performTurn: {
                defer { requests.value += 1 }
                return turns[min(requests.value, turns.count - 1)]
            },
            appendAssistantToolCall: { _ in history.value.append("assistant:toolcall") },
            appendToolResults: { history.value.append("results:" + $0.map(\.invocation.name).joined(separator: ",")) },
            finalize: { history.value.append("final:\($0.text)"); return $0.text })
        adapter.endsOnQuestion = endsOnQuestion
        return adapter
    }

    private let question = "Is the display showing the ready code? Source: Invented Widget Manual, p. 40."
    private func lookup(_ id: String) -> ToolInvocation { ToolInvocation(id: id, name: "manual_lookup", arguments: [:]) }

    /// The field report's shape: a round asks the technician something and calls a lookup beside
    /// it. The lookup runs, and the question is the reply; no further round is asked for.
    func testARoundThatAsksTheTechnicianEndsTheTurnAfterItsCallsRun() async throws {
        let requests = Box(0), history = Box<[String]>([])
        let loop = adapter(turns: [
            AssistantTurn(text: question, toolCalls: [lookup("1")]),
            AssistantTurn(text: "Hold the start button for five seconds. Is it showing the ready code?",
                          toolCalls: [lookup("2")]),
        ], requests: requests, history: history)

        let reply = try await runToolLoop(maxIterations: 5, adapter: loop, setStatus: { _ in })

        XCTAssertEqual(reply, question)
        XCTAssertEqual(requests.value, 1, "no second round")
        XCTAssertEqual(history.value, ["assistant:toolcall", "results:manual_lookup", "final:\(question)"])
    }

    func testARoundWithAFailedCallGoesOnSoTheModelCanCorrectIt() async throws {
        let requests = Box(0), history = Box<[String]>([])
        let loop = adapter(turns: [
            AssistantTurn(text: "I've recorded it. Is the fan running?",
                          toolCalls: [ToolInvocation(id: "1", name: "record_reading", arguments: [:])]),
            AssistantTurn(text: "That reading did not save. Say it again?"),
        ], execute: { _ in .failedBeforeExecution(reason: "not saved") }, requests: requests, history: history)

        let reply = try await runToolLoop(maxIterations: 5, adapter: loop, setStatus: { _ in })

        XCTAssertEqual(reply, "That reading did not save. Say it again?")
        XCTAssertEqual(requests.value, 2)
    }

    func testARoundThatSaysWhatItIsDoingGoesOn() async throws {
        let requests = Box(0), history = Box<[String]>([])
        let loop = adapter(turns: [
            AssistantTurn(text: "I'll check the manual.", toolCalls: [lookup("1")]),
            AssistantTurn(text: "The widget starts from the ready code."),
        ], requests: requests, history: history)

        let reply = try await runToolLoop(maxIterations: 5, adapter: loop, setStatus: { _ in })

        XCTAssertEqual(reply, "The widget starts from the ready code.")
        XCTAssertEqual(requests.value, 2)
    }

    func testOffTheLoopGoesOnAsBefore() async throws {
        let requests = Box(0), history = Box<[String]>([])
        let loop = adapter(turns: [
            AssistantTurn(text: question, toolCalls: [lookup("1")]),
            AssistantTurn(text: "Done."),
        ], endsOnQuestion: false, requests: requests, history: history)

        let reply = try await runToolLoop(maxIterations: 5, adapter: loop, setStatus: { _ in })

        XCTAssertEqual(reply, "Done.")
        XCTAssertEqual(requests.value, 2)
    }

    /// A yield in a round that also asks still ends the turn the yield's way.
    func testAYieldStillWins() async throws {
        let requests = Box(0), history = Box<[String]>([])
        let loop = adapter(turns: [
            AssistantTurn(text: "Ready?", toolCalls: [ToolInvocation(id: "1", name: "yield_to_human", arguments: [:])]),
        ], execute: { _ in .completed("YIELD_TO_HUMAN: say done when ready") }, requests: requests, history: history)

        let reply = try await runToolLoop(maxIterations: 5, adapter: loop, setStatus: { _ in })

        XCTAssertEqual(reply, "say done when ready")
    }
}

/// A section the turn names by its number, or by a two-word heading and little else, is carried
/// on past the passage found in it. Invented manual throughout.
@MainActor
final class SectionNamedByNumberTests: XCTestCase {

    private static let heading = "7.3 Startup checks"

    func testTheNumberNamesTheSectionWhateverTheHeadingsLength() {
        XCTAssertEqual(VaultRetriever.sectionNumber(of: Self.heading), "7.3")
        XCTAssertEqual(VaultRetriever.sectionNumber(of: "7 Startup"), "7")
        XCTAssertNil(VaultRetriever.sectionNumber(of: "Startup checks"))
        XCTAssertNil(VaultRetriever.sectionNumber(of: "Wire7.3 Startup"), "a number glued to a word is not a heading number")

        for turn in ["§7.3 Startup checks widget: wiring, transport bolts, debris", "section 7.3", "Sec. 7.3 please", "§ 7.3"] {
            XCTAssertTrue(VaultRetriever.turnNamesSection(Self.heading, turn: turn), turn)
        }
        for turn in ["set it to 7.3 bar", "§7.31", "§7.3.2 fan", "section 7", "what about §17.3"] {
            XCTAssertFalse(VaultRetriever.turnNamesSectionNumber(Self.heading, turn: turn), turn)
        }
        XCTAssertTrue(VaultRetriever.turnNamesSectionNumber("7 Startup", turn: "§7 please"))
        XCTAssertFalse(VaultRetriever.turnNamesSectionNumber("7 Startup", turn: "§7.3 please"))
    }

    func testATwoWordHeadingCountsWhenTheTurnIsLittleMore() {
        XCTAssertTrue(VaultRetriever.turnNamesSection(Self.heading, turn: "Startup checks"))
        XCTAssertTrue(VaultRetriever.turnNamesSection(Self.heading, turn: "read me the startup checks list"))
        XCTAssertFalse(VaultRetriever.turnNamesSection(
            Self.heading, turn: "what startup checks cover the widget compressor wiring and valves"),
                       "a two-word heading said in passing")
        XCTAssertFalse(VaultRetriever.turnNamesSection("Gas Piping", turn: "gas piping"), "one content word is never enough")
    }

    func testASectionNamedByItsNumberIsCarriedOn() {
        func raw(_ index: Int, _ text: String, section: String?, sim: Float = 0) -> DocumentStore.Passage {
            DocumentStore.Passage(documentId: "widget", documentName: "Invented Widget Manual", chunkIndex: index,
                                  text: text, similarity: sim, page: 40, section: section)
        }
        let item = { (index: Int) in "Item \(index - 59) of the invented list: check the invented part "
            + String(repeating: "and note what the widget shows. ", count: 8) }
        var retriever = VaultRetriever(query: { _, _ in [
            raw(60, item(60), section: Self.heading, sim: 0.6),
            raw(12, "General notes on the invented widget.", section: "General", sim: 0.55),
        ] })
        let following = (61...63).map { raw($0, item($0), section: Self.heading) }
            + [raw(64, "The next invented section.", section: "7.4 Startup run")]
        retriever.followingChunks = { passage, limit in
            following.filter { $0.chunkIndex > passage.chunkIndex }.prefix(limit).map { $0 }
        }

        let order = retriever.retrieve(.init(turn: "§7.3 invented widget list")).passages.map(\.chunkIndex)
        XCTAssertEqual(Array(order.prefix(4)), [60, 61, 62, 63], "\(order)")
        XCTAssertFalse(order.contains(64), "the next section is not carried: \(order)")

        let unnamed = retriever.retrieve(.init(turn: "invented widget list")).passages.map(\.chunkIndex)
        XCTAssertFalse(unnamed.contains(61), "\(unnamed)")
    }
}
