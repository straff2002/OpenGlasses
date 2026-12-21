import XCTest
@testable import OpenGlasses

final class RequestContextBudgetTests: XCTestCase {
    private let endpoint = "https://chatgpt.com/backend-api/codex/responses"

    func testEndpointModelAndValidatedCatalogResolution() {
        XCTAssertEqual(RequestContextBudget.resolve(model: "gpt-5.5", endpoint: endpoint).context, 272_000)
        XCTAssertEqual(RequestContextBudget.resolve(model: "unknown", endpoint: endpoint).context, 32_768)
        XCTAssertEqual(RequestContextBudget.resolve(model: "gpt-5.5", endpoint: "https://custom.test/responses", catalogContext: 400_000).context, 32_768)
        XCTAssertEqual(RequestContextBudget.resolve(model: "unknown", endpoint: endpoint, catalogContext: 64_000).context, 64_000)
        XCTAssertEqual(RequestContextBudget.resolve(model: "unknown", endpoint: endpoint, catalogContext: -1).context, 32_768)
        XCTAssertLessThan(RequestContextBudget.resolve(model: "gpt-5.5", endpoint: endpoint).inputAllowance, 272_000)
    }

    // MARK: - Plan GC: the OpenAI API host

    func testOpenAIAPIHostResolvesFromTheModelPageTable() {
        for endpoint in ["https://api.openai.com/v1/responses", "https://api.openai.com/v1/chat/completions",
                         "https://api.openai.com/v1"] {
            let cases: [(String, Int)] = [
                ("gpt-5.5", 1_050_000), ("gpt-6-sol", 1_050_000), ("gpt-6.1-sol", 1_050_000),
                ("gpt-5.6-terra", 1_050_000), ("gpt-5.4-mini", 1_050_000), ("gpt-5.1", 400_000),
                ("gpt-5.2", 400_000), ("gpt-5-mini", 400_000), ("gpt-5-chat-latest", 400_000),
                ("gpt-4.1", 1_047_576), ("gpt-4.1-mini", 1_047_576), ("gpt-4o", 128_000),
                ("gpt-4o-mini", 128_000), ("o4-mini", 200_000), ("o3", 200_000), ("o1", 200_000),
                ("gpt-5.5-2026-06-01", 1_050_000),
            ]
            for (model, context) in cases {
                let limit = RequestContextBudget.resolve(model: model, endpoint: endpoint)
                XCTAssertEqual(limit.context, context, "\(model) @ \(endpoint)")
                XCTAssertEqual(limit.provenance, "openaiModelPages20260930", model)
            }
            let unknown = RequestContextBudget.resolve(model: "some-future-model", endpoint: endpoint)
            XCTAssertEqual(unknown, RequestContextBudget.Limit(context: 128_000,
                                                               provenance: "openaiUnknownModelConservativeV1"))
        }
    }

    func testSubscriptionAndOtherHostsAreUnchanged() {
        XCTAssertEqual(RequestContextBudget.resolve(model: "gpt-5.5", endpoint: endpoint),
                       RequestContextBudget.Limit(context: 272_000, provenance: "codexCatalog20260919"))
        XCTAssertEqual(RequestContextBudget.resolve(model: "gpt-5.5", endpoint: "https://r.openai.azure.com/openai/v1/responses"),
                       RequestContextBudget.Limit(context: 32_768, provenance: "unknownEndpointConservativeV1"))
        XCTAssertEqual(RequestContextBudget.resolve(model: "gpt-5.5", endpoint: "https://proxy.test/v1/responses").context, 32_768)
        // The API host never takes an account catalog value.
        XCTAssertEqual(RequestContextBudget.resolve(model: "gpt-4o", endpoint: "https://api.openai.com/v1/responses",
                                                    catalogContext: 64_000).context, 128_000)
    }

    func testBuildCountsTheTrailingDeveloperMessage() throws {
        let history: [[String: Any]] = [["role": "user", "content": "q"]]
        let tail = String(repeating: "t", count: 2_000)
        let plain = try RequestContextBudget.build(model: "m", instructions: "i", history: history, tools: nil,
                                                   protectedStart: 0, allowance: 100_000)
        let withTail = try RequestContextBudget.build(model: "m", instructions: "i", history: history, tools: nil,
                                                      protectedStart: 0, allowance: 100_000,
                                                      options: .init(trailingDeveloperMessage: tail))
        XCTAssertGreaterThan(withTail.estimate.input, plain.estimate.input + 2_000)
        XCTAssertEqual((withTail.body["input"] as? [[String: Any]])?.last?["role"] as? String, "developer")
    }

    func testInstructionsAndSchemasForceCompactionWithOnlyThreeMessages() throws {
        let history: [[String: Any]] = [
            ["role": "user", "content": String(repeating: "old", count: 1_000)],
            ["role": "assistant", "content": "old answer"],
            ["role": "user", "content": "current question"],
        ]
        let tools: [[String: Any]] = [["type": "function", "function": ["name": "lookup", "description": String(repeating: "schema", count: 100), "parameters": ["type": "object"]]]]
        let result = try RequestContextBudget.build(model: "unknown", instructions: String(repeating: "policy", count: 150), history: history, tools: tools, protectedStart: 2, allowance: 2_500)
        XCTAssertEqual(result.omittedMessages, 2)
        XCTAssertGreaterThan(result.estimate.tools, 600)
        XCTAssertLessThanOrEqual(result.estimate.total, 2_500)
        XCTAssertEqual(history.count, 3)
        XCTAssertEqual((result.body["input"] as? [[String: Any]])?.count, 1)
    }

    // Plan KK: the note says the left-out messages can be searched only when `brain` can be called.
    func testOmissionNoteOffersRecallOnlyWhenAsked() throws {
        let history: [[String: Any]] = [
            ["role": "user", "content": String(repeating: "old", count: 1_000)],
            ["role": "assistant", "content": "old answer"],
            ["role": "user", "content": "current question"],
        ]
        func instructions(recallOffered: Bool) throws -> String {
            let result = try RequestContextBudget.build(model: "m", instructions: "policy", history: history,
                tools: nil, protectedStart: 2, allowance: 1_000, recallOffered: recallOffered)
            XCTAssertEqual(result.omittedMessages, 2)
            return try XCTUnwrap(result.body["instructions"] as? String)
        }
        XCTAssertTrue(try instructions(recallOffered: true).contains(APIHistoryBudget.recallSentence))
        XCTAssertFalse(try instructions(recallOffered: false).contains("brain"))
    }

    // MARK: - Plan KK P3: the timeline inside the budget

    /// Four old exchanges and the current question, each old message about 250 tokens.
    private func longHistory() -> [[String: Any]] {
        var history: [[String: Any]] = []
        for turn in 0..<4 {
            history.append(["role": "user", "content": "question \(turn) " + String(repeating: "q", count: 1_000)])
            history.append(["role": "assistant", "content": "answer \(turn) " + String(repeating: "a", count: 1_000)])
        }
        history.append(["role": "user", "content": "current question"])
        return history
    }

    /// The text is asked for every count the loop tries, and the one sent is the one for the count
    /// it actually removed.
    func testTheWorkingContextFollowsTheCountActuallyRemoved() throws {
        var asked: [Int] = []
        let result = try RequestContextBudget.build(
            model: "m", instructions: "policy", history: longHistory(), tools: nil, protectedStart: 8,
            allowance: 2_000, workingContext: { removed in
                asked.append(removed)
                return removed == 0 ? nil : "[notes for \(removed)]"
            })
        XCTAssertGreaterThan(result.omittedMessages, 0)
        XCTAssertEqual(asked.first, 0)
        XCTAssertEqual(asked.last, result.omittedMessages)
        let instructions = try XCTUnwrap(result.body["instructions"] as? String)
        XCTAssertTrue(instructions.hasSuffix("[notes for \(result.omittedMessages)]"))
        XCTAssertFalse(instructions.contains("Working context"), "the caller's text replaces the note")
        XCTAssertFalse(result.fellBackToPlainNote)
    }

    /// The block counts against the allowance: a bigger block removes more history.
    func testTheBlockIsInsideTheEstimate() throws {
        func removed(blockCharacters: Int) throws -> Int {
            try RequestContextBudget.build(
                model: "m", instructions: "policy", history: longHistory(), tools: nil, protectedStart: 8,
                allowance: 2_700, workingContext: { $0 == 0 ? nil : String(repeating: "n", count: blockCharacters) }
            ).omittedMessages
        }
        XCTAssertGreaterThan(try removed(blockCharacters: 1_200), try removed(blockCharacters: 10))
    }

    /// The protected turn alone leaves no room for the block: the plain note goes, and the turn
    /// does not fail because of the timeline.
    func testNoRoomForTheBlockFallsBackToThePlainNote() throws {
        var history = longHistory()
        history[8] = ["role": "user", "content": "current question " + String(repeating: "c", count: 1_400)]
        let result = try RequestContextBudget.build(
            model: "m", instructions: "policy", history: history, tools: nil, protectedStart: 8,
            allowance: 2_400, recallOffered: true,
            workingContext: { $0 == 0 ? nil : String(repeating: "n", count: 2_000) })
        XCTAssertTrue(result.fellBackToPlainNote)
        XCTAssertEqual(result.omittedMessages, 8)
        let instructions = try XCTUnwrap(result.body["instructions"] as? String)
        XCTAssertTrue(instructions.hasSuffix(
            RequestContextBudget.omissionNote(8, recallOffered: true) ?? "missing"))
    }

    func testTheSubscriptionNoteCanSayTheNotesArePartial() throws {
        let partial = try XCTUnwrap(RequestContextBudget.omissionNote(4, recallOffered: false, partialNotes: true))
        XCTAssertTrue(partial.hasPrefix("[Working context: 4 older messages omitted. "
                                        + APIHistoryBudget.partialNotesSentence))
        XCTAssertNil(RequestContextBudget.omissionNote(0, recallOffered: true))
        // Without a working context the note is the one the budget always sent.
        let plain = try RequestContextBudget.build(model: "m", instructions: "policy", history: longHistory(),
                                                   tools: nil, protectedStart: 8, allowance: 2_000)
        let instructions = try XCTUnwrap(plain.body["instructions"] as? String)
        XCTAssertEqual(instructions, "policy\n\n" + (RequestContextBudget.omissionNote(plain.omittedMessages,
                                                                                        recallOffered: false) ?? ""))
    }

    func testCurrentQuestionInstructionsAndHugeToolAreNeverClipped() {
        let huge = String(repeating: "X", count: 10_000)
        XCTAssertThrowsError(try RequestContextBudget.build(model: "m", instructions: huge,
            history: [["role": "user", "content": "hi"]], tools: nil, protectedStart: 0, allowance: 2_000))
        XCTAssertThrowsError(try RequestContextBudget.build(model: "m", instructions: "policy",
            history: [["role": "user", "content": huge]], tools: nil, protectedStart: 0, allowance: 2_000))
        XCTAssertThrowsError(try RequestContextBudget.build(model: "m", instructions: "policy",
            history: toolExchange(result: huge), tools: nil, protectedStart: 0, allowance: 2_000))
    }

    func testOldToolExchangeRemovedAtomicallyCurrentResultPreserved() throws {
        let old = toolExchange(result: String(repeating: "old data", count: 1_000))
        let current = toolExchange(result: "record saved, evidence id 42")
        let result = try RequestContextBudget.build(model: "m", instructions: "equipment X", history: old + current,
            tools: nil, protectedStart: old.count, allowance: 2_000)
        let input = try XCTUnwrap(result.body["input"] as? [[String: Any]])
        XCTAssertEqual(input.filter { $0["type"] as? String == "function_call" }.count, 1)
        XCTAssertEqual(input.filter { $0["type"] as? String == "function_call_output" }.count, 1)
        XCTAssertEqual(input.last?["output"] as? String, "record saved, evidence id 42")
    }

    func testHistoricalImagesOmittedWithoutChangingAttachmentsOrCurrentPhoto() throws {
        let photo: [String: Any] = ["role": "user", "content": [
            ["type": "text", "text": "nameplate"],
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + String(repeating: "A", count: 20_000)]],
        ]]
        let history = Array(repeating: photo, count: 8)
        let result = try RequestContextBudget.build(model: "m", instructions: "policy", history: history,
            tools: nil, protectedStart: 7, allowance: 12_000)
        XCTAssertEqual(result.omittedMessages, 0)
        let encoded = String(decoding: try JSONSerialization.data(withJSONObject: result.body), as: UTF8.self)
        XCTAssertEqual(encoded.components(separatedBy: "input_image").count - 1, 1)
        XCTAssertGreaterThan(RequestContextBudget.estimate(ResponsesTranslator.requestBody(
            model: "m", instructions: "policy", history: history, tools: nil)).total, 12_000)
        XCTAssertLessThan(result.estimate.total, 12_000)
    }

    func testHundredTurnsProduceBoundedRequestsAndRetainFreshState() throws {
        var history: [[String: Any]] = []
        var compactions = 0
        for turn in 0..<100 {
            let boundary = history.count
            history.append(["role": "user", "content": "Turn \(turn): " + String(repeating: "readout ", count: 80)])
            let snapshot = "Active equipment ABC; fuse reported good; corrected reading 24 V; next pending step \(turn)."
            let selected = try RequestContextBudget.build(model: "m", instructions: snapshot, history: history,
                tools: nil, protectedStart: boundary, allowance: 4_000)
            XCTAssertLessThanOrEqual(selected.estimate.total, 4_000)
            XCTAssertTrue((selected.body["instructions"] as? String)?.contains(snapshot) == true)
            if selected.omittedMessages > 0 { compactions += 1 }
            history.append(["role": "assistant", "content": "Please check the next connection."])
        }
        XCTAssertGreaterThan(compactions, 90)
        XCTAssertEqual(history.count, 200)
    }

    func testOverflowClassificationDoesNotConfuseAuthQuotaOrOther400s() {
        XCTAssertTrue(RequestContextBudget.isOverflow(code: "context_length_exceeded", message: "arbitrary localized message"))
        XCTAssertFalse(RequestContextBudget.isOverflow(code: "insufficient_quota", message: "maximum context length"))
        XCTAssertFalse(RequestContextBudget.isOverflow(error: LLMError.apiError(provider: "ChatGPT", statusCode: 401, message: "Exceeded model context window size")))
        XCTAssertFalse(RequestContextBudget.isOverflow(error: LLMError.apiError(provider: "ChatGPT", statusCode: 400, message: "Invalid tool schema")))
        XCTAssertTrue(RequestContextBudget.isOverflow(error: LLMError.apiError(provider: "ChatGPT", statusCode: 400, message: #"{"error":{"code":"context_length_exceeded","message":"too big"}}"#)))
    }

    private func toolExchange(result: String) -> [[String: Any]] {
        [["role": "user", "content": "record it"],
         ["role": "assistant", "content": "", "tool_calls": [["id": "c", "type": "function", "function": ["name": "record", "arguments": "{}"]]]],
         ["role": "tool", "tool_call_id": "c", "content": result]]
    }
}

@MainActor
final class ResponsesContextRecoveryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        CloudConsentFixture.approveShared([
            "https://test.invalid",
            "https://chatgpt.com",
            "https://api.openai.com"
        ])
        SSEQueueProtocol.queue = []
    }

    override func tearDown() {
        CloudConsentFixture.restoreShared()
        super.tearDown()
    }

    func testStructuredStreamOverflowPreservedWithoutEnglishMessage() async {
        SSEQueueProtocol.queue = [(200, "data: {\"type\":\"response.failed\",\"response\":{\"error\":{\"code\":\"context_length_exceeded\",\"message\":\"too big\"}}}\n\n")]
        let service = LLMService()
        service.streamingSession = SSEQueueProtocol.session()
        do {
            _ = try await service.streamResponsesTurn(request: URLRequest(url: URL(string: "https://test.invalid")!), onToken: nil)
            XCTFail("expected error")
        } catch { XCTAssertTrue(RequestContextBudget.isOverflow(error: error)) }
    }

    func testRetriesOnlyFailedRequestPreservingCompletedToolPairAndOneUserTurn() async throws {
        let service = LLMService()
        service.streamingSession = SSEQueueProtocol.session()
        SSEQueueProtocol.queue = [
            (400, #"{"error":{"code":"context_length_exceeded","message":"too large"}}"#),
            (200, "data: {\"type\":\"response.completed\",\"response\":{\"id\":\"recovered\",\"output\":[]}}\n\n"),
        ]
        let recovery = LLMService.ResponsesContextRecovery()
        let history: [[String: Any]] = [
            ["role": "user", "content": String(repeating: "old", count: 1_000)],
            ["role": "assistant", "content": "old answer"],
            ["role": "user", "content": "save measurement"],
            ["role": "assistant", "content": "", "tool_calls": [["id": "saved", "function": ["name": "record", "arguments": "{}"]]]],
            ["role": "tool", "tool_call_id": "saved", "content": "saved 24 V"],
        ]
        var resets = 0
        let result = try await service.budgetedResponsesTurn(request: URLRequest(url: URL(string: "https://test.invalid")!),
            model: "m", history: history, tools: nil, protectedStart: 2,
            limit: .init(context: 32_768, provenance: "fixture"), recovery: recovery,
            instructions: { "equipment ABC" }, onToken: nil, onStreamReset: { resets += 1 })
        XCTAssertEqual(result["id"] as? String, "recovered")
        XCTAssertTrue(recovery.attempted)
        XCTAssertTrue(SSEQueueProtocol.queue.isEmpty)
        XCTAssertGreaterThanOrEqual(resets, 2)
        XCTAssertEqual(history.count, 5)
        let rebuilt = try RequestContextBudget.build(model: "m", instructions: "equipment ABC", history: history,
            tools: nil, protectedStart: 2, allowance: try XCTUnwrap(recovery.allowance))
        let items = try XCTUnwrap(rebuilt.body["input"] as? [[String: Any]])
        XCTAssertEqual(items.filter { $0["role"] as? String == "user" }.count, 1)
        XCTAssertEqual(items.filter { $0["type"] as? String == "function_call" }.count, 1)
        XCTAssertEqual(items.last?["output"] as? String, "saved 24 V")
    }

    func testSecondOverflowExitsAndSharedRecoveryNeverRetriesNextToolRequest() async {
        let service = LLMService()
        service.streamingSession = SSEQueueProtocol.session()
        let error = #"{"error":{"code":"context_length_exceeded","message":"too large"}}"#
        SSEQueueProtocol.queue = [(400, error), (400, error), (400, error)]
        let recovery = LLMService.ResponsesContextRecovery()
        let history: [[String: Any]] = [["role": "user", "content": String(repeating: "old", count: 1_000)], ["role": "user", "content": "now"]]
        for _ in 0..<2 {
            do {
                _ = try await service.budgetedResponsesTurn(request: URLRequest(url: URL(string: "https://test.invalid")!),
                    model: "m", history: history, tools: nil, protectedStart: 1,
                    limit: .init(context: 32_768, provenance: "fixture"), recovery: recovery,
                    instructions: { "policy" }, onToken: nil, onStreamReset: nil)
                XCTFail("expected overflow")
            } catch { XCTAssertTrue(RequestContextBudget.isOverflow(error: error)) }
        }
        XCTAssertTrue(SSEQueueProtocol.queue.isEmpty)
    }

    func testFieldInstructionsReplaceOrRemoveStaleEquipment() {
        let original = "Safety rules\n<field_assist_context>old equipment</field_assist_context>\nother instructions"
        let changed = LLMService.replacingFieldInstructions(original, fresh: "new equipment; current step 3")
        XCTAssertFalse(changed.contains("old equipment"))
        XCTAssertTrue(changed.contains("Safety rules"))
        XCTAssertTrue(changed.contains("current step 3"))
        XCTAssertFalse(LLMService.replacingFieldInstructions(changed, fresh: nil).contains("new equipment"))
    }

    func testSplitResponsesPromptKeepsOnlyOneCopyOfFieldContext() throws {
        let head = "Stable instructions"
        let tail = "Job\n<field_assist_context>old equipment</field_assist_context>\nFigure attached"
        let refreshed = LLMService.replacingFieldInstructions(stable: head, volatile: tail, fresh: "current equipment")
        XCTAssertEqual(refreshed.stable, head)
        XCTAssertEqual(refreshed.volatile, "Job\n<field_assist_context>\ncurrent equipment\n</field_assist_context>\nFigure attached")

        let cleared = LLMService.replacingFieldInstructions(stable: refreshed.stable, volatile: refreshed.volatile, fresh: nil)
        XCTAssertEqual(cleared.stable, head)
        XCTAssertEqual(cleared.volatile, "Job\n\nFigure attached")

        let combined = LLMService.replacingFieldInstructions(stable: head + "\n" + tail, volatile: nil, fresh: "current equipment")
        XCTAssertEqual(combined.stable, head + "\n" + (try XCTUnwrap(refreshed.volatile)))
        XCTAssertNil(combined.volatile)
    }

    func testCatalogCannotCarryAcrossAccountsOrAnonymousSignIn() {
        let suite = "ChatGPTContextCatalogTests.\(UUID().uuidString)"
        let original = ChatGPTContextCatalog.store
        ChatGPTContextCatalog.store = UserDefaults(suiteName: suite)!
        defer {
            ChatGPTContextCatalog.store.removePersistentDomain(forName: suite)
            ChatGPTContextCatalog.store = original
        }
        let data = Data(#"{"models":[{"slug":"test","context_window":64000}]}"#.utf8)
        ChatGPTContextCatalog.update(data: data, accountID: "account-a")
        XCTAssertEqual(ChatGPTContextCatalog.context(model: "test", accountID: "account-a"), 64_000)
        XCTAssertNil(ChatGPTContextCatalog.context(model: "test", accountID: "account-b"))
        ChatGPTContextCatalog.update(data: data, accountID: nil)
        XCTAssertNil(ChatGPTContextCatalog.context(model: "test", accountID: nil))
        XCTAssertNil(ChatGPTContextCatalog.context(model: "test", accountID: "account-a"))
    }

    func testOverflowAfterDispatchDoesNotExecuteActionAgain() async throws {
        let service = LLMService()
        service.streamingSession = SSEQueueProtocol.session()
        SSEQueueProtocol.queue = [
            (200, "data: {\"type\":\"response.completed\",\"response\":{\"output\":[{\"type\":\"function_call\",\"call_id\":\"save\",\"name\":\"record\",\"arguments\":\"{}\"}]}}\n\n"),
            (400, #"{"error":{"code":"context_length_exceeded","message":"too large"}}"#),
            (200, "data: {\"type\":\"response.completed\",\"response\":{\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"Saved 24 V\"}]}]}}\n\n"),
        ]
        var history: [[String: Any]] = [
            ["role": "user", "content": String(repeating: "historical ", count: 1_000)],
            ["role": "assistant", "content": "old answer"],
            ["role": "user", "content": "Save my reading"],
        ]
        var executions = 0
        let recovery = LLMService.ResponsesContextRecovery()
        let adapter = ProviderLoopAdapter(label: "ChatGPT",
            dispatcher: .init(execute: { _, _, _, _ in executions += 1; return .completed("saved 24 V") }, onStatus: { _ in }),
            performTurn: {
                let response = try await service.budgetedResponsesTurn(
                    request: URLRequest(url: URL(string: "https://test.invalid")!), model: "m", history: history,
                    tools: nil, protectedStart: 2, limit: .init(context: 32_768, provenance: "fixture"),
                    recovery: recovery, instructions: { "Active equipment ABC" }, onToken: nil, onStreamReset: nil)
                let parsed = ResponsesTranslator.parseOutput(response)
                return AssistantTurn(text: parsed.text, toolCalls: parsed.toolCalls)
            }, appendAssistantToolCall: { turn in
                history.append(ResponsesTranslator.assistantHistoryMessage(text: turn.text, toolCalls: turn.toolCalls))
            }, appendToolResults: { outcomes in
                for result in outcomes {
                    history.append(["role": "tool", "tool_call_id": result.invocation.id ?? "", "content": "saved 24 V"])
                }
            }, finalize: { $0.text })
        let result = try await runToolLoop(maxIterations: 5, adapter: adapter, setStatus: { _ in })
        XCTAssertEqual(result, "Saved 24 V")
        XCTAssertEqual(executions, 1)
        XCTAssertTrue(recovery.attempted)
        XCTAssertEqual(history.filter { $0["role"] as? String == "tool" }.count, 1)
        XCTAssertTrue(SSEQueueProtocol.queue.isEmpty)
        XCTAssertEqual(ModelFallbackChain.classify(RequestContextBudget.CapacityError()), .terminalForTurn)
        XCTAssertEqual(ModelFallbackChain.classify(LLMError.apiError(provider: "ChatGPT", statusCode: 200,
            message: #"{"code":"context_length_exceeded","message":"too big"}"#)), .terminalForTurn)
    }
}

/// A tester's ChatGPT model the table did not know failed every turn before it was sent: the
/// conservative 32k window could not hold the tool schemas, the catalog that knew better lived
/// only in memory, and the failure ended the turn instead of trying another model.
@MainActor
final class ChatGPTUnknownModelCapacityTests: XCTestCase {
    private let endpoint = "https://chatgpt.com/backend-api/codex/responses"
    private var suite = ""
    private var originalStore: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        suite = "ChatGPTUnknownModelCapacityTests.\(UUID().uuidString)"
        originalStore = ChatGPTContextCatalog.store
        ChatGPTContextCatalog.store = UserDefaults(suiteName: suite)!
    }

    override func tearDown() async throws {
        ChatGPTContextCatalog.store.removePersistentDomain(forName: suite)
        ChatGPTContextCatalog.store = originalStore
        try await super.tearDown()
    }

    // MARK: - Resolution

    func testANewIdOfTheCatalogFamilyTakesTheFamilyDefault() {
        for model in ["gpt-5.7-nova", "gpt-6.1-sol", "gpt-6", "gpt-5", "gpt-5.5-codex-mini", "GPT-7-vega"] {
            XCTAssertEqual(RequestContextBudget.resolve(model: model, endpoint: endpoint),
                           RequestContextBudget.Limit(context: 272_000, provenance: "codexFamilyDefault20261015"), model)
        }
        // The exact table still wins its own provenance.
        XCTAssertEqual(RequestContextBudget.resolve(model: "gpt-5.6-terra", endpoint: endpoint).provenance,
                       "codexCatalog20260919")
    }

    func testShapesOutsideTheFamilyStayConservative() {
        for model in ["gpt-reserve", "gpt-unknown", "gpt-4o", "gpt-4.1", "o3", "gpt-", "gpt-5x", "unknown"] {
            XCTAssertEqual(RequestContextBudget.resolve(model: model, endpoint: endpoint),
                           RequestContextBudget.Limit(context: 32_768, provenance: "unknownModelConservativeV1"), model)
        }
        // Off the subscription route the family rule is never consulted.
        XCTAssertEqual(RequestContextBudget.resolve(model: "gpt-5.7-nova", endpoint: "https://proxy.test/v1/responses").context,
                       32_768)
    }

    // MARK: - The stored catalog

    func testTheCatalogWindowSurvivesARelaunchForAWeek() {
        let fetched = Date(timeIntervalSince1970: 1_800_000_000)
        let data = Data(#"{"models":[{"slug":"gpt-reserve","context_window":400000}]}"#.utf8)
        ChatGPTContextCatalog.update(data: data, accountID: "account-a", now: fetched)

        // Nothing is held in memory: a later read comes from the store, as after a relaunch.
        let twoDays = fetched.addingTimeInterval(2 * 24 * 3_600)
        let catalog = ChatGPTContextCatalog.context(model: "gpt-reserve", accountID: "account-a", now: twoDays)
        XCTAssertEqual(catalog, 400_000)
        XCTAssertEqual(RequestContextBudget.resolve(model: "gpt-reserve", endpoint: endpoint, catalogContext: catalog),
                       RequestContextBudget.Limit(context: 400_000, provenance: "accountCatalog"))
        XCTAssertNil(ChatGPTContextCatalog.context(model: "gpt-reserve", accountID: "account-a",
                                                   now: fetched.addingTimeInterval(8 * 24 * 3_600)))
        XCTAssertNil(ChatGPTContextCatalog.context(model: "gpt-reserve", accountID: "account-b", now: twoDays))
    }

    func testTheStoreHoldsNoAccountIdAndClearsOnSignOut() throws {
        let data = Data(#"{"models":[{"slug":"gpt-reserve","context_window":400000}]}"#.utf8)
        ChatGPTContextCatalog.update(data: data, accountID: "account-visible-id")
        let stored = try XCTUnwrap(ChatGPTContextCatalog.store.data(forKey: ChatGPTContextCatalog.storeKey))
        XCTAssertFalse(String(decoding: stored, as: UTF8.self).contains("account-visible-id"))
        ChatGPTContextCatalog.update(data: data, accountID: nil)
        XCTAssertNil(ChatGPTContextCatalog.store.data(forKey: ChatGPTContextCatalog.storeKey))
    }

    func testRefreshIsAskedForWhenMissingOldOrAnotherAccounts() {
        let fetched = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched), "nothing stored")
        XCTAssertFalse(ChatGPTContextCatalog.needsRefresh(accountID: nil, now: fetched), "no account, no fetch")
        ChatGPTContextCatalog.update(data: Data(#"{"models":[]}"#.utf8), accountID: "account-a", now: fetched)
        XCTAssertFalse(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched.addingTimeInterval(600)))
        XCTAssertTrue(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched.addingTimeInterval(7_200)))
        XCTAssertTrue(ChatGPTContextCatalog.needsRefresh(accountID: "account-b", now: fetched.addingTimeInterval(600)))
    }

    // MARK: - Before a tool runs, another model may take the turn

    func testCapacityBeforeAnyToolLetsTheCascadeTryAnotherModel() {
        let huge = String(repeating: "X", count: 10_000)
        do {
            _ = try RequestContextBudget.build(model: "m", instructions: huge,
                history: [["role": "user", "content": "hi"]], tools: nil, protectedStart: 0, allowance: 2_000)
            XCTFail("expected a capacity error")
        } catch let error as RequestContextBudget.CapacityError {
            XCTAssertFalse(error.toolsRanThisTurn)
            XCTAssertEqual(ModelFallbackChain.classify(error), .retryOtherModel)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testCapacityAfterAToolRanEndsTheTurn() {
        let history: [[String: Any]] = [
            ["role": "user", "content": "record it"],
            ["role": "assistant", "content": "", "tool_calls": [["id": "c", "type": "function",
                                                                  "function": ["name": "record", "arguments": "{}"]]]],
            ["role": "tool", "tool_call_id": "c", "content": String(repeating: "R", count: 10_000)],
        ]
        do {
            _ = try RequestContextBudget.build(model: "m", instructions: "policy", history: history,
                                               tools: nil, protectedStart: 0, allowance: 2_000)
            XCTFail("expected a capacity error")
        } catch let error as RequestContextBudget.CapacityError {
            XCTAssertTrue(error.toolsRanThisTurn)
            XCTAssertEqual(ModelFallbackChain.classify(error), .terminalForTurn)
        } catch {
            XCTFail("unexpected \(error)")
        }
        // An older exchange's tool result is not this turn's.
        XCTAssertFalse(RequestContextBudget.toolsRan(in: history, since: 3))
        XCTAssertTrue(RequestContextBudget.toolsRan(in: history, since: 0))
    }

    // MARK: - A refusal says which part was too large

    /// The refused turn's report carried no breakdown: the error now carries the smallest request
    /// tried (every older exchange left out), its allowance and how many messages it left out.
    func testCapacityCarriesTheSmallestRequestsBreakdown() {
        // The chat shape the service passes; the translator turns it into a Responses tool.
        let tools: [[String: Any]] = [["type": "function",
                                       "function": ["name": "big",
                                                    "description": String(repeating: "T", count: 6_000)]]]
        let history: [[String: Any]] = [
            ["role": "user", "content": "older question"],
            ["role": "assistant", "content": String(repeating: "A", count: 3_000)],
            ["role": "user", "content": "now"],
        ]
        do {
            _ = try RequestContextBudget.build(model: "m", instructions: "policy", history: history,
                                               tools: tools, protectedStart: 2, allowance: 4_000)
            XCTFail("expected a capacity error")
        } catch let error as RequestContextBudget.CapacityError {
            XCTAssertEqual(error.allowance, 4_000)
            XCTAssertEqual(error.omittedMessages, 2, "every older message was left out before refusing")
            let estimate = error.smallestEstimate
            XCTAssertNotNil(estimate)
            XCTAssertGreaterThan(estimate?.total ?? 0, 4_000)
            XCTAssertGreaterThan(estimate?.tools ?? 0, 6_000, "the tools are what would not fit")
            XCTAssertLessThan(estimate?.input ?? .max, 1_000, "the older reply is not in the smallest request")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    /// With a timeline offered, the smallest request is the one with the plain note when that is
    /// smaller: the breakdown never blames the timeline for a refusal it did not cause.
    func testCapacityBreakdownIsTheSmallerOfTimelineAndPlainNote() {
        let history: [[String: Any]] = [
            ["role": "user", "content": "older"],
            ["role": "assistant", "content": "reply"],
            ["role": "user", "content": String(repeating: "Q", count: 5_000)],
        ]
        let timeline = String(repeating: "N", count: 3_000)
        do {
            _ = try RequestContextBudget.build(model: "m", instructions: "policy", history: history,
                                               tools: nil, protectedStart: 2, allowance: 2_000,
                                               workingContext: { _ in timeline })
            XCTFail("expected a capacity error")
        } catch let error as RequestContextBudget.CapacityError {
            let instructions = error.smallestEstimate?.instructions ?? .max
            XCTAssertLessThan(instructions, 3_000, "the plain note, not the timeline, is the smallest")
            XCTAssertGreaterThan(error.smallestEstimate?.input ?? 0, 5_000)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testThePreToolCapacityFailureHopsToTheNextCandidate() async throws {
        func cloud(_ id: String) -> ModelFallbackChain.Candidate {
            .init(id: id, isLocalMLX: false, supportsVision: false, contextTokens: ModelFallbackChain.cloudContextTokens)
        }
        var tried: [String] = []
        var hops: [ModelFallbackChain.FailureClass] = []
        let answer = try await ModelCascade.run(
            candidates: [cloud("chatgpt"), cloud("claude")],
            needs: .init(requiresVision: false, isBackgrounded: false), maxAttempts: 4,
            onSwitch: { _, _, failure, _ in hops.append(failure) },
            attempt: { candidate in
                tried.append(candidate.id)
                if candidate.id == "chatgpt" { throw RequestContextBudget.CapacityError(toolsRanThisTurn: false) }
                return "answered"
            })
        XCTAssertEqual(answer, "answered")
        XCTAssertEqual(tried, ["chatgpt", "claude"])
        XCTAssertEqual(hops, [.retryOtherModel])
    }

    // MARK: - What is logged and what is said

    func testTheSummaryAndTheSpokenLineNameTheSize() {
        XCTAssertEqual(SafeErrorSummary(RequestContextBudget.CapacityError(toolsRanThisTurn: false)).description,
                       "contextTooLarge(beforeTools)")
        XCTAssertEqual(SafeErrorSummary(RequestContextBudget.CapacityError()).description,
                       "contextTooLarge(afterTools)")
        let banner = AppState.plainReason("contextTooLarge(beforeTools)")
        XCTAssertTrue(banner.contains("too large"), banner)

        for error in [RequestContextBudget.CapacityError(toolsRanThisTurn: false), RequestContextBudget.CapacityError()] {
            let phrase = ModelSwitchNarrator.exhaustionPhrase(lastError: error)
            XCTAssertTrue(phrase.contains("too large"), phrase)
            XCTAssertFalse(phrase.contains("couldn't be processed"), phrase)
        }
        let overflow = LLMError.apiError(provider: "ChatGPT", statusCode: 400,
                                         message: #"{"error":{"code":"context_length_exceeded","message":"too big"}}"#)
        XCTAssertTrue(ModelSwitchNarrator.exhaustionPhrase(lastError: overflow).contains("too large"))
    }
}
