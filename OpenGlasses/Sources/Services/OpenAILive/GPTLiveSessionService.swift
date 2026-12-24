import Foundation

/// Why a GPT-Live session was not started, before anything was sent. The message is for the wearer.
struct GPTLiveGateRefusal: Error, Equatable, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Runs one GPT-Live session: `GPTLiveSessionMachine` over a transport and an HTTP call (Plan OQ).
/// One instance is one session; `GPTLiveBackend` makes a new one for each connection.
///
/// No log here carries the key, SDP, transcript text or the session id.
@MainActor
final class GPTLiveSessionService {
    typealias HTTP = (URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Runs the work after the delay unless the returned closure is called first.
    typealias Schedule = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void
    /// Allows a connection to the address, or throws. The lease ends the session when it is
    /// withdrawn.
    typealias Gate = @MainActor (URL) async throws -> CloudProcessingLease?

    var onPhase: ((GPTLiveSessionMachine.Phase) -> Void)?
    var onSessionReport: ((GPTLiveSessionMachine.Report) -> Void)?
    /// Called once. `lost` comes here as well as every other end.
    var onEnd: ((GPTLiveSessionMachine.EndReason) -> Void)?
    var onTurn: ((GPTLiveTurn) -> Void)?
    /// One piece of transcript, after any turn it ended has gone to `onTurn`.
    var onFragment: ((GPTLiveTurnGrouper.Speaker, String) -> Void)?
    var onToolCall: ((GPTLiveFunctionCall) -> Void)?
    var onUsage: ((GPTLiveUsage) -> Void)?
    /// Every decoded event, before the session acts on it.
    var onEvent: ((GPTLiveEvent) -> Void)?

    var phase: GPTLiveSessionMachine.Phase { state.phase }
    var videoAccepted: Bool? { state.videoAccepted }
    var finalUsageConfirmed: Bool { state.finalUsageConfirmed }

    private let transport: GPTLiveMediaTransport
    private let http: HTTP
    private let gate: Gate
    private let schedule: Schedule
    private var request: GPTLiveSessionRequest?
    private var state = GPTLiveSessionMachine.State()
    private var tools = GPTLiveToolLoop()
    private var turns = GPTLiveTurnGrouper()
    private var timers: [GPTLiveSessionMachine.Timer: () -> Void] = [:]
    private var cancelTurnTimer: (() -> Void)?
    private var posting: Task<Void, Never>?
    private var inputs: [GPTLiveSessionMachine.Input] = []
    private var isWorking = false
    private var hasStarted = false
    private var lease: CloudProcessingLease?
    private var withdrawal: UUID?

    init(transport: GPTLiveMediaTransport, http: HTTP? = nil, gate: Gate? = nil, schedule: Schedule? = nil) {
        self.transport = transport
        self.http = http ?? Self.post
        self.gate = gate ?? Self.checkGates
        self.schedule = schedule ?? Self.runLater
    }

    // MARK: - The session

    /// Throws, with nothing sent, when the request is incomplete or a gate refuses. After that the
    /// session reports through its callbacks.
    func start(_ request: GPTLiveSessionRequest, offersVideo: Bool) async throws {
        guard !hasStarted else { return }
        hasStarted = true
        let probe = try GPTLiveSessionRequest.validatedRequest(apiKey: request.apiKey, model: request.model)
        if let url = probe.url { lease = try await gate(url) }
        // Stopped while a permission question was on screen.
        guard state.phase == .idle else { return releaseLease() }
        withdrawal = lease?.onWithdrawal { [weak self] in
            Task { @MainActor in self?.withdraw() }
        }
        guard lease?.isValid ?? true else {
            releaseLease()
            throw CloudProcessingRefusal.withdrawn
        }
        self.request = request
        transport.onChannelOpen = { [weak self] in self?.handle(.channelOpened) }
        transport.onMessage = { [weak self] json in self?.receive(json) }
        transport.onDisconnected = { [weak self] in self?.handle(.mediaDisconnected) }
        handle(.start(.init(offersVideo: offersVideo)))
    }

    /// Closes the session and waits for its last word on cost. `onEnd` says when it is over.
    func stop() { handle(.stop) }

    /// Held until the session has started, then sent in order.
    func send(_ command: GPTLiveCommand) { handle(.command(command)) }

    /// Ignored for a call this session didn't make, and after it has ended.
    func toolFinished(callID: String, output: String) {
        carryOut(tools.toolFinished(callID: callID, output: output))
    }

    // MARK: - The machine

    /// One input at a time: an effect can cause the next input before it returns.
    private func handle(_ input: GPTLiveSessionMachine.Input) {
        inputs.append(input)
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        while !inputs.isEmpty {
            let before = state.phase
            let (next, effects) = GPTLiveSessionMachine.reduce(state, inputs.removeFirst())
            state = next
            if state.phase != before { notePhase() }
            effects.forEach(perform)
            if state.phase != before, case .closed(let reason) = state.phase { finish(reason) }
        }
    }

    private func perform(_ effect: GPTLiveSessionMachine.Effect) {
        switch effect {
        case .makeOffer(let includeVideo): makeOffer(includeVideo: includeVideo)
        case .postOffer(let sdp): postOffer(sdp)
        case .applyAnswer(let sdp): applyAnswer(sdp)
        case .send(let command): transport.send(command.json)
        case .armTimeout(let timer, let seconds):
            timers[timer]?()
            timers[timer] = schedule(seconds) { [weak self] in
                self?.timers[timer] = nil
                self?.handle(.timeout(timer))
            }
        case .cancelTimeout(let timer):
            timers.removeValue(forKey: timer)?()
        case .report(let report): onSessionReport?(report)
        case .releaseTransport: transport.close()
        }
    }

    private func makeOffer(includeVideo: Bool) {
        Task { [weak self, transport] in
            do {
                let sdp = try await transport.makeOffer(includeVideo: includeVideo)
                self?.handle(.offerReady(sdp: sdp))
            } catch {
                self?.log(error)
                self?.handle(.offerFailed)
            }
        }
    }

    private func postOffer(_ sdp: String) {
        guard let request, let post = try? request.urlRequest(sdp: sdp) else {
            return handle(.createFailed(.malformed))
        }
        posting = Task { [weak self, http] in
            do {
                let (data, response) = try await http(post)
                switch GPTLiveSessionResponse.parse(status: response.statusCode, data: data) {
                case .success(let created):
                    self?.handle(.created(sessionID: created.sessionID, answerSDP: created.answerSDP))
                case .failure(let failure):
                    self?.handle(.createFailed(failure))
                }
            } catch {
                self?.log(error)
                self?.handle(.createFailed(.unreachable))
            }
        }
    }

    private func applyAnswer(_ sdp: String) {
        Task { [weak self, transport] in
            do { try await transport.applyAnswer(sdp) } catch {
                self?.log(error)
                self?.handle(.mediaDisconnected)
            }
        }
    }

    private func finish(_ reason: GPTLiveSessionMachine.EndReason) {
        cancelTurnTimer?()
        cancelTurnTimer = nil
        // A session created after this would bill with nobody in it.
        posting?.cancel()
        posting = nil
        tools.close()
        turns.finish().forEach { onTurn?($0) }
        transport.onChannelOpen = nil
        transport.onMessage = nil
        transport.onDisconnected = nil
        // The request holds the key.
        request = nil
        releaseLease()
        onEnd?(reason)
    }

    /// Sharing was withdrawn, so the connection goes now rather than after a goodbye.
    private func withdraw() {
        guard phase != .idle else { return }
        transport.close()
        handle(.stop)
        handle(.mediaDisconnected)
    }

    private func releaseLease() {
        if let withdrawal { lease?.removeWithdrawalHandler(withdrawal) }
        withdrawal = nil
        lease = nil
    }

    // MARK: - Events

    private func receive(_ json: [String: Any]) {
        if case .closed = state.phase { return }
        let event = GPTLiveEvent.decode(json)
        onEvent?(event)
        handle(.event(event))
        switch event {
        case .inputTranscript(let text, let start, let end): transcript(.wearer, text, start, end)
        case .outputTranscript(let text, let start, let end): transcript(.model, text, start, end)
        case .usage(let usage): onUsage?(usage)
        case .error:
            PrivacyLog.realtimeSession(.openai, .unhandledEvent, detail: PrivacyToken("gptLiveError"))
        default: break
        }
        carryOut(tools.handle(event))
    }

    private func transcript(_ speaker: GPTLiveTurnGrouper.Speaker, _ text: String, _ startMs: Int, _ endMs: Int) {
        var ended = turns.add(speaker, text: text, startMs: startMs, endMs: endMs)
        ended += turns.flush(nowMs: startMs)
        ended.sorted { $0.startMs < $1.startMs }.forEach { onTurn?($0) }
        if !text.isEmpty { onFragment?(speaker, text) }
        // Nothing arrives to say a speaker has finished, so quiet has to.
        cancelTurnTimer?()
        cancelTurnTimer = schedule(Double(turns.gapMs) / 1000) { [weak self] in
            guard let self else { return }
            self.cancelTurnTimer = nil
            self.turns.finish().forEach { self.onTurn?($0) }
        }
    }

    private func carryOut(_ outputs: [GPTLiveToolLoop.Output]) {
        for output in outputs {
            switch output {
            case .run(let call): onToolCall?(call)
            case .send(let command): handle(.command(command))
            }
        }
    }

    // MARK: - Log

    private func notePhase() {
        let name: String
        var failure: String?
        switch state.phase {
        case .idle: name = "idle"
        case .gatheringOffer: name = "gatheringOffer"
        case .creating: name = "creating"
        case .connecting: name = "connecting"
        case .ready(let standby): name = standby ? "standby" : "ready"
        case .closing: name = "closing"
        case .closed(let reason):
            name = "closed"
            failure = Self.logName(reason)
        }
        PrivacyLog.realtimeSession(.openai, .postConnectState,
                                   detail: PrivacyToken(failure.map { "gptLive." + $0 } ?? "gptLive"),
                                   state: PrivacyToken(name))
        onPhase?(state.phase)
    }

    static func logName(_ reason: GPTLiveSessionMachine.EndReason) -> String {
        switch reason {
        case .ended: return "ended"
        case .lost: return "lost"
        case .expired: return "expired"
        case .content: return "content"
        case .offerFailed: return "offerFailed"
        case .timedOut(let timer): return "timedOut." + timer.rawValue
        case .startFailed(let failure): return failure.logName
        }
    }

    private func log(_ error: Error) {
        PrivacyLog.realtimeError(.openai, phase: .fatal, SafeErrorSummary(error))
    }

    // MARK: - The app's own HTTP, gates and clock

    /// The gates a live session passes before its socket opens, for this route.
    private static func checkGates(_ url: URL) async throws -> CloudProcessingLease? {
        try MedicalEgressGuard.check(.openAILiveSession)
        if let line = LiveAllowanceGate.check() { throw GPTLiveGateRefusal(message: line) }
        return try await CloudProcessingConsent.shared.authorize(url: url, scope: .liveSession)
    }

    private static func post(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try MedicalEgressGuard.check(.openAILiveSession)
        let (data, response) = try await URLSession.shared.consentedData(for: request, scope: .liveSession,
                                                                         allowSameOriginRedirects: false)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    static func runLater(_ seconds: TimeInterval,
                                 _ work: @escaping @MainActor () -> Void) -> () -> Void {
        let task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            work()
        }
        return { task.cancel() }
    }
}
