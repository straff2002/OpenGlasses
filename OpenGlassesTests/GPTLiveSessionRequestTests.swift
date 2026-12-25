import XCTest
@testable import OpenGlasses

/// Plan OQ — the session POST, against the body OpenAI's reference gives.
final class GPTLiveSessionRequestTests: XCTestCase {

    private func request() -> GPTLiveSessionRequest {
        GPTLiveSessionRequest(apiKey: "test-key", model: "gpt-live-1.2", instructions: "Be brief.")
    }

    private func session(_ request: GPTLiveSessionRequest) throws -> [String: Any] {
        let data = try request.bodyData(sdp: "v=0")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(body["session"] as? [String: Any])
    }

    func testTheSmallestBodyCarriesOnlyWhatIsSet() throws {
        let session = try session(request())
        XCTAssertEqual(Set(session.keys), ["model", "instructions", "store", "delegation"])
        XCTAssertEqual(session["model"] as? String, "gpt-live-1.2")
        XCTAssertEqual(session["instructions"] as? String, "Be brief.")
        XCTAssertEqual(session["store"] as? Bool, false)
        let delegation = try XCTUnwrap(session["delegation"] as? [String: Any])
        XCTAssertEqual(delegation["type"] as? String, "client")
        XCTAssertEqual(delegation.count, 1)
    }

    func testTheOfferTravelsAsWebRTC() throws {
        let transport = try XCTUnwrap(request().body(sdp: "v=0\r\n")["transport"] as? [String: Any])
        XCTAssertEqual(transport["type"] as? String, "webrtc")
        XCTAssertEqual(transport["sdp"] as? String, "v=0\r\n")
    }

    func testEverySettingHasItsPlace() throws {
        var full = request()
        full.voice = "marin"
        full.eagerness = .low
        full.standby = .init(idleTimeoutSeconds: 30)
        full.history = [.init(role: .developer, text: "a"), .init(role: .user, text: "b"),
                        .init(role: .assistant, text: "c")]
        let tool: [String: Any] = ["type": "function", "name": "lookup", "description": "Looks up.",
                                   "parameters": ["type": "object"]]
        full.delegation = .responses(model: "gpt-6-luna", instructions: "Use tools.", tools: [tool])
        let session = try session(full)

        let audio = try XCTUnwrap(session["audio"] as? [String: Any])
        XCTAssertEqual(Set(audio.keys), ["output"], "no audio.format over WebRTC")
        XCTAssertEqual((audio["output"] as? [String: Any])?["voice"] as? String, "marin")
        XCTAssertEqual(session["speech_eagerness"] as? String, "low")
        XCTAssertEqual(session["idle_timeout_s"] as? Int, 30)
        XCTAssertEqual((session["wake_policy"] as? [String: Any])?["type"] as? String, "speech")
        XCTAssertNil(session["safety_identifier"])

        let input = try XCTUnwrap(session["input"] as? [[String: Any]])
        XCTAssertEqual(input.map { $0["role"] as? String }, ["developer", "user", "assistant"])
        let parts = input.compactMap { ($0["content"] as? [[String: Any]])?.first }
        XCTAssertEqual(parts.map { $0["type"] as? String }, ["input_text", "input_text", "output_text"])
        XCTAssertEqual(parts.map { $0["text"] as? String }, ["a", "b", "c"])

        let delegation = try XCTUnwrap(session["delegation"] as? [String: Any])
        XCTAssertEqual(delegation["type"] as? String, "responses")
        let responses = try XCTUnwrap(delegation["responses"] as? [String: Any])
        XCTAssertEqual(responses["model"] as? String, "gpt-6-luna")
        XCTAssertEqual(responses["instructions"] as? String, "Use tools.")
        XCTAssertEqual(responses["tool_choice"] as? String, "auto")
        XCTAssertEqual(responses["parallel_tool_calls"] as? Bool, true)
        XCTAssertEqual((responses["tools"] as? [[String: Any]])?.count, 1)
    }

    func testStandbyIsHeldToOpenAIsRange() {
        XCTAssertEqual(GPTLiveSessionRequest.Standby(idleTimeoutSeconds: 1).idleTimeoutSeconds, 5)
        XCTAssertEqual(GPTLiveSessionRequest.Standby(idleTimeoutSeconds: 600).idleTimeoutSeconds, 60)
    }

    func testTheRequestGoesToOpenAIWithTheKeyInAHeader() throws {
        let post = try request().urlRequest(sdp: "v=0", build: .release)
        XCTAssertEqual(post.url?.absoluteString, "https://api.openai.com/v1/live/sessions")
        XCTAssertNil(post.url?.query)
        XCTAssertEqual(post.httpMethod, "POST")
        XCTAssertEqual(post.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(post.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = String(decoding: try XCTUnwrap(post.httpBody), as: UTF8.self)
        XCTAssertFalse(body.contains("test-key"))
    }

    func testAnIncompleteRequestIsRefused() {
        for (key, model) in [("", "gpt-live-1.2"), ("  ", "gpt-live-1.2"), ("a\nb", "gpt-live-1.2"), ("k", " ")] {
            XCTAssertThrowsError(try GPTLiveSessionRequest.validatedRequest(apiKey: key, model: model))
        }
    }

    /// The key goes to OpenAI's own address or nowhere.
    func testAnyOtherAddressIsRefused() {
        for endpoint in ["http://api.openai.com/v1/live/sessions", "https://api.example.com/v1/live/sessions",
                         "https://api.openai.com/v1/live/sessions?model=x", "wss://api.openai.com/v1/realtime", ""] {
            XCTAssertThrowsError(try GPTLiveSessionRequest.validatedRequest(endpoint: endpoint, apiKey: "k",
                                                                            model: "gpt-live-1.2"), endpoint)
        }
    }

    func testToolDeclarationsBecomeResponsesFunctions() {
        let parameters: [String: Any] = ["type": "object", "properties": ["city": ["type": "string"]]]
        let tools = GPTLiveSessionRequest.responsesTools(from: [
            ["type": "function", "name": "weather", "description": "Weather.", "parameters": parameters],
            ["name": "bare"],
            ["type": "web_search"],
            ["type": "function", "description": "No name."],
        ])
        XCTAssertEqual(tools.map { $0["name"] as? String }, ["weather", "bare"])
        XCTAssertEqual(tools.map { $0["type"] as? String }, ["function", "function"])
        XCTAssertEqual(tools[0] as NSDictionary, ["type": "function", "name": "weather", "description": "Weather.",
                                                  "parameters": parameters] as NSDictionary)
        XCTAssertEqual((tools[1]["parameters"] as? [String: Any])?["type"] as? String, "object")
    }
}

/// Plan OQ — the answer to the POST, and each refusal in words.
final class GPTLiveSessionResponseTests: XCTestCase {

    private func parse(_ status: Int, _ body: String) -> Result<GPTLiveSessionResponse, GPTLiveStartFailure> {
        GPTLiveSessionResponse.parse(status: status, data: Data(body.utf8))
    }

    func testACreatedSessionIsRead() {
        let body = #"{"session":{"id":"live_123"},"transport":{"type":"webrtc","sdp":"v=0"}}"#
        XCTAssertEqual(parse(201, body), .success(.init(sessionID: "live_123", answerSDP: "v=0")))
    }

    func testACreatedSessionWithoutItsPartsIsMalformed() {
        for body in [#"{"session":{"id":"live_123"}}"#, #"{"transport":{"sdp":"v=0"}}"#, "", "not json"] {
            XCTAssertEqual(parse(201, body), .failure(.malformed), body)
        }
    }

    func testEachRefusalHasItsReason() {
        XCTAssertEqual(parse(401, ""), .failure(.keyRejected))
        XCTAssertEqual(parse(403, ""), .failure(.noAccess))
        XCTAssertEqual(parse(404, ""), .failure(.noAccess))
        XCTAssertEqual(parse(429, ""), .failure(.rateLimited))
        XCTAssertEqual(parse(500, ""), .failure(.serviceTrouble))
        XCTAssertEqual(parse(503, ""), .failure(.serviceTrouble))
        for code in ["invalid_model", "model_not_found"] {
            XCTAssertEqual(parse(400, #"{"error":{"code":"\#(code)"}}"#), .failure(.noAccess), code)
        }
        XCTAssertEqual(parse(400, #"{"error":{"code":"unknown_parameter","message":"secret"}}"#),
                       .failure(.refused(code: "unknown_parameter")))
        XCTAssertEqual(parse(400, "<html>"), .failure(.refused(code: nil)))
    }

    func testTheReasonIsPlainAndCarriesNothingFromTheReply() {
        XCTAssertEqual(GPTLiveStartFailure.keyRejected.spokenReason, "OpenAI didn't accept this API key.")
        XCTAssertEqual(GPTLiveStartFailure.noAccess.spokenReason, "This OpenAI key can't use GPT-Live.")
        XCTAssertEqual(GPTLiveStartFailure.rateLimited.spokenReason,
                       "OpenAI is limiting this key right now. Try again in a minute.")
        XCTAssertEqual(GPTLiveStartFailure.serviceTrouble.spokenReason, "OpenAI's service had a problem. Try again.")
        XCTAssertEqual(GPTLiveStartFailure.unreachable.spokenReason,
                       "Couldn't reach OpenAI. Check the connection.")
        let refused = GPTLiveStartFailure.refused(code: "secret_code")
        XCTAssertEqual(refused.spokenReason, "OpenAI refused the session setup.")
        XCTAssertEqual(refused.localizedDescription, refused.spokenReason)
        XCTAssertFalse(refused.logName.contains("secret"))
    }
}
