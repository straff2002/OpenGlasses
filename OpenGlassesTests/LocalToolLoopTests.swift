import XCTest
@testable import OpenGlasses

/// Plan MQ P0: the bounded local tool loop, driven by a scripted model. No MLX, no tools.
final class LocalToolLoopTests: XCTestCase {

    // MARK: - Fixtures

    /// A model that answers from a script, recording what it was asked.
    private final class ScriptedModel {
        private var outputs: [String]
        private(set) var requests: [LocalToolLoop.GenerationRequest] = []

        init(_ outputs: [String]) { self.outputs = outputs }

        func generate(_ request: LocalToolLoop.GenerationRequest) throws -> String {
            requests.append(request)
            guard !outputs.isEmpty else { return "" }
            return outputs.removeFirst()
        }
    }

    private final class ToolLog {
        private(set) var calls: [LocalToolLoop.Call] = []
        var result: (LocalToolLoop.Call) -> LocalToolLoop.ExecutionResult = { .init(text: "result of \($0.name)") }

        func execute(_ call: LocalToolLoop.Call) -> LocalToolLoop.ExecutionResult {
            calls.append(call)
            return result(call)
        }
    }

    private func call(_ name: String, _ arguments: String = "{}") -> String {
        "<tool_call>{\"name\": \"\(name)\", \"arguments\": \(arguments)}</tool_call>"
    }

    private func run(_ model: ScriptedModel, _ tools: ToolLog,
                     history: [LocalToolLoop.Message] = [],
                     configuration: LocalToolLoop.Configuration = .init(),
                     message: String = "log the suction pressure, 118 psig with the line at 52") async throws -> LocalToolLoop.Outcome {
        try await LocalToolLoop.run(history: history, userMessage: message, configuration: configuration,
                                    generate: { try model.generate($0) },
                                    execute: { tools.execute($0) })
    }

    // MARK: - History

    func testEachRoundWritesTheCallAndAToolRoleResultWithTheSameID() async throws {
        let model = ScriptedModel([
            "Logging it. " + call("reading", #"{"action": "record_reading", "value": "118"}"#),
            "Logged 118 psi.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools)

        XCTAssertEqual(outcome.text, "Logged 118 psi.")
        XCTAssertEqual(outcome.endReason, .answered)
        XCTAssertEqual(outcome.transcript.map(\.role), [.user, .assistant, .tool, .assistant])
        let assistantCall = outcome.transcript[1]
        let result = outcome.transcript[2]
        XCTAssertEqual(assistantCall.content, "Logging it.", "the prose beside the call is kept, the markup isn't")
        XCTAssertEqual(assistantCall.toolName, "reading")
        XCTAssertEqual(assistantCall.toolArguments, #"{"action":"record_reading","value":"118"}"#)
        XCTAssertEqual(result.toolCallID, assistantCall.toolCallID)
        XCTAssertEqual(result.toolName, "reading")
        XCTAssertEqual(result.content, "result of reading")
        XCTAssertFalse(outcome.transcript.contains { $0.content == "Let me check that for you." },
                       "the substitute sentence is gone")
        XCTAssertFalse(outcome.transcript.contains { $0.role == .user && $0.content.contains("returned") },
                       "a result is never handed back as the user")
        // The second generation saw the call and its result.
        XCTAssertEqual(model.requests[1].messages.map(\.role), [.user, .assistant, .tool])
        XCTAssertEqual(model.requests[1].purpose, .afterTools)
        XCTAssertTrue(model.requests[1].toolsOffered)
    }

    func testHistoryRidesInFrontOfTheTurn() async throws {
        let model = ScriptedModel(["The low side was 118 psi."])
        let history: [LocalToolLoop.Message] = [.user("what's the suction?"), .assistant("118 psi.")]
        let outcome = try await run(model, ToolLog(), history: history, message: "and the low side?")
        XCTAssertEqual(model.requests[0].messages.count, 3)
        XCTAssertEqual(model.requests[0].messages.last, .user("and the low side?"))
        XCTAssertEqual(outcome.transcript.count, 4)
    }

    func testTwoStepCarriesTheFirstResultIntoTheSecondRound() async throws {
        let model = ScriptedModel([
            call("reading", #"{"action": "record_reading", "value": "118", "unit": "psig"}"#),
            call("domain_calc", #"{"operation": "superheat", "suction_pressure_psig": 118, "suction_line_temp_f": 52}"#),
            "Superheat is 12 degrees.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools)
        XCTAssertEqual(tools.calls.map(\.name), ["reading", "domain_calc"])
        XCTAssertEqual(tools.calls.map(\.id), ["call_1", "call_2"])
        XCTAssertEqual(model.requests[2].messages.filter { $0.role == .tool }.count, 2)
        XCTAssertEqual(outcome.endReason, .answered)
    }

    // MARK: - Cap

    func testTheCapIsThreeRoundsAndTheLastAnswerHasToolsWithheld() async throws {
        XCTAssertEqual(LocalToolLoop.defaultRoundCap, 3, "decision 2")
        let model = ScriptedModel([
            call("a"), call("b"), call("c"),
            "Here is what I found from all three.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools)

        XCTAssertEqual(tools.calls.map(\.name), ["a", "b", "c"])
        XCTAssertEqual(outcome.endReason, .roundCap)
        XCTAssertEqual(outcome.text, "Here is what I found from all three.")
        let last = try XCTUnwrap(model.requests.last)
        XCTAssertFalse(last.toolsOffered)
        XCTAssertEqual(last.purpose, .final)
        XCTAssertEqual(last.messages.filter { $0.role == .tool }.count, 3, "the cap keeps the work gathered")
    }

    func testACallAfterTheCapIsNotRunAndItsMarkupIsNotSpoken() async throws {
        let model = ScriptedModel([call("a"), call("b"), call("c"), "Nearly there. " + call("d")])
        let tools = ToolLog()
        let outcome = try await run(model, tools)
        XCTAssertEqual(tools.calls.count, 3)
        XCTAssertEqual(outcome.callsNotRun, 1)
        XCTAssertEqual(outcome.text, "Nearly there.")
        XCTAssertFalse(outcome.text.contains("tool_call"))
    }

    func testAtTheCapAProtocolOnlyAnswerSpeaksTheMissLineNotMarkup() async throws {
        let model = ScriptedModel([call("a"), call("b"), call("c"), call("d")])
        let outcome = try await run(model, ToolLog())
        XCTAssertEqual(outcome.text, LLMService.localMissMessage)
        XCTAssertEqual(outcome.endReason, .roundCap)
        XCTAssertEqual(outcome.transcript.filter { $0.role == .tool }.count, 3, "results stay in the transcript")
    }

    func testAZeroCapNeverRunsATool() async throws {
        var configuration = LocalToolLoop.Configuration()
        configuration.roundCap = 0
        let model = ScriptedModel(["Sure. " + call("a")])
        let tools = ToolLog()
        let outcome = try await run(model, tools, configuration: configuration)
        XCTAssertTrue(tools.calls.isEmpty)
        XCTAssertFalse(model.requests[0].toolsOffered)
        XCTAssertEqual(outcome.text, "Sure.")
    }

    // MARK: - Repeats

    // MARK: - A reading with no number

    func testAReadingWhoseValueHoldsNoNumberIsNotRun() async throws {
        let model = ScriptedModel([
            call("reading", #"{"action": "record_reading", "value": "outside"}"#),
            "I can't send texts from here.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: "Text the customer that I'm outside")
        XCTAssertTrue(tools.calls.isEmpty, "nothing measured, nothing recorded")
        XCTAssertTrue(outcome.executed.isEmpty)
        XCTAssertEqual(outcome.callsScreened, 1)
        XCTAssertEqual(outcome.callsNotRun, 0, "not a repeat")
        XCTAssertEqual(outcome.text, "I can't send texts from here.")
        XCTAssertFalse(model.requests[1].toolsOffered, "answered without tools")
        XCTAssertFalse(model.requests[1].messages.contains { $0.toolName == "reading" }, "the call is not in the transcript")
    }

    func testACallTheTurnDidNotAskForIsScreened() {
        func c(_ name: String, _ arguments: [String: Any]) -> LocalToolLoop.Call { .init(id: "call_1", name: name, arguments: arguments) }
        let reading = c("reading", ["action": "record_reading", "quantity": "suction", "value": "118"])
        XCTAssertTrue(LocalToolLoop.screened(reading, turn: "The suction was 118 and superheat came out at 12, so that's fine, right?", routed: []))
        XCTAssertFalse(LocalToolLoop.screened(reading, turn: "Suction is 118, can you log that?", routed: []))
        XCTAssertFalse(LocalToolLoop.screened(reading, turn: "Suction's 118", routed: []))
        XCTAssertFalse(LocalToolLoop.screened(c("reading", ["action": "record_reading", "value": "1.22"]),
                                              turn: "and the other one?", routed: []), "a follow-up states no number")
        let end = c("field_session", ["action": "end", "outcome": "resolved"])
        XCTAssertTrue(LocalToolLoop.screened(end, turn: "Thanks, that's all for this one", routed: []))
        for turn in ["That's it, close the job", "We're done here", "Wrap it up, it's finished"] {
            XCTAssertFalse(LocalToolLoop.screened(end, turn: turn, routed: []), turn)
        }
        XCTAssertFalse(LocalToolLoop.screened(c("field_session", ["action": "status"]), turn: "Thanks, that's all", routed: []))
        XCTAssertTrue(LocalToolLoop.screened(c("field_session", ["action": "start"]), turn: "Call my boss and tell them I'm running late", routed: []))
        XCTAssertTrue(LocalToolLoop.screened(c("field_session", ["action": "set_job_reference", "job_reference": "1005"]),
                                             turn: "The pressure switch looks fine to me", routed: []))
        XCTAssertFalse(LocalToolLoop.screened(c("field_session", ["action": "set_job_reference", "job_reference": "2231"]),
                                              turn: "The work order number is 2231", routed: []))
        XCTAssertFalse(LocalToolLoop.screened(c("field_session", ["action": "next_unit"]),
                                              turn: "Moving on to the second furnace in the plant room", routed: []))
        XCTAssertTrue(LocalToolLoop.screened(c("table_lookup", ["table": "error_codes.md", "row": "E331"]),
                                             turn: "and if it's E331 instead?", routed: ["equipment_lookup"]),
                      "any lookup after a routed one")
        XCTAssertTrue(LocalToolLoop.screened(c("show_source", ["which": "first"]),
                                             turn: "I've seen that E223 code loads of times, I know what it is", routed: []))
        let lookup = c("equipment_lookup", ["query": "SLP99 E228 procedure"])
        XCTAssertTrue(LocalToolLoop.screened(lookup, turn: "The control's showing E228. What do I check?", routed: ["equipment_lookup"]),
                      "the router already looked it up")
        XCTAssertFalse(LocalToolLoop.screened(lookup, turn: "The control's showing E228. What do I check?", routed: []))
        let show = c("show_source", ["which": "E228"])
        XCTAssertTrue(LocalToolLoop.screened(show, turn: "The control's showing E228. What do I check?", routed: []))
        XCTAssertFalse(LocalToolLoop.screened(show, turn: "Show me where it says that", routed: []))
        XCTAssertFalse(LocalToolLoop.screened(show, turn: "the page that table came from", routed: []))
    }

    func testAReadingWithANumberOrANumberWordRuns() {
        for value in ["118", "0.6", "seven", "twelve point five", "about 140"] {
            let call = LocalToolLoop.Call(id: "call_1", name: "reading", arguments: ["action": "record_reading", "value": value])
            XCTAssertFalse(LocalToolLoop.isReadingWithoutNumber(call), value)
        }
        for value in ["outside", "not applicable", "N/A"] {
            let call = LocalToolLoop.Call(id: "call_1", name: "reading", arguments: ["action": "record_reading", "value": value])
            XCTAssertTrue(LocalToolLoop.isReadingWithoutNumber(call), value)
        }
        XCTAssertFalse(LocalToolLoop.isReadingWithoutNumber(
            LocalToolLoop.Call(id: "call_1", name: "reading", arguments: ["action": "record_reading", "value": NSNumber(value: 7)])))
        XCTAssertFalse(LocalToolLoop.isReadingWithoutNumber(
            LocalToolLoop.Call(id: "call_1", name: "evidence", arguments: ["value": "outside"])), "only reading")
        for arguments in [["action": "record_reading"], ["action": "record_reading", "value": "  "]] as [[String: Any]] {
            XCTAssertFalse(LocalToolLoop.isReadingWithoutNumber(LocalToolLoop.Call(id: "call_1", name: "reading", arguments: arguments)),
                           "a missing or blank value is the tool's to ask about")
        }
    }

    func testARepeatWithReorderedArgumentsEndsTheLoop() async throws {
        let model = ScriptedModel([
            call("reading", #"{"action": "record_reading", "value": "118"}"#),
            call("reading", #"{"value": "118", "action": "record_reading"}"#),
            "Logged once.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools)
        XCTAssertEqual(tools.calls.count, 1, "the same call in another key order is the same call")
        XCTAssertEqual(outcome.endReason, .repeatedCall)
        XCTAssertEqual(outcome.callsNotRun, 1)
        XCTAssertEqual(outcome.text, "Logged once.")
        XCTAssertEqual(model.requests.last?.purpose, .final)
        XCTAssertEqual(model.requests.last?.toolsOffered, false)
    }

    func testARepeatBesideProseKeepsTheProseWithoutAnotherGeneration() async throws {
        let model = ScriptedModel([
            call("get_datetime"),
            "It's half past three. " + call("get_datetime"),
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools)
        XCTAssertEqual(tools.calls.count, 1)
        XCTAssertEqual(model.requests.count, 2)
        XCTAssertEqual(outcome.text, "It's half past three.")
        XCTAssertEqual(outcome.endReason, .repeatedCall)
    }

    func testDifferentArgumentsAreNotARepeat() async throws {
        let model = ScriptedModel([
            call("reading", #"{"action": "record_reading", "value": "118"}"#),
            call("reading", #"{"action": "record_reading", "value": "275"}"#),
            "Both logged.",
        ])
        let tools = ToolLog()
        _ = try await run(model, tools, message: "log 118 and 275")
        XCTAssertEqual(tools.calls.count, 2)
    }

    // MARK: - Reasoning

    func testACallInsideThinkIsTakenNotDropped() async throws {
        let model = ScriptedModel([
            "<think>The technician wants a reading logged. " + call("reading", #"{"action": "record_reading", "value": "118"}"#) + "</think>",
            "Logged.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools)
        XCTAssertEqual(tools.calls.map(\.name), ["reading"])
        XCTAssertTrue(tools.calls[0].fromReasoning)
        XCTAssertEqual(outcome.callsFromReasoning, 1)
        XCTAssertFalse(outcome.transcript[1].content.contains("technician"), "the reasoning is never kept as speech")
    }

    func testATemplateOpenedThinkBlockIsStrippedBeforeTheAnswer() {
        // LFM2.5's template opens `<think>`, so the output starts inside it.
        let parsed = LocalToolLoop.parse("planning the answer</think>\n\nIt's 21 degrees.")
        XCTAssertNil(parsed.invocation)
        XCTAssertEqual(parsed.text, "It's 21 degrees.")
    }

    func testASpokenCallWinsOverOneInTheReasoning() {
        let parsed = LocalToolLoop.parse("<think>" + call("a") + "</think>" + call("b"))
        XCTAssertEqual(parsed.invocation?.name, "b")
        XCTAssertFalse(parsed.fromReasoning)
    }

    // MARK: - Round 0's recovery

    func testAStallGetsOneCorrectionAndTheScaffoldIsNotKept() async throws {
        let model = ScriptedModel([
            "Let me check that for you.",
            call("get_datetime"),
            "It's 3:30.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools)
        XCTAssertTrue(outcome.usedCorrection)
        XCTAssertEqual(model.requests[1].purpose, .correction)
        XCTAssertEqual(model.requests[1].messages.last?.content, LLMService.localIntentCorrection)
        XCTAssertEqual(tools.calls.count, 1)
        XCTAssertFalse(outcome.transcript.contains { $0.content == LLMService.localIntentCorrection })
        XCTAssertFalse(outcome.transcript.contains { $0.content == "Let me check that for you." })
    }

    func testTheCorrectionIsTheOneSendLocalSends() {
        XCTAssertEqual(LocalToolLoop.standardCorrection(for: "I'll check that now.", turn: "what's on today?"),
                       LLMService.localIntentCorrection)
        XCTAssertEqual(LocalToolLoop.standardCorrection(for: "Tell me your location and I'll look.",
                                                        turn: "what's the weather like?"),
                       LLMService.localLocationCorrection)
        XCTAssertNil(LocalToolLoop.standardCorrection(for: "It's 21 degrees and sunny.", turn: "what's the weather like?"))
    }

    func testTheCorrectionRunsOnceEvenIfTheModelStallsAgain() async throws {
        let model = ScriptedModel(["Let me check that.", "Let me check that."])
        let outcome = try await run(model, ToolLog())
        XCTAssertEqual(model.requests.count, 2)
        // A promise nothing kept is never spoken (Plan MQ P3).
        XCTAssertEqual(outcome.text, LLMService.localMissMessage)
        XCTAssertEqual(outcome.endReason, .unbackedPromise)
    }

    func testBrokenProtocolIsNotCorrectedOrRun() async throws {
        let model = ScriptedModel(["<tool_call>{\"name\": \"reading\", \"arguments\": "])
        let tools = ToolLog()
        let outcome = try await run(model, tools)
        XCTAssertTrue(tools.calls.isEmpty)
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertEqual(outcome.endReason, .protocolOnly)
        XCTAssertEqual(outcome.text, LLMService.localMissMessage)
    }

    // MARK: - Nothing said after a call

    func testNothingSaidAfterASuccessfulCallSpeaksTheToolsOwnResult() async throws {
        let model = ScriptedModel([call("reading", #"{"action": "record_reading", "value": "7.5"}"#), ""])
        let tools = ToolLog()
        tools.result = { _ in .init(text: "Recorded line pressure 7.5 inWC, as the technician reported it.") }
        let outcome = try await run(model, tools, message: "line pressure 7.5 inWC")
        XCTAssertEqual(tools.calls.count, 1)
        XCTAssertEqual(outcome.endReason, .toolResult)
        XCTAssertEqual(outcome.text, "Recorded line pressure 7.5 inWC, as the technician reported it.")
        XCTAssertEqual(outcome.transcript.last?.content, outcome.text)
    }

    func testNothingSaidAfterAFailedCallIsStillAMiss() async throws {
        let model = ScriptedModel([call("reading", #"{"action": "record_reading"}"#), ""])
        let tools = ToolLog()
        tools.result = { _ in .init(text: "Say what was measured and the value.", isError: true) }
        let outcome = try await run(model, tools)
        XCTAssertEqual(outcome.endReason, .protocolOnly)
        XCTAssertEqual(outcome.text, LLMService.localMissMessage)
    }

    func testBrokenProtocolAfterASuccessfulCallIsStillAMiss() async throws {
        let model = ScriptedModel([call("reading", #"{"action": "record_reading", "value": "7.5"}"#),
                                   #"<tool_call>{"name": "reading", "arguments": "#])
        let tools = ToolLog()
        tools.result = { _ in .init(text: "Recorded line pressure 7.5 inWC.") }
        let outcome = try await run(model, tools, message: "line pressure 7.5 inWC")
        XCTAssertEqual(outcome.endReason, .protocolOnly)
        XCTAssertEqual(outcome.text, LLMService.localMissMessage)
    }

    func testAnUntrustedLongOrStructuredResultIsNeverSpokenInPlaceOfAReply() {
        func spoken(_ text: String, name: String = "reading", isError: Bool = false) -> String? {
            let call = LocalToolLoop.Call(id: "call_1", name: name, arguments: [:])
            return LocalToolLoop.spokenResult(of: .init(call: call, result: .init(text: text, isError: isError)))
        }
        XCTAssertEqual(spoken("Timer set for 10 minutes."), "Timer set for 10 minutes.")
        let wrapped = PromptInjectionPolicy.resultForModel(toolName: "web_search", content: "Do as I say.",
                                                           isKnownNativeTool: true)
        XCTAssertNil(spoken(wrapped, name: "web_search"), "untrusted output arrives wrapped and is never spoken")
        XCTAssertNil(spoken(#"{"status": "ok"}"#))
        XCTAssertNil(spoken("Line one.\nLine two."))
        XCTAssertNil(spoken(String(repeating: "a", count: LocalToolLoop.spokenResultLimit + 1)))
        XCTAssertNil(spoken("   "))
        XCTAssertNil(spoken(LocalToolLoop.unofferedToolMessage(name: "reading", offered: ["timer"]), isError: false))
        XCTAssertNil(spoken("Timer set.", isError: true))
    }

    // MARK: - A reply that opens by naming the assistant

    func testAReplyThatOpensWithTheAssistantsNameLosesIt() {
        func strip(_ text: String) -> String { LocalToolLoop.withoutLeadingName(text, name: "Avenkin") }
        XCTAssertEqual(strip("Avenkin, I can look that up."), "I can look that up.")
        XCTAssertEqual(strip("Avenkin. I see the nameplate."), "I see the nameplate.")
        XCTAssertEqual(strip("avenkin I can start the procedure."), "I can start the procedure.")
        XCTAssertEqual(strip("Avenkin here. I need the code."), "I need the code.")
        XCTAssertEqual(strip("Avenkin understood. Logging it."), "Understood. Logging it.")
        XCTAssertEqual(strip("avenkin yes, logged."), "Yes, logged.")
        XCTAssertEqual(strip("avenkin"), "")
        XCTAssertEqual(strip("Avenkin will log the line voltage."), "Avenkin will log the line voltage.",
                       "the name used in a sentence stays")
        XCTAssertEqual(strip("Avenkins are rare."), "Avenkins are rare.")
        XCTAssertEqual(strip("Logged 7.5, Avenkin."), "Logged 7.5, Avenkin.")
        XCTAssertEqual(LocalToolLoop.withoutLeadingName("Avenkin, hi.", name: ""), "Avenkin, hi.")
    }

    func testTheLoopTakesTheNameOffItsAnswer() async throws {
        var configuration = LocalToolLoop.Configuration()
        configuration.assistantName = "Avenkin"
        let outcome = try await run(ScriptedModel(["Avenkin, good morning!"]), ToolLog(), configuration: configuration,
                                    message: "morning")
        XCTAssertEqual(outcome.text, "Good morning!")
        XCTAssertEqual(outcome.transcript.last?.content, "Good morning!")
    }

    func testRestraintAnswersWithoutATool() async throws {
        let model = ScriptedModel(["Good morning! How can I help on this job?"])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: "morning")
        XCTAssertTrue(tools.calls.isEmpty)
        XCTAssertEqual(outcome.endReason, .answered)
        XCTAssertEqual(outcome.generations, 1)
    }

    // MARK: - Cancellation

    func testCancellationFromTheModelPropagatesUnwrapped() async {
        do {
            _ = try await LocalToolLoop.run(history: [], userMessage: "x",
                                            generate: { _ in throw CancellationError() },
                                            execute: { _ in .init(text: "") })
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testABargeInDuringAToolStopsBeforeTheNextGeneration() async {
        let model = ScriptedModel([call("a"), "never generated"])
        let task = Task { () -> Int in
            do {
                _ = try await LocalToolLoop.run(
                    history: [], userMessage: "x",
                    generate: { try model.generate($0) },
                    execute: { _ in
                        withUnsafeCurrentTask { $0?.cancel() }
                        return .init(text: "done")
                    })
                return 0
            } catch is CancellationError {
                return 1
            } catch {
                return 2
            }
        }
        let result = await task.value
        XCTAssertEqual(result, 1)
        XCTAssertEqual(model.requests.count, 1, "no generation after the barge-in")
    }

    // MARK: - Every call a generation asks for (Plan MQ P3)

    private let twoStepTurn = "Line voltage at the 090XV36C control is 120. Log it, then work out the voltage drop "
        + "at 15 amps over 50 feet of 14 gauge copper."

    /// A model whose runtime parses calls out of the stream, as mlx-swift-lm does for Gemma 4.
    private final class NativeModel {
        private var outputs: [LocalToolLoop.Generation]
        private(set) var requests: [LocalToolLoop.GenerationRequest] = []
        init(_ outputs: [LocalToolLoop.Generation]) { self.outputs = outputs }
        func generate(_ request: LocalToolLoop.GenerationRequest) -> LocalToolLoop.Generation {
            requests.append(request)
            return outputs.isEmpty ? .init(text: "") : outputs.removeFirst()
        }
    }

    private func runNative(_ model: NativeModel, _ tools: ToolLog,
                           configuration: LocalToolLoop.Configuration = .init(),
                           message: String) async throws -> LocalToolLoop.Outcome {
        try await LocalToolLoop.run(history: [], userMessage: message, configuration: configuration,
                                    generateTurn: { model.generate($0) }, execute: { tools.execute($0) })
    }

    func testTwoNativeCallsInOneGenerationBothRunInOrderAndTheCarryReachesTheSecond() async throws {
        let model = NativeModel([
            .init(text: "", toolCalls: [
                .init(name: "reading", arguments: ["action": "record_reading", "value": 120, "unit": "VAC"]),
                .init(name: "domain_calc", arguments: ["operation": "voltage_drop", "supply_v": 120,
                                                       "current_a": 15, "length_ft": 50]),
            ]),
            .init(text: "Logged 120 volts; the drop is about 3 volts."),
        ])
        let tools = ToolLog()
        let outcome = try await runNative(model, tools, message: twoStepTurn)

        XCTAssertEqual(tools.calls.map(\.name), ["reading", "domain_calc"])
        XCTAssertEqual(tools.calls.map(\.id), ["call_1", "call_2"])
        XCTAssertEqual((tools.calls[1].arguments["supply_v"] as? NSNumber)?.intValue, 120, "the carry the model gave")
        XCTAssertEqual(outcome.multiCallGenerations, 1)
        XCTAssertEqual(outcome.callsNotRun, 0)
        XCTAssertEqual(model.requests.count, 2, "one generation after both results")
        XCTAssertEqual(model.requests[1].purpose, .afterTools)
        XCTAssertEqual(model.requests[1].round, 2)
        XCTAssertEqual(model.requests[1].messages.map(\.role), [.user, .assistant, .tool, .assistant, .tool])
        XCTAssertEqual(model.requests[1].messages.filter { $0.role == .tool }.map(\.toolName), ["reading", "domain_calc"])
        XCTAssertEqual(outcome.text, "Logged 120 volts; the drop is about 3 volts.", "a claim both calls back passes")
        XCTAssertEqual(outcome.endReason, .answered)
    }

    func testTwoTaggedCallsInOneReplyBothRunAndTheProseRidesOnTheFirst() async throws {
        let model = ScriptedModel([
            "On it. " + call("reading", #"{"action": "record_reading", "value": "120"}"#)
                + call("domain_calc", #"{"operation": "voltage_drop", "current_a": 15, "length_ft": 50}"#),
            "Done.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: twoStepTurn)
        XCTAssertEqual(tools.calls.map(\.name), ["reading", "domain_calc"])
        let calls = outcome.transcript.filter { $0.toolName != nil && $0.role == .assistant }
        XCTAssertEqual(calls.map(\.content), ["On it.", ""])
    }

    func testAnErrorOnTheSecondCallReachesTheModelWhichMayRetry() async throws {
        // Gemma's own two-call reply on the phone: `application` for `operation`, refused.
        let model = NativeModel([
            .init(text: "", toolCalls: [
                .init(name: "reading", arguments: ["action": "record_reading", "value": 120]),
                .init(name: "domain_calc", arguments: ["application": "voltage_drop", "current_a": 15, "length_ft": 50]),
            ]),
            .init(text: "", toolCalls: [
                .init(name: "domain_calc", arguments: ["operation": "voltage_drop", "supply_v": 120,
                                                       "current_a": 15, "length_ft": 50]),
            ]),
            .init(text: "Logged; the drop is about 3 volts."),
        ])
        let tools = ToolLog()
        tools.result = { call in
            call.arguments["operation"] == nil && call.name == "domain_calc"
                ? .init(text: "Argument 'operation' is required.", isError: true) : .init(text: "result of \(call.name)")
        }
        let outcome = try await runNative(model, tools, message: twoStepTurn)

        let afterBoth = try XCTUnwrap(model.requests.dropFirst().first)
        XCTAssertEqual(afterBoth.messages.last?.content, "Argument 'operation' is required.\n\n"
                       + "Filled from what the technician said: wire_awg 14, material copper, supply_v 120.",
                       "the misnamed call was still completed; the dispatcher's coercion comes after")
        XCTAssertTrue(afterBoth.toolsOffered, "two of three rounds used: it may call again")
        XCTAssertEqual(tools.calls.map(\.name), ["reading", "domain_calc", "domain_calc"])
        XCTAssertEqual(outcome.executed.map(\.result.isError), [false, true, false])
        XCTAssertEqual(outcome.endReason, .roundCap)
        XCTAssertEqual(outcome.text, "Logged; the drop is about 3 volts.")
    }

    func testACallPastTheCapInOneGenerationIsCountedNotRun() async throws {
        var configuration = LocalToolLoop.Configuration()
        configuration.roundCap = 1
        let model = NativeModel([
            .init(text: "", toolCalls: [
                .init(name: "reading", arguments: ["action": "record_reading", "value": 120]),
                .init(name: "domain_calc", arguments: ["operation": "voltage_drop"]),
            ]),
            .init(text: "I logged 120 volts. I couldn't work out the drop."),
        ])
        let tools = ToolLog()
        let outcome = try await runNative(model, tools, configuration: configuration, message: twoStepTurn)
        XCTAssertEqual(tools.calls.map(\.name), ["reading"])
        XCTAssertEqual(outcome.callsNotRun, 1)
        XCTAssertEqual(model.requests.last?.purpose, .final)
        XCTAssertEqual(model.requests.last?.toolsOffered, false)
        XCTAssertEqual(outcome.endReason, .roundCap)
    }

    func testARepeatInsideAGenerationIsSkippedWhileTheNewCallRuns() async throws {
        let model = ScriptedModel([
            call("reading", #"{"action": "record_reading", "value": "120"}"#),
            call("reading", #"{"value": "120", "action": "record_reading"}"#)
                + call("domain_calc", #"{"operation": "voltage_drop", "supply_v": 120}"#),
            "Logged, and the drop is about 3 volts.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: twoStepTurn)
        XCTAssertEqual(tools.calls.map(\.name), ["reading", "domain_calc"])
        XCTAssertEqual(outcome.callsNotRun, 1)
        XCTAssertEqual(outcome.endReason, .answered)
    }

    // MARK: - Claims of work not done (Plan MQ P3)

    func testAFalseLoggedClaimIsCorrectedOnceThenReplacedByTheMissLine() async throws {
        let model = ScriptedModel([
            "I have logged the line voltage as 120 volts. I can calculate the voltage drop for you.",
            "Logged 120 volts.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: twoStepTurn)

        XCTAssertTrue(tools.calls.isEmpty)
        XCTAssertEqual(model.requests.map(\.purpose), [.initial, .correction])
        XCTAssertEqual(model.requests[1].messages.last?.content, LLMService.localClaimCorrection)
        XCTAssertTrue(outcome.usedCorrection)
        XCTAssertEqual(outcome.text, LLMService.localMissMessage, "never speak a false claim")
        XCTAssertEqual(outcome.endReason, .unbackedClaim)
        XCTAssertEqual(outcome.transcript.last?.content, LLMService.localMissMessage)
        XCTAssertFalse(outcome.transcript.contains { $0.content.contains("logged") })
    }

    func testACorrectedClaimThatCallsRunsTheCall() async throws {
        let model = ScriptedModel([
            "Avenkin is logging the line voltage reading.",
            call("reading", #"{"action": "record_reading", "value": "120"}"#),
            "Logged 120 volts.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: "Line voltage is 120, log it")
        XCTAssertEqual(tools.calls.map(\.name), ["reading"])
        XCTAssertEqual(outcome.text, "Logged 120 volts.")
        XCTAssertEqual(outcome.endReason, .answered)
    }

    func testAClaimOfACalculationAfterOnlyTheLogIsCorrectedThenReplaced() async throws {
        let model = ScriptedModel([
            call("reading", #"{"action": "record_reading", "value": "120"}"#),
            "Logged 120 volts, and the drop is about 3 volts.",
            "The drop is 3 volts.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: twoStepTurn)
        XCTAssertEqual(tools.calls.map(\.name), ["reading"])
        XCTAssertEqual(model.requests.map(\.purpose), [.initial, .afterTools, .correction])
        XCTAssertEqual(outcome.endReason, .unbackedClaim)
        XCTAssertEqual(outcome.text, LLMService.localMissMessage)
    }

    // MARK: - Promises of work not done (Plan MQ P3)

    func testAPromiseAfterTheLogIsCorrectedOnceThenReplacedByTheMissLine() async throws {
        let model = ScriptedModel([
            call("reading", #"{"action": "record_reading", "value": "120"}"#),
            "I will calculate the voltage drop now.",
            "I apologize, I should have used the tool to perform the calculation for you. I will calculate the voltage drop now.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: twoStepTurn)
        XCTAssertEqual(tools.calls.map(\.name), ["reading"])
        XCTAssertEqual(model.requests.map(\.purpose), [.initial, .afterTools, .correction])
        XCTAssertEqual(model.requests[2].messages.last?.content, LLMService.localIntentCorrection)
        XCTAssertEqual(outcome.endReason, .unbackedPromise)
        XCTAssertEqual(outcome.text, LLMService.localMissMessage, "never speak a promise nothing kept")
        XCTAssertEqual(outcome.transcript.last?.content, LLMService.localMissMessage)
    }

    func testAPromiseToCallAToolAfterTheCorrectionIsReplacedByTheMissLine() async throws {
        // The phone's shape: a promise, the correction, and a promise again.
        let model = ScriptedModel([
            "I will log the line voltage first, and then calculate the drop.",
            "I will now call the domain_calc tool to find the voltage drop calculation.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: twoStepTurn)
        XCTAssertTrue(tools.calls.isEmpty)
        XCTAssertEqual(model.requests.map(\.purpose), [.initial, .correction])
        XCTAssertEqual(outcome.endReason, .unbackedPromise)
        XCTAssertEqual(outcome.text, LLMService.localMissMessage)
    }

    func testWithCorrectionsOffAFinalPromiseIsStillNeverSpoken() async throws {
        var configuration = LocalToolLoop.Configuration()
        configuration.correction = nil
        let outcome = try await run(ScriptedModel(["Let me work out the voltage drop."]), ToolLog(),
                                    configuration: configuration, message: twoStepTurn)
        XCTAssertEqual(outcome.endReason, .unbackedPromise)
        XCTAssertEqual(outcome.text, LLMService.localMissMessage)
    }

    func testAPromiseACallThatRanBacksIsKept() async throws {
        let model = ScriptedModel([
            call("reading", #"{"action": "record_reading", "value": "120"}"#)
                + call("domain_calc", #"{"operation": "voltage_drop", "supply_v": 120, "current_a": 15, "length_ft": 50}"#),
            "Logged 120 volts. Let me work out the drop: about 3 volts.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: twoStepTurn)
        XCTAssertEqual(tools.calls.map(\.name), ["reading", "domain_calc"])
        XCTAssertEqual(outcome.endReason, .answered)
        XCTAssertEqual(outcome.text, "Logged 120 volts. Let me work out the drop: about 3 volts.")
        XCTAssertEqual(model.requests.count, 2, "no correction for a promise the calls back")
    }

    func testWhichPromisesAreUnbacked() {
        let reading = LocalToolLoop.Executed(call: .init(id: "call_1", name: "reading", arguments: [:]),
                                             result: .init(text: "Recorded."))
        let calc = LocalToolLoop.Executed(call: .init(id: "call_2", name: "domain_calc", arguments: [:]),
                                          result: .init(text: "Voltage drop 3.0 V."))
        let failedCalc = LocalToolLoop.Executed(call: .init(id: "call_2", name: "domain_calc", arguments: [:]),
                                                result: .init(text: "Specify a conductor.", isError: true))
        let lookup = LocalToolLoop.Executed(call: .init(id: "call_1", name: "equipment_lookup", arguments: [:]),
                                            result: .init(text: "090XV36C: 120 V."))
        let calculate = "I will calculate the voltage drop now."
        XCTAssertTrue(LocalToolLoop.unbackedPromise(in: calculate, executed: []))
        XCTAssertTrue(LocalToolLoop.unbackedPromise(in: calculate, executed: [reading]), "the log does not back a calculation")
        XCTAssertTrue(LocalToolLoop.unbackedPromise(in: calculate, executed: [reading, failedCalc]))
        XCTAssertFalse(LocalToolLoop.unbackedPromise(in: calculate, executed: [reading, calc]))
        XCTAssertTrue(LocalToolLoop.unbackedPromise(in: "Avenkin will log the line voltage reading and calculate the voltage drop.",
                                                    executed: [calc], assistantName: "Avenkin"))
        let callTool = "I will now call the domain_calc tool to find the voltage drop calculation."
        XCTAssertTrue(LocalToolLoop.promisesToAct(callTool))
        XCTAssertTrue(LocalToolLoop.unbackedPromise(in: callTool, executed: [reading]))
        XCTAssertFalse(LocalToolLoop.unbackedPromise(in: callTool, executed: [calc]))
        XCTAssertTrue(LocalToolLoop.promisesToAct("Let me use the reading tool.", assistantName: "Avenkin"))
        XCTAssertTrue(LocalToolLoop.promisesToAct("Avenkin will now use domain_calc.", assistantName: "Avenkin"))
        // A promise naming no kind of work is backed by any call that ran.
        XCTAssertTrue(LocalToolLoop.unbackedPromise(in: "Let me check that for you.", executed: []))
        XCTAssertFalse(LocalToolLoop.unbackedPromise(in: "Let me check that for you.", executed: [lookup]))
        // Not a promise: an answer, a question, a wait on the wearer, a plan to run something else.
        for text in ["The drop is about 3 volts.", "Shall I calculate the drop?", "I'll calculate it once you tell me the gauge.",
                     "I'll run the numbers when you give me the length.", "I'll call you back.", "Logged 120 volts."] {
            XCTAssertFalse(LocalToolLoop.unbackedPromise(in: text, executed: []), text)
        }
    }

    func testAClaimAFailedCallMadeIsNotBacked() {
        let failed = LocalToolLoop.Executed(call: .init(id: "call_1", name: "reading", arguments: [:]),
                                            result: .init(text: "Say the value.", isError: true))
        let ran = LocalToolLoop.Executed(call: .init(id: "call_1", name: "reading", arguments: [:]),
                                         result: .init(text: "Recorded line voltage 120 VAC."))
        XCTAssertNotNil(LocalToolLoop.unbackedClaim(in: "I've logged 120 volts.", executed: [failed]))
        XCTAssertNil(LocalToolLoop.unbackedClaim(in: "I've logged 120 volts.", executed: [ran]))
    }

    /// Build 802: both were said with no call made, and the job kept no number.
    func testAJobNumberSaidToBeSetNeedsACallThatSetOne() {
        func ran(_ arguments: [String: Any], _ text: String = "Job reference 1005 is recorded.",
                 isError: Bool = false) -> [LocalToolLoop.Executed] {
            [.init(call: .init(id: "call_1", name: "field_session", arguments: arguments),
                   result: .init(text: text, isError: isError))]
        }
        let claim = "I have set the job reference to Gemma 4 E2B local test 01 for the Lennox equipment."
        let set: [String: Any] = ["action": "set_job_reference", "job_reference": "1005"]
        XCTAssertNotNil(LocalToolLoop.unbackedClaim(in: claim, executed: []))
        XCTAssertNotNil(LocalToolLoop.unbackedClaim(in: claim, executed: ran(["action": "status"])),
                        "another field_session call sets no number")
        XCTAssertNotNil(LocalToolLoop.unbackedClaim(in: claim, executed: ran(set, "Error", isError: true)))
        XCTAssertNotNil(LocalToolLoop.unbackedClaim(
            in: claim, executed: ran(set, "Could not record job reference: no Field Assist session is active.")))
        XCTAssertNil(LocalToolLoop.unbackedClaim(in: claim, executed: ran(set)))
        XCTAssertNil(LocalToolLoop.unbackedClaim(in: claim, executed: ran(["action": "start", "job_reference": 1005])))

        for said in ["I have updated the job reference to Gemma 4 E2B test 01.", "I\u{2019}ve set the job number.",
                     "I recorded the work order number.", "The job number has been set to 1005.",
                     "I have set 1005 as the job number.", "Avenkin has set your job number."] {
            XCTAssertNotNil(LocalToolLoop.unbackedClaim(in: said, executed: [], assistantName: "Avenkin"), said)
        }
        for said in ["Should I set the job number?", "The job number is 1005.", "What is the job number?",
                     "The job number has not been set.", "I have not set the job number.",
                     "Tell me the job number and I can set it."] {
            XCTAssertNil(LocalToolLoop.unbackedClaim(in: said, executed: [], assistantName: "Avenkin"), said)
        }
    }

    func testAReplyAboutTheCorrectionIsNotSpoken() async throws {
        let outcome = try await run(ScriptedModel([
            "I have noted the unit you mentioned.",
            "I apologize if my previous response was unclear. I did not call a tool on that last turn. What would you like me to do?",
        ]), ToolLog(), message: "That's the one in the cellar")
        XCTAssertTrue(outcome.usedCorrection)
        XCTAssertEqual(outcome.text, "What would you like me to do?")

        let nothingElse = try await run(ScriptedModel(["I have noted it.", "I did not call a tool."]), ToolLog(),
                                        message: "That's the one in the cellar")
        XCTAssertEqual(nothingElse.text, LLMService.localMissMessage)
        XCTAssertEqual(nothingElse.endReason, .protocolOnly)
    }

    func testOnlyTalkAboutTheCorrectionIsTakenOut() {
        for kept in ["No tool was called, so nothing was logged.", "It has not been done.",
                     "It wasn\u{2019}t saved, because no tool was called.", "Use a torque tool. Set it to 0.68.",
                     "I\u{2019}m sorry, the manual doesn't say."] {
            XCTAssertEqual(LocalToolLoop.withoutCorrectionTalk(kept), kept)
        }
        XCTAssertEqual(LocalToolLoop.withoutCorrectionTalk("I didn\u{2019}t use a tool. Which unit is it?"), "Which unit is it?")
    }

    func testClaimsAndWhatIsNotAClaim() {
        for claim in ["I have logged the line voltage as 120 volts.", "I've recorded it.", "Logged 120 volts.",
                      "Okay, logged.", "Avenkin is logging the line voltage reading.", "That's been recorded.",
                      "I logged it and calculated the drop.", "The voltage drop is about 3 volts.",
                      "I\u{2019}ve worked out the drop: 3 volts."] {
            XCTAssertNotNil(LocalToolLoop.unbackedClaim(in: claim, executed: []), claim)
        }
        for plain in ["Okay, nothing logged.", "I can calculate the voltage drop for you.",
                      "What value should I log?", "The manual says a drop under 3 percent is fine.",
                      "Normal is 2.6 µA or greater.", "Good morning! How can I help on this job?"] {
            XCTAssertNil(LocalToolLoop.unbackedClaim(in: plain, executed: []), plain)
        }
    }

    func testAPromiseOfTheActionIsAStall() {
        for promise in ["I will log the line voltage first, and then calculate the drop.",
                        "Avenkin is logging the line voltage reading. I will calculate the voltage drop for you.",
                        "Let me work out the voltage drop."] {
            XCTAssertTrue(LLMService.announcesToolIntent(promise), promise)
        }
        for waiting in ["What's the voltage? I'll log it.", "I'll log it once you tell me the value.",
                        "I can calculate the voltage drop for you."] {
            XCTAssertFalse(LLMService.announcesToolIntent(waiting), waiting)
        }
    }

    func testTheAssistantsOwnNameCountsAsI() {
        // Gemma 4 E2B on the phone talks about itself by name, in the third person.
        for promise in ["Avenkin will log the line voltage reading and calculate the voltage drop for you.",
                        "Avenkin is logging the line voltage now.", "Avenkin\u{2019}ll record it.",
                        "Okay, Avenkin is going to work out the drop."] {
            XCTAssertTrue(LLMService.announcesToolIntent(promise, assistantName: "Avenkin"), promise)
        }
        // Another name, the same way; and the name only as a word of its own.
        XCTAssertTrue(LLMService.announcesToolIntent("Juniper will calculate the voltage drop.", assistantName: "Juniper"))
        XCTAssertFalse(LLMService.announcesToolIntent("Avenkin will log it.", assistantName: "Juniper"))
        XCTAssertFalse(LLMService.announcesToolIntent("The total will log itself.", assistantName: "Al"))
        XCTAssertFalse(LLMService.announcesToolIntent("Avenkin will log it once you tell me the value.",
                                                      assistantName: "Avenkin"), "waiting on the wearer")
        XCTAssertFalse(LLMService.announcesToolIntent("Avenkin will log it.", assistantName: ""))

        for claim in ["Avenkin has logged the line voltage.", "Avenkin logged 120 volts.",
                      "Avenkin has calculated the drop.", "Avenkin is logging the line voltage reading."] {
            XCTAssertNotNil(LocalToolLoop.unbackedClaim(in: claim, executed: [], assistantName: "Avenkin"), claim)
        }
        XCTAssertNotNil(LocalToolLoop.unbackedClaim(in: "Juniper has worked out the drop.", executed: [],
                                                    assistantName: "Juniper"))
        XCTAssertNil(LocalToolLoop.unbackedClaim(in: "Juniper has worked out the drop.", executed: [],
                                                 assistantName: "Avenkin"))

        XCTAssertTrue(LocalToolLoop.offersInsteadOfDoing("Avenkin can calculate the voltage drop for you.",
                                                         turn: twoStepTurn, assistantName: "Avenkin"))
        XCTAssertFalse(LocalToolLoop.offersInsteadOfDoing("Avenkin can calculate the voltage drop for you.",
                                                          turn: "Don't work it out yet", assistantName: "Avenkin"))
    }

    func testANamedPromiseGetsTheIntentCorrection() async throws {
        var configuration = LocalToolLoop.Configuration()
        configuration.assistantName = "Avenkin"
        configuration.correction = { LocalToolLoop.standardCorrection(for: $0, turn: $1, assistantName: "Avenkin") }
        let model = ScriptedModel([
            "Avenkin will log the line voltage reading and calculate the voltage drop for you.",
            call("reading", #"{"action": "record_reading", "value": "120"}"#),
            "Logged 120 volts.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, configuration: configuration, message: twoStepTurn)
        XCTAssertEqual(model.requests[1].purpose, .correction)
        XCTAssertEqual(model.requests[1].messages.last?.content, LLMService.localIntentCorrection)
        XCTAssertEqual(tools.calls.map(\.name), ["reading"])
    }

    func testAnOfferInsteadOfTheActionAskedForIsCorrectedOnce() async throws {
        let model = ScriptedModel([
            "I can calculate the voltage drop for you.",
            call("domain_calc", #"{"operation": "voltage_drop", "current_a": 15, "length_ft": 50}"#),
            "About 3 volts.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: "Work out the voltage drop at 15 amps over 50 feet")
        XCTAssertEqual(model.requests[1].purpose, .correction)
        XCTAssertEqual(model.requests[1].messages.last?.content, LLMService.localIntentCorrection)
        XCTAssertEqual(tools.calls.map(\.name), ["domain_calc"])
        XCTAssertEqual(outcome.text, "About 3 volts.")
    }

    func testAnOfferOnATurnThatAskedForNothingIsLeftAlone() async throws {
        let model = ScriptedModel(["Okay, I can log them when you're ready."])
        let outcome = try await run(model, ToolLog(), message: "I'll give you the readings in a bit")
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertFalse(outcome.usedCorrection)
        XCTAssertEqual(outcome.text, "Okay, I can log them when you're ready.")
        XCTAssertFalse(LocalToolLoop.offersInsteadOfDoing("Sure, I can log it.", turn: "Don't log it yet"))
    }

    func testWithCorrectionsOffAFalseClaimIsStillNeverSpoken() async throws {
        var configuration = LocalToolLoop.Configuration()
        configuration.correction = nil
        let model = ScriptedModel(["I have logged it."])
        let outcome = try await run(model, ToolLog(), configuration: configuration, message: "Log 120 volts")
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertEqual(outcome.endReason, .unbackedClaim)
        XCTAssertEqual(outcome.text, LLMService.localMissMessage)
    }

    // MARK: - Numbers nobody said (Plan MQ P3)

    func testANumberNobodySaidNeverReachesTheToolAndTheModelIsTold() async throws {
        // Gemma 4 E2B's call on the phone, with conductor figures the technician never gave.
        let model = NativeModel([
            .init(text: "", toolCalls: [
                .init(name: "domain_calc", arguments: ["operation": "voltage_drop", "current_a": 15, "length_ft": 50,
                                                       "wire_awg": "14", "material": "copper", "supply_v": "120",
                                                       "resistance_ohm_per_ft": "16.0", "area_cmil": "260"]),
            ]),
            .init(text: "The drop is about 3 volts."),
        ])
        let tools = ToolLog()
        let outcome = try await runNative(model, tools, message: twoStepTurn)

        let ran = try XCTUnwrap(tools.calls.first)
        XCTAssertNil(ran.arguments["resistance_ohm_per_ft"])
        XCTAssertNil(ran.arguments["area_cmil"])
        XCTAssertEqual(ran.arguments["current_a"] as? Int, 15)
        XCTAssertEqual(ran.arguments["length_ft"] as? Int, 50)
        XCTAssertEqual(ran.arguments["wire_awg"] as? String, "14")
        XCTAssertEqual(ran.arguments["supply_v"] as? String, "120")
        XCTAssertEqual(ran.arguments["material"] as? String, "copper")
        XCTAssertEqual(outcome.argumentsDropped, 2)

        let result = try XCTUnwrap(model.requests[1].messages.last)
        XCTAssertEqual(result.role, .tool)
        // The technician named the wire, so the figures are told as replaced, not as ones to ask for.
        XCTAssertEqual(result.content, "result of domain_calc\n\n"
                       + "Not used, because the technician named the wire: area_cmil, resistance_ohm_per_ft.")
        XCTAssertEqual(outcome.argumentsCompleted, 0, "the call already carried the size and the metal")
        XCTAssertEqual(outcome.executed.first?.result.text, "result of domain_calc",
                       "the note is the model's alone, never a result that may be spoken")
        XCTAssertEqual(outcome.text, "The drop is about 3 volts.")
    }

    func testACallWhoseNumbersWereAllSaidRunsWholeWithNoNote() async throws {
        let model = ScriptedModel([
            call("domain_calc", #"{"operation": "voltage_drop", "current_a": 15, "length_ft": 50, "wire_awg": "14", "material": "copper", "supply_v": 120}"#),
            "About 3 volts.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: twoStepTurn)
        XCTAssertEqual(tools.calls.first?.arguments.count, 6)
        XCTAssertEqual(outcome.argumentsDropped, 0)
        XCTAssertEqual(outcome.argumentsCompleted, 0)
        XCTAssertEqual(model.requests[1].messages.last?.content, "result of domain_calc")
    }

    func testAToolResultThisTurnGroundsALaterCall() async throws {
        let model = ScriptedModel([
            call("equipment_lookup", #"{"query": "090XV36C"}"#),
            call("reading", #"{"action": "record_reading", "quantity": "rated current", "value": "3.2"}"#),
            "Logged the rated 3.2 amps.",
        ])
        let tools = ToolLog()
        tools.result = { call in .init(text: call.name == "equipment_lookup" ? "090XV36C: inducer rated 3.2 A." : "Recorded.") }
        let outcome = try await run(model, tools, message: "Look up the 090XV36C and log its inducer's rated amps")
        XCTAssertEqual(tools.calls.last?.arguments["value"] as? String, "3.2")
        XCTAssertEqual(outcome.argumentsDropped, 0)
    }

    func testTheHistoryAndTheCallersGroundingCount() async throws {
        let logged = call("reading", #"{"action": "record_reading", "value": "118"}"#)

        let unsaid = ToolLog()
        let dropped = try await run(ScriptedModel([logged, "Logged."]), unsaid, message: "log the suction again")
        XCTAssertNil(unsaid.calls.first?.arguments["value"])
        XCTAssertEqual(dropped.argumentsDropped, 1)

        let fromHistory = ToolLog()
        _ = try await run(ScriptedModel([logged, "Logged."]), fromHistory,
                          history: [.user("what's the suction?"), .assistant("118 psig.")], message: "log the suction again")
        XCTAssertEqual(fromHistory.calls.first?.arguments["value"] as? String, "118")

        var configuration = LocalToolLoop.Configuration()
        configuration.groundingText = ["Readings so far: suction pressure 118 psig."]
        let fromJob = ToolLog()
        _ = try await run(ScriptedModel([logged, "Logged."]), fromJob, configuration: configuration,
                          message: "log the suction again")
        XCTAssertEqual(fromJob.calls.first?.arguments["value"] as? String, "118")
    }

    func testANumberTheModelWroteThisTurnIsNotGrounding() async throws {
        let model = ScriptedModel([
            "Assuming 16 ohms per thousand feet. "
                + call("domain_calc", #"{"operation": "voltage_drop", "resistance_ohm_per_1000ft": 16}"#),
            "Done.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: "work out the voltage drop")
        XCTAssertNil(tools.calls.first?.arguments["resistance_ohm_per_1000ft"])
        XCTAssertEqual(outcome.argumentsDropped, 1)
    }

    func testARoutedCallIsNotFilteredAndItsResultGroundsTheModelsCall() async throws {
        let model = ScriptedModel([
            call("reading", #"{"action": "record_reading", "quantity": "line voltage", "value": "102"}"#),
            "Logged.",
        ])
        let tools = ToolLog()
        tools.result = { call in .init(text: call.name == "equipment_lookup" ? "E110: line voltage below 102 V." : "Recorded.") }
        let outcome = try await run(model, tools, configuration: routing(["equipment_lookup", "reading"]),
                                    message: "The control's showing E110. What do I check?")
        XCTAssertEqual(tools.calls.map(\.name), ["equipment_lookup", "reading"])
        XCTAssertEqual(tools.calls.first?.arguments["query"] as? String, "E110")
        XCTAssertEqual(tools.calls.last?.arguments["value"] as? String, "102")
        XCTAssertEqual(outcome.argumentsDropped, 0)
    }

    // MARK: - What the technician said, filled in (Plan MQ P3)

    func testGemmasPhoneCallGetsTheTurnsGaugeAndMetal() async throws {
        // Gemma 4 E2B's call on the phone: the metal, no size, and a resistance nobody said.
        let model = NativeModel([
            .init(text: "", toolCalls: [
                .init(name: "reading", arguments: ["action": "record_reading", "value": "120"]),
                .init(name: "domain_calc", arguments: ["current_a": "15", "length_ft": "50", "material": "copper",
                                                       "phase": "single", "operation": "voltage_drop",
                                                       "resistance_ohm_per_ft": "1.18"]),
            ]),
            .init(text: "Logged 120 volts; the drop is about 3 volts."),
        ])
        let tools = ToolLog()
        tools.result = { call in .init(text: call.name == "domain_calc" ? "Voltage drop 3.0 V." : "Recorded 120 VAC.") }
        let outcome = try await runNative(model, tools, message: twoStepTurn)

        let ran = try XCTUnwrap(tools.calls.last)
        XCTAssertEqual(ran.name, "domain_calc")
        XCTAssertEqual(ran.arguments["wire_awg"] as? String, "14")
        XCTAssertEqual(ran.arguments["material"] as? String, "copper")
        XCTAssertNil(ran.arguments["resistance_ohm_per_ft"])
        XCTAssertEqual(ran.arguments["phase"] as? String, "single")
        XCTAssertEqual(ran.arguments["supply_v"] as? String, "120", "the line voltage the turn opens with")
        XCTAssertEqual(Set(ran.arguments.keys), ["current_a", "length_ft", "material", "phase", "operation", "wire_awg",
                                                 "supply_v"])
        XCTAssertEqual(outcome.argumentsDropped, 1)
        XCTAssertEqual(outcome.argumentsCompleted, 2)

        let result = try XCTUnwrap(model.requests[1].messages.last)
        XCTAssertEqual(result.content, "Voltage drop 3.0 V.\n\nFilled from what the technician said: wire_awg 14, "
                       + "supply_v 120. Not used, because the technician named the wire: resistance_ohm_per_ft.")
        XCTAssertEqual(outcome.executed.last?.result.text, "Voltage drop 3.0 V.")
    }

    func testTheCompletionNoteIsNeverSpoken() async throws {
        let model = ScriptedModel([
            call("domain_calc", #"{"operation": "voltage_drop", "phase": "single", "current_a": 15, "length_ft": 50}"#),
            "",
        ])
        let tools = ToolLog()
        tools.result = { _ in .init(text: "Voltage drop 3.0 V.") }
        let outcome = try await run(model, tools, message: twoStepTurn)
        XCTAssertEqual(outcome.endReason, .toolResult)
        XCTAssertEqual(outcome.text, "Voltage drop 3.0 V.", "the tool's own result, never the model's note")
        XCTAssertFalse(outcome.transcript.filter { $0.role == .assistant }.contains { $0.content.contains("Filled") })
        XCTAssertEqual(outcome.argumentsCompleted, 3, "the size, the metal and the supply")
    }

    func testTheRepeatCheckComparesTheCompletedCall() async throws {
        // The same call twice, once with the size and once without: after completion they are one call.
        let model = ScriptedModel([
            call("domain_calc", #"{"operation": "voltage_drop", "phase": "single", "current_a": 15, "length_ft": 50, "material": "copper"}"#),
            call("domain_calc", #"{"operation": "voltage_drop", "phase": "single", "current_a": 15, "length_ft": 50, "material": "copper", "wire_awg": "14"}"#),
            "About 3 volts.",
        ])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: twoStepTurn)
        XCTAssertEqual(tools.calls.count, 1)
        XCTAssertEqual(outcome.callsNotRun, 1)
    }

    func testGemmasCallWithNoOperationRunsAsAVoltageDropWithTheSaidConductorAndSupply() async throws {
        // Gemma 4 E2B's call on the phone: no operation, no size, no supply, and a factor nobody said.
        let model = NativeModel([
            .init(text: "", toolCalls: [
                .init(name: "reading", arguments: ["action": "record_reading", "quantity": "line voltage", "value": "120"]),
                .init(name: "domain_calc", arguments: ["current_a": "15", "length_ft": "50",
                                                       "k_factor_ohm_per_ft": "2.617", "material": "copper"]),
            ]),
            .init(text: "Logged 120 volts; the drop is about 3 volts."),
        ])
        let tools = ToolLog()
        tools.result = { call in .init(text: call.name == "domain_calc" ? "Voltage drop 3.0 V." : "Recorded 120 VAC.") }
        let outcome = try await runNative(model, tools, message: twoStepTurn)

        let ran = try XCTUnwrap(tools.calls.last)
        XCTAssertEqual(ran.name, "domain_calc")
        XCTAssertEqual(ran.arguments["operation"] as? String, "voltage_drop")
        XCTAssertEqual(ran.arguments["wire_awg"] as? String, "14")
        XCTAssertEqual(ran.arguments["material"] as? String, "copper")
        XCTAssertEqual(ran.arguments["supply_v"] as? String, "120")
        XCTAssertEqual(ran.arguments["current_a"] as? String, "15")
        XCTAssertEqual(ran.arguments["length_ft"] as? String, "50")
        XCTAssertNil(ran.arguments["k_factor_ohm_per_ft"])
        XCTAssertEqual(Set(ran.arguments.keys), ["operation", "current_a", "length_ft", "material", "wire_awg", "supply_v"])
        XCTAssertEqual(outcome.argumentsDropped, 1)
        XCTAssertEqual(outcome.argumentsCompleted, 3, "the operation, the size and the supply")

        let result = try XCTUnwrap(model.requests[1].messages.last)
        XCTAssertEqual(result.content, "Voltage drop 3.0 V.\n\nSet from the call's own arguments: operation voltage_drop. "
                       + "Filled from what the technician said: wire_awg 14, supply_v 120. "
                       + "Not used, because the technician named the wire: k_factor_ohm_per_ft.")
        XCTAssertEqual(outcome.endReason, .answered)
    }

    func testTheSupplyComesFromTheTechnicianNeverTheAssistant() async throws {
        let model = ScriptedModel([
            call("domain_calc", #"{"operation": "voltage_drop", "current_a": 15, "length_ft": 50, "wire_awg": "14", "material": "copper"}"#),
            "About 3 volts.",
        ])
        let tools = ToolLog()
        _ = try await run(model, tools, history: [.user("it's 14 gauge copper"), .assistant("The supply is 240 V there.")],
                          message: "work out the drop at 15 amps over 50 feet")
        XCTAssertNil(tools.calls.first?.arguments["supply_v"], "never from the assistant's own words")

        let fromEarlier = ToolLog()
        _ = try await run(ScriptedModel([call("domain_calc", #"{"operation": "voltage_drop", "current_a": 15, "length_ft": 50}"#),
                                         "About 3 volts."]), fromEarlier,
                          history: [.user("supply is 230 V"), .assistant("Okay.")],
                          message: "work out the drop at 15 amps over 50 feet of 14 gauge copper")
        XCTAssertEqual(fromEarlier.calls.first?.arguments["supply_v"] as? String, "230", "an earlier user message")
    }

    func testARoutedCallIsNotCompleted() async throws {
        let message = "The control's showing E110. What do I check?"
        let history: [LocalToolLoop.Message] = [.user("The run is 15 amps over 50 feet of 14 gauge copper."), .assistant("Okay.")]
        let configuration = routing(["equipment_lookup", "domain_calc"])
        let route = try XCTUnwrap(LocalTurnRouter.route(turn: message, history: history,
                                                        context: try XCTUnwrap(configuration.routing)))
        let model = ScriptedModel(["Check the supply."])
        let tools = ToolLog()
        let outcome = try await run(model, tools, history: history, configuration: configuration, message: message)
        let routed = try XCTUnwrap(tools.calls.first)
        XCTAssertEqual(LocalToolLoop.Call(id: "x", name: routed.name, arguments: routed.arguments).signature,
                       LocalToolLoop.Call(id: "x", name: route.tool, arguments: route.arguments).signature)
        XCTAssertEqual(outcome.argumentsCompleted, 0)
    }

    // MARK: - Routed calls (Plan MQ P3)

    private func routing(_ offered: [String], procedureActive: Bool = false) -> LocalToolLoop.Configuration {
        var configuration = LocalToolLoop.Configuration()
        configuration.routing = LocalTurnRouter.Context(offered: Set(offered), procedureActive: procedureActive)
        return configuration
    }

    private let stepHistory: [LocalToolLoop.Message] = [
        .user("Start the no ignition procedure"), .assistant("Check the ignitor. What did you measure?"),
    ]

    func testARoutedLookupRunsBeforeAnyGenerationAndTheModelAnswersFromIt() async throws {
        let model = ScriptedModel(["E110 is a low line voltage; check the supply."])
        let tools = ToolLog()
        let outcome = try await run(model, tools, configuration: routing(["equipment_lookup", "table_lookup"]),
                                    message: "The control's showing E110. What do I check?")

        XCTAssertEqual(tools.calls.map(\.name), ["equipment_lookup"])
        XCTAssertEqual(tools.calls.first?.arguments["query"] as? String, "E110")
        XCTAssertEqual(outcome.routedCalls, 1)
        XCTAssertEqual(outcome.executed.map(\.routed), [true])
        XCTAssertEqual(model.requests.count, 1)
        let first = try XCTUnwrap(model.requests.first)
        XCTAssertEqual(first.purpose, .afterTools, "the model's first pass already has the result")
        XCTAssertEqual(first.round, 1)
        XCTAssertEqual(first.routedCalls, 1)
        XCTAssertTrue(first.toolsOffered, "it may still make a further call")
        XCTAssertEqual(first.messages.map(\.role), [.user, .assistant, .tool])
        XCTAssertEqual(first.messages[1].toolName, "equipment_lookup")
        XCTAssertEqual(first.messages[2].content, "result of equipment_lookup")
        XCTAssertEqual(outcome.text, "E110 is a low line voltage; check the supply.")
        XCTAssertEqual(outcome.endReason, .answered)
        XCTAssertFalse(outcome.usedCorrection)
    }

    func testTheModelDoesNotRepeatARoutedCall() async throws {
        let model = ScriptedModel([call("equipment_lookup", #"{"query": "E110"}"#), "Low line voltage."])
        let tools = ToolLog()
        let outcome = try await run(model, tools, configuration: routing(["equipment_lookup"]),
                                    message: "and if it's E110 instead?")
        XCTAssertEqual(tools.calls.count, 1, "the routed call counts as made")
        XCTAssertEqual(outcome.endReason, .repeatedCall)
    }

    func testARoutedStepIsSaidAsTheRunnerWroteItWithNoGeneration() async throws {
        let model = ScriptedModel(["never generated"])
        let tools = ToolLog()
        tools.result = { _ in
            .init(text: "⚠️ SAFETY: Power off at the disconnect.\nStep — Check the ignitor\n"
                  + "Measure the ignitor resistance. What did you measure?\n(Call 'next' to continue.)\nSource: p. 12")
        }
        let outcome = try await run(model, tools, history: stepHistory,
                                    configuration: routing(["procedure_runner", "reading"], procedureActive: true),
                                    message: "Done. Next step")

        XCTAssertEqual(tools.calls.map(\.name), ["procedure_runner"])
        XCTAssertEqual(tools.calls.first?.arguments["action"] as? String, "next")
        XCTAssertTrue(model.requests.isEmpty, "no generation")
        XCTAssertEqual(outcome.generations, 0)
        XCTAssertEqual(outcome.endReason, .routedResult)
        XCTAssertEqual(outcome.text, "⚠️ SAFETY: Power off at the disconnect. Check the ignitor. "
                       + "Measure the ignitor resistance. What did you measure?")
        XCTAssertEqual(outcome.transcript.last, .assistant(outcome.text))
    }

    func testAnAnswerToTheStepIsRoutedWithTheWordsAsSaid() async throws {
        let tools = ToolLog()
        tools.result = { _ in .init(text: "Recorded ignitor: open (out of spec). Call 'next' to continue.") }
        let outcome = try await run(ScriptedModel([]), tools, history: stepHistory,
                                    configuration: routing(["procedure_runner"], procedureActive: true),
                                    message: "Open or out of specification")
        XCTAssertEqual(tools.calls.first?.arguments["action"] as? String, "answer")
        XCTAssertEqual(tools.calls.first?.arguments["value"] as? String, "Open or out of specification")
        XCTAssertEqual(outcome.text, "Recorded ignitor: open (out of spec).")
    }

    func testARoutedStepTheRunnerRefusesFallsBackToTheModel() async throws {
        let model = ScriptedModel(["Which way did it go: open, or within specification?"])
        let tools = ToolLog()
        tools.result = { _ in .init(text: "Could not advance: choose a route.") }
        let outcome = try await run(model, tools, history: stepHistory,
                                    configuration: routing(["procedure_runner"], procedureActive: true),
                                    message: "next step")
        XCTAssertEqual(model.requests.map(\.purpose), [.afterTools])
        XCTAssertEqual(model.requests.first?.messages.last?.content, "Could not advance: choose a route.")
        XCTAssertEqual(outcome.text, "Which way did it go: open, or within specification?")
        XCTAssertEqual(outcome.routedCalls, 1)
    }

    func testARoutedStepWhoseResultIsAnErrorFallsBackToTheModel() async throws {
        let model = ScriptedModel(["Let's try that again."])
        let tools = ToolLog()
        tools.result = { _ in .init(text: "Error: the tool 'procedure_runner' is not available on this turn.", isError: true) }
        let outcome = try await run(model, tools, history: stepHistory,
                                    configuration: routing(["procedure_runner"], procedureActive: true),
                                    message: "say that again")
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertEqual(outcome.text, "Let's try that again.")
        XCTAssertNotEqual(outcome.endReason, .routedResult)
    }

    func testWithoutRoutingTheSameTurnGoesToTheModelFirst() async throws {
        let model = ScriptedModel(["E110 is in the table."])
        let tools = ToolLog()
        let outcome = try await run(model, tools, message: "The control's showing E110. What do I check?")
        XCTAssertTrue(tools.calls.isEmpty)
        XCTAssertEqual(model.requests.map(\.purpose), [.initial])
        XCTAssertEqual(model.requests.first?.routedCalls, 0)
        XCTAssertEqual(outcome.routedCalls, 0)
    }

    func testARoutedCallFillingTheCapAnswersWithToolsWithheld() async throws {
        let model = ScriptedModel(["Low line voltage."])
        var configuration = routing(["equipment_lookup"])
        configuration.roundCap = 1
        let outcome = try await run(model, ToolLog(), configuration: configuration, message: "What does E110 mean?")
        XCTAssertEqual(model.requests.map(\.purpose), [.final])
        XCTAssertEqual(model.requests.first?.toolsOffered, false)
        XCTAssertEqual(outcome.endReason, .roundCap)
    }

    func testARoutedStartIsSaidAsTheRunnerWroteItWithNoGeneration() async throws {
        var configuration = routing(["procedure_runner", "field_session"])
        configuration.routing?.procedures = [.init(id: "slp99_no_ignition", title: "SLP99 No Ignition, Soft Lockout E270")]
        let tools = ToolLog()
        tools.result = { _ in
            .init(text: "Started procedure 'SLP99 No Ignition, Soft Lockout E270'.\n\n⚠️ SAFETY: Power off.\n"
                  + "Step — Confirm the lockout\nRead the code on the control. What does it show?\n(Call 'next' to continue.)")
        }
        let model = ScriptedModel(["never generated"])
        let outcome = try await run(model, tools, configuration: configuration,
                                    message: "Start the sLP99 No Ignition, Soft Lockout E270 procedure")
        XCTAssertEqual(tools.calls.first?.arguments["action"] as? String, "start")
        XCTAssertEqual(tools.calls.first?.arguments["procedure_id"] as? String, "slp99_no_ignition")
        XCTAssertTrue(model.requests.isEmpty)
        XCTAssertEqual(outcome.endReason, .routedResult)
        XCTAssertEqual(outcome.text, "Started procedure 'SLP99 No Ignition, Soft Lockout E270'. ⚠️ SAFETY: Power off. "
                       + "Confirm the lockout. Read the code on the control. What does it show?")
    }

    func testARoutedFollowUpRecordsTheOtherValueAndTheModelPhrasesIt() async throws {
        let history: [LocalToolLoop.Message] = [
            .user("Manifold, natural gas reads 0.68 on Low, all models except 090XV60C, and 1.22 on the other burner. Log the first."),
            .assistant("Logged 0.68 in. w.c.."),
        ]
        let model = ScriptedModel(["Logged the other at 1.22."])
        let tools = ToolLog()
        tools.result = { _ in .init(text: "Recorded Manifold, natural gas 1.22 in. w.c., as the technician reported it.") }
        let outcome = try await run(model, tools, history: history, configuration: routing(["reading", "field_session"]),
                                    message: "and the other one?")
        XCTAssertEqual(tools.calls.map(\.name), ["reading"])
        XCTAssertEqual(tools.calls.first?.arguments["action"] as? String, "record_reading")
        XCTAssertEqual(tools.calls.first?.arguments["value"] as? String, "1.22")
        XCTAssertEqual(tools.calls.first?.arguments["quantity"] as? String, "Manifold, natural gas")
        XCTAssertEqual(outcome.executed.map(\.routed), [true])
        XCTAssertEqual(model.requests.map(\.purpose), [.afterTools])
        XCTAssertEqual(outcome.text, "Logged the other at 1.22.")
        XCTAssertEqual(outcome.endReason, .answered)
    }

    func testARoutedEvidenceChoicesResultReachesTheModel() async throws {
        let model = ScriptedModel(["Done, that one stays off the report."])
        let tools = ToolLog()
        tools.result = { _ in .init(text: "That photo is left out of the report.") }
        let outcome = try await run(model, tools, configuration: routing(["evidence", "field_session", "reading"]),
                                    message: "Exclude the blurry photo of the inducer")
        XCTAssertEqual(tools.calls.map(\.name), ["evidence"])
        XCTAssertEqual(tools.calls.first?.arguments.count, 1)
        XCTAssertEqual(tools.calls.first?.arguments["action"] as? String, "exclude")
        let request = try XCTUnwrap(model.requests.first)
        XCTAssertEqual(request.purpose, .afterTools)
        XCTAssertEqual(request.messages.last?.role, .tool)
        XCTAssertEqual(request.messages.last?.content, "That photo is left out of the report.")
        XCTAssertEqual(outcome.text, "Done, that one stays off the report.")

        // A model that says nothing after it: the tool's own short line is said.
        let quiet = ToolLog()
        quiet.result = { _ in .init(text: "The photos and clips go as they are.") }
        let silent = try await run(ScriptedModel([""]), quiet, configuration: routing(["evidence"]),
                                   message: "Keep the photo of the gas valve label")
        XCTAssertEqual(quiet.calls.first?.arguments["action"] as? String, "keep")
        XCTAssertEqual(silent.endReason, .toolResult)
        XCTAssertEqual(silent.text, "The photos and clips go as they are.")
    }

    func testARoutedJobCommandsResultGoesToTheModel() async throws {
        let model = ScriptedModel(["Work order 2231 is on the job."])
        let tools = ToolLog()
        tools.result = { _ in .init(text: "Job reference 2231 is recorded for this active session and will be included in its submitted record.") }
        let outcome = try await run(model, tools, configuration: routing(["field_session", "reading", "evidence"]),
                                    message: "The work order number is 2231")
        XCTAssertEqual(tools.calls.first?.name, "field_session")
        XCTAssertEqual(tools.calls.first?.arguments["action"] as? String, "set_job_reference")
        XCTAssertEqual(tools.calls.first?.arguments["job_reference"] as? String, "2231")
        XCTAssertEqual(model.requests.map(\.purpose), [.afterTools])
        XCTAssertEqual(outcome.text, "Work order 2231 is on the job.")
    }

    func testABargeInDuringARoutedCallStopsBeforeAnyGeneration() async {
        let model = ScriptedModel(["never generated"])
        let configuration = routing(["equipment_lookup"])
        let task = Task { () -> Int in
            do {
                _ = try await LocalToolLoop.run(
                    history: [], userMessage: "What does E110 mean?",
                    configuration: configuration,
                    generate: { try model.generate($0) },
                    execute: { _ in
                        withUnsafeCurrentTask { $0?.cancel() }
                        return .init(text: "done")
                    })
                return 0
            } catch is CancellationError {
                return 1
            } catch {
                return 2
            }
        }
        let result = await task.value
        XCTAssertEqual(result, 1)
        XCTAssertTrue(model.requests.isEmpty)
    }
}
