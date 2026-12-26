// Glasses-only, like the EVEN display backend: the phone-only product has no glasses transport.
#if !AVENKIN_PHONE_ONLY
import Combine
import Foundation

/// One HeyCyan-family connection: the transport, the frame assembler and the three pure state
/// machines (session, capture, microphone), wired together (Plan IG P1/P2/P4).
///
/// All decisions live in the machines; this class moves bytes and time between them and the
/// transport, and is the single write path, where the do-not-send list is checked once more on
/// every frame (`CaptureCommand.refusal(for:)`).
///
/// It owns nothing of Meta's: no `GlassesConnectionService`, no DAT registration, no
/// `AppState.isConnected`. Those describe Meta's link only.
@MainActor
final class HeyCyanGlassesSession: ObservableObject {

    // MARK: Published state (diagnostics and the backends read these)

    @Published private(set) var phase: HeyCyanLinkPhase = .idle
    @Published private(set) var lock: HeyCyanLockState = .unknown
    /// The lock instruction, set once per connection when a lock is first seen.
    @Published private(set) var lockNotice: String?
    @Published private(set) var battery: HeyCyanBattery?
    @Published private(set) var version: HeyCyanVersion?
    @Published private(set) var deviceInformation: String?
    @Published private(set) var capability: HeyCyanCapability?
    @Published private(set) var lastEvent: HeyCyanDeviceEvent?
    @Published private(set) var maximumWriteLength: Int?
    @Published private(set) var writeType: HeyCyanWriteQueue.WriteType?
    @Published private(set) var log = HeyCyanFrameLog()
    @Published private(set) var microphoneOpen = false
    @Published private(set) var microphonePackets = 0
    @Published private(set) var captureInProgress = false
    /// The family the connected device belongs to instead, when it is one the app knows.
    @Published private(set) var otherFamily: GlassesFamily?
    /// This iPhone's Bluetooth, as far as anything has asked.
    @Published private(set) var bluetooth = HeyCyanBluetoothState.unknown

    // MARK: What a tester's report says (Plan OC P2)

    /// How the last connect ended, pressed or the app's own.
    @Published private(set) var lastConnect: HeyCyanConnectOutcome?
    /// How the lock state was learnt.
    @Published private(set) var lockSource: HeyCyanLockSource = .notYet
    /// "Check again" presses on this connection.
    @Published private(set) var lockChecks = 0
    /// The last photo attempts, from the check screen and the app's camera alike.
    @Published private(set) var captureAttempts = HeyCyanCaptureAttemptLog()
    /// Blocks announced by the photo in flight, from its first block's header.
    private var photoBlockTotal: Int?
    /// A "Check again" is waiting for the glasses' answer.
    private var lockCheckPending = false

    // MARK: Settings (the diagnostics screen changes them)

    var captureStrategy: HeyCyanCaptureMachine.Strategy {
        get { capture.strategy }
        set { capture.strategy = newValue }
    }

    var photoQuality: HeyCyanPhotoQuality {
        get { capture.quality }
        set { capture.quality = newValue }
    }

    /// Which form of the read requests to send. Changing it never retries anything by itself.
    var requestForm: CaptureCommand.ReadForm {
        get { session.requestForm }
        set {
            session.requestForm = newValue
            microphone.heartbeatForm = newValue
        }
    }

    /// Encoded Opus packets from the glasses' microphone, 40 bytes each, as received.
    var onMicrophonePackets: (([Data]) -> Void)?
    var onMicrophoneProblem: ((String) -> Void)?
    /// The link went down.
    var onDisconnect: ((String?) -> Void)?

    // MARK: Internals

    private let transport: HeyCyanTransport
    private let clock: () -> TimeInterval
    private var assembler = CaptureFrameAssembler()
    private var session = HeyCyanSessionMachine()
    private var capture = HeyCyanCaptureMachine()
    private var microphone = HeyCyanMicrophoneStream()
    private var continuations: [HeyCyanCaptureMachine.RequestID: CheckedContinuation<Data, Error>] = [:]
    private var nextRequestID = 1
    private var ticker: Task<Void, Never>?
    private let autoTick: Bool
    private let isInUse: @MainActor (UUID) -> Bool
    private let isInForeground: @MainActor () -> Bool
    private let schedule: Scheduler
    private var reconnect = HeyCyanReconnect()
    private var reconnectTimer: (() -> Void)?
    /// Glasses picked in this run that have not connected since. A lost link to them is the pairing
    /// screen's business.
    private var newlyPicked: UUID?

    // For the report.
    private var connectsPressed = 0
    private var ownAttempts = 0
    private var failedWrites = 0
    private var lastWriteError: Int?
    private var heldByOthers: Int?

    /// Runs an action once after a delay, unless the closure it returns is called first.
    typealias Scheduler = @MainActor (_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> () -> Void

    /// The app's own timers.
    nonisolated static let wallClock: Scheduler = { seconds, action in
        let task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
        return { task.cancel() }
    }

    /// - Parameters:
    ///   - autoTick: run a 100 ms timer while connected. Tests pass false and call ``tick()``.
    ///   - isInUse: these are the chosen glasses, of the chosen family. Only then is a lost link tried
    ///     again.
    ///   - isInForeground: the app is on screen, which its Bluetooth needs.
    init(transport: HeyCyanTransport,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         autoTick: Bool = true,
         isInUse: @escaping @MainActor (UUID) -> Bool = { _ in false },
         isInForeground: @escaping @MainActor () -> Bool = { true },
         schedule: @escaping Scheduler = HeyCyanGlassesSession.wallClock) {
        self.transport = transport
        self.clock = clock
        self.autoTick = autoTick
        self.isInUse = isInUse
        self.isInForeground = isInForeground
        self.schedule = schedule
        transport.onEvent = { [weak self] event in self?.handle(event) }
        transport.onNotify = { [weak self] bytes in self?.receive(bytes) }
    }

    var isConnected: Bool { session.isReady }

    /// The transport, for the diagnostics screen's scan list.
    var transportForDiagnostics: HeyCyanTransport { transport }

    // MARK: - Connection (the wearer's press, then `HeyCyanReconnect`'s few tries)

    /// The pair the last connect was for.
    private var connectTarget: UUID?

    /// Whether the transport has a link, or is making one. A device that turned out not to be this
    /// family has been let go.
    private var holdsLink: Bool {
        switch session.phase {
        case .idle, .disconnected, .notThisFamily: return false
        case .connecting, .discovering, .opening, .ready: return true
        }
    }

    /// The wearer picked these glasses from the scan: the one thing stored about them.
    func remember(_ peripheralID: UUID) {
        Config.heyCyanPeripheralID = peripheralID.uuidString
        // Picked again while they are connected: nothing about them is new.
        if !(session.isReady && connectTarget == peripheralID) { newlyPicked = peripheralID }
    }

    /// Disconnect, and forget which glasses were picked.
    func forget() {
        disconnect()
        Config.heyCyanPeripheralID = nil
        connectTarget = nil
        newlyPicked = nil
    }

    /// Connect, at the wearer's request. If the link is lost after that, `HeyCyanReconnect` says whether
    /// it is tried again.
    func connect(to peripheralID: UUID) {
        follow(.connectAsked)
        // Already connecting or connected to this pair: the transport would ignore the request,
        // so resetting here would leave the link reading "connecting" with nothing coming.
        if connectTarget == peripheralID, holdsLink { return }
        // One link at a time. Ending the other pair's here also fails its photo in flight.
        if holdsLink { disconnect() }
        connectsPressed += 1
        attempt(peripheralID)
    }

    /// One attempt.
    private func attempt(_ peripheralID: UUID) {
        connectTarget = peripheralID
        lastConnect = .inProgress
        lockSource = .notYet
        lockChecks = 0
        lockCheckPending = false
        otherFamily = nil
        apply(session.handle(.connectRequested, at: clock()))
        assembler.reset()
        note("connecting to the chosen glasses")
        // First: with Bluetooth off the transport says so before it returns, and that stops the ticker.
        startTicker()
        transport.connect(peripheralID: peripheralID)
    }

    func disconnect() {
        follow(.ended)
        let wasLinked = session.phase != .idle && session.phase != .disconnected
        transport.disconnect()
        linkDown(reason: "disconnected by the wearer", endedByWearer: true)
        if wasLinked { lastConnect = .disconnectedByWearer }
    }

    // MARK: - Trying again

    private var reconnectConditions: HeyCyanReconnect.Conditions {
        HeyCyanReconnect.Conditions(
            isInUse: connectTarget.map { $0 != newlyPicked && isInUse($0) } ?? false,
            isInForeground: isInForeground(), bluetooth: bluetooth)
    }

    private func follow(_ event: HeyCyanReconnect.Event) {
        switch reconnect.handle(event, in: reconnectConditions) {
        case .nothing:
            break
        case .cancelTimer:
            stopReconnectTimer()
        case .wait(let seconds, let token):
            stopReconnectTimer()
            note("trying again in \(Int(seconds)) s")
            reconnectTimer = schedule(seconds) { [weak self] in
                self?.reconnectTimer = nil
                self?.follow(.timerFired(token: token))
            }
        case .connect:
            stopReconnectTimer()
            guard let connectTarget, !holdsLink else { return }
            ownAttempts += 1
            note("trying again")
            attempt(connectTarget)
        }
    }

    private func stopReconnectTimer() {
        reconnectTimer?()
        reconnectTimer = nil
    }

    /// Ask the glasses once more whether they are still locked (after the wearer returns).
    func reprobeLock() {
        lockChecks += 1
        lockCheckPending = true
        apply(session.handle(.reprobeLock, at: clock()))
    }

    // MARK: - Capture

    func capturePhoto() async throws -> Data {
        let started = clock()
        let quality = capture.quality.rawValue
        let strategy = "\(capture.strategy)"
        photoBlockTotal = nil
        do {
            let data = try await requestPhoto()
            captureAttempts.record(HeyCyanCaptureAttempt(quality: quality, strategy: strategy, blocks: photoBlockTotal,
                                                         seconds: clock() - started, outcome: .photo(bytes: data.count)))
            return data
        } catch {
            // The case name of a typed error only, never an error's text.
            let reason = (error as? HeyCyanCaptureError).map { "\($0)" } ?? "other"
            captureAttempts.record(HeyCyanCaptureAttempt(quality: quality, strategy: strategy, blocks: photoBlockTotal,
                                                         seconds: clock() - started, outcome: .failed(reason: reason)))
            throw error
        }
    }

    private func requestPhoto() async throws -> Data {
        let id = nextRequestID
        nextRequestID += 1
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                continuations[id] = continuation
                runCapture(.request(id))
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.runCapture(.cancel(id)) }
        }
    }

    // MARK: - Microphone

    enum MicrophoneError: Error, Equatable, LocalizedError {
        case notConnected
        case cameraBusy

        var errorDescription: String? {
            switch self {
            case .notConnected: return String(localized: "The glasses aren't connected.")
            case .cameraBusy: return String(localized: "The glasses are taking a photo. Try again when it's done.")
            }
        }
    }

    func startMicrophone() throws {
        guard session.isReady else { throw MicrophoneError.notConnected }
        guard !capture.isBusy else { throw MicrophoneError.cameraBusy }
        apply(microphone.start(at: clock()))
        microphonePackets = 0
        syncMicrophone()
    }

    func stopMicrophone() {
        apply(microphone.stop(at: clock()))
        session.noteVoiceReleased()
        syncMicrophone()
    }

    // MARK: - Time

    /// Advance every machine to now. The ticker calls this every 100 ms while connected.
    func tick() {
        let now = clock()
        if assembler.expireStale(at: now) { note("a partial frame went stale and was dropped") }
        apply(session.handle(.tick, at: now))
        apply(microphone.tick(at: now))
        syncMicrophone()
        runCapture(.tick)
    }

    // MARK: - Transport events

    private func handle(_ event: HeyCyanTransportEvent) {
        let now = clock()
        switch event {
        case .bluetooth(let state):
            guard state != bluetooth else { return }
            bluetooth = state
            note("Bluetooth: \(state.rawValue)")
            follow(.bluetoothChanged)
        case .heldByOthers(let count):
            heldByOthers = count
        case .leftForeground:
            follow(.leftForeground)
        case .returnedToForeground:
            follow(.returnedToForeground)
        case .writeFailed(let code):
            failedWrites += 1
            lastWriteError = code
            note("write failed: \(code)")
        case .connecting:
            note("link: connecting")
        case .connected:
            note("link: connected")
            apply(session.handle(.linkConnected, at: now))
        case .services(let uuids):
            note("services: " + uuids.joined(separator: ", "))
            let family = GlassesServiceHint.family(for: uuids)
            otherFamily = family == .heyCyan ? nil : family
        case .serialServiceMissing:
            note("no serial service: not this protocol family")
            apply(session.handle(.serialServiceMissing, at: now))
            stopTicker()
            follow(.lost(mayRetry: false))
        case .serialChannelReady(let type, let length):
            writeType = type
            maximumWriteLength = length
            note("serial channel ready, \(type.rawValue), maximum write \(length) bytes")
            apply(session.handle(.maximumWriteLength(length), at: now))
            apply(session.handle(.serialChannelReady, at: now))
        case .deviceInformation(let firmware, let hardware, let software):
            apply(session.handle(.deviceInformation(firmware: firmware, hardware: hardware, software: software), at: now))
            deviceInformation = [firmware.map { "firmware \($0)" }, hardware.map { "hardware \($0)" },
                                 software.map { "software \($0)" }].compactMap { $0 }.joined(separator: ", ")
        case .disconnected(let reason):
            linkDown(reason: reason)
        }
    }

    private func linkDown(reason: String?, endedByWearer: Bool = false) {
        // The wearer's disconnect and the transport's own report of it arrive one after the other.
        guard session.phase != .disconnected, session.phase != .idle else { return }
        let mayRetry = session.phase != .notThisFamily
        // "Not this family" stays the answer.
        if mayRetry { lastConnect = session.phase == .ready ? .droppedAfterReady : .droppedBeforeReady }
        lockCheckPending = false
        let now = clock()
        assembler.reset()
        microphone.disconnected()
        apply(session.handle(.disconnected, at: now))
        runCapture(.disconnected)
        syncMicrophone()
        stopTicker()
        note("link down" + (reason.map { ": \($0)" } ?? ""))
        onDisconnect?(reason)
        // Last, when everything that was in flight has failed. The wearer's own disconnect has already
        // said that nothing is owed.
        if !endedByWearer { follow(.lost(mayRetry: mayRetry)) }
    }

    // MARK: - Inbound

    private func receive(_ bytes: [UInt8]) {
        let now = clock()
        for output in assembler.append(bytes, at: now) {
            switch output {
            case .unframed(let stray):
                log.record(.received, HeyCyanFrameLog.describeUnframed(stray), at: now)
            case .frame(let packet, let crcMatches):
                log.record(.received, HeyCyanFrameLog.describe(packet, crcMatches: crcMatches), at: now)
                route(CaptureNotification.from(packet), at: now)
            }
        }
    }

    private func route(_ notification: CaptureNotification, at now: TimeInterval) {
        apply(session.handle(.notification(notification), at: now))
        switch notification {
        case .control(let reply):
            runCapture(.controlReply(reply))
        case .photoBlock(let block):
            photoBlockTotal = Int(block.total)
            runCapture(.block(block))
        case .microphone(let frame):
            apply(microphone.receive(frame, at: now))
            syncMicrophone()
        default:
            break
        }
    }

    // MARK: - Effects

    private func apply(_ effects: [HeyCyanSessionMachine.Effect]) {
        for effect in effects {
            switch effect {
            case .send(let command): send(command)
            case .reportLock(let message): lockNotice = message
            case .photoTaken: runCapture(.photoTaken)
            case .voiceActivated: note("glasses voice mode on")
            case .voiceWindowEnded: note("glasses voice mode ended")
            case .lockChanged(let state):
                lock = state
                lockSource = lockCheckPending ? .checkAgain : .reply
                lockCheckPending = false
            case .phaseChanged(let next):
                phase = next
                if next == .ready {
                    lastConnect = .ready
                    newlyPicked = nil
                    follow(.ready)
                }
                if next == .notThisFamily { lastConnect = .notThisFamily }
            case .connectTimedOut:
                transport.disconnect()
                linkDown(reason: "connect timed out")
            }
        }
        battery = session.battery
        version = session.version
        capability = session.capability
        lastEvent = session.lastEvent
    }

    private func apply(_ effects: [HeyCyanMicrophoneStream.Effect]) {
        for effect in effects {
            switch effect {
            case .send(let command): send(command)
            case .audio(let packets):
                microphonePackets += packets.count
                onMicrophonePackets?(packets)
            case .failedToStart:
                note("microphone: no audio within 3 s")
                onMicrophoneProblem?(String(localized: "The glasses' microphone didn't start."))
            case .stalled:
                note("microphone: stalled")
                onMicrophoneProblem?(String(localized: "The glasses' microphone stopped sending audio."))
            case .resumed:
                note("microphone: resumed")
            }
        }
    }

    private func runCapture(_ input: HeyCyanCaptureMachine.Input) {
        capture.conditions = HeyCyanCaptureMachine.Conditions(
            isConnected: session.isReady,
            isLocked: session.lock == .locked,
            microphoneStreamOpen: microphone.isOpen,
            transferMode: session.transferMode,
            glassesVoiceActive: session.glassesVoiceActive,
            photoBlockedUntil: microphone.photoBlockedUntil
        )
        for effect in capture.handle(input, at: clock()) {
            switch effect {
            case .send(let command):
                if command == .control(.setMode(.speechRecognitionStop)) { session.noteVoiceReleased() }
                send(command)
            case .note(let text):
                note(text)
            case .finished(let id, let result):
                guard let continuation = continuations.removeValue(forKey: id) else { continue }
                switch result {
                case .success(let data):
                    note("photo complete, \(data.count) bytes")
                    continuation.resume(returning: data)
                case .failure(let error):
                    note("photo failed: \(error)")
                    continuation.resume(throwing: error)
                }
            }
        }
        captureInProgress = capture.isBusy || capture.queuedCount > 0
    }

    private func syncMicrophone() {
        microphoneOpen = microphone.isOpen
    }

    /// The one write path. Every frame is checked against the do-not-send list here, whatever
    /// built it.
    private func send(_ command: CaptureCommand) {
        let now = clock()
        do {
            let packet = try command.packet()
            log.record(.sent, HeyCyanFrameLog.describe(packet), at: now)
            transport.write(frame: packet.encoded)
        } catch {
            log.record(.refused, "refused \(command.opcode): \(error)", at: now)
        }
    }

    private func note(_ text: String) {
        log.record(.note, text, at: clock())
    }

    private func startTicker() {
        guard autoTick, ticker == nil else { return }
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                self?.tick()
            }
        }
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }

    func clearLog() { log.clear() }
}

// MARK: - Readings for the glasses screens and the report (Plan OC)

extension HeyCyanGlassesSession {

    /// The link as the family-aware status reads it.
    var linkReading: HeyCyanLinkReading {
        HeyCyanLinkReading(hasChosenGlasses: Config.heyCyanPeripheralID != nil, phase: phase, lock: lock,
                           microphoneOpen: microphoneOpen, batteryLevel: battery.map { Int($0.level) },
                           bluetooth: bluetooth, otherFamily: otherFamily)
    }

    /// Connect the remembered pair, once. Nothing when no pair has been chosen.
    @discardableResult
    func connectRemembered() -> Bool {
        guard let stored = Config.heyCyanPeripheralID, let id = UUID(uuidString: stored) else { return false }
        connect(to: id)
        return true
    }

    /// The support report's HeyCyan section, read now.
    func reportRecord(cameraIsTheseGlasses: Bool) -> HeyCyanReportRecord {
        HeyCyanReportRecord(
            cameraIsTheseGlasses: cameraIsTheseGlasses, phase: phase, lock: lock, lockSource: lockSource,
            lockChecks: lockChecks, version: version, deviceInformation: deviceInformation, battery: battery,
            modelByte: capability?.model, maximumWriteLength: maximumWriteLength, writeType: writeType?.rawValue,
            lastConnect: lastConnect, captures: captureAttempts.attempts, frameLog: log.entries,
            bluetooth: bluetooth, connectsPressed: connectsPressed, ownAttempts: ownAttempts,
            openingSent: session.openingSent.count, openingAnswered: session.openingAnswered.count,
            failedWrites: failedWrites, lastWriteError: lastWriteError, heldByOthers: heldByOthers)
    }
}
#endif
