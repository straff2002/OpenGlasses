import Combine
import UIKit
import XCTest
@testable import OpenGlasses

/// A peer connection that never touches WebRTC.
@MainActor
final class FakeGPTLiveTransport: GPTLiveMediaTransport {
    var onChannelOpen: (() -> Void)?
    var onMessage: (([String: Any]) -> Void)?
    var onDisconnected: (() -> Void)?

    var offer: String? = GPTLiveSDPFixture.offer
    /// Answers `session.close` as OpenAI does.
    var answersClose = true
    private(set) var offeredVideo: Bool?
    private(set) var appliedAnswer: String?
    private(set) var sent: [[String: Any]] = []
    private(set) var closeCount = 0
    private(set) var microphoneWasTouched = false
    private(set) var cameraWasTouched = false

    var sentTypes: [String] { sent.compactMap { $0["type"] as? String } }

    func makeOffer(includeVideo: Bool) async throws -> String {
        offeredVideo = includeVideo
        guard let offer else { throw GPTLiveTransportError.cannotCreateConnection }
        return offer
    }
    func applyAnswer(_ sdp: String) async throws { appliedAnswer = sdp }
    func send(_ json: [String: Any]) {
        sent.append(json)
        if answersClose, json["type"] as? String == "session.close" {
            receive(#"{"type":"session.closed","reason":"close_requested","usage":{"seconds":3}}"#)
        }
    }
    private(set) var isAudioRunning = false
    private(set) var isMicrophoneEnabled = true
    private(set) var isOutputSilenced = false
    private(set) var isCameraAttached = false
    private(set) var frames: [UIImage] = []

    func startAudio() {
        microphoneWasTouched = true
        isAudioRunning = true
    }
    func stopAudio() { isAudioRunning = false }
    func setMicrophoneEnabled(_ enabled: Bool) {
        microphoneWasTouched = true
        isMicrophoneEnabled = enabled
    }
    func setOutputSilenced(_ silenced: Bool) { isOutputSilenced = silenced }
    func attachCamera() {
        cameraWasTouched = true
        isCameraAttached = true
    }
    func detachCamera() {
        cameraWasTouched = true
        isCameraAttached = false
    }
    func pushVideoFrame(_ image: UIImage) {
        cameraWasTouched = true
        frames.append(image)
    }
    func close() { closeCount += 1 }

    func receive(_ text: String) {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            return XCTFail("Not JSON: \(text)")
        }
        onMessage?(json)
    }

    func startSession() {
        onChannelOpen?()
        receive(#"{"type":"session.started","session":{"id":"live_1","speech_eagerness":"medium"}}"#)
    }
}

/// Holds the timers a service sets, and runs one only when a test says.
@MainActor
final class FakeGPTLiveSchedule {
    private var works: [(id: Int, seconds: TimeInterval, work: @MainActor () -> Void)] = []
    private var next = 0

    var waiting: [TimeInterval] { works.map(\.seconds) }

    func schedule(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> () -> Void {
        next += 1
        let id = next
        works.append((id: id, seconds: seconds, work: work))
        return { [weak self] in MainActor.assumeIsolated { self?.works.removeAll { $0.id == id } } }
    }

    func fire(_ seconds: TimeInterval) {
        guard let index = works.firstIndex(where: { $0.seconds == seconds }) else {
            return XCTFail("No timer of \(seconds) s, only \(waiting)")
        }
        works.remove(at: index).work()
    }
}

/// The answers to the session POST.
@MainActor
final class FakeGPTLiveHTTP {
    var status = 201
    var body: String
    var error: Error?
    private(set) var requests: [URLRequest] = []

    init(answer: String = GPTLiveSDPFixture.answer) {
        let reply: [String: Any] = ["session": ["id": "live_1"], "transport": ["type": "webrtc", "sdp": answer]]
        let data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
        body = String(decoding: data, as: UTF8.self)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        if let error { throw error }
        let url = try XCTUnwrap(request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                                     headerFields: nil))
        return (Data(body.utf8), response)
    }
}

/// Lets the main actor's queued work run until `condition` holds.
@MainActor
func waitForGPTLive(_ condition: () -> Bool, _ what: String = "", file: StaticString = #filePath,
                    line: UInt = #line) async {
    for _ in 0..<2000 {
        if condition() { return }
        await Task.yield()
    }
    XCTFail("Never happened: \(what)", file: file, line: line)
}

/// Plan OQ — a whole session over a fake peer connection and a fake POST.
@MainActor
final class GPTLiveSessionServiceTests: XCTestCase {

    /// A service with its fakes, and what it reported.
    @MainActor
    private final class Rig {
        let transport: FakeGPTLiveTransport
        let timers: FakeGPTLiveSchedule
        let http: FakeGPTLiveHTTP
        let service: GPTLiveSessionService
        var reports: [GPTLiveSessionMachine.Report] = []
        var ends: [GPTLiveSessionMachine.EndReason] = []
        var turns: [GPTLiveTurn] = []
        var calls: [GPTLiveFunctionCall] = []
        var usage: [GPTLiveUsage] = []

        init(answer: String = GPTLiveSDPFixture.answer, lease: CloudProcessingLease? = nil) {
            let transport = FakeGPTLiveTransport()
            let timers = FakeGPTLiveSchedule()
            let http = FakeGPTLiveHTTP(answer: answer)
            self.transport = transport
            self.timers = timers
            self.http = http
            service = GPTLiveSessionService(transport: transport, http: { try await http.send($0) },
                                            gate: { _ in lease },
                                            schedule: { timers.schedule($0, $1) })
            service.onSessionReport = { [weak self] in self?.reports.append($0) }
            service.onEnd = { [weak self] in self?.ends.append($0) }
            service.onTurn = { [weak self] in self?.turns.append($0) }
            service.onToolCall = { [weak self] in self?.calls.append($0) }
            service.onUsage = { [weak self] in self?.usage.append($0) }
        }

        static var request: GPTLiveSessionRequest {
            GPTLiveSessionRequest(apiKey: "test-key", model: "gpt-live-1.2", instructions: "Be brief.")
        }

        func connect() async throws {
            try await service.start(Self.request, offersVideo: true)
            await waitForGPTLive({ self.transport.appliedAnswer != nil }, "the answer")
        }

        func begin() async throws {
            try await connect()
            transport.startSession()
            XCTAssertEqual(service.phase, .ready(standby: false))
        }
    }

    func testACleanStartAndStop() async throws {
        let rig = Rig()
        try await rig.connect()
        XCTAssertEqual(rig.http.requests.count, 1)
        XCTAssertEqual(rig.transport.offeredVideo, true)
        XCTAssertEqual(rig.transport.appliedAnswer, GPTLiveSDPFixture.answer)
        XCTAssertEqual(rig.service.phase, .connecting)
        XCTAssertEqual(rig.timers.waiting, [20])

        rig.transport.startSession()
        XCTAssertEqual(rig.reports, [.ready])
        XCTAssertEqual(rig.service.videoAccepted, true)
        XCTAssertEqual(rig.timers.waiting, [])

        rig.service.stop()
        XCTAssertEqual(rig.transport.sentTypes, ["session.close"])
        XCTAssertEqual(rig.ends, [.ended])
        XCTAssertTrue(rig.service.finalUsageConfirmed)
        XCTAssertEqual(rig.transport.closeCount, 1)
        XCTAssertEqual(rig.timers.waiting, [])
        XCTAssertFalse(rig.transport.microphoneWasTouched)
        XCTAssertFalse(rig.transport.cameraWasTouched)
    }

    func testAnAccountWithoutAccessIsToldSo() async throws {
        let rig = Rig()
        rig.http.status = 403
        rig.http.body = #"{"error":{"code":"forbidden"}}"#
        try await rig.service.start(Rig.request, offersVideo: true)
        await waitForGPTLive({ !rig.ends.isEmpty }, "the refusal")
        XCTAssertEqual(rig.ends, [.startFailed(.noAccess)])
        XCTAssertEqual(rig.transport.closeCount, 1)
        XCTAssertEqual(rig.timers.waiting, [])
    }

    func testNoNetworkIsUnreachable() async throws {
        let rig = Rig()
        rig.http.error = URLError(.notConnectedToInternet)
        try await rig.service.start(Rig.request, offersVideo: true)
        await waitForGPTLive({ !rig.ends.isEmpty }, "the failure")
        XCTAssertEqual(rig.ends, [.startFailed(.unreachable)])
    }

    func testAPeerConnectionThatCannotOfferEndsBeforeThePost() async throws {
        let rig = Rig()
        rig.transport.offer = nil
        try await rig.service.start(Rig.request, offersVideo: true)
        await waitForGPTLive({ !rig.ends.isEmpty }, "the failure")
        XCTAssertEqual(rig.ends, [.offerFailed])
        XCTAssertTrue(rig.http.requests.isEmpty)
    }

    func testAnAnswerWithoutVideoCarriesOnForVoice() async throws {
        let rig = Rig(answer: GPTLiveSDPFixture.answerWithoutVideo)
        try await rig.begin()
        XCTAssertEqual(rig.reports, [.videoUnavailable, .ready])
        XCTAssertEqual(rig.service.videoAccepted, false)
        XCTAssertEqual(rig.ends, [])
    }

    func testAFunctionCallIsAnsweredAndContinued() async throws {
        let rig = Rig()
        try await rig.begin()
        rig.transport.receive(#"{"type":"response.event","delegation_id":"d","event":{"type":"response.created","response":{"id":"r1"}}}"#)
        rig.transport.receive(#"{"type":"response.event","delegation_id":"d","event":{"type":"response.output_item.done","item":{"type":"function_call","call_id":"c1","name":"weather","arguments":"{}"}}}"#)
        XCTAssertEqual(rig.calls.map(\.name), ["weather"])
        rig.transport.receive(#"{"type":"response.event","delegation_id":"d","event":{"type":"response.completed","response":{"id":"r1"}}}"#)
        XCTAssertEqual(rig.transport.sentTypes, [])
        rig.service.toolFinished(callID: "c1", output: "Sunny")
        XCTAssertEqual(rig.transport.sentTypes, ["response.item.create", "response.create"])
        XCTAssertEqual((rig.transport.sent[0]["item"] as? [String: Any])?["output"] as? String, "Sunny")

        rig.service.stop()
        rig.service.toolFinished(callID: "c1", output: "late")
        XCTAssertEqual(rig.transport.sentTypes.last, "session.close")
    }

    func testTurnsEndAtAGapOrWhenItGoesQuiet() async throws {
        let rig = Rig()
        try await rig.begin()
        rig.transport.receive(#"{"type":"session.input_transcript.delta","delta":"What is","start_ms":0,"end_ms":400}"#)
        rig.transport.receive(#"{"type":"session.input_transcript.delta","delta":" that?","start_ms":400,"end_ms":800}"#)
        XCTAssertEqual(rig.turns, [])
        rig.transport.receive(#"{"type":"session.output_transcript.delta","delta":"A door.","start_ms":3000,"end_ms":3500}"#)
        let question = GPTLiveTurn.wearer(text: "What is that?", startMs: 0, endMs: 800)
        XCTAssertEqual(rig.turns, [question])
        rig.timers.fire(1.5)
        XCTAssertEqual(rig.turns, [question, .model(text: "A door.", startMs: 3000, endMs: 3500)])
    }

    func testUsageIsPassedOn() async throws {
        let rig = Rig()
        try await rig.begin()
        rig.transport.receive(#"{"type":"session.usage.updated","usage":{"seconds":10}}"#)
        XCTAssertEqual(rig.usage, [GPTLiveUsage(seconds: 10)])
    }

    func testALostConnectionEndsAsLostAndKeepsTheOpenTurn() async throws {
        let rig = Rig()
        try await rig.begin()
        rig.transport.receive(#"{"type":"session.output_transcript.delta","delta":"It is","start_ms":0,"end_ms":100}"#)
        rig.transport.onDisconnected?()
        XCTAssertEqual(rig.ends, [.lost])
        XCTAssertEqual(rig.reports, [.ready, .lost])
        XCTAssertEqual(rig.turns.map(\.text), ["It is"])
        XCTAssertFalse(rig.service.finalUsageConfirmed)
        XCTAssertEqual(rig.timers.waiting, [])
    }

    func testACloseThatIsNeverAnsweredTimesOut() async throws {
        let rig = Rig()
        rig.transport.answersClose = false
        try await rig.begin()
        rig.service.stop()
        XCTAssertEqual(rig.service.phase, .closing)
        XCTAssertEqual(rig.ends, [])
        rig.timers.fire(15)
        XCTAssertEqual(rig.ends, [.ended])
        XCTAssertFalse(rig.service.finalUsageConfirmed)
        XCTAssertEqual(rig.transport.closeCount, 1)
    }

    func testASessionThatNeverStartsTimesOut() async throws {
        let rig = Rig()
        try await rig.connect()
        rig.timers.fire(20)
        XCTAssertEqual(rig.ends, [.timedOut(.sessionStarted)])
    }

    // MARK: - Gates

    func testARefusedGateSendsNothing() async throws {
        let transport = FakeGPTLiveTransport()
        let http = FakeGPTLiveHTTP()
        let service = GPTLiveSessionService(transport: transport, http: { try await http.send($0) },
                                            gate: { _ in throw CloudProcessingRefusal.declined })
        do {
            try await service.start(Rig.request, offersVideo: true)
            XCTFail("The gate refused, so the start must throw")
        } catch {
            XCTAssertTrue(error is CloudProcessingRefusal)
        }
        XCTAssertNil(transport.offeredVideo)
        XCTAssertTrue(http.requests.isEmpty)
    }

    /// The app's own gates: Local Only, the allowance, and the sharing permission.
    func testTheAppsGatesRefuseBeforeAnythingIsSent() async throws {
        let mode = MedicalEgressGuard.currentMode
        let allowance = LiveAllowanceGate.refusal
        CloudConsentFixture.approveShared([])
        defer {
            MedicalEgressGuard.currentMode = mode
            LiveAllowanceGate.refusal = allowance
            CloudConsentFixture.restoreShared()
        }

        MedicalEgressGuard.currentMode = { .localOnly }
        LiveAllowanceGate.refusal = nil
        let medical = await refusal()
        XCTAssertTrue(medical is MedicalEgressRefusal, "\(String(describing: medical))")

        MedicalEgressGuard.currentMode = { .off }
        LiveAllowanceGate.refusal = { "Not today." }
        let spent = await refusal()
        XCTAssertEqual(spent as? GPTLiveGateRefusal, GPTLiveGateRefusal(message: "Not today."))

        LiveAllowanceGate.refusal = nil
        let sharing = await refusal()
        XCTAssertTrue(sharing is CloudProcessingRefusal, "\(String(describing: sharing))")
    }

    private func refusal() async -> Error? {
        let transport = FakeGPTLiveTransport()
        let http = FakeGPTLiveHTTP()
        let service = GPTLiveSessionService(transport: transport, http: { try await http.send($0) })
        var refused: Error?
        do { try await service.start(Rig.request, offersVideo: false) } catch { refused = error }
        XCTAssertNil(transport.offeredVideo)
        XCTAssertTrue(http.requests.isEmpty)
        return refused
    }

    func testWithdrawingPermissionEndsTheSession() async throws {
        let terms = CloudProcessingTerms(origin: "https://api.openai.com", scope: .liveSession)
        let lease = CloudProcessingLease(terms: terms)
        let rig = Rig(lease: lease)
        rig.transport.answersClose = false
        try await rig.begin()
        lease.invalidate()
        await waitForGPTLive({ !rig.ends.isEmpty }, "the end")
        XCTAssertEqual(rig.ends, [.ended])
        XCTAssertGreaterThan(rig.transport.closeCount, 0)
    }
}

/// Plan OQ — the camera's frames on their way to the video track.
@MainActor
final class GPTLiveVideoFeedTests: XCTestCase {

    private func image(_ width: CGFloat, _ height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    func testFramesArePacedAndScaled() {
        var now: TimeInterval = 100
        var received: [CGSize] = []
        let frames = PassthroughSubject<UIImage, Never>()
        let feed = GPTLiveVideoFeed(clock: { now }, sink: { received.append($0.size) })
        feed.start(framePublisher: frames)
        frames.send(image(2560, 1440))
        now = 100.1
        frames.send(image(100, 50))
        now = 100.2
        frames.send(image(100, 50))
        XCTAssertEqual(received, [CGSize(width: 1280, height: 720), CGSize(width: 100, height: 50)])

        feed.setPowerMultiplier(5)
        now = 100.9
        frames.send(image(100, 50))
        XCTAssertEqual(received.count, 2)
        feed.stop()
        now = 200
        frames.send(image(100, 50))
        XCTAssertEqual(received.count, 2, "nothing after stop")
    }

    func testASmallFrameIsPassedOnUntouched() {
        let small = image(360, 640)
        XCTAssertIdentical(GPTLiveVideoFeed.scaled(small), small)
    }
}
