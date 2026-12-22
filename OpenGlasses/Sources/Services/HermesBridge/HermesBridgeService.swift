import Foundation

/// WebSocket client for a Hermes agent bridge (Plan CL P5): an agentic
/// "brain" running on a Mac. When enabled (Agent Mode required, like every
/// gateway) the conversation turn asks the bridge instead of a cloud model;
/// any failure falls through to the normal local/cloud path — the bridge
/// can never strand a turn.
///
/// Mid-query the bridge may ask for eyes: `capture_photo` is answered with
/// a JPEG from the injected photo provider (the glasses camera), or a
/// `photo_error` so the bridge answers text-only. Bridge TTS is always
/// declined — replies are spoken by the app's own TTS stack.
@MainActor
final class HermesBridgeService: ObservableObject {
    enum Status: Equatable {
        case disconnected
        case connecting
        case connected
    }

    enum BridgeError: LocalizedError {
        case notConfigured
        case notConnected
        case timedOut
        case closed

        var errorDescription: String? {
            switch self {
            case .notConfigured: return String(localized: "Hermes bridge host isn't configured")
            case .notConnected: return String(localized: "Hermes bridge isn't connected")
            case .timedOut: return String(localized: "Hermes bridge didn't answer in time")
            case .closed: return String(localized: "Hermes bridge connection closed")
            }
        }
    }

    @Published private(set) var status: Status = .disconnected

    /// Supplies a JPEG when the bridge asks for a photo. Injected so the
    /// service stays constructible without the camera stack.
    var photoProvider: (() async throws -> Data)?
    var onDebugEvent: ((String) -> Void)?

    private var socket: HermesSocket?
    /// The address the current socket dialled, so Test Connection can tell a socket opened for
    /// settings that have since changed from one for the settings on screen.
    private var socketURL: URL?
    /// Why the last socket failed, read from the transport before it was torn down (Plan JP).
    private(set) var lastFailure: HermesConnectionDiagnosis?
    /// Counts `pong` frames, so a probe on an open socket can tell its ping was answered.
    private var pongCount = 0
    private let socketFactory: HermesSocketFactory
    private var receiveLoop: Task<Void, Never>?
    /// The question being answered, from before it is sent until `finishQuery` ends it. The bridge
    /// may ask for a photo only while there is one; at any other time nobody asked it anything.
    private var pendingQuery: PendingQuery?
    private var lastQueryID = 0

    private struct PendingQuery {
        let id: Int
        let continuation: CheckedContinuation<String, Error>
        /// Started once the question is sent.
        var timer: Task<Void, Never>?
    }

    /// Seconds a query may wait for `response` — agentic turns can be slow
    /// (tools, vision), so this is generous.
    private let queryTimeout: TimeInterval

    /// Hermes is on, Agent Mode is on, and the connection kind is the bridge script — the only
    /// kind that holds a socket. Every launch-time and settings `connect()` is gated on this.
    var isEnabled: Bool {
        Config.hermesBridgeEnabled && Config.agentModeEnabled && Config.hermesConnectionKind == .bridgeScript
    }

    /// Two seams: production dials a `URLSessionWebSocketTask` and waits two minutes for an answer;
    /// a test scripts frames and waits a fraction of a second.
    init(socketFactory: @escaping HermesSocketFactory = URLSessionHermesSocket.make,
         queryTimeout: TimeInterval = 120) {
        self.socketFactory = socketFactory
        self.queryTimeout = queryTimeout
    }

    // MARK: - Connection

    func connect() {
        guard status == .disconnected else { return }
        guard let candidate = HermesBridgeProtocol.endpointURL(
            host: Config.hermesBridgeHost,
            port: Config.hermesBridgePort,
            token: Config.hermesBridgeToken
        ) else {
            onDebugEvent?("Hermes bridge: no host configured")
            return
        }
        // The bridge is a documented local-network route, so a private address and cleartext ws
        // are allowed here — and only here.
        guard let url = try? EndpointPolicy.requireOpenable(url: candidate, for: .hermesBridgeSession) else {
            onDebugEvent?("Hermes bridge: endpoint refused by policy")
            return
        }
        status = .connecting
        lastFailure = nil
        self.socket = socketFactory(url)
        socketURL = url
        // Never the address: it's the person's own server, and its token rides in the query.
        onDebugEvent?("Hermes bridge: connecting")
        startReceiveLoop()
    }

    func disconnect() {
        disconnect(endingQueryWith: BridgeError.closed)
    }

    private func disconnect(endingQueryWith error: Error) {
        receiveLoop?.cancel()
        receiveLoop = nil
        socket?.cancel()
        socket = nil
        socketURL = nil
        status = .disconnected
        finishQuery(with: .failure(error))
    }

    /// Test Connection for the settings screen (Plan JP).
    ///
    /// It used to report success as soon as a ping was *sent* — and URLSession queues a send before
    /// the socket is open, so an address with nothing listening still showed a tick. Now an open
    /// socket must answer a ping with `pong`, and a new one must be greeted with `welcome` (the
    /// bridge sends it on connect), each within `timeout`. A failure is read from what the transport
    /// exposes (`HermesConnectionDiagnosis.bridgeFailure`).
    func checkConnection(timeout: TimeInterval = 5) async -> HermesConnectionDiagnosis {
        let diagnosis = await probe(timeout: timeout)
        onDebugEvent?("Hermes bridge: test connection — \(diagnosis.logToken)")
        return diagnosis
    }

    private func probe(timeout: TimeInterval) async -> HermesConnectionDiagnosis {
        guard !Config.hermesBridgeHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .noHost
        }
        guard let candidate = HermesBridgeProtocol.endpointURL(
            host: Config.hermesBridgeHost,
            port: Config.hermesBridgePort,
            token: Config.hermesBridgeToken
        ) else { return .invalidAddress }
        do {
            _ = try EndpointPolicy.requireOpenable(url: candidate, for: .hermesBridgeSession)
        } catch {
            return .policy(error)
        }

        if status == .connected, let socket, socketURL == candidate {
            let before = pongCount
            do {
                try await socket.send(HermesBridgeProtocol.encodePing())
            } catch {
                let failure = Self.failure(of: error, on: socket)
                disconnect()
                return failure
            }
            await waitUntil(timeout) { self.pongCount > before || self.status == .disconnected }
            if pongCount > before { return .bridgeReady }
            if status == .disconnected { return lastFailure ?? .unreachable(.bridgeScript) }
            return .bridgeSilent
        }

        // A socket still connecting, or one opened for settings since changed, is not evidence
        // about the address on screen: start over.
        if status != .disconnected { disconnect() }
        connect()
        guard socket != nil else { return lastFailure ?? .invalidAddress }
        await waitUntil(timeout) { self.status != .connecting }
        switch status {
        case .connected:
            return .bridgeReady
        case .disconnected:
            return lastFailure ?? .unreachable(.bridgeScript)
        case .connecting:
            let evidence = socket?.diagnostics() ?? HermesSocketDiagnostics()
            disconnect()
            return HermesConnectionDiagnosis.bridgeFailure(httpStatus: evidence.httpStatus,
                                                           closeCode: evidence.closeCode,
                                                           urlErrorCode: nil)
        }
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private static func failure(of error: Error, on socket: HermesSocket) -> HermesConnectionDiagnosis {
        let evidence = socket.diagnostics()
        return HermesConnectionDiagnosis.bridgeFailure(httpStatus: evidence.httpStatus,
                                                       closeCode: evidence.closeCode,
                                                       urlErrorCode: HermesAgentAPI.urlErrorCode(of: error))
    }

    // MARK: - Query

    /// Ask the bridge and await its reply. Photo requests arriving mid-query
    /// are served inline by the receive loop.
    ///
    /// A reply, a bridge error, a failed send, a disconnect, the timeout and a cancelled turn can
    /// all end the question. Each goes through `finishQuery`, which resumes the continuation for
    /// the first and ignores the rest.
    func ask(_ text: String) async throws -> String {
        try Task.checkCancellation()
        if status == .disconnected { connect() }
        guard let socket else { throw BridgeError.notConfigured }
        guard pendingQuery == nil else { throw BridgeError.notConnected }
        lastQueryID += 1
        let id = lastQueryID

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // In place before the send, so a reply or a disconnect that beats the send's
                // return still finds the question.
                pendingQuery = PendingQuery(id: id, continuation: continuation)
                Task { await self.send(text, on: socket, forQuery: id) }
            }
        } onCancel: {
            Task { @MainActor in self.abandonQuery(id, with: CancellationError()) }
        }
    }

    /// The clock starts when the send returns: the first send on a socket can be waiting for the
    /// wearer to agree to sharing, and that wait is theirs.
    private func send(_ text: String, on socket: HermesSocket, forQuery id: Int) async {
        guard pendingQuery?.id == id else { return }
        do {
            try await socket.send(HermesBridgeProtocol.encodeQuery(text))
        } catch {
            finishQuery(id, with: .failure(error))
            return
        }
        guard pendingQuery?.id == id else { return }
        pendingQuery?.timer = Task { [weak self, queryTimeout] in
            try? await Task.sleep(nanoseconds: UInt64(queryTimeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.abandonQuery(id, with: BridgeError.timedOut)
        }
    }

    /// End the question, if it is still waiting. Without an id, whichever question is waiting.
    @discardableResult
    private func finishQuery(_ id: Int? = nil, with result: Result<String, Error>) -> Bool {
        guard let query = pendingQuery, id == nil || query.id == id else { return false }
        pendingQuery = nil
        query.timer?.cancel()
        query.continuation.resume(with: result)
        return true
    }

    /// Stop waiting for an answer the bridge may still send. Answers carry no question id, so a
    /// late one would pass for the answer to the next question: the socket goes with the question.
    /// A connection that was open is opened again, because a "new topic" reaches only a connected
    /// bridge.
    private func abandonQuery(_ id: Int, with error: Error) {
        guard finishQuery(id, with: .failure(error)) else { return }
        let wasConnected = status == .connected
        disconnect()
        if wasConnected, isEnabled { connect() }
    }

    /// Tell the bridge to forget the conversation (mirrors "new conversation").
    func resetSession() {
        Task { _ = await sendSessionReset() }
    }

    /// Send the reset frame and report whether it went out. The bridge protocol has no reply that
    /// correlates to it, so this is the whole of what can be established: the frame was written to
    /// the socket. The conversation-reset adapter reports that as issued-but-unverified rather
    /// than as a confirmed reset.
    @discardableResult
    func sendSessionReset() async -> Bool {
        guard let socket else { return false }
        do {
            try await socket.send(HermesBridgeProtocol.encodeNewSession())
            return true
        } catch {
            onDebugEvent?("Hermes bridge: session reset failed (\(SafeErrorSummary(error)))")
            return false
        }
    }

    // MARK: - Receive loop

    private func startReceiveLoop() {
        receiveLoop?.cancel()
        receiveLoop = Task { [weak self] in
            while let self, let socket = self.socket, !Task.isCancelled {
                do {
                    let message = try await socket.receive()
                    // Disconnected while this frame was on its way: it belongs to no question now.
                    guard !Task.isCancelled else { return }
                    await self.handle(message)
                } catch {
                    if !Task.isCancelled {
                        await MainActor.run {
                            self.lastFailure = Self.failure(of: error, on: socket)
                            self.onDebugEvent?("Hermes bridge: receive failed (\(SafeErrorSummary(error)))")
                            // A refusal to share reaches `ask` as itself, because the caller must
                            // not send the turn elsewhere on one.
                            self.disconnect(endingQueryWith: error is CloudProcessingRefusal
                                            ? error : BridgeError.closed)
                        }
                    }
                    return
                }
            }
        }
    }

    private func handle(_ frame: HermesFrame) async {
        switch frame {
        case .nonText:
            // Bridge TTS audio — always declined, so any stray frame is dropped.
            return
        case .text(let text):
            guard let decoded = HermesBridgeProtocol.decode(text) else {
                onDebugEvent?("Hermes bridge: undecodable frame ignored")
                return
            }
            await handle(decoded)
        }
    }

    private func handle(_ message: HermesBridgeMessage) async {
        switch message {
        case .welcome:
            status = .connected
            onDebugEvent?("Hermes bridge: connected")
        case .capturePhoto:
            await serveCapturePhoto()
        case .response(let text, _):
            finishQuery(with: .success(text))
        case .error(let message):
            finishQuery(with: .failure(NSError(
                domain: "HermesBridge", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message]
            )))
        case .pong:
            pongCount += 1
        case .sessionReset, .audioStart, .audioEnd:
            break
        case .unknown:
            onDebugEvent?("Hermes bridge: unknown message type ignored")
        }
    }

    private func serveCapturePhoto() async {
        guard let socket else { return }
        guard let queryID = pendingQuery?.id else {
            try? await socket.send(HermesBridgeProtocol.encodePhotoError("No question is waiting"))
            onDebugEvent?("Hermes bridge: photo request refused, nothing was asked")
            return
        }
        do {
            guard let photoProvider else {
                throw NSError(domain: "HermesBridge", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "No camera available"])
            }
            let jpeg = try await photoProvider()
            // The question can end while the photo is being taken; the photo was only for it.
            guard pendingQuery?.id == queryID else {
                onDebugEvent?("Hermes bridge: photo dropped, the question had ended")
                return
            }
            try await socket.send(HermesBridgeProtocol.encodePhoto(jpegBase64: jpeg.base64EncodedString()))
            onDebugEvent?("Hermes bridge: served photo (\(jpeg.count / 1024) KB)")
        } catch {
            try? await socket.send(HermesBridgeProtocol.encodePhotoError(error.localizedDescription))
            onDebugEvent?("Hermes bridge: photo request failed (\(SafeErrorSummary(error)))")
        }
    }
}

// MARK: - Conversation reset

/// The bridge owns its own conversation memory on the far side of the socket, so a "new topic"
/// that only cleared the phone would leave the agent remembering everything. `new_session` is the
/// protocol's reset; nothing in the protocol acknowledges it, which the adapter reports honestly.
extension HermesBridgeService: BridgeSessionResetting {
    var isBridgeConnected: Bool { status != .disconnected }
}
