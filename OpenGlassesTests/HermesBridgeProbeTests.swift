import XCTest
@testable import OpenGlasses

/// Plan JP — the bridge's Test Connection. It used to report success when a ping was *sent*,
/// which URLSession allows before the socket is even open. Now it waits for the bridge's `welcome`
/// (or a `pong` on an open socket) and reads a failure from what the transport saw.
@MainActor
final class HermesBridgeProbeTests: XCTestCase {

    /// A socket whose behaviour is fixed up front: greet or not, answer pings or not, fail with a
    /// given error and leave given evidence behind.
    private final class ProbeSocket: HermesSocket, @unchecked Sendable {
        private let lock = NSLock()
        private var inbound: [String] = []
        private var waiters: [CheckedContinuation<HermesFrame, Error>] = []
        private var cancelled = false
        private var failure: Error?
        let evidence: HermesSocketDiagnostics
        let answersPing: Bool
        private var _sent: [String] = []
        var sent: [String] { lock.withLock { _sent } }
        var isCancelled: Bool { lock.withLock { cancelled } }
        /// Runs inside `send` for a question, before it returns.
        var onQuery: ((ProbeSocket) async throws -> Void)?

        init(greet: Bool, answersPing: Bool = true, failWith failure: Error? = nil,
             evidence: HermesSocketDiagnostics = HermesSocketDiagnostics(),
             then frames: [String] = []) {
            self.answersPing = answersPing
            self.failure = failure
            self.evidence = evidence
            if greet { inbound.append(#"{"type":"welcome"}"#) }
            inbound.append(contentsOf: frames)
        }

        func diagnostics() -> HermesSocketDiagnostics { evidence }

        func send(_ text: String) async throws {
            lock.withLock { _sent.append(text) }
            if text.contains(#""query""#) { try await onQuery?(self) }
            if text.contains(#""ping""#), answersPing {
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 5_000_000)
                    self?.push(#"{"type":"pong"}"#)
                }
            }
        }

        func push(_ text: String) {
            let waiter: CheckedContinuation<HermesFrame, Error>? = lock.withLock {
                if !waiters.isEmpty { return waiters.removeFirst() }
                inbound.append(text)
                return nil
            }
            waiter?.resume(returning: .text(text))
        }

        private enum Step {
            case frame(String)
            case fail(Error)
            case wait
        }

        func receive() async throws -> HermesFrame {
            let step: Step = lock.withLock {
                if cancelled { return .fail(CancellationError()) }
                if !inbound.isEmpty { return .frame(inbound.removeFirst()) }
                if let failure {
                    self.failure = nil
                    return .fail(failure)
                }
                return .wait
            }
            switch step {
            case .frame(let text): return .text(text)
            case .fail(let error): throw error
            case .wait:
                return try await withCheckedThrowingContinuation { continuation in
                    // Re-checked under the lock: a frame pushed since the first look must not be
                    // stranded in the queue with nobody waiting for it.
                    let ready: Step = lock.withLock {
                        if cancelled { return .fail(CancellationError()) }
                        if !inbound.isEmpty { return .frame(inbound.removeFirst()) }
                        waiters.append(continuation)
                        return .wait
                    }
                    switch ready {
                    case .frame(let text): continuation.resume(returning: .text(text))
                    case .fail(let error): continuation.resume(throwing: error)
                    case .wait: break
                    }
                }
            }
        }

        func cancel() {
            let pending: [CheckedContinuation<HermesFrame, Error>] = lock.withLock {
                cancelled = true
                defer { waiters.removeAll() }
                return waiters
            }
            pending.forEach { $0.resume(throwing: CancellationError()) }
        }
    }

    private var savedHost = ""
    private var savedPort = 0
    private var savedMode: (() -> MedicalEgressGuard.Mode)!

    override func setUp() {
        super.setUp()
        savedHost = Config.hermesBridgeHost
        savedPort = Config.hermesBridgePort
        savedMode = MedicalEgressGuard.currentMode
        MedicalEgressGuard.currentMode = { .off }
        Config.setHermesBridgeHost("192.168.1.9")
        Config.setHermesBridgePort(8765)
    }

    override func tearDown() {
        Config.setHermesBridgeHost(savedHost)
        Config.setHermesBridgePort(savedPort)
        MedicalEgressGuard.currentMode = savedMode
        super.tearDown()
    }

    func testAPhotoRequestWithNoQuestionPendingIsRefused() async {
        let socket = ProbeSocket(greet: true, then: [#"{"type":"capture_photo"}"#])
        let bridge = HermesBridgeService(socketFactory: { _ in socket })
        var photos = 0
        bridge.photoProvider = { photos += 1; return Data([0xFF]) }

        bridge.connect()
        let deadline = Date().addingTimeInterval(2)
        while !socket.sent.contains(where: { $0.contains("photo_error") }), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(photos, 0, "the camera must not be asked")
        XCTAssertTrue(socket.sent.contains { $0.contains("photo_error") })
        bridge.disconnect()
    }

    func testAWelcomeIsSuccess() async {
        let bridge = HermesBridgeService(socketFactory: { _ in ProbeSocket(greet: true) })
        let diagnosis = await bridge.checkConnection(timeout: 2)
        XCTAssertEqual(diagnosis, .bridgeReady)
        XCTAssertEqual(bridge.status, .connected)
    }

    func testAnOpenSocketMustAnswerAPing() async {
        let socket = ProbeSocket(greet: true)
        let bridge = HermesBridgeService(socketFactory: { _ in socket })
        _ = await bridge.checkConnection(timeout: 2)
        let again = await bridge.checkConnection(timeout: 2)
        XCTAssertEqual(again, .bridgeReady)
        XCTAssertTrue(socket.sent.contains { $0.contains("ping") })
    }

    func testAnUnansweredPingIsNotSuccess() async {
        let socket = ProbeSocket(greet: true, answersPing: false)
        let bridge = HermesBridgeService(socketFactory: { _ in socket })
        _ = await bridge.checkConnection(timeout: 1)
        let again = await bridge.checkConnection(timeout: 0.3)
        XCTAssertEqual(again, .bridgeSilent)
    }

    /// The regression: a socket that never greets used to pass because the ping was queued.
    func testSilenceAfterTheUpgradeIsNoWelcome() async {
        let bridge = HermesBridgeService(socketFactory: { _ in
            ProbeSocket(greet: false, evidence: HermesSocketDiagnostics(httpStatus: 101))
        })
        let diagnosis = await bridge.checkConnection(timeout: 0.3)
        XCTAssertEqual(diagnosis, .noWelcome)
        XCTAssertFalse(diagnosis.isSuccess)
        XCTAssertEqual(bridge.status, .disconnected, "a failed probe leaves no half-open socket")
    }

    func testAPlainHTTPAnswerPointsAtTheAPIServer() async {
        let bridge = HermesBridgeService(socketFactory: { _ in
            ProbeSocket(greet: false, failWith: URLError(.badServerResponse),
                        evidence: HermesSocketDiagnostics(httpStatus: 404))
        })
        let diagnosis = await bridge.checkConnection(timeout: 2)
        XCTAssertEqual(diagnosis, .looksLikeAPIServer)
        XCTAssertEqual(diagnosis.suggestedKind, .apiServer)
    }

    func testCloseCode4401IsARefusedToken() async {
        let bridge = HermesBridgeService(socketFactory: { _ in
            ProbeSocket(greet: false, failWith: URLError(.networkConnectionLost),
                        evidence: HermesSocketDiagnostics(httpStatus: 101, closeCode: 4401))
        })
        let diagnosis = await bridge.checkConnection(timeout: 2)
        XCTAssertEqual(diagnosis, .bridgeRefusedToken)
    }

    func testARefusedConnectionIsUnreachable() async {
        let bridge = HermesBridgeService(socketFactory: { _ in
            ProbeSocket(greet: false, failWith: URLError(.cannotConnectToHost))
        })
        let diagnosis = await bridge.checkConnection(timeout: 2)
        XCTAssertEqual(diagnosis, .unreachable(.bridgeScript))
    }

    func testNoHostIsSaidBeforeDialling() async {
        Config.setHermesBridgeHost("")
        var dialled = false
        let bridge = HermesBridgeService(socketFactory: { _ in dialled = true; return ProbeSocket(greet: true) })
        let diagnosis = await bridge.checkConnection(timeout: 0.3)
        XCTAssertEqual(diagnosis, .noHost)
        XCTAssertFalse(dialled)
    }

    // MARK: - A question ends exactly once

    /// A question asked in the background. `result` stays nil for as long as `ask` has not
    /// returned, so a stuck `ask` fails a test instead of hanging the suite.
    @MainActor private final class Question {
        private(set) var result: Result<String, Error>?
        private var task: Task<Void, Never>?

        init(_ text: String, to bridge: HermesBridgeService) {
            task = Task { @MainActor in
                do { self.result = .success(try await bridge.ask(text)) } catch { self.result = .failure(error) }
            }
        }

        func cancel() { task?.cancel() }

        var reply: String? { try? result?.get() }
        var error: Error? {
            guard case .failure(let error) = result else { return nil }
            return error
        }
    }

    private func wait(upTo seconds: TimeInterval = 2, until condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    private func assertBridgeError(_ error: Error?, _ expected: HermesBridgeService.BridgeError,
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(error as? HermesBridgeService.BridgeError, expected,
                       "got \(String(describing: error))", file: file, line: line)
    }

    /// The regression: the timer fired, but the task group then waited for a child nobody would
    /// ever resume, so `ask` never returned.
    func testASilentBridgeTimesOut() async {
        let bridge = HermesBridgeService(socketFactory: { _ in ProbeSocket(greet: true) }, queryTimeout: 0.2)
        let question = Question("anyone there?", to: bridge)
        await wait { question.result != nil }
        assertBridgeError(question.error, .timedOut)
        bridge.disconnect()
    }

    func testCancellingTheTurnEndsTheQuestion() async {
        let socket = ProbeSocket(greet: true)
        let bridge = HermesBridgeService(socketFactory: { _ in socket }, queryTimeout: 30)
        let question = Question("never mind", to: bridge)
        await wait { !socket.sent.isEmpty }
        question.cancel()
        await wait { question.result != nil }
        XCTAssertTrue(question.error is CancellationError, "\(String(describing: question.error))")
        bridge.disconnect()
    }

    func testDisconnectingEndsTheQuestion() async {
        let socket = ProbeSocket(greet: true)
        let bridge = HermesBridgeService(socketFactory: { _ in socket }, queryTimeout: 30)
        let question = Question("still there?", to: bridge)
        await wait { !socket.sent.isEmpty }
        bridge.disconnect()
        await wait { question.result != nil }
        assertBridgeError(question.error, .closed)
    }

    /// A question answered in time leaves no timer behind to end the next one.
    func testAnAnswerIsReturnedAndItsTimerIsSpent() async {
        let socket = ProbeSocket(greet: true)
        socket.onQuery = { $0.push(#"{"type":"response","text":"yes"}"#) }
        let bridge = HermesBridgeService(socketFactory: { _ in socket }, queryTimeout: 0.4)
        let first = Question("one", to: bridge)
        await wait { first.result != nil }
        XCTAssertEqual(first.reply, "yes")

        try? await Task.sleep(nanoseconds: 250_000_000)
        socket.onQuery = nil
        let second = Question("two", to: bridge)
        // Past the first question's deadline, short of the second's.
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertNil(second.result, "the first question's timer must not end the second")
        socket.push(#"{"type":"response","text":"two it is"}"#)
        await wait { second.result != nil }
        XCTAssertEqual(second.reply, "two it is")
        bridge.disconnect()
    }

    /// The bridge can answer before `send` has returned; the answer must find somebody waiting.
    func testAnAnswerThatBeatsTheSendIsKept() async {
        let socket = ProbeSocket(greet: true)
        socket.onQuery = { socket in
            socket.push(#"{"type":"response","text":"quick"}"#)
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let bridge = HermesBridgeService(socketFactory: { _ in socket }, queryTimeout: 1)
        let question = Question("quick one", to: bridge)
        await wait { question.result != nil }
        XCTAssertEqual(question.reply, "quick")
        bridge.disconnect()
    }

    /// Answers carry no question id, so the socket a question was given up on is not reused: its
    /// late answer would be taken for the next question's.
    func testALateAnswerIsNotGivenToTheNextQuestion() async {
        let abandoned = ProbeSocket(greet: true)
        let fresh = ProbeSocket(greet: true)
        fresh.onQuery = { $0.push(#"{"type":"response","text":"new answer"}"#) }
        var sockets = [abandoned, fresh]
        let bridge = HermesBridgeService(socketFactory: { _ in sockets.removeFirst() }, queryTimeout: 0.2)
        let first = Question("old", to: bridge)
        await wait { first.result != nil }
        assertBridgeError(first.error, .timedOut)
        XCTAssertTrue(abandoned.isCancelled)

        abandoned.push(#"{"type":"response","text":"old answer"}"#)
        let second = Question("new", to: bridge)
        await wait { second.result != nil }
        XCTAssertEqual(second.reply, "new answer")
        bridge.disconnect()
    }

    /// An open connection comes back after a timeout: a "new topic" reaches only a connected bridge.
    func testAnOpenConnectionIsReopenedAfterATimeout() async {
        let saved = (Config.hermesBridgeEnabled, Config.agentModeEnabled,
                     UserDefaults.standard.string(forKey: Config.hermesConnectionKindKey))
        Config.setHermesBridgeEnabled(true)
        Config.setAgentModeEnabled(true)
        Config.setHermesConnectionKind(.bridgeScript)
        defer {
            Config.setHermesBridgeEnabled(saved.0)
            Config.setAgentModeEnabled(saved.1)
            UserDefaults.standard.set(saved.2, forKey: Config.hermesConnectionKindKey)
        }
        var dialled = 0
        let bridge = HermesBridgeService(socketFactory: { _ in dialled += 1; return ProbeSocket(greet: true) },
                                         queryTimeout: 0.2)
        let question = Question("anyone there?", to: bridge)
        await wait { question.result != nil }
        assertBridgeError(question.error, .timedOut)
        await wait { bridge.status == .connected }
        XCTAssertEqual(bridge.status, .connected)
        XCTAssertEqual(dialled, 2)
        bridge.disconnect()
    }

    /// The refusal has to arrive as itself: the caller stops the turn on it, and sends the turn to
    /// another model on anything else.
    func testARefusalToShareIsReportedAsOneWhicheverSideHearsItFirst() async {
        let socket = ProbeSocket(greet: false, failWith: CloudProcessingRefusal.declined)
        socket.onQuery = { _ in
            try await Task.sleep(nanoseconds: 100_000_000)
            throw CloudProcessingRefusal.declined
        }
        let bridge = HermesBridgeService(socketFactory: { _ in socket }, queryTimeout: 1)
        let question = Question("anyone there?", to: bridge)
        await wait { question.result != nil }
        XCTAssertTrue(question.error is CloudProcessingRefusal, "\(String(describing: question.error))")
        bridge.disconnect()
    }

    func testAPhotoStillBeingTakenWhenTheQuestionEndsIsNotSent() async {
        let socket = ProbeSocket(greet: true)
        socket.onQuery = { $0.push(#"{"type":"capture_photo"}"#) }
        let bridge = HermesBridgeService(socketFactory: { _ in socket }, queryTimeout: 0.2)
        var taken = false
        bridge.photoProvider = {
            // Detached so that ending the question does not cut the exposure short.
            await Task.detached { try? await Task.sleep(nanoseconds: 500_000_000) }.value
            taken = true
            return Data([0xFF])
        }
        let question = Question("what is this?", to: bridge)
        await wait { question.result != nil && taken }
        await wait(upTo: 0.2) { false }
        XCTAssertTrue(taken)
        XCTAssertFalse(socket.sent.contains { $0.contains(#""type":"photo""#) }, "\(socket.sent)")
        bridge.disconnect()
    }

    // MARK: - The debug line

    func testConnectLogsNeitherTheAddressNorTheToken() {
        let savedToken = Config.hermesBridgeToken
        Config.setHermesBridgeToken("s3cret-token")
        defer { Config.setHermesBridgeToken(savedToken) }
        let bridge = HermesBridgeService(socketFactory: { _ in ProbeSocket(greet: false) })
        var events: [String] = []
        bridge.onDebugEvent = { events.append($0) }
        bridge.connect()
        bridge.disconnect()
        XCTAssertTrue(events.contains("Hermes bridge: connecting"), "\(events)")
        XCTAssertFalse(events.contains { $0.contains("s3cret-token") || $0.contains("://") })
        XCTAssertFalse(events.contains { $0.contains(Config.hermesBridgeHost) })
    }
}
