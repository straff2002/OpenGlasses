import XCTest
@testable import OpenGlasses

/// Plan PJ: starting the wearer's own Claude scheduled task by its Fire URL. The call only starts a
/// run, so most of these hold the app to never saying more than that.
@MainActor
final class ClaudeTaskHarnessTests: XCTestCase {
    private let address = "https://api.anthropic.com/v1/claude_code/routines/trig_01ABC/fire"
    private let accepted = #"{"type":"routine_fire","claude_code_session_id":"session_01X","claude_code_session_url":"https://claude.ai/code/session_01X"}"#
    private var savedMode = false

    override func setUp() async throws {
        savedMode = Config.agentModeEnabled
        Config.setAgentModeEnabled(true)
        MockURLProtocol.reset()
    }

    override func tearDown() async throws {
        Config.setAgentModeEnabled(savedMode)
        MockURLProtocol.reset()
    }

    private func harness() -> ClaudeTaskHarness {
        ClaudeTaskHarness(trigger: ClaudeTaskTrigger(address: address, token: "fire-token"),
                          session: MockURLProtocol.session(), processingConsent: CloudConsentFixture.conversation())
    }

    private func startError() async -> AgentHarnessError? {
        do { _ = try await harness().start(prompt: "p", project: nil); return nil }
        catch { return error as? AgentHarnessError }
    }

    // MARK: - Where the token may go

    func testOnlyAnthropicsFireAddressIsTaken() {
        XCTAssertNotNil(ClaudeTaskTrigger.fireURL("  \(address)\n"))
        for wrong in ["", "trig_01ABC",
                      "http://api.anthropic.com/v1/claude_code/routines/trig_1/fire",
                      "https://api.anthropic.com.evil.test/v1/claude_code/routines/trig_1/fire",
                      "https://evil.test/v1/claude_code/routines/trig_1/fire",
                      "https://user@api.anthropic.com/v1/claude_code/routines/trig_1/fire",
                      "https://api.anthropic.com:8443/v1/claude_code/routines/trig_1/fire",
                      "https://api.anthropic.com/v1/claude_code/routines/trig_1/fire?x=1",
                      "https://api.anthropic.com/v1/claude_code/routines/a%2Fb/fire",
                      "https://api.anthropic.com/v1/claude_code/routines/trig_1",
                      "https://api.anthropic.com/v1/code/sessions"] {
            XCTAssertNil(ClaudeTaskTrigger.fireURL(wrong), wrong)
        }
    }

    func testNeitherHalfIsEnoughAlone() {
        XCTAssertNil(ClaudeTaskTrigger(address: "", token: "saved-for-the-old-option"))
        XCTAssertNil(ClaudeTaskTrigger(address: address, token: " "))
        XCTAssertNil(ClaudeTaskTrigger(address: address, token: "a\r\nX-Other: b"))
        XCTAssertFalse(ClaudeTaskHarness(trigger: nil).isConfigured)
        XCTAssertTrue(harness().isConfigured)
    }

    func testARedirectIsNotFollowed() async {
        MockURLProtocol.script = [.redirect(to: URL(string: "https://api.anthropic.com/elsewhere")!), .json(accepted)]
        let error = await startError()
        XCTAssertNotNil(error)
        XCTAssertEqual(MockURLProtocol.requests.count, 1)
    }

    func testOnlyClaudesOwnSiteIsLinked() {
        XCTAssertNotNil(ClaudeTaskTrigger.link("https://claude.ai/code/session_1"))
        for wrong in [nil, "", "http://claude.ai/code/x", "https://claude.ai.evil.test/x", "javascript:alert(1)",
                      "https://claude.ai@evil.test/x"] {
            XCTAssertNil(ClaudeTaskTrigger.link(wrong), wrong ?? "nil")
        }
    }

    // MARK: - The start

    func testAStartSendsTheWordsAndIsHandedOver() async throws {
        MockURLProtocol.script = [.json(accepted)]
        let run = try await harness().start(prompt: "draft the replies", project: "inbox")
        XCTAssertEqual(run.id, "session_01X")
        XCTAssertEqual(run.status, .handedOver)
        XCTAssertEqual(run.link?.host, "claude.ai")

        let request = try XCTUnwrap(MockURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, address)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fire-token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(MockURLProtocol.lastBody)) as? [String: String]
        XCTAssertEqual(body, ["text": "draft the replies\n\nProject: inbox"])
    }

    func testARefusalIsSaidInPlainWordsWithoutTheAnswersText() async {
        for (code, words) in [(400, "paused"), (401, "token"), (403, "account"), (404, "no longer exists"), (503, "shortly")] {
            MockURLProtocol.reset()
            MockURLProtocol.script = [.http(code, "secret-detail")]
            let line = await startError()?.errorDescription ?? ""
            XCTAssertTrue(line.contains(words), "\(code): \(line)")
            XCTAssertFalse(line.contains("secret-detail"))
        }
        XCTAssertTrue(ClaudeTaskTrigger.refusal(status: 429, retryAfter: "61").contains("2 minutes"))
        XCTAssertTrue(ClaudeTaskTrigger.refusal(status: 429, retryAfter: "60").contains("1 minute."))
        XCTAssertTrue(ClaudeTaskTrigger.refusal(status: 429, retryAfter: nil).contains("later"))
    }

    func testALostAnswerIsUncertainAndNeverSentAgain() async {
        MockURLProtocol.script = [.timeout, .json(accepted)]
        let lost = await startError()
        XCTAssertEqual(lost, .startUncertain)
        XCTAssertEqual(MockURLProtocol.requests.count, 1)

        MockURLProtocol.reset()
        MockURLProtocol.script = [.networkFailure]
        let offline = await startError()
        XCTAssertEqual(offline, .transport("Claude couldn't be reached."), "it certainly wasn't sent")

        MockURLProtocol.reset()
        MockURLProtocol.script = [.json("{}")]
        let unnamed = await startError()
        XCTAssertEqual(unnamed, .startUncertain, "accepted, but it named no run")
    }

    func testTooMuchTextIsNotSent() async {
        do {
            _ = try await harness().start(prompt: String(repeating: "a", count: 65_537), project: nil)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(MockURLProtocol.requests.count, 0)
        }
    }

    // MARK: - What the session says afterwards

    private func handedOver() async -> (session: AgentSessionService, spoken: Spoken) {
        let session = AgentSessionService(), spoken = Spoken()
        session.configure(harness: harness()) { spoken.lines.append($0) }
        MockURLProtocol.script = [.json(accepted)]
        guard case .started = await session.startOrSteer(prompt: "p", project: nil) else {
            XCTFail("did not start"); return (session, spoken)
        }
        return (session, spoken)
    }

    private final class Spoken { var lines: [String] = [] }

    func testItNeverClaimsToKnowHowTheRunWent() async {
        let (session, spoken) = await handedOver()
        let status = session.currentStatusLine()
        XCTAssertTrue(status.contains("I can't see how it went"), status)
        XCTAssertFalse(status.contains("working"), status)
        let replay = await session.replayLastResult()
        XCTAssertEqual(replay, status)
        XCTAssertEqual(session.connectionState, .idle)
        XCTAssertEqual(spoken.lines, [], "the tool's own reply is the only line")
    }

    func testItCannotBeCalledCancelled() async {
        let (session, spoken) = await handedOver()
        let cancelled = await session.cancel()
        XCTAssertFalse(cancelled)
        XCTAssertEqual(session.activeRun?.status, .handedOver)
        XCTAssertEqual(spoken.lines, [])
        XCTAssertEqual(MockURLProtocol.requests.count, 1)
    }

    func testOnlyAHandedOverTaskBacksSayingClaudeWasAsked() {
        func refused(_ line: String) -> Bool {
            CloudActionClaim.isRefusal(.init(name: "code_agent", ran: true, resultText: line))
        }
        XCTAssertTrue(refused(AgentSummarizer.handedOverCancelLine))
        XCTAssertTrue(refused(AgentControlTool.noAgentLine(chosen: .claudeRemote, computerPaired: false)))
        XCTAssertTrue(refused(AgentControlTool.noAgentLine(chosen: .openclaw, computerPaired: true)))
        XCTAssertFalse(refused(AgentSummarizer.handedOverLine))
    }

    func testAnotherTaskStartsWithoutAskingToReplaceTheFirst() async {
        let (session, _) = await handedOver()
        session.requestUserConsent = { _ in XCTFail("nothing of ours is running"); return .declined }
        guard case .started = await session.startOrSteer(prompt: "another", project: nil) else {
            return XCTFail("did not start")
        }
        XCTAssertEqual(MockURLProtocol.requests.count, 2)
    }

    func testNoPictureIsClaimed() async throws {
        let session = AgentSessionService()
        session.configure(harness: harness()) { _ in }
        session.resolveAttachment = { _ in
            AgentTaskAttachment(jpeg: Data([1]), source: .live, pixelSize: CGSize(width: 1, height: 1))
        }
        MockURLProtocol.script = [.json(accepted)]
        _ = await session.dispatch(prompt: "file this", project: nil)
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(MockURLProtocol.lastBody)) as? [String: String]
        XCTAssertEqual(body, ["text": "file this"])
    }

    func testTheSavedPromptOptsInAndAsksForTheResult() {
        XCTAssertTrue(ClaudeTaskTrigger.savedPrompt.contains("routine-fire-payload"),
                      "Claude ignores the text of a start unless the saved prompt points at it")
        XCTAssertTrue(ClaudeTaskTrigger.savedPrompt.contains(AgentTool.tellWearer.wireName))
    }
}
