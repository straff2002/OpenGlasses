#if !AVENKIN_PHONE_ONLY
import Combine
import Foundation
import UIKit

/// One connection to EYEVUE glasses: the transport, the frame assemblers and the pure state machines, wired
/// together (Plan OZ). The decisions are in the machines, and trying a lost link again is `HeyCyanReconnect`'s,
/// whose rules are the same for every pair this app connects itself.
///
/// It owns nothing of Meta's: `AppState.isConnected` describes Meta's link only.
@MainActor
final class EyevueGlassesSession: ObservableObject {

    @Published private(set) var phase: EyevueLinkPhase = .idle
    @Published private(set) var battery: EyevueBattery?
    @Published private(set) var versions: EyevueVersions?
    @Published private(set) var bluetooth = EyevueBluetoothState.unknown
    /// The family the connected device belongs to instead, when it is one the app knows.
    @Published private(set) var otherFamily: GlassesFamily?
    @Published private(set) var captureInProgress = false
    @Published private(set) var microphoneOpen = false
    @Published private(set) var microphonePackets = 0
    @Published private(set) var microphoneDecoded = 0
    @Published private(set) var microphoneProblem: String?
    @Published private(set) var log = HeyCyanFrameLog()

    /// The least time between two writes.
    static let writeGap: TimeInterval = 0.05
    private static let attemptsKept = 10

    private let transport: EyevueTransport
    private let clock: () -> TimeInterval
    private let autoTick: Bool
    private let isInUse: @MainActor (UUID) -> Bool
    private let isInForeground: @MainActor () -> Bool
    private let schedule: HeyCyanGlassesSession.Scheduler

    private var commandFrames = EyevueFrameAssembler(.command)
    private var photoFrames = EyevueFrameAssembler(.photo)
    private var session = EyevueSessionMachine()
    private var capture = EyevueCaptureMachine()
    private var microphone = EyevueMicrophoneStream()
    private var decoder: OpusPacketDecoder?
    private var outbox: [EyevueCommand] = []
    private var nextWriteAt: TimeInterval = 0
    private var continuations: [EyevueCaptureMachine.RequestID: CheckedContinuation<Data, Error>] = [:]
    private var nextRequestID = 1
    private var ticker: Task<Void, Never>?
    private var reconnect = HeyCyanReconnect()
    private var reconnectTimer: (() -> Void)?
    /// The pair the last connect was for.
    private var connectTarget: UUID?
    /// Glasses picked in this run that have not connected since. A lost link to them is the pairing
    /// screen's business.
    private var newlyPicked: UUID?

    // For the report.
    private var lastConnect: EyevueConnectOutcome?
    private var connectsPressed = 0
    private var ownAttempts = 0
    private var heldByOthers: Int?
    private var photoChannel: Bool?
    private var failedWrites = 0
    private var lastWriteError: Int?
    private var captures: [EyevueCaptureAttempt] = []

    /// - Parameters:
    ///   - autoTick: run a 100 ms timer while connected. Tests pass false and call ``tick()``.
    ///   - isInUse: these are the chosen glasses, of the chosen family. Only then is a lost link tried again.
    init(transport: EyevueTransport,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         autoTick: Bool = true,
         isInUse: @escaping @MainActor (UUID) -> Bool = { _ in false },
         isInForeground: @escaping @MainActor () -> Bool = { true },
         schedule: @escaping HeyCyanGlassesSession.Scheduler = HeyCyanGlassesSession.wallClock) {
        self.transport = transport
        self.clock = clock
        self.autoTick = autoTick
        self.isInUse = isInUse
        self.isInForeground = isInForeground
        self.schedule = schedule
        transport.onEvent = { [weak self] event in self?.handle(event) }
        transport.onNotify = { [weak self] channel, bytes in self?.receive(bytes, on: channel) }
    }

    /// The one session the app holds, shared by the camera and the screens, so that a test photo and an app
    /// capture can never run on two links at once.
    static let shared = EyevueGlassesSession(
        transport: EyevueBLETransport(),
        isInUse: { GlassesFamily.chosen == .eyevue && Config.eyevuePeripheralID == $0.uuidString },
        isInForeground: { UIApplication.shared.applicationState != .background })

    /// The transport, for the screens' scan list.
    var bleTransport: EyevueBLETransport? { transport as? EyevueBLETransport }

    var isConnected: Bool { session.isReady }

    // MARK: - Connection

    private var holdsLink: Bool {
        switch session.phase {
        case .idle, .disconnected, .notThisFamily: return false
        case .connecting, .discovering, .opening, .ready: return true
        }
    }

    /// The wearer picked these glasses from the scan. The name is kept because it is also their name as a
    /// Bluetooth audio device, which is how the microphone setting finds them.
    func remember(_ peripheralID: UUID, name: String) {
        Config.eyevuePeripheralID = peripheralID.uuidString
        Config.eyevueGlassesName = name
        // Picked again while they are connected: nothing about them is new.
        if !(session.isReady && connectTarget == peripheralID) { newlyPicked = peripheralID }
    }

    /// Disconnect, and forget which glasses were picked.
    func forget() {
        disconnect()
        Config.eyevuePeripheralID = nil
        Config.eyevueGlassesName = nil
        connectTarget = nil
        newlyPicked = nil
    }

    func connect(to peripheralID: UUID) {
        follow(.connectAsked)
        // Already connecting or connected to this pair: the transport would ignore the request.
        if connectTarget == peripheralID, holdsLink { return }
        // One link at a time. Ending the other pair's here also fails its photo in flight.
        if holdsLink { disconnect() }
        connectsPressed += 1
        attempt(peripheralID)
    }

    /// Connect the remembered pair, once. False when no pair has been chosen.
    @discardableResult
    func connectRemembered() -> Bool {
        guard let id = Config.eyevuePeripheralID.flatMap(UUID.init(uuidString:)) else { return false }
        connect(to: id)
        return true
    }

    func disconnect() {
        follow(.ended)
        let wasLinked = holdsLink
        transport.disconnect()
        linkDown(reason: "disconnected by the wearer", endedByWearer: true)
        if wasLinked { lastConnect = .disconnectedByWearer }
    }

    private func attempt(_ peripheralID: UUID) {
        connectTarget = peripheralID
        lastConnect = .inProgress
        otherFamily = nil
        photoChannel = nil
        commandFrames.reset()
        photoFrames.reset()
        outbox.removeAll()
        apply(session.handle(.connectRequested, at: clock()))
        note("connecting to the chosen glasses")
        // First: with Bluetooth off the transport says so before it returns, and that stops the ticker.
        startTicker()
        transport.connect(peripheralID: peripheralID)
    }

    private func linkDown(reason: String?, endedByWearer: Bool = false) {
        // The wearer's disconnect and the transport's own report of it arrive one after the other.
        guard holdsLink else { return }
        lastConnect = session.phase == .ready ? .droppedAfterReady : .droppedBeforeReady
        outbox.removeAll()
        microphone.disconnected()
        microphoneOpen = false
        apply(session.handle(.disconnected, at: clock()))
        runCapture(.disconnected)
        stopTicker()
        note("link down" + (reason.map { ": \($0)" } ?? ""))
        // Last, when everything in flight has failed.
        if !endedByWearer { follow(.lost(mayRetry: true)) }
    }

    // MARK: - Trying again

    private func follow(_ event: HeyCyanReconnect.Event) {
        let conditions = HeyCyanReconnect.Conditions(
            isInUse: connectTarget.map { $0 != newlyPicked && isInUse($0) } ?? false,
            isInForeground: isInForeground(), bluetooth: bluetooth)
        switch reconnect.handle(event, in: conditions) {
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
            attempt(connectTarget)
        }
    }

    private func stopReconnectTimer() {
        reconnectTimer?()
        reconnectTimer = nil
    }

    // MARK: - Photos

    func capturePhoto() async throws -> Data {
        let started = clock()
        do {
            guard isConnected else { throw EyevueCaptureError.notConnected }
            guard photoChannel == true else { throw EyevueCaptureError.noPhoto }
            let photo = try await requestPhoto()
            record(.photo(bytes: photo.count), since: started)
            return photo
        } catch {
            record(.failed(reason: (error as? EyevueCaptureError).map { "\($0)" } ?? "other"), since: started)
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

    private func record(_ outcome: EyevueCaptureAttempt.Outcome, since started: TimeInterval) {
        captures.append(EyevueCaptureAttempt(blocks: capture.lastBlocks, seconds: clock() - started, outcome: outcome))
        if captures.count > Self.attemptsKept { captures.removeFirst() }
    }

    private func runCapture(_ input: EyevueCaptureMachine.Input) {
        capture.conditions = EyevueCaptureMachine.Conditions(
            isConnected: session.isReady, microphoneOpen: microphone.isOpen,
            photoBlockedUntil: microphone.photoBlockedUntil)
        for effect in capture.handle(input, at: clock()) {
            switch effect {
            case .send(let command): send(command)
            case .note(let text): note(text)
            case .finished(let id, let result):
                continuations.removeValue(forKey: id)?.resume(with: result)
            }
        }
        if captureInProgress != capture.isBusy { captureInProgress = capture.isBusy }
    }

    // MARK: - Microphone

    /// Start counting what the glasses' own microphone sends. Nothing is recorded or played.
    func startMicrophone() {
        guard isConnected, !capture.isBusy, !microphone.isOpen else { return }
        microphonePackets = 0
        microphoneDecoded = 0
        microphoneProblem = nil
        decoder = OpusPacketDecoder()
        apply(microphone.start(at: clock()))
    }

    func stopMicrophone() {
        apply(microphone.stop(at: clock()))
        decoder = nil
    }

    // MARK: - Time

    /// Advance everything to now. The ticker calls this every 100 ms while connected.
    func tick() {
        let now = clock()
        apply(session.handle(.tick, at: now))
        apply(microphone.tick(at: now))
        runCapture(.tick)
        flush()
    }

    private func startTicker() {
        guard autoTick, ticker == nil else { return }
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
                self?.tick()
            }
        }
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }

    // MARK: - From the glasses

    private func handle(_ event: EyevueTransportEvent) {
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
        case .connecting:
            note("link: connecting")
        case .connected:
            note("link: connected")
            apply(session.handle(.linkConnected, at: now))
        case .services(let uuids):
            note("services: " + uuids.joined(separator: ", "))
            let family = GlassesServiceHint.family(for: uuids)
            otherFamily = family == .eyevue ? nil : family
        case .serviceMissing:
            note("no EYEVUE service: another kind of device")
            apply(session.handle(.serviceMissing, at: now))
            lastConnect = .notThisFamily
            stopTicker()
            follow(.lost(mayRetry: false))
        case .channelReady(let photos):
            photoChannel = photos
            note("channel ready" + (photos ? "" : ", with no photo channel"))
            apply(session.handle(.channelReady, at: now))
        case .writeFailed(let code):
            failedWrites += 1
            lastWriteError = code
            note("write failed: \(code)")
        case .disconnected(let reason):
            linkDown(reason: reason)
        }
    }

    private func receive(_ bytes: [UInt8], on channel: EyevueChannel) {
        let now = clock()
        let outputs = channel == .command ? commandFrames.append(bytes, at: now) : photoFrames.append(bytes, at: now)
        for output in outputs {
            switch output {
            case .skipped(let count):
                note("\(count) byte(s) outside any frame")
            case .frame(let frame):
                // Fifty audio packets a second would push everything else out of the log.
                if channel == .photo || frame.command != 0x46 {
                    log.record(.received, EyevueFrameLog.describe(frame, on: channel), at: now)
                }
                if channel == .photo {
                    runCapture(.photoFrame(frame))
                } else {
                    route(EyevueNotification.from(frame), at: now)
                }
            }
        }
    }

    private func route(_ notification: EyevueNotification, at now: TimeInterval) {
        if case .audio(let packet) = notification {
            return apply(microphone.receive(packet, at: now))
        }
        if case .photoAnswered(let accepted) = notification { runCapture(.answered(accepted: accepted)) }
        apply(session.handle(.notification(notification), at: now))
        battery = session.battery
        versions = session.versions
    }

    // MARK: - Effects

    private func apply(_ effects: [EyevueSessionMachine.Effect]) {
        for effect in effects {
            switch effect {
            case .send(let command):
                send(command)
            case .phaseChanged(let next):
                phase = next
                battery = session.battery
                versions = session.versions
                if next == .ready {
                    lastConnect = .ready
                    newlyPicked = nil
                    follow(.ready)
                }
            case .connectTimedOut:
                transport.disconnect()
                linkDown(reason: "connect timed out")
            }
        }
    }

    private func apply(_ effects: [EyevueMicrophoneStream.Effect]) {
        for effect in effects {
            switch effect {
            case .send(let command):
                send(command)
            case .audio(let packet):
                microphonePackets += 1
                if decoder?.decode(packet) != nil { microphoneDecoded += 1 }
            case .failedToStart:
                note("microphone: no audio")
                microphoneProblem = String(localized: "The glasses' microphone didn't start.")
            case .stalled:
                note("microphone: stalled")
                microphoneProblem = String(localized: "The glasses' microphone stopped sending audio.")
            }
        }
        if microphoneOpen != microphone.isOpen { microphoneOpen = microphone.isOpen }
    }

    private func send(_ command: EyevueCommand) {
        outbox.append(command)
        flush()
    }

    /// The one write path: one frame at a time, spaced out, and only the commands on the allowed list,
    /// whatever built them.
    private func flush() {
        let now = clock()
        guard now >= nextWriteAt, !outbox.isEmpty else { return }
        let frame = outbox.removeFirst().frame
        guard EyevueCommand.mayWrite(frame) else {
            log.record(.refused, EyevueFrameLog.describe(frame, on: .command), at: now)
            return
        }
        nextWriteAt = now + Self.writeGap
        log.record(.sent, EyevueFrameLog.describe(frame, on: .command), at: now)
        transport.write(frame: frame.encoded)
    }

    private func note(_ text: String) { log.record(.note, text, at: clock()) }

    func clearLog() { log.clear() }

    // MARK: - Readings

    /// The link as the glasses screens read it.
    var linkReading: EyevueLinkReading {
        EyevueLinkReading(hasChosenGlasses: Config.eyevuePeripheralID != nil, phase: phase,
                          batteryLevel: battery?.level, bluetooth: bluetooth, otherFamily: otherFamily)
    }

    /// The support report's EYEVUE section, read now.
    func reportRecord(cameraIsTheseGlasses: Bool) -> EyevueReportRecord {
        EyevueReportRecord(
            cameraIsTheseGlasses: cameraIsTheseGlasses, phase: phase, lastConnect: lastConnect, bluetooth: bluetooth,
            connectsPressed: connectsPressed, ownAttempts: ownAttempts, heldByOthers: heldByOthers,
            openingSent: session.openingSent.count, openingAnswered: session.openingAnswered.count,
            versions: versions, project: session.project, abilities: session.abilities, battery: battery,
            photoChannel: photoChannel, failedWrites: failedWrites, lastWriteError: lastWriteError,
            microphonePackets: microphonePackets, microphoneDecoded: microphoneDecoded,
            captures: captures, frameLog: log.entries)
    }
}
#endif
