import XCTest
@testable import OpenGlasses

/// BM P9 — chat SSE hardening. Fixture streams for both providers through a `URLProtocol` stub
/// (no network, no keys): delta assembly, tool-call accumulation, mid-stream `error` events and
/// premature EOF throwing instead of returning partials as success, the transient-retry policy,
/// and the per-iteration stream reset that keeps intermediate tool-turn text out of the bubble.
@MainActor
final class LLMStreamingTests: XCTestCase {

    override func setUp() {
        super.setUp()
        SSEQueueProtocol.queue = []
    }

    private func service() -> LLMService {
        let s = LLMService()
        s.processingConsent = CloudConsentFixture.conversation()
        s.streamingSession = SSEQueueProtocol.session()
        return s
    }

    private var request: URLRequest { URLRequest(url: URL(string: "https://api.test/v1")!) }

    // MARK: - Anthropic fixtures

    /// A turn that streams text, then a tool_use block, then stops for tool use.
    private let anthropicToolTurn = """
    data: {"type":"message_start","message":{}}

    data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

    data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Checking"}}

    data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"tu_1","name":"get_weather"}}

    data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"city\\":"}}

    data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\\"Auckland\\"}"}}

    data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}

    data: {"type":"message_stop"}

    """

    /// A final turn: plain text, end_turn, message_stop.
    private let anthropicFinalTurn = """
    data: {"type":"message_start","message":{}}

    data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

    data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"It is "}}

    data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"sunny."}}

    data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}

    data: {"type":"message_stop"}

    """

    // MARK: - Anthropic stream parsing

    func testAnthropicStreamAssemblesBlocksToolInputAndStopReason() async throws {
        SSEQueueProtocol.queue = [(200, anthropicToolTurn)]
        var tokens = ""
        let (content, stopReason) = try await service().streamAnthropicContent(
            request: request, model: "m") { tokens += $0 }

        XCTAssertEqual(tokens, "Checking")
        XCTAssertEqual(stopReason, "tool_use")
        XCTAssertEqual(content.count, 2)
        XCTAssertEqual(content[0]["text"] as? String, "Checking")
        XCTAssertEqual(content[1]["name"] as? String, "get_weather")
        XCTAssertEqual((content[1]["input"] as? [String: Any])?["city"] as? String, "Auckland")
    }

    func testAnthropicMidStreamErrorThrowsInsteadOfReturningPartial() async {
        let body = """
        data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"partial"}}

        data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}

        """
        SSEQueueProtocol.queue = [(200, body)]
        var tokens = ""
        do {
            _ = try await service().streamAnthropicContent(request: request, model: "m") { tokens += $0 }
            XCTFail("mid-stream error must throw, not return the partial as success")
        } catch let LLMError.streamInterrupted(provider, reason) {
            XCTAssertEqual(provider, "Anthropic")
            XCTAssertTrue(reason.contains("overloaded_error"), "got: \(reason)")
            XCTAssertEqual(tokens, "partial", "tokens before the error still streamed to the UI")
        } catch {
            XCTFail("expected .streamInterrupted, got \(error)")
        }
    }

    func testAnthropicPrematureEOFThrows() async {
        // Connection dropped before message_stop — truncation, not success.
        let body = """
        data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"half an ans"}}

        """
        SSEQueueProtocol.queue = [(200, body)]
        do {
            _ = try await service().streamAnthropicContent(request: request, model: "m") { _ in }
            XCTFail("premature EOF must throw")
        } catch let LLMError.streamInterrupted(_, reason) {
            XCTAssertTrue(reason.contains("truncated"), "got: \(reason)")
        } catch {
            XCTFail("expected .streamInterrupted, got \(error)")
        }
    }

    // MARK: - OpenAI stream parsing

    /// Mistral's reasoning stream (reasoning guide, 2027-01-01): lists while it thinks, one list
    /// that closes the thinking and opens the answer, then plain strings.
    func testMistralReasoningStreamKeepsTheWholeAnswerAndNoneOfTheThinking() async throws {
        let body = """
        data: {"choices":[{"delta":{"role":"assistant","content":[{"type":"thinking","thinking":[{"type":"text","text":"Opening hours"}]}]}}]}

        data: {"choices":[{"delta":{"content":[{"type":"thinking","thinking":[{"type":"text","text":" are asked."}]},{"type":"text","text":"It opens"}]}}]}

        data: {"choices":[{"delta":{"content":" at nine."}}]}

        data: [DONE]

        """
        SSEQueueProtocol.queue = [(200, body)]
        var tokens = ""
        let message = try await service().streamOpenAIMessage(
            request: request, provider: .mistral, model: "mistral-5-flash") { tokens += $0 }
        XCTAssertEqual(tokens, "It opens at nine.")
        XCTAssertEqual(message["content"] as? String, "It opens at nine.")
    }

    func testOpenAIStreamAssemblesContentAndToolCalls() async throws {
        let body = """
        data: {"choices":[{"delta":{"content":"Hel"}}]}

        data: {"choices":[{"delta":{"content":"lo"}}]}

        data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"get_weather","arguments":"{\\"cit"}}]}}]}

        data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"y\\":\\"AKL\\"}"}}]}}]}

        data: [DONE]

        """
        SSEQueueProtocol.queue = [(200, body)]
        var tokens = ""
        let message = try await service().streamOpenAIMessage(
            request: request, provider: .openai, model: "m") { tokens += $0 }

        XCTAssertEqual(tokens, "Hello")
        XCTAssertEqual(message["content"] as? String, "Hello")
        let calls = message["tool_calls"] as? [[String: Any]]
        XCTAssertEqual(calls?.count, 1)
        let fn = calls?.first?["function"] as? [String: Any]
        XCTAssertEqual(fn?["name"] as? String, "get_weather")
        XCTAssertEqual(fn?["arguments"] as? String, #"{"city":"AKL"}"#)
    }

    func testOpenAIMidStreamErrorThrows() async {
        let body = """
        data: {"choices":[{"delta":{"content":"part"}}]}

        data: {"error":{"type":"server_error","message":"The server is overloaded"}}

        """
        SSEQueueProtocol.queue = [(200, body)]
        do {
            _ = try await service().streamOpenAIMessage(request: request, provider: .openai, model: "m") { _ in }
            XCTFail("mid-stream error must throw")
        } catch let LLMError.streamInterrupted(_, reason) {
            XCTAssertTrue(reason.contains("server_error"), "got: \(reason)")
        } catch {
            XCTFail("expected .streamInterrupted, got \(error)")
        }
    }

    func testOpenAIPrematureEOFBeforeDoneThrows() async {
        SSEQueueProtocol.queue = [(200, "data: {\"choices\":[{\"delta\":{\"content\":\"cut off\"}}]}\n\n")]
        do {
            _ = try await service().streamOpenAIMessage(request: request, provider: .openai, model: "m") { _ in }
            XCTFail("EOF before [DONE] must throw")
        } catch let LLMError.streamInterrupted(_, reason) {
            XCTAssertTrue(reason.contains("truncated"), "got: \(reason)")
        } catch {
            XCTFail("expected .streamInterrupted, got \(error)")
        }
    }

    // MARK: - Refusals while the main actor is busy

    /// The refusal decides whether the turn hops to another model, so it can't wait for a
    /// main-actor turn on every byte.
    func testARefusalIsReadWhileTheMainActorIsBusy() async {
        let message = "Synthetic refusal. " + String(repeating: "x", count: 20_000)
        let body = #"{"error":{"type":"invalid_request_error","message":"\#(message)"}}"#
        let sends: [(String, (LLMService) async throws -> Void)] = [
            ("OpenAI", { _ = try await $0.streamOpenAIMessage(request: self.request, provider: .openai,
                                                              model: "m") { _ in } }),
            ("Anthropic", { _ = try await $0.streamAnthropicContent(request: self.request, model: "m") { _ in } }),
        ]
        for (name, send) in sends {
            SSEQueueProtocol.queue = [(400, body)]
            let service = service()
            var finished = false
            let turn = Task {
                defer { finished = true }
                try await send(service)
            }
            let ended = await holdMainActor(limit: 400, until: { finished })
            XCTAssertTrue(ended, "\(name): reading the refusal needed the main actor")
            turn.cancel()
            guard case .failure(LLMError.apiError(_, let status, let text, _)) = await turn.result else {
                XCTFail("\(name): expected the refusal")
                continue
            }
            XCTAssertEqual(status, 400, name)
            XCTAssertEqual(text, message, name)
        }
    }

    // MARK: - Transient retry policy

    func testTransientClassification() {
        XCTAssertTrue(LLMService.isTransientSSEError(LLMError.apiError(provider: "p", statusCode: 429, message: nil)))
        XCTAssertTrue(LLMService.isTransientSSEError(LLMError.apiError(provider: "p", statusCode: 529, message: nil)))
        XCTAssertTrue(LLMService.isTransientSSEError(LLMError.apiError(provider: "p", statusCode: 503, message: nil)))
        XCTAssertFalse(LLMService.isTransientSSEError(LLMError.apiError(provider: "p", statusCode: 401, message: nil)))
        XCTAssertFalse(LLMService.isTransientSSEError(LLMError.apiError(provider: "p", statusCode: 400, message: nil)))
        XCTAssertTrue(LLMService.isTransientSSEError(LLMError.streamInterrupted(provider: "p", reason: "overloaded_error: Overloaded")))
        XCTAssertTrue(LLMService.isTransientSSEError(LLMError.streamInterrupted(provider: "p", reason: "stream ended before [DONE] — response truncated")))
        XCTAssertFalse(LLMService.isTransientSSEError(LLMError.streamInterrupted(provider: "p", reason: "invalid_request_error: bad tool schema")))
        XCTAssertTrue(LLMService.isTransientSSEError(URLError(.networkConnectionLost)))
        XCTAssertFalse(LLMService.isTransientSSEError(LLMError.invalidResponse("p")))
    }

    func testRetrySucceedsAfterTransient429() async throws {
        let svc = service()
        var attempts = 0
        let result: String = try await svc.withTransientSSERetries(
            policy: .init(maxAttempts: 2, maxBackoffSeconds: 0.05),
            tokenFlag: LLMService.TokenDeliveryFlag()) {
            attempts += 1
            if attempts == 1 { throw LLMError.apiError(provider: "p", statusCode: 429, message: "rate limited") }
            return "ok"
        }
        XCTAssertEqual(result, "ok")
        XCTAssertEqual(attempts, 2)
    }

    func testNoRetryAfterTokensReachedTheUI() async {
        let svc = service()
        let flag = LLMService.TokenDeliveryFlag()
        flag.mark()
        var attempts = 0
        do {
            let _: String = try await svc.withTransientSSERetries(tokenFlag: flag) {
                attempts += 1
                throw LLMError.apiError(provider: "p", statusCode: 429, message: nil)
            }
            XCTFail("should rethrow")
        } catch {
            XCTAssertEqual(attempts, 1, "a failure after visible partial text must not silently retry")
        }
    }

    func testNoRetryOnNonTransientError() async {
        let svc = service()
        var attempts = 0
        do {
            let _: String = try await svc.withTransientSSERetries(tokenFlag: LLMService.TokenDeliveryFlag()) {
                attempts += 1
                throw LLMError.apiError(provider: "p", statusCode: 401, message: "bad key")
            }
            XCTFail("should rethrow")
        } catch {
            XCTAssertEqual(attempts, 1)
        }
    }

    // MARK: - Tool loop: accumulator reset per iteration

    func testStreamedToolLoopResetsAccumulatorPerIteration() async throws {
        // Two streamed iterations: a tool_use turn ("Checking") then the final reply. The caller's
        // accumulator (mirroring AppState's streaming bubble) must be reset at each iteration so
        // the bubble ends with ONLY the final text — never "CheckingIt is sunny.".
        SSEQueueProtocol.queue = [(200, anthropicToolTurn), (200, anthropicFinalTurn)]
        let svc = service()   // no tool router: the tool call fails but the loop continues

        var bubble = ""
        var resets = 0
        let config = ModelConfig(id: "t", name: "t", provider: "anthropic",
                                 apiKey: "sk-test", model: "claude-test", baseURL: "")
        let response = try await svc.sendAnthropic(
            "what's the weather", systemPrompt: "sys", config: config,
            includeTools: true, imageData: nil,
            onToken: { bubble += $0 },
            onStreamReset: { resets += 1; bubble = "" })

        XCTAssertEqual(resets, 2, "each streamed iteration must reset the accumulator")
        XCTAssertEqual(bubble, "It is sunny.", "bubble must hold only the final iteration's text")
        XCTAssertEqual(response, "It is sunny.")
        XCTAssertTrue(SSEQueueProtocol.queue.isEmpty, "both canned turns consumed")
    }
}

// MARK: - ChatGPT Responses backend (always streamed)

/// The ChatGPT-subscription backend refuses non-streaming requests
/// (`400 {"detail":"Stream must be set to true"}`), so every Responses call — including the
/// stateless summariser/structured paths that have no token sink — reads SSE and takes the
/// `response.completed` payload.
@MainActor
final class ResponsesStreamingTests: XCTestCase {

    override func setUp() {
        super.setUp()
        SSEQueueProtocol.queue = []
        SSEQueueProtocol.keepsStreamOpen = false
        SSEQueueProtocol.withholdsResponse = false
    }

    override func tearDown() {
        SSEQueueProtocol.keepsStreamOpen = false
        SSEQueueProtocol.withholdsResponse = false
        super.tearDown()
    }

    private func service() -> LLMService {
        let s = LLMService()
        s.processingConsent = CloudConsentFixture.conversation()
        s.streamingSession = SSEQueueProtocol.session()
        return s
    }

    private var request: URLRequest { URLRequest(url: URL(string: "https://api.test/responses")!) }

    private let completedTurn = """
    event: response.created
    data: {"type":"response.created","response":{"id":"resp_1"}}

    event: response.output_text.delta
    data: {"type":"response.output_text.delta","delta":"It is "}

    event: response.output_text.delta
    data: {"type":"response.output_text.delta","delta":"sunny."}

    event: response.completed
    data: {"type":"response.completed","response":{"id":"resp_1","output":[{"type":"message","content":[{"type":"output_text","text":"It is sunny."}]}],"usage":{"input_tokens":3,"output_tokens":4}}}

    """

    func testNoTokenSinkStillReturnsCompletedPayload() async throws {
        SSEQueueProtocol.queue = [(200, completedTurn)]
        let json = try await service().streamResponsesTurn(request: request, onToken: nil)
        XCTAssertEqual(ResponsesTranslator.parseOutput(json).text, "It is sunny.")
        XCTAssertEqual((json["usage"] as? [String: Any])?["output_tokens"] as? Int, 4)
    }

    func testTokenSinkReceivesDeltasAndCompletedPayload() async throws {
        SSEQueueProtocol.queue = [(200, completedTurn)]
        var tokens = ""
        let json = try await service().streamResponsesTurn(request: request) { tokens += $0 }
        XCTAssertEqual(tokens, "It is sunny.")
        XCTAssertEqual(json["id"] as? String, "resp_1")
    }

    func testCompletionReturnsWhileCRLFStreamIsStillOpen() async throws {
        SSEQueueProtocol.keepsStreamOpen = true
        defer { SSEQueueProtocol.keepsStreamOpen = false }
        let body = (completedTurn + "\n\n").replacingOccurrences(of: "\n", with: "\r\n")
        SSEQueueProtocol.queue = [(200, body)]
        var request = request
        request.timeoutInterval = 1
        var tokens = ""

        let json = try await service().streamResponsesTurn(request: request) { tokens += $0 }

        XCTAssertEqual(tokens, "It is sunny.")
        XCTAssertEqual(json["id"] as? String, "resp_1")
    }

    func testIncompleteStreamHitsDeadlineEvenWithSuccessHeaders() async {
        SSEQueueProtocol.keepsStreamOpen = true
        defer { SSEQueueProtocol.keepsStreamOpen = false }
        SSEQueueProtocol.queue = [(200, ": keep alive\n\n")]
        var request = request
        request.timeoutInterval = 0.25

        do {
            _ = try await service().streamResponsesTurn(request: request, onToken: nil)
            XCTFail("expected the stream deadline to stop the request")
        } catch LLMError.slowResponse(let provider) {
            XCTAssertEqual(provider, "ChatGPT")
        } catch {
            XCTFail("expected a slow response, got \(error)")
        }
    }

    /// The ChatGPT backend's slim stream: a commentary note, then the answer, as separate items.
    /// The token sink and the parsed reply see only the answer (a tester heard the note spoken).
    func testCommentaryItemIsNeitherStreamedNorTheReply() async throws {
        SSEQueueProtocol.queue = [(200, """
        event: response.output_item.added
        data: {"type":"response.output_item.added","output_index":0,"item":{"type":"message","id":"msg_c","role":"assistant","phase":"commentary","content":[]}}

        event: response.output_text.delta
        data: {"type":"response.output_text.delta","item_id":"msg_c","output_index":0,"delta":"Need reply thanks, brief."}

        event: response.output_item.done
        data: {"type":"response.output_item.done","output_index":0,"item":{"type":"message","id":"msg_c","role":"assistant","phase":"commentary","content":[{"type":"output_text","text":"Need reply thanks, brief."}]}}

        event: response.output_item.added
        data: {"type":"response.output_item.added","output_index":1,"item":{"type":"message","id":"msg_f","role":"assistant","phase":"final_answer","content":[]}}

        event: response.output_text.delta
        data: {"type":"response.output_text.delta","item_id":"msg_f","output_index":1,"delta":"De nada!"}

        event: response.output_item.done
        data: {"type":"response.output_item.done","output_index":1,"item":{"type":"message","id":"msg_f","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"De nada!"}]}}

        event: response.completed
        data: {"type":"response.completed","response":{"id":"resp_c","usage":{"input_tokens":3,"output_tokens":4}}}

        """)]
        var tokens = ""
        let json = try await service().streamResponsesTurn(request: request) { tokens += $0 }
        XCTAssertEqual(tokens, "De nada!")
        let parsed = ResponsesTranslator.parseOutput(json)
        XCTAssertEqual(parsed.text, "De nada!")
        XCTAssertEqual(parsed.withheldCommentary, 1)
        XCTAssertEqual(parsed.rawOutputItems.count, 2, "both items kept for replay")
    }

    func testStreamRejectionSurfacesBackendDetail() async {
        SSEQueueProtocol.queue = [(400, #"{"detail":"Stream must be set to true"}"#)]
        do {
            _ = try await service().streamResponsesTurn(request: request, onToken: nil)
            XCTFail("expected a thrown API error")
        } catch let LLMError.apiError(provider, statusCode, message, _) {
            XCTAssertEqual(provider, "ChatGPT")
            XCTAssertEqual(statusCode, 400)
            XCTAssertEqual(message?.contains("Stream must be set to true"), true)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testPrematureEOFWithoutCompletionThrows() async {
        SSEQueueProtocol.queue = [(200, """
        event: response.output_text.delta
        data: {"type":"response.output_text.delta","delta":"half"}

        """)]
        do {
            _ = try await service().streamResponsesTurn(request: request, onToken: nil)
            XCTFail("expected a thrown error")
        } catch {
            XCTAssertTrue("\(error)".contains("stream ended without completion"), "\(error)")
        }
    }

    // MARK: While the main actor is busy

    private static func delta(_ text: String) -> String {
        "event: response.output_text.delta\n"
            + #"data: {"type":"response.output_text.delta","delta":"\#(text)"}"# + "\n\n"
    }

    /// The backend repeats the whole request in its first and last events, so most of a reply's
    /// bytes carry no text.
    func testALargeReplyIsReadWhileTheMainActorIsBusy() async throws {
        let echo = String(repeating: "Synthetic instructions. ", count: 2_200)
        let expected = (0..<400).map { "word\($0) " }
        func envelope(_ type: String) -> String {
            "event: \(type)\n"
                + #"data: {"type":"\#(type)","response":{"id":"resp_big","instructions":"\#(echo)"}}"# + "\n\n"
        }
        let body = envelope("response.created") + envelope("response.in_progress")
            + expected.map(Self.delta).joined() + envelope("response.completed")
        XCTAssertGreaterThan(body.utf8.count, 180_000)
        SSEQueueProtocol.queue = [(200, body)]

        let service = service()
        var deltas: [String] = []
        var finished = false
        let turn = Task {
            defer { finished = true }
            let json = try await service.streamResponsesTurn(request: request) { deltas.append($0) }
            return json["id"] as? String
        }
        guard await holdMainActor(limit: 1_200, until: { finished }) else {
            turn.cancel()
            return XCTFail("the read needed the main actor: \(deltas.count) deltas delivered")
        }
        let id = try await turn.value
        XCTAssertEqual(id, "resp_big")
        XCTAssertEqual(deltas, expected)
    }

    /// Cancel lands with a long line still to read, so there's no line end to notice it at. By
    /// then an off-main read may have "last" waiting to be delivered: it must not be.
    func testCancellingMidReplyEndsTheTurnWhileTheMainActorIsBusy() async {
        SSEQueueProtocol.queue = [(200, Self.delta("first")
                                   + "data: " + String(repeating: "x", count: 180_000) + "\n\n"
                                   + Self.delta("last") + completedTurn)]
        let service = service()
        var deltas: [String] = []
        var finished = false
        var turn: Task<Void, Error>?
        turn = Task {
            defer { finished = true }
            _ = try await service.streamResponsesTurn(request: request) {
                deltas.append($0)
                turn?.cancel()
            }
        }
        let started = await holdMainActor(limit: 1_200, until: { !deltas.isEmpty })
        XCTAssertTrue(started, "no delta arrived")
        let ended = await holdMainActor(limit: 400, until: { finished })
        XCTAssertTrue(ended, "the turn went on reading after it was cancelled")
        turn?.cancel()
        let result = await turn?.result
        guard case .failure(let error)? = result else { return XCTFail("expected a cancellation") }
        XCTAssertTrue(error is CancellationError, "\(error)")
        XCTAssertEqual(deltas, ["first"], "nothing is delivered after the cancel")
    }

    /// The deadline is fired by hand once the reply has started. The stream never completes, so
    /// only the deadline can end the turn.
    func testTheDeadlineEndsAReplyWhileTheMainActorIsBusy() async {
        SSEQueueProtocol.keepsStreamOpen = true
        SSEQueueProtocol.queue = [(200, Self.delta("first")
                                   + "data: " + String(repeating: "x", count: 180_000))]
        let (due, fire) = AsyncStream<Void>.makeStream()
        let service = service()
        var deltas: [String] = []
        var finished = false
        let turn = Task {
            defer { finished = true }
            _ = try await service.streamResponsesTurn(request: request, onToken: {
                deltas.append($0)
                fire.finish()
            }, deadlineSleep: { _ in
                for await _ in due {}
                try Task.checkCancellation()
            })
        }
        let started = await holdMainActor(limit: 1_200, until: { !deltas.isEmpty })
        XCTAssertTrue(started, "no delta arrived")
        let ended = await holdMainActor(limit: 400, until: { finished })
        XCTAssertTrue(ended, "the turn went on reading past its deadline")
        turn.cancel()
        switch await turn.result {
        case .failure(LLMError.slowResponse(let provider)): XCTAssertEqual(provider, "ChatGPT")
        case let other: XCTFail("expected a slow response, got \(other)")
        }
        XCTAssertEqual(deltas, ["first"])
    }

    // MARK: The deadline, permission and failures

    func testTheDeadlineCoversTheWaitForHeaders() async {
        SSEQueueProtocol.withholdsResponse = true
        do {
            _ = try await service().streamResponsesTurn(request: request, onToken: nil,
                                                        deadlineSleep: { _ in })
            XCTFail("expected the deadline to stop the request")
        } catch LLMError.slowResponse(let provider) {
            XCTAssertEqual(provider, "ChatGPT")
        } catch {
            XCTFail("expected a slow response, got \(error)")
        }
    }

    func testTheDeadlineDoesNotStartWhilePermissionIsBeingAsked() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "ResponsesStreamingTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let consent = CloudProcessingConsent(store: ConsentStore(directory: directory), defaults: defaults,
                                             foreground: { true })
        consent.presenterAvailable = true
        let service = service()
        service.processingConsent = consent
        // No answer comes, so only the deadline can end the turn once it has started.
        SSEQueueProtocol.withholdsResponse = true

        var answered = false
        var startedBeforeTheAnswer: Bool?
        let turn = Task {
            _ = try await service.streamResponsesTurn(request: request, onToken: nil, deadlineSleep: { _ in
                await MainActor.run { startedBeforeTheAnswer = !answered }
            })
        }
        for _ in 0..<200 where consent.pending == nil { await Task.yield() }
        XCTAssertNotNil(consent.pending)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(startedBeforeTheAnswer)
        answered = true
        consent.respond(allow: true)
        guard case .failure(LLMError.slowResponse) = await turn.result else {
            return XCTFail("expected the deadline to end the turn")
        }
        XCTAssertEqual(startedBeforeTheAnswer, false)
    }

    /// Withdrawing permission stops the transfer itself, so the turn ends with the transfer's own
    /// cancellation. The cascade doesn't hop on that.
    func testWithdrawingPermissionMidReplyEndsTheTurn() async throws {
        SSEQueueProtocol.keepsStreamOpen = true
        SSEQueueProtocol.queue = [(200, Self.delta("first"))]
        let service = service()
        let consent = CloudConsentFixture.conversation(origins: ["https://api.test"])
        service.processingConsent = consent
        let approval = try XCTUnwrap(consent.approvals.first)
        var deltas: [String] = []
        do {
            _ = try await service.streamResponsesTurn(request: request) {
                deltas.append($0)
                consent.withdraw(approval)
            }
            XCTFail("a withdrawn reply must stop")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .cancelled, "\(error)")
            XCTAssertEqual(ModelFallbackChain.classify(error), .terminalForTurn)
        }
        XCTAssertEqual(deltas, ["first"])
    }

    func testTextBeforeAFailureIsDeliveredBeforeTheFailure() async {
        SSEQueueProtocol.queue = [(200, Self.delta("half ") + Self.delta("an answer") + """
        event: response.failed
        data: {"type":"response.failed","response":{"error":{"code":"server_error","message":"Try again"}}}


        """)]
        var deltas: [String] = []
        do {
            _ = try await service().streamResponsesTurn(request: request) { deltas.append($0) }
            XCTFail("expected the failure")
        } catch let LLMError.apiError(_, statusCode, message, _) {
            XCTAssertEqual(deltas, ["half ", "an answer"], "a retry clears these, so none may come later")
            XCTAssertEqual(statusCode, 200)
            XCTAssertEqual(message?.contains("Try again"), true)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(deltas, ["half ", "an answer"])
    }

    /// `TurnRecorder` tells background work from a turn by a task-local, and a first token from
    /// background work must not be marked on the wearer's turn.
    func testDeltasAreDeliveredOnTheMainThreadWithTheTurnsTaskLocals() async throws {
        SSEQueueProtocol.queue = [(200, completedTurn)]
        var offTurn: [Bool] = []
        _ = try await TurnRecorder.offTurn {
            try await service().streamResponsesTurn(request: request) { _ in
                XCTAssertTrue(Thread.isMainThread)
                offTurn.append(TurnRecorder.isOffTurnWork)
            }
        }
        XCTAssertEqual(offTurn, [true, true])
    }
}

/// Holds the main actor the way re-indexing does: about 25 ms, then one turn for anyone
/// waiting. It gives up after `limit` turns, so a reader that needs a turn for every byte fails
/// the test rather than hanging it. The limits are far below one turn per byte of the bodies
/// here and far above what an off-main read needs, so a slow machine doesn't decide the result.
@MainActor
private func holdMainActor(limit: Int, until done: () -> Bool) async -> Bool {
    for _ in 0..<limit {
        if done() { return true }
        usleep(25_000)
        await Task.yield()
    }
    return done()
}

// MARK: - SSE stub (queue of canned responses, popped per request)

final class SSEQueueProtocol: URLProtocol {
    nonisolated(unsafe) static var queue: [(status: Int, body: String)] = []
    nonisolated(unsafe) static var keepsStreamOpen = false
    /// No headers, so the request waits for its answer to start.
    nonisolated(unsafe) static var withholdsResponse = false

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SSEQueueProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if Self.withholdsResponse { return }
        let next = Self.queue.isEmpty ? (status: 200, body: "") : Self.queue.removeFirst()
        let response = HTTPURLResponse(
            url: request.url!, statusCode: next.status,
            httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(next.body.utf8))
        if !Self.keepsStreamOpen { client?.urlProtocolDidFinishLoading(self) }
    }

    override func stopLoading() {}
}

/// A tester's photo turn fell to Gemini, which answered 503 after nearly a minute; the turn failed
/// with nothing said. Gemini now gets a deliberate timeout and one retry when the service says it
/// is busy, and a failed photo turn says so whichever way it was started.
@MainActor
final class GeminiTransientRetryAndPhotoFailureTests: XCTestCase {
    private func apiError(_ status: Int) -> LLMError {
        LLMError.apiError(provider: "Gemini", statusCode: status, message: nil)
    }

    // MARK: - Gemini: one retry when busy

    func testOnlyABusyServiceIsRetriedAndOnlyOnce() {
        for status in [503, 429, 500, 502, 504] {
            XCTAssertEqual(LLMService.geminiRetryDelay(after: apiError(status), failures: 1), 1.0, "\(status)")
            XCTAssertNil(LLMService.geminiRetryDelay(after: apiError(status), failures: 2), "\(status) retries once")
        }
        for status in [400, 401, 403, 404, 422] {
            XCTAssertNil(LLMService.geminiRetryDelay(after: apiError(status), failures: 1), "\(status)")
        }
        XCTAssertNil(LLMService.geminiRetryDelay(after: URLError(.timedOut), failures: 1),
                     "a timeout already spent its allowance")
        XCTAssertNil(LLMService.geminiRetryDelay(after: CancellationError(), failures: 1))
        XCTAssertNil(LLMService.geminiRetryDelay(after: LLMError.invalidResponse("Gemini"), failures: 1))
    }

    /// A tester's four 503 turns each waited the retry's whole timeout before the hop to ChatGPT,
    /// which then answered in seconds. With another model in the chain, the hop is the retry.
    func testNoInProviderRetryWhenTheCascadeHasAnotherModel() {
        for status in [503, 429, 500] {
            XCTAssertNil(LLMService.geminiRetryDelay(after: apiError(status), failures: 1, hasAlternative: true),
                         "\(status) hops instead of retrying")
            XCTAssertEqual(LLMService.geminiRetryDelay(after: apiError(status), failures: 1, hasAlternative: false), 1.0,
                           "\(status) alone in the chain still gets its one retry")
        }
    }

    private func rateLimited(wait: String?) -> LLMError {
        let details = wait.map {
            #","details":[{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"\#($0)"}]"#
        } ?? ""
        let body = Data(#"{"error":{"code":429,"status":"RESOURCE_EXHAUSTED"\#(details)}}"#.utf8)
        return LLMError.apiError(provider: "Gemini", statusCode: 429, message: nil,
                                 rejection: ProviderRejection(status: 429, body: body, provider: .gemini))
    }

    func testTheWaitGoogleNamesIsKept() {
        XCTAssertEqual(LLMService.geminiRetryDelay(after: rateLimited(wait: nil), failures: 1), 1.0)
        XCTAssertEqual(LLMService.geminiRetryDelay(after: rateLimited(wait: "0.2s"), failures: 1), 1.0,
                       "never sooner than our own backoff")
        XCTAssertEqual(LLMService.geminiRetryDelay(after: rateLimited(wait: "3s"), failures: 1), 3.0)
        XCTAssertNil(LLMService.geminiRetryDelay(after: rateLimited(wait: "34s"), failures: 1),
                     "a request sent before the wait is over is refused again")
        XCTAssertNil(LLMService.geminiRetryDelay(after: rateLimited(wait: "2s"), failures: 2))
    }

    /// A rate-limited Gemini turn retried, the retry hung for its whole timeout, and the wearer was
    /// told the models were unavailable (support report, build 858).
    func testARetryThatTimesOutIsReportedAsTheRefusalBeforeIt() async {
        let service = LLMService()
        service.processingConsent = CloudConsentFixture.conversation()
        var attempts = 0
        do {
            let _: String = try await service.withGeminiTransientRetry {
                attempts += 1
                if attempts == 1 { throw self.rateLimited(wait: nil) }
                throw URLError(.timedOut)
            }
            XCTFail("expected the turn to fail")
        } catch {
            XCTAssertEqual(attempts, 2)
            guard case LLMError.apiError(_, 429, _, _) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(ModelSwitchNarrator.exhaustionPhrase(lastError: error).contains("rate-limited"))
        }
        // Newer news than a timeout is reported as it is, and so is a timeout with nothing before it.
        XCTAssertEqual((LLMService.geminiErrorAfterRetry(first: apiError(429), latest: URLError(.notConnectedToInternet))
                        as? URLError)?.code, .notConnectedToInternet)
        XCTAssertEqual((LLMService.geminiErrorAfterRetry(first: nil, latest: URLError(.timedOut)) as? URLError)?.code,
                       .timedOut)
    }

    func testTheTurnTimeoutIsShorterThanTheSystemDefault() {
        XCTAssertEqual(LLMService.geminiTurnTimeout, 30)
        XCTAssertLessThan(LLMService.geminiTurnTimeout, URLRequest(url: URL(string: "https://test.invalid")!).timeoutInterval)
    }

    func testABusyAnswerIsAskedAgainOnceThenGivenUp() async throws {
        let service = LLMService()
        service.processingConsent = CloudConsentFixture.conversation()
        var attempts = 0
        let answer: String = try await service.withGeminiTransientRetry {
            attempts += 1
            if attempts == 1 { throw self.apiError(503) }
            return "ok"
        }
        XCTAssertEqual(answer, "ok")
        XCTAssertEqual(attempts, 2)

        attempts = 0
        do {
            let _: String = try await service.withGeminiTransientRetry {
                attempts += 1
                throw self.apiError(503)
            }
            XCTFail("expected the second 503 to surface")
        } catch {
            XCTAssertEqual(attempts, 2)
        }

        attempts = 0
        do {
            let _: String = try await service.withGeminiTransientRetry {
                attempts += 1
                throw self.apiError(400)
            }
            XCTFail("expected the 400 to surface")
        } catch {
            XCTAssertEqual(attempts, 1, "a malformed request is sent once")
        }
    }

    // MARK: - A failed photo turn says so

    func testACancelledPhotoTurnSaysNothing() {
        XCTAssertNil(SpokenErrorPolicy.photoFailureLine(for: CancellationError(), photoCaptured: true,
                                                        narrateModelFailures: true))
        XCTAssertNil(SpokenErrorPolicy.photoFailureLine(for: URLError(.cancelled), photoCaptured: false,
                                                        narrateModelFailures: false))
    }

    func testTheLineSaysWhichHalfFailed() throws {
        let camera = try XCTUnwrap(SpokenErrorPolicy.photoFailureLine(
            for: URLError(.timedOut), photoCaptured: false, narrateModelFailures: true))
        XCTAssertTrue(camera.hasPrefix("Sorry, I couldn't take a photo."), camera)

        let busy = try XCTUnwrap(SpokenErrorPolicy.photoFailureLine(
            for: apiError(503), photoCaptured: true, narrateModelFailures: true))
        XCTAssertTrue(busy.hasPrefix("I took the photo, but couldn't get an answer about it"), busy)
        XCTAssertTrue(busy.contains("unavailable"), busy)

        let tooLarge = try XCTUnwrap(SpokenErrorPolicy.photoFailureLine(
            for: RequestContextBudget.CapacityError(), photoCaptured: true, narrateModelFailures: true))
        XCTAssertTrue(tooLarge.contains("too large"), tooLarge)

        // Narration off: the error's own sentence when it reads as one, never a JSON body.
        let plain = try XCTUnwrap(SpokenErrorPolicy.photoFailureLine(
            for: LLMError.apiError(provider: "Gemini", statusCode: 503, message: #"{"error":{"status":"UNAVAILABLE"}}"#),
            photoCaptured: true, narrateModelFailures: false))
        XCTAssertTrue(plain.hasPrefix("I took the photo, but couldn't get an answer about it."), plain)
        XCTAssertFalse(plain.contains("{"), plain)
    }
}
