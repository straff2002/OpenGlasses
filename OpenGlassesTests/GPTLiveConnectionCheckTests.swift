import XCTest
@testable import OpenGlasses

/// Plan OQ — what the Developer panel's connection check says, over the fakes.
@MainActor
final class GPTLiveConnectionCheckTests: XCTestCase {

    private func makeCheck(_ transport: FakeGPTLiveTransport, _ http: FakeGPTLiveHTTP, _ timers: FakeGPTLiveSchedule,
                           busy: Bool = false, key: String? = "test-key",
                           gate: @escaping GPTLiveSessionService.Gate = { _ in nil },
                           clock: @escaping () -> TimeInterval = { 0 }) -> GPTLiveConnectionCheck {
        GPTLiveConnectionCheck(isBusy: { busy }, apiKey: { key }, makeService: {
            GPTLiveSessionService(transport: transport, http: { try await http.send($0) }, gate: gate,
                                  schedule: { timers.schedule($0, $1) })
        }, clock: clock)
    }

    func testAGoodRunSaysWhatCameBack() async throws {
        let transport = FakeGPTLiveTransport()
        let http = FakeGPTLiveHTTP()
        var ticks: TimeInterval = 0
        let check = makeCheck(transport, http, FakeGPTLiveSchedule(), clock: {
            ticks += 0.25
            return ticks
        })
        let run = Task { await check.run() }
        await waitForGPTLive({ transport.appliedAnswer != nil }, "the answer")
        XCTAssertTrue(check.isRunning)
        XCTAssertNil(check.result)
        transport.startSession()
        await run.value

        let result = try XCTUnwrap(check.result)
        XCTAssertFalse(check.isRunning)
        XCTAssertNil(result.problem)
        XCTAssertEqual(result.videoAccepted, true)
        XCTAssertTrue(result.sessionStarted)
        XCTAssertEqual(result.eagerness, "medium")
        XCTAssertEqual(result.closeReason, "close_requested")
        XCTAssertEqual(result.finalSeconds, 3)
        XCTAssertTrue(result.usageConfirmed)
        XCTAssertEqual(result.milliseconds, [.offer: 250, .answer: 250, .started: 250, .closed: 250])
        XCTAssertEqual(transport.sentTypes, ["session.close"])
        XCTAssertEqual(transport.offeredVideo, true)
        XCTAssertFalse(transport.microphoneWasTouched)
        XCTAssertFalse(transport.cameraWasTouched)
        XCTAssertEqual(result.rows.map(\.text), [
            "Result: Connected and closed", "Camera video: Accepted", "Session started: Yes",
            "Reply eagerness: medium", "Close reason: close_requested", "Final usage: 3 s",
            "Time to prepare: 250 ms", "Time to OpenAI's answer: 250 ms", "Time to session start: 250 ms",
            "Time to close: 250 ms",
        ])
    }

    func testTheSessionItOpensIsTheSmallestOne() throws {
        let body = GPTLiveConnectionCheck.request(apiKey: "test-key").body(sdp: "v=0")
        let session = try XCTUnwrap(body["session"] as? [String: Any])
        XCTAssertEqual(session["model"] as? String, "gpt-live-1.2")
        XCTAssertEqual((session["delegation"] as? [String: Any])?["type"] as? String, "client")
        XCTAssertNil(session["input"])
        XCTAssertNil(session["audio"])
    }

    func testARefusalIsSaidAndNothingSecretIsShown() async throws {
        let http = FakeGPTLiveHTTP()
        http.status = 401
        http.body = #"{"error":{"code":"invalid_api_key","message":"Incorrect key test-key"}}"#
        let check = makeCheck(FakeGPTLiveTransport(), http, FakeGPTLiveSchedule())
        await check.run()
        let result = try XCTUnwrap(check.result)
        XCTAssertEqual(result.problem, "OpenAI didn't accept this API key.")
        XCTAssertFalse(result.sessionStarted)
        XCTAssertNil(result.videoAccepted)
        let shown = result.rows.map(\.text).joined(separator: "\n")
        for secret in ["test-key", "live_1", "v=0", "invalid_api_key"] { XCTAssertFalse(shown.contains(secret), secret) }
        XCTAssertTrue(shown.contains("Session started: No"))
    }

    func testACloseWithoutALastWordIsNotConfirmed() async throws {
        let transport = FakeGPTLiveTransport()
        transport.answersClose = false
        let timers = FakeGPTLiveSchedule()
        let check = makeCheck(transport, FakeGPTLiveHTTP(answer: GPTLiveSDPFixture.answerWithoutVideo), timers)
        let run = Task { await check.run() }
        await waitForGPTLive({ transport.appliedAnswer != nil }, "the answer")
        transport.startSession()
        timers.fire(15)
        await run.value
        let result = try XCTUnwrap(check.result)
        XCTAssertNil(result.problem)
        XCTAssertFalse(result.usageConfirmed)
        XCTAssertTrue(result.rows.map(\.text).contains("Final usage: Not confirmed"))
        XCTAssertTrue(result.rows.map(\.text).contains("Camera video: Not accepted"))
    }

    func testItOpensNothingWhenItCannotOrShouldNot() async throws {
        let cases: [(busy: Bool, key: String?, message: String)] = [
            (true, "test-key", "End the live session or expert call first."),
            (false, nil, "Add an OpenAI API key model first."),
        ]
        for entry in cases {
            let transport = FakeGPTLiveTransport()
            let check = makeCheck(transport, FakeGPTLiveHTTP(), FakeGPTLiveSchedule(), busy: entry.busy, key: entry.key)
            await check.run()
            XCTAssertEqual(check.result?.problem, entry.message)
            XCTAssertEqual(check.result?.rows.count, 1)
            XCTAssertNil(transport.offeredVideo)
        }
    }

    func testAGatesReasonIsShownInItsOwnWords() async {
        let refusals: [(Error, String)] = [
            (GPTLiveGateRefusal(message: "Not today."), "Not today."),
            (CloudProcessingRefusal.declined, CloudProcessingRefusal.declined.localizedDescription),
            (MedicalEgressRefusal(route: .openAILiveSession), MedicalEgressRefusal.userMessage),
        ]
        for (refusal, message) in refusals {
            let check = makeCheck(FakeGPTLiveTransport(), FakeGPTLiveHTTP(), FakeGPTLiveSchedule(),
                                  gate: { _ in throw refusal })
            await check.run()
            XCTAssertEqual(check.result?.problem, message)
        }
    }

    func testEveryEndHasItsWords() {
        let say = GPTLiveConnectionCheck.problem(for:started:)
        XCTAssertNil(say(.ended, true))
        XCTAssertEqual(say(.ended, false), "The session ended before it started.")
        XCTAssertEqual(say(.startFailed(.rateLimited), false), GPTLiveStartFailure.rateLimited.spokenReason)
        XCTAssertEqual(say(.lost, true), "The connection to OpenAI was lost.")
        XCTAssertEqual(say(.expired, true), "OpenAI ended the session because its time ran out.")
        XCTAssertEqual(say(.content, true), "OpenAI ended the session over its content rules.")
        XCTAssertEqual(say(.offerFailed, false), "The phone couldn't prepare the connection.")
        XCTAssertEqual(say(.timedOut(.sessionStarted), false), "The session didn't start in time.")
    }
}
