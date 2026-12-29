import XCTest
@testable import OpenGlasses

/// Plan BG P3 — the shared tool-loop driver + dispatcher that replaced the four duplicated provider
/// loops. Exercised here with a synthetic adapter + in-memory history, no network.
@MainActor
final class ToolLoopDriverTests: XCTestCase {

    // MARK: - ToolDispatcher

    func testDispatcherExecutesWellFormedCallAndTracksStatus() async {
        var statuses: [ToolCallStatus] = []
        let dispatcher = ToolDispatcher(
            execute: { name, args, _, _ in .completed("ran \(name) with \(args["x"] ?? "?")") },
            onStatus: { statuses.append($0) }
        )
        let outcome = await dispatcher.dispatch(
            ToolInvocation(id: "1", name: "calc", arguments: ["x": 5])
        )
        XCTAssertTrue(outcome.result.isSuccess)
        XCTAssertNil(outcome.yieldReason)
        XCTAssertEqual(statuses, [.executing("calc"), .completed("calc")])
    }

    func testDispatcherReturnsParseErrorForNilArgumentsWithoutExecuting() async {
        var executed = false
        let dispatcher = ToolDispatcher(
            execute: { _, _, _, _ in executed = true; return .completed("should not run") },
            onStatus: { _ in }
        )
        let outcome = await dispatcher.dispatch(
            ToolInvocation(id: "1", name: "weather", arguments: nil)
        )
        XCTAssertFalse(executed, "Malformed args must not reach the executor")
        guard case .failure(let msg) = outcome.result else { return XCTFail("expected failure") }
        XCTAssertTrue(msg.contains("Could not parse the arguments for 'weather'"))
    }

    func testDispatcherReportsFailureStatus() async {
        var statuses: [ToolCallStatus] = []
        let dispatcher = ToolDispatcher(
            execute: { _, _, _, _ in .failedBeforeExecution(reason: "boom") },
            onStatus: { statuses.append($0) }
        )
        _ = await dispatcher.dispatch(ToolInvocation(id: "1", name: "t", arguments: [:]))
        XCTAssertEqual(statuses, [.executing("t"), .failed("t", "Failed")])
    }

    func testYieldReasonParsedFromSuccessfulYieldCall() {
        let reason = ToolDispatcher.yieldReason(
            name: "yield_to_human",
            result: .success("YIELD_TO_HUMAN: check the stove\nWaiting for you to say \"done\" or \"continue\" when ready.")
        )
        XCTAssertEqual(reason, "check the stove")
    }

    func testYieldReasonNilForOtherTools() {
        XCTAssertNil(ToolDispatcher.yieldReason(name: "calc", result: .success("YIELD_TO_HUMAN: x")))
        XCTAssertNil(ToolDispatcher.yieldReason(name: "yield_to_human", result: .failure("nope")))
        XCTAssertNil(ToolDispatcher.yieldReason(name: "yield_to_human", result: .success("plain text")))
    }

    // MARK: - runToolLoop

    /// Builds an adapter whose `performTurn` replays a scripted list of turns and records history +
    /// dispatched calls into shared arrays for assertions.
    private func makeScriptedAdapter(
        label: String = "Test",
        turns: [AssistantTurn],
        execute: @escaping (String, [String: Any], String?, String?) async -> ToolExecutionOutcome
            = { name, _, _, _ in .completed("ok:\(name)") },
        history: Box<[String]>,
        statuses: Box<[ToolCallStatus]>
    ) -> ProviderLoopAdapter {
        var index = 0
        return ProviderLoopAdapter(
            label: label,
            dispatcher: ToolDispatcher(execute: execute, onStatus: { statuses.value.append($0) }),
            performTurn: {
                defer { index += 1 }
                guard index < turns.count else {
                    // Keep returning tool calls to force the loop to exhaust iterations.
                    return turns.last ?? AssistantTurn(text: "")
                }
                return turns[index]
            },
            appendAssistantToolCall: { _ in history.value.append("assistant:toolcall") },
            appendToolResults: { outcomes in
                history.value.append("results:" + outcomes.map { $0.invocation.name }.joined(separator: ",")) },
            finalize: { turn in history.value.append("final:\(turn.text)"); return turn.text }
        )
    }

    func testLoopReturnsFinalAnswerWithNoTools() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        let adapter = makeScriptedAdapter(
            turns: [AssistantTurn(text: "hello")],
            history: history, statuses: statuses
        )
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "hello")
        XCTAssertEqual(history.value, ["final:hello"])
        XCTAssertEqual(statuses.value.last, .idle)
    }

    func testLoopDispatchesToolsThenReturnsFinalAnswer() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        let adapter = makeScriptedAdapter(
            turns: [
                AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "calc", arguments: [:])]),
                AssistantTurn(text: "done")
            ],
            history: history, statuses: statuses
        )
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "done")
        XCTAssertEqual(history.value, ["assistant:toolcall", "results:calc", "final:done"])
    }

    // MARK: - A stall after a tool has answered

    /// A search returned and the model's next reply promised to search ("Vou pesquisar… um
    /// momento"); the loop spoke it and the wearer waited ten minutes. Now it asks once more,
    /// with the results still in history and the stall itself kept out of it.
    func testAStallAfterAToolResultIsReaskedOnceAndNotSpoken() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(
            turns: [
                AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "web_search", arguments: [:])]),
                AssistantTurn(text: "Vou pesquisar a programação. Um momento, por favor."),
                AssistantTurn(text: "Às quinze e trinta dá Eliminators.")
            ],
            history: history, statuses: statuses
        )
        adapter.appendUserNote = { _ in history.value.append("note") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "Às quinze e trinta dá Eliminators.")
        XCTAssertEqual(history.value, ["assistant:toolcall", "results:web_search", "note",
                                       "final:Às quinze e trinta dá Eliminators."],
                       "the stalled reply is never finalised; the note goes in; the answer follows")
    }

    /// Twice is the answer: one re-ask, then whatever comes back is spoken, as before.
    func testASecondStallIsSpokenAsTheAnswer() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(
            turns: [
                AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "web_search", arguments: [:])]),
                AssistantTurn(text: "One moment, let me check."),
                AssistantTurn(text: "Hold on, I'll look that up.")
            ],
            history: history, statuses: statuses
        )
        adapter.appendUserNote = { _ in history.value.append("note") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "Hold on, I'll look that up.")
        XCTAssertEqual(history.value.filter { $0 == "note" }.count, 1)
    }

    /// Before any tool has run, "one moment" is an honest opener and is not re-asked.
    func testAStallWithNoToolResultIsNotReasked() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(turns: [AssistantTurn(text: "One moment, let me check.")],
                                          history: history, statuses: statuses)
        adapter.appendUserNote = { _ in history.value.append("note") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "One moment, let me check.")
        XCTAssertEqual(history.value, ["final:One moment, let me check."])
    }

    /// A provider with no way to append a note speaks the stall, as before.
    func testAProviderWithoutANoteHookSpeaksTheStall() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        let adapter = makeScriptedAdapter(
            turns: [
                AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "web_search", arguments: [:])]),
                AssistantTurn(text: "One moment, let me check.")
            ],
            history: history, statuses: statuses
        )
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "One moment, let me check.")
    }

    // MARK: - A save claimed with no call behind it

    private let falseSave = "Done, I've recorded supply air at 140 degrees."

    /// On a checked turn, "I've recorded that" with nothing called is asked for once more with the
    /// tools still offered, and the claiming reply is never finalised.
    func testAnUnbackedSaveClaimIsReaskedAndTheCallThatFollowsBacksTheAnswer() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(
            turns: [
                AssistantTurn(text: falseSave),
                AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "reading", arguments: [:])]),
                AssistantTurn(text: "Recorded supply air at 140 degrees.")
            ],
            history: history, statuses: statuses
        )
        adapter.checksSaveClaims = true
        adapter.appendUserNote = { history.value.append("note:\($0)") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "Recorded supply air at 140 degrees.")
        XCTAssertEqual(history.value, ["note:\(CloudSaveClaim.correction)", "assistant:toolcall", "results:reading",
                                       "final:Recorded supply air at 140 degrees."])
    }

    func testAClaimRepeatedAfterTheReaskIsSaidWithoutIt() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(
            turns: [AssistantTurn(text: falseSave), AssistantTurn(text: "I've logged it. Anything else?")],
            history: history, statuses: statuses
        )
        adapter.checksSaveClaims = true
        adapter.appendUserNote = { _ in history.value.append("note") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "\(CloudSaveClaim.notSavedLine) Anything else?")
        XCTAssertEqual(history.value, ["note", "final:\(CloudSaveClaim.notSavedLine) Anything else?"],
                       "one re-ask, and the model's history holds what the wearer heard")
    }

    func testWithNoWayToAskAgainTheClaimIsTakenOutAtOnce() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(turns: [AssistantTurn(text: falseSave)], history: history, statuses: statuses)
        adapter.checksSaveClaims = true
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, CloudSaveClaim.notSavedLine)
    }

    func testABackedClaimIsSaidAsWritten() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(
            turns: [
                AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "reading", arguments: [:])]),
                AssistantTurn(text: "Logged supply air at 140 degrees.")
            ],
            history: history, statuses: statuses
        )
        adapter.checksSaveClaims = true
        adapter.appendUserNote = { _ in history.value.append("note") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "Logged supply air at 140 degrees.")
        XCTAssertFalse(history.value.contains("note"))
    }

    /// The reading tool words a refusal as an ordinary result, so the call completed and saved nothing.
    func testAReadingTheToolRefusedBacksNothing() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(
            turns: [
                AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "reading", arguments: [:])]),
                AssistantTurn(text: "I've recorded return air at 120."),
                AssistantTurn(text: "There is no return air reading to correct, so nothing was changed.")
            ],
            execute: { _, _, _, _ in .completed("There is no reading called return air on this unit.") },
            history: history, statuses: statuses
        )
        adapter.checksSaveClaims = true
        adapter.appendUserNote = { _ in history.value.append("note") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "There is no return air reading to correct, so nothing was changed.")
        XCTAssertEqual(history.value.filter { $0 == "note" }.count, 1)
    }

    /// Off a job, or on a turn that only asked, the adapter does not opt in and nothing changes.
    func testAnUncheckedTurnSaysTheReplyAsWritten() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(turns: [AssistantTurn(text: falseSave)], history: history, statuses: statuses)
        adapter.appendUserNote = { _ in history.value.append("note") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, falseSave)
        XCTAssertEqual(history.value, ["final:\(falseSave)"])
    }

    // MARK: - A reply that says something was asked or sent (`CloudActionClaim`)

    private let falseAsk = "I've asked your computer which branch the project is on."

    /// What a phone heard on 2026-12-29: no job open, nothing called, and the reply said as written.
    /// The question reached the computer only when the wearer asked again.
    func testSayingTheComputerWasAskedWithNoCallIsReaskedAndTheCallIsMade() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), made = Box<[CloudActionClaim.Call]>([])
        var adapter = makeScriptedAdapter(
            turns: [
                AssistantTurn(text: falseAsk),
                AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "code_agent", arguments: [:])]),
                AssistantTurn(text: "I've asked your computer. I'll tell you what it says.")
            ],
            execute: { name, _, _, _ in
                made.value.append(.init(name: name, ran: true, resultText: "Sent to your computer."))
                return .completed("Sent to your computer.")
            },
            history: history, statuses: statuses
        )
        adapter.actionClaims = .init("Ask my computer which branch the project is on", assistantName: "Avenkin",
                                     calls: { made.value })
        adapter.appendUserNote = { history.value.append("note:\($0)") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(made.value.map(\.name), ["code_agent"], "the question is really asked")
        XCTAssertEqual(result, "I've asked your computer. I'll tell you what it says.")
        XCTAssertEqual(history.value, ["note:\(CloudActionClaim.correction)", "assistant:toolcall", "results:code_agent",
                                       "final:I've asked your computer. I'll tell you what it says."],
                       "the claiming reply is never kept")
    }

    func testAnActionClaimedAgainAfterTheReaskIsSaidWithoutTheClaim() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(
            turns: [AssistantTurn(text: falseAsk), AssistantTurn(text: falseAsk + " Anything else?")],
            history: history, statuses: statuses
        )
        adapter.actionClaims = .init("Ask my computer which branch the project is on", assistantName: "Avenkin")
        adapter.appendUserNote = { _ in history.value.append("note") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        let said = "Nothing was sent to your computer or agent. Please ask me again. Anything else?"
        XCTAssertEqual(result, said)
        XCTAssertEqual(history.value, ["note", "final:\(said)"], "the model remembers what the wearer heard")
    }

    /// The last round offers no tool, so there is nothing left to ask again.
    func testAnActionClaimedInTheWrapUpIsTakenOut() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        let search = AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "web_search", arguments: [:])])
        var adapter = makeScriptedAdapter(turns: [search, AssistantTurn(text: falseAsk)],
                                          history: history, statuses: statuses)
        adapter.actionClaims = .init("Ask my computer which branch the project is on", assistantName: "Avenkin")
        let result = try await runToolLoop(maxIterations: 1, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "Nothing was sent to your computer or agent. Please ask me again.")
    }

    /// One re-ask covers a reply that is wrong both ways, and both lines are said if it is repeated.
    func testAFalseSaveAndAFalseSendShareTheOneReask() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        let both = "I've recorded supply air at 140. I've asked your computer about it."
        var adapter = makeScriptedAdapter(turns: [AssistantTurn(text: both), AssistantTurn(text: both)],
                                          history: history, statuses: statuses)
        adapter.checksSaveClaims = true
        adapter.actionClaims = .init("Record supply air 140 and ask my computer about it", assistantName: "Avenkin")
        adapter.appendUserNote = { history.value.append("note:\($0)") }
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, CloudSaveClaim.notSavedLine
                       + " Nothing was sent to your computer or agent. Please ask me again.")
        XCTAssertEqual(history.value.dropLast(), ["note:\(CloudSaveClaim.correction)", "note:\(CloudActionClaim.correction)"])
    }

    // MARK: - A reply with no words in it

    /// A scripted adapter on a provider that keeps an empty reply, with the re-ask wired in.
    private func makeSilenceAdapter(turns: [AssistantTurn], history: Box<[String]>,
                                    statuses: Box<[ToolCallStatus]>, requests: Box<Int>,
                                    optedIn: Bool = true) -> ProviderLoopAdapter {
        var adapter = makeScriptedAdapter(turns: turns, history: history, statuses: statuses)
        let perform = adapter.performTurn
        adapter = ProviderLoopAdapter(
            label: adapter.label, dispatcher: adapter.dispatcher,
            performTurn: { requests.value += 1; return try await perform() },
            appendAssistantToolCall: adapter.appendAssistantToolCall,
            appendToolResults: adapter.appendToolResults, finalize: adapter.finalize,
            appendUserNote: { history.value.append("note:\($0)") })
        adapter.asksAgainWhenSilent = optedIn
        return adapter
    }

    private func toolCall(_ name: String = "web_search") -> AssistantTurn {
        AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: name, arguments: [:])])
    }

    func testAnEmptyReplyIsAskedForOnceAndTheAnswerIsReturned() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        let adapter = makeSilenceAdapter(turns: [AssistantTurn(text: ""), AssistantTurn(text: "It's noon.")],
                                         history: history, statuses: statuses, requests: requests)
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "It's noon.")
        XCTAssertEqual(requests.value, 2)
        XCTAssertEqual(history.value, ["note:\(StallReplyPolicy.silenceNudge)", "final:It's noon."],
                       "the empty reply is never finalised")
    }

    func testABlankReplyCountsAsEmpty() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        let adapter = makeSilenceAdapter(turns: [AssistantTurn(text: " \n "), AssistantTurn(text: "It's noon.")],
                                         history: history, statuses: statuses, requests: requests)
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "It's noon.")
    }

    /// With no tool to speak from, the turn ends as it always did, and no third request is made.
    func testASecondEmptyWithNoToolsEndsTheTurnAsBefore() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        let adapter = makeSilenceAdapter(turns: [AssistantTurn(text: ""), AssistantTurn(text: "")],
                                         history: history, statuses: statuses, requests: requests)
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "")
        XCTAssertEqual(requests.value, 2)
        XCTAssertEqual(history.value, ["note:\(StallReplyPolicy.silenceNudge)", "final:"])
        XCTAssertEqual(statuses.value.last, .idle)
    }

    func testAnEmptyReplyAfterAToolIsAskedForOnce() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        let adapter = makeSilenceAdapter(turns: [toolCall(), AssistantTurn(text: ""), AssistantTurn(text: "Two listings.")],
                                         history: history, statuses: statuses, requests: requests)
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "Two listings.")
        XCTAssertEqual(history.value, ["assistant:toolcall", "results:web_search",
                                       "note:\(StallReplyPolicy.silenceNudge)", "final:Two listings."])
    }

    /// The tool did something on the technician's behalf, so the turn says what, not nothing.
    func testASecondEmptyAfterAToolSaysWhatTheToolsAnswered() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        var adapter = makeSilenceAdapter(turns: [toolCall("close_task"), AssistantTurn(text: ""), AssistantTurn(text: "")],
                                         history: history, statuses: statuses, requests: requests)
        adapter = ProviderLoopAdapter(
            label: adapter.label,
            dispatcher: ToolDispatcher(execute: { _, _, _, _ in .completed("Task closed.") }, onStatus: { _ in }),
            performTurn: adapter.performTurn, appendAssistantToolCall: adapter.appendAssistantToolCall,
            appendToolResults: adapter.appendToolResults, finalize: adapter.finalize,
            appendUserNote: adapter.appendUserNote, asksAgainWhenSilent: true)
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, ToolLoopBudget.doneSoFarPrefix + "Task closed.")
        XCTAssertEqual(requests.value, 3, "the tool round, the empty reply, and the one re-ask")
        XCTAssertEqual(history.value.last, "final:\(result)")
        XCTAssertEqual(statuses.value.last, .idle)
    }

    /// One re-ask a turn, whichever cause spent it.
    func testAStallThenAnEmptyIsNotAskedForTwice() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        let adapter = makeSilenceAdapter(
            turns: [toolCall(), AssistantTurn(text: "One moment, let me check."), AssistantTurn(text: "")],
            history: history, statuses: statuses, requests: requests)
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(requests.value, 3)
        XCTAssertEqual(history.value.filter { $0.hasPrefix("note:") }, ["note:\(StallReplyPolicy.nudge)"])
        XCTAssertFalse(result.isEmpty, "the tool answered, so the turn says what it answered")
    }

    func testAnEmptyThenAStallIsSpokenAsTheAnswer() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        let adapter = makeSilenceAdapter(
            turns: [toolCall(), AssistantTurn(text: ""), AssistantTurn(text: "One moment, let me check.")],
            history: history, statuses: statuses, requests: requests)
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "One moment, let me check.")
        XCTAssertEqual(requests.value, 3)
    }

    /// A provider that throws on an empty reply hops to the next model at once, with no extra request.
    func testOptedOutTheEmptyReplyGoesStraightToFinalize() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        var adapter = makeSilenceAdapter(turns: [AssistantTurn(text: ""), AssistantTurn(text: "never")],
                                         history: history, statuses: statuses, requests: requests, optedIn: false)
        adapter = ProviderLoopAdapter(
            label: adapter.label, dispatcher: adapter.dispatcher, performTurn: adapter.performTurn,
            appendAssistantToolCall: adapter.appendAssistantToolCall,
            appendToolResults: adapter.appendToolResults,
            finalize: { turn in
                guard !turn.text.isEmpty else { throw LLMError.invalidResponse("Test") }
                return turn.text
            },
            appendUserNote: adapter.appendUserNote)
        do {
            _ = try await runToolLoop(maxIterations: 5, adapter: adapter, setStatus: { statuses.value.append($0) })
            XCTFail("expected the empty reply to throw")
        } catch LLMError.invalidResponse {
            XCTAssertEqual(requests.value, 1, "no extra request before the hop")
            XCTAssertEqual(history.value, [])
        }
    }

    func testOptedOutASecondRoundEmptyEndsAsBefore() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        let adapter = makeSilenceAdapter(turns: [toolCall(), AssistantTurn(text: "")],
                                         history: history, statuses: statuses, requests: requests, optedIn: false)
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "")
        XCTAssertEqual(requests.value, 2)
        XCTAssertEqual(history.value, ["assistant:toolcall", "results:web_search", "final:"])
    }

    /// Without a way to add the note there is nothing to ask with.
    func testWithoutANoteHookAnEmptyReplyEndsAsBefore() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(turns: [AssistantTurn(text: "")], history: history, statuses: statuses)
        adapter.asksAgainWhenSilent = true
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "")
        XCTAssertEqual(history.value, ["final:"])
    }

    /// The reset tool's result says to say nothing: the app confirms it once the context is clear.
    func testABlankReplyAfterTheResetToolIsNotAskedFor() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        let adapter = makeSilenceAdapter(turns: [toolCall("new_topic"), AssistantTurn(text: "")],
                                         history: history, statuses: statuses, requests: requests)
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "")
        XCTAssertEqual(requests.value, 2)
        XCTAssertEqual(history.value, ["assistant:toolcall", "results:new_topic", "final:"])
    }

    /// The re-ask on the last round leaves the wrap-up to speak from, as a stall there does.
    func testAnEmptyOnTheLastRoundGoesToTheWrapUp() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([]), requests = Box(0)
        let adapter = makeSilenceAdapter(turns: [toolCall(), AssistantTurn(text: ""), AssistantTurn(text: "Wrapped up.")],
                                         history: history, statuses: statuses, requests: requests)
        let result = try await runToolLoop(maxIterations: 2, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "Wrapped up.")
        XCTAssertEqual(requests.value, 3)
    }

    func testLoopShortCircuitsOnYield() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        let adapter = makeScriptedAdapter(
            turns: [AssistantTurn(text: "", toolCalls: [
                ToolInvocation(id: "1", name: "yield_to_human", arguments: [:]),
                ToolInvocation(id: "2", name: "never", arguments: [:])
            ])],
            execute: { name, _, _, _ in
                name == "yield_to_human" ? .completed("YIELD_TO_HUMAN: your turn") : .completed("ran")
            },
            history: history, statuses: statuses
        )
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "your turn")
        // Only the yielding call was dispatched — the second tool never ran. It is still answered:
        // the assistant message names both calls, and a call with no result breaks the next request.
        XCTAssertEqual(history.value, ["assistant:toolcall", "results:yield_to_human,never"])
        XCTAssertEqual(statuses.value.last, .yielded("yield_to_human"))
    }

    /// A yield in the middle of a turn: what ran keeps its result, the yield keeps its own, and
    /// everything after it is answered as not run without being executed.
    func testYieldAnswersEveryCallOfTheTurnAndRunsNothingAfterIt() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        let executed = Box<[String]>([])
        let appended = Box<[ToolDispatchOutcome]>([])
        var served = false
        let adapter = ProviderLoopAdapter(
            label: "Test",
            dispatcher: ToolDispatcher(
                execute: { name, _, _, _ in
                    executed.value.append(name)
                    return name == "yield_to_human" ? .completed("YIELD_TO_HUMAN: your turn") : .completed("ran")
                },
                onStatus: { statuses.value.append($0) }),
            performTurn: {
                XCTAssertFalse(served, "a yield ends the loop; no second request is made")
                served = true
                return AssistantTurn(text: "", toolCalls: [
                    ToolInvocation(id: "1", name: "first", arguments: [:]),
                    ToolInvocation(id: "2", name: "yield_to_human", arguments: [:]),
                    ToolInvocation(id: "3", name: "send_message", arguments: [:]),
                    ToolInvocation(id: "4", name: "last", arguments: [:])
                ])
            },
            appendAssistantToolCall: { _ in history.value.append("assistant:toolcall") },
            appendToolResults: { appended.value.append(contentsOf: $0) },
            finalize: { $0.text })

        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })

        XCTAssertEqual(result, "your turn")
        XCTAssertEqual(executed.value, ["first", "yield_to_human"], "nothing after the yield runs")
        XCTAssertEqual(appended.value.map { $0.invocation.id }, ["1", "2", "3", "4"],
                       "every call the assistant message names has a result")
        XCTAssertEqual(appended.value[0].outcome, .completed("ran"))
        for unrun in appended.value.suffix(2) {
            XCTAssertEqual(unrun.outcome,
                           .failedBeforeExecution(reason: ToolDispatcher.notRunAfterYield(unrun.invocation.name)))
            XCTAssertEqual(unrun.retryDisposition, .safeToRetry, "nothing happened, so it may be asked for again")
            XCTAssertNil(unrun.yieldReason)
        }
    }

    /// The budget is spent but the tools already ran, so the turn is put into words rather than
    /// thrown away as a server failure — and a call the wrap-up asks for is answered, not run.
    func testExhaustedLoopWrapsUpWithoutRunningMoreTools() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var executed = 0
        // Every turn calls a tool → the loop never reaches a final answer by itself. Each answer
        // differs, so this is a budget running out, not a model repeating itself.
        let adapter = makeScriptedAdapter(
            turns: [AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "loop", arguments: [:])])],
            execute: { _, _, _, _ in executed += 1; return .completed("Step \(executed) done.") },
            history: history, statuses: statuses
        )
        let result = try await runToolLoop(maxIterations: 3, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(executed, 3, "dispatched exactly maxIterations times, never in the wrap-up")
        XCTAssertEqual(result, "Done so far: Step 1 done. Step 2 done. Step 3 done.")
        XCTAssertEqual(history.value.filter { $0.hasPrefix("results:") }.count, 4,
                       "the wrap-up's calls get answers so the history stays well-formed")
        XCTAssertEqual(history.value.last, "final:\(result)", "the summary goes through finalize")
        XCTAssertEqual(statuses.value.last, .idle)
    }

    /// Nothing succeeded, so there is nothing to summarise: the old sentence, as before.
    func testTheCannedSentenceIsKeptWhenNothingSucceeded() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var attempt = 0
        let adapter = makeScriptedAdapter(
            turns: [AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "loop", arguments: [:])])],
            execute: { _, _, _, _ in attempt += 1; return .failedBeforeExecution(reason: "No session \(attempt).") },
            history: history, statuses: statuses
        )
        let result = try await runToolLoop(maxIterations: 2, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, ToolLoopBudget.spokenFallback)
        XCTAssertEqual(history.value.last, "final:\(ToolLoopBudget.spokenFallback)")
    }

    // MARK: - The wrap-up offers no tools

    func testTheWrapUpUsesPerformWrapUpWhenTheProviderHasOne() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(
            turns: [AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "task", arguments: [:])])],
            execute: { _, args, _, _ in .completed("ran \(args.count)") },
            history: history, statuses: statuses
        )
        var wrapUps = 0
        adapter.performWrapUp = {
            wrapUps += 1
            return AssistantTurn(text: "Closed the Verify task.")
        }
        let result = try await runToolLoop(maxIterations: 1, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(wrapUps, 1)
        XCTAssertEqual(result, "Closed the Verify task.")
        XCTAssertEqual(history.value, ["assistant:toolcall", "results:task", "final:Closed the Verify task."])
    }

    /// The flag a provider reads while it builds the request is raised for the wrap-up only.
    func testWithholdingRaisesTheFlagForTheWrapUpOnly() async throws {
        let withholding = ToolWithholding()
        var seen: [Bool] = []
        let adapter = ProviderLoopAdapter(
            label: "Test",
            dispatcher: ToolDispatcher(execute: { _, _, _, _ in .completed("ok") }, onStatus: { _ in }),
            performTurn: {
                seen.append(withholding.active)
                return withholding.active
                    ? AssistantTurn(text: "All done.")
                    : AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "\(seen.count)", name: "t",
                                                                          arguments: ["n": seen.count])])
            },
            appendAssistantToolCall: { _ in },
            appendToolResults: { _ in },
            finalize: { $0.text }
        ).withholdingTools(withholding)
        let result = try await runToolLoop(maxIterations: 2, adapter: adapter, setStatus: { _ in })
        XCTAssertEqual(result, "All done.")
        XCTAssertEqual(seen, [false, false, true])
        XCTAssertFalse(withholding.active, "lowered again once the wrap-up is in")
    }

    /// A server that refuses a closed tool choice still gets asked the ordinary way.
    func testAWrapUpTheServerRefusesFallsBackToAnOrdinaryTurn() async throws {
        struct Refused: Error {}
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var adapter = makeScriptedAdapter(
            turns: [AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "task", arguments: [:])]),
                    AssistantTurn(text: "Recorded the reading.")],
            history: history, statuses: statuses
        )
        adapter.performWrapUp = { throw Refused() }
        let result = try await runToolLoop(maxIterations: 1, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "Recorded the reading.")
    }

    // MARK: - The same call, the same answer

    /// `field_session` five times in one turn, the same reply each time, and the technician heard
    /// only that it had stopped. The first repeat runs (a read can change); the second is not run.
    func testTwoIdenticalAnswersEndTheLoopAndTheThirdCallIsNeverDispatched() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        let appended = Box<[ToolDispatchOutcome]>([])
        var executed = 0
        var requests = 0
        let call = AssistantTurn(text: "", toolCalls: [
            // Not `status`, which `ToolRepeatGuard` stops sooner (Plan KE P1).
            ToolInvocation(id: "x", name: "field_session", arguments: ["action": "list"])])
        let adapter = ProviderLoopAdapter(
            label: "Test",
            dispatcher: ToolDispatcher(
                execute: { _, _, _, _ in executed += 1; return .completed("Job 1029 is open. Verify task done.") },
                onStatus: { statuses.value.append($0) }),
            performTurn: {
                requests += 1
                // Rounds 1–3 call it again; anything after is the wrap-up, which has no words.
                return requests <= 3 ? call : AssistantTurn(text: "")
            },
            appendAssistantToolCall: { _ in history.value.append("assistant:toolcall") },
            appendToolResults: { appended.value.append(contentsOf: $0) },
            finalize: { turn in history.value.append("final:\(turn.text)"); return turn.text }
        )
        let result = try await runToolLoop(maxIterations: 8, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })

        XCTAssertEqual(executed, 2, "the first call and its first repeat ran; the third was answered from them")
        XCTAssertEqual(requests, 4, "three rounds and the wrap-up — not the eight the budget allowed")
        XCTAssertEqual(appended.value.count, 3, "every call the model made has an answer")
        XCTAssertEqual(appended.value[2].outcome,
                       .rejected(reason: ToolLoopBudget.alreadyAnswered(
                           "field_session", previous: "Job 1029 is open. Verify task done.")))
        XCTAssertTrue(ToolLoopBudget.alreadyAnswered("field_session", previous: "Job 1029 is open.")
            .hasPrefix("'field_session' already ran this turn with the same input and gave the same answer: Job 1029 is open."))
        XCTAssertEqual(result, "Done so far: Job 1029 is open.", "the turn ends in what was done")
        XCTAssertEqual(history.value.last, "final:Done so far: Job 1029 is open.")
    }

    /// A repeat that comes back different is a read that changed, not a loop: it keeps running.
    func testARepeatWithADifferentAnswerIsNotStopped() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        var executed = 0
        let adapter = makeScriptedAdapter(
            turns: [AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "reading", arguments: [:])]),
                    AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "2", name: "reading", arguments: [:])]),
                    AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "3", name: "reading", arguments: [:])]),
                    AssistantTurn(text: "Pressure is settling.")],
            execute: { _, _, _, _ in executed += 1; return .completed("Pressure \(executed) bar.") },
            history: history, statuses: statuses
        )
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(executed, 3)
        XCTAssertEqual(result, "Pressure is settling.")
    }

    // MARK: - The words a turn ends in

    func testTheSummaryIsTheFirstSentenceOfEachDistinctSuccess() {
        func done(_ text: String) -> ToolDispatchOutcome {
            ToolDispatchOutcome(invocation: ToolInvocation(id: "1", name: "t", arguments: [:]),
                                outcome: .completed(text), yieldReason: nil)
        }
        let failed = ToolDispatchOutcome(invocation: ToolInvocation(id: "2", name: "t", arguments: [:]),
                                         outcome: .failedBeforeExecution(reason: "Nothing ran."), yieldReason: nil)
        XCTAssertEqual(ToolLoopBudget.spoken(from: [
            done("Reading recorded: 3.5 in. w.c. Saved to the job."),
            failed,
            done("Reading recorded: 3.5 in. w.c. Saved again."),
            done("{\"json\": true}"),
            done("Verify task closed\nwith a note"),
        ]), "Done so far: Reading recorded: 3.5 in. Verify task closed.")
        XCTAssertEqual(ToolLoopBudget.spoken(from: [failed]), ToolLoopBudget.spokenFallback)
        XCTAssertEqual(ToolLoopBudget.spoken(from: []), ToolLoopBudget.spokenFallback)

        let long = ToolLoopBudget.spoken(from: (1...20).map { done("Task \($0) of the job was closed and filed.") })
        XCTAssertLessThanOrEqual(long.count, ToolLoopBudget.summaryCharacterLimit)
        XCTAssertTrue(long.hasPrefix("Done so far: Task 1 of the job was closed and filed. Task 2"), long)
        XCTAssertTrue(long.hasSuffix("filed."), "whole sentences only: \(long)")
    }

    func testExhaustedLoopUsesTheWrapUpAnswerWhenItHasOne() async throws {
        let history = Box<[String]>([]), statuses = Box<[ToolCallStatus]>([])
        let call = AssistantTurn(text: "", toolCalls: [ToolInvocation(id: "1", name: "task", arguments: [:])])
        let adapter = makeScriptedAdapter(
            turns: [call, call, AssistantTurn(text: "Closed the ignitor task.")],
            history: history, statuses: statuses
        )
        let result = try await runToolLoop(maxIterations: 2, adapter: adapter,
                                           setStatus: { statuses.value.append($0) })
        XCTAssertEqual(result, "Closed the ignitor task.")
        XCTAssertEqual(history.value.filter { $0.hasPrefix("results:") }.count, 2)
    }

    func testWrapUpCallsAreAnsweredAsNotRun() async throws {
        var appended: [ToolDispatchOutcome] = []
        let call = AssistantTurn(text: "Done so far.", toolCalls: [ToolInvocation(id: "1", name: "task", arguments: [:])])
        let adapter = ProviderLoopAdapter(
            label: "Test",
            dispatcher: ToolDispatcher(execute: { _, _, _, _ in .completed("ok") }, onStatus: { _ in }),
            performTurn: { call },
            appendAssistantToolCall: { _ in },
            appendToolResults: { appended = $0 },
            finalize: { $0.text }
        )
        let result = try await runToolLoop(maxIterations: 1, adapter: adapter, setStatus: { _ in })
        XCTAssertEqual(result, "Done so far.", "the wrap-up's own words are kept")
        XCTAssertEqual(appended.map(\.outcome), [.failedBeforeExecution(reason: ToolLoopBudget.notRun("task"))])
    }
}

/// Reference wrapper so escaping closures can mutate captured test state.
final class Box<T> {
    var value: T
    init(_ value: T) { self.value = value }
}
