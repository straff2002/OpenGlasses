import Foundation
import UIKit

/// GPT-Live behind `RealtimeProviderSession`, beside the Gemini and JSON services (Plan OQ).
///
/// OpenAI's session can't be resumed, so each connection is a new `GPTLiveSessionService`; this
/// object is what stays the same across them. The conversation itself is carried over by the app's
/// own handover (`LiveRecoveryDriver`), which arrives through `configure`.
@MainActor
final class GPTLiveBackend {
    /// What it is built on, so a test can replace all of it.
    struct Seams {
        var transport: @MainActor () -> GPTLiveMediaTransport = { GPTLiveWebRTCTransport(capturesMicrophone: true) }
        var http: GPTLiveSessionService.HTTP?
        var gate: GPTLiveSessionService.Gate?
        var schedule: GPTLiveSessionService.Schedule = GPTLiveSessionService.runLater
        var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        /// The live preset the wearer chose.
        var presetID: () -> String = { Config.activeLiveAIMode.id }
    }

    /// The tools that hand the model one still picture, which this connection has no way to carry.
    static let stillPictureTools: Set<String> = ["look_closely"]

    /// The longest a stopped reply can keep the model silent. One that never says it has ended must
    /// not silence the next.
    static let silenceLimit: TimeInterval = 8

    static var noCameraLine: String { String(localized: "This conversation has no camera view.") }
    static var contentLine: String { String(localized: "OpenAI ended this conversation.") }

    var onTurnComplete: (() -> Void)?
    var onInterrupted: (() -> Void)?
    var onDisconnected: ((String?) -> Void)?
    var onInputTranscription: ((String) -> Void)?
    var onUserSpeechStarted: (() -> Void)?
    var onOutputTranscription: ((String) -> Void)?
    var onReconnected: (() -> Void)?
    var onReconnectExhausted: (() -> Void)?
    var onToolCall: ((GPTLiveFunctionCall) -> Void)?
    /// A line for the wearer about the session itself, never for the model.
    var onSpokenNotice: ((String) -> Void)?

    /// The app's tool instructions. The model that talks never calls a tool, so they go to the one
    /// that does. Set before `configure`.
    var toolRules = ""
    var cameraSource: GPTLiveCameraSource?

    private(set) var connectionState: RealtimeConnectionState = .disconnected
    private(set) var reconnecting = false
    var isModelSpeaking: Bool { turns.isModelSpeaking }
    var isUserSpeaking: Bool { turns.isWearerSpeaking }
    var videoFramesSent: Int { earlierFrames + (camera?.framesSent ?? 0) }

    private let model: RealtimeModelConfig
    private let seams: Seams
    private var service: GPTLiveSessionService?
    private var transport: GPTLiveMediaTransport?
    private var camera: GPTLiveCamera?
    private var recorder: GPTLiveSessionFigures.Recorder?
    private var turns = GPTLiveTurnMapper()

    private var instruction = ""
    /// What the running session has been told, so a reconfigure sends only what is new.
    private var told = ""
    /// The camera paragraph the running session was last sent.
    private var cameraStatement: String?
    /// The last recovered conversation. The manager repeats it, unmarked, in every later instruction.
    private var handover = ""
    private var tools: [[String: Any]] = []
    private var capabilities: [GPTLivePromptComposer.Capability] = []

    private var starting: CheckedContinuation<Bool, Never>?
    private var isStarting = false
    private var isStopped = true
    private var lastEnd: GPTLiveSessionMachine.EndReason?
    private var cancelRetry: (() -> Void)?
    private var isMuted = false
    /// Set while a stopped reply is silenced: ends the wait to hear the model again.
    private var cancelSilenceLimit: (() -> Void)?
    private var videoRefused = false
    private var hasSaidNoCamera = false
    private var hasSaidLocked = false
    private var earlierFrames = 0
    private var sentCommands = 0

    /// Sessions saying goodbye. Their last message carries the final cost, so they outlive the
    /// conversation by a moment.
    private static var closing: [ObjectIdentifier: GPTLiveSessionService] = [:]

    init(model: RealtimeModelConfig, seams: Seams = Seams()) {
        self.model = model
        self.seams = seams
    }

    // MARK: - Configuration

    /// `declarations` are the app's tools in the OpenAI Realtime shape. `recovered` is the part of
    /// `systemInstruction` that hands an earlier conversation over, which no later session is told again.
    func configure(systemInstruction: String, declarations: [[String: Any]], recovered: String?) {
        let offered = declarations.filter { !Self.stillPictureTools.contains($0["name"] as? String ?? "") }
        tools = GPTLiveSessionRequest.responsesTools(from: offered)
        capabilities = GPTLivePromptComposer.capabilities(from: offered)
        let bringsHandover = recovered?.isEmpty == false
        if let recovered, bringsHandover { handover = recovered }
        instruction = systemInstruction
        if !handover.isEmpty {
            instruction = systemInstruction.replacingOccurrences(of: "\n\n" + handover, with: "")
        }
        guard connectionState == .ready else {
            // Not connected yet, so an earlier conversation can only come in with the start.
            if service == nil, bringsHandover { instruction = systemInstruction }
            return
        }
        send(.updateBackend(instructions: backendInstructions, tools: tools, model: nil, eventID: nextID()))
        let statement = GPTLiveCameraNotes.statement(in: GPTLiveInstructionBudget.paragraphs(systemInstruction))
        let added = GPTLiveInstructionBudget.added(in: systemInstruction, since: told).filter { $0 != statement }
        told += "\n\n" + added.joined(separator: "\n\n")
        instruct(added.joined(separator: "\n\n"))
        tellCamera(statement)
    }

    /// A session with no camera track was told it has no view, which nothing here changes.
    private func tellCamera(_ statement: String?) {
        guard let camera, let statement, statement != cameraStatement else { return }
        cameraStatement = statement
        instruct(GPTLiveCameraNotes.update(statement, view: camera.view))
    }

    private var backendInstructions: String {
        GPTLivePromptComposer.backend(toolRules: toolRules) + PromptInjectionPolicy.systemPromptPolicy
    }

    // MARK: - Connecting

    /// True once the session has started. On false, `connectionState` holds the reason.
    func connect() async -> Bool {
        guard service == nil else { return connectionState == .ready }
        isStopped = false
        return await open()
    }

    private func open() async -> Bool {
        let takesVideo = GPTLiveModel.takesVideo(model.model) && cameraSource != nil
        let cameraIsOn = takesVideo && cameraSource?.state().isOn == true
        let presetID = seams.presetID()
        let view: GPTLivePromptComposer.Camera = takesVideo ? (cameraIsOn ? .on : .off) : .none
        let start = GPTLivePromptComposer.start(instruction: instruction, modeID: presetID,
                                                capabilities: capabilities, camera: view)
        told = instruction
        cameraStatement = GPTLiveCameraNotes.statement(in: GPTLiveInstructionBudget.paragraphs(instruction))
        let delegation = GPTLiveSessionRequest.Delegation.responses(
            model: model.gptLiveBackendModel, instructions: backendInstructions, tools: tools)
        let request = GPTLiveSessionRequest(apiKey: model.apiKey, model: model.model, instructions: start.text,
                                            voice: model.voice, eagerness: LiveWatchPolicy.eagerness(presetID),
                                            delegation: delegation)

        let transport = seams.transport()
        let service = GPTLiveSessionService(transport: transport, http: seams.http, gate: seams.gate,
                                            schedule: seams.schedule)
        self.transport = transport
        self.service = service
        turns = GPTLiveTurnMapper()
        videoRefused = false
        lastEnd = nil
        isStarting = true
        connectionState = .connecting
        listen(to: service)
        do {
            try await service.start(request, offersVideo: takesVideo)
        } catch {
            guard self.service === service else { return false }
            fail(GPTLiveConnectionCheck.message(for: error))
            return false
        }
        let started = await waitUntilStarted(service)
        guard started, self.service === service else { return false }
        begin(transport, overflow: start.overflow, takesVideo: takesVideo, cameraIsOn: cameraIsOn)
        return true
    }

    private func waitUntilStarted(_ service: GPTLiveSessionService) async -> Bool {
        switch service.phase {
        case .ready: return true
        case .closed: return false
        default: return await withCheckedContinuation { starting = $0 }
        }
    }

    /// The session is running: everything that had to wait for that goes now.
    private func begin(_ transport: GPTLiveMediaTransport, overflow: [String], takesVideo: Bool, cameraIsOn: Bool) {
        isStarting = false
        connectionState = .ready
        instruct(overflow.joined(separator: "\n\n"))
        if isMuted { setMuted(true, force: true) }
        guard takesVideo, let cameraSource else { return }
        guard !videoRefused else {
            instruct(GPTLivePromptComposer.cameraOffLine)
            if cameraIsOn, !hasSaidNoCamera {
                hasSaidNoCamera = true
                onSpokenNotice?(Self.noCameraLine)
            }
            return
        }
        let camera = GPTLiveCamera(source: cameraSource, transport: transport, startsOn: cameraIsOn,
                                   hasSaidLocked: hasSaidLocked, schedule: seams.schedule, clock: seams.clock)
        camera.onNote = { [weak self] in self?.instruct($0) }
        camera.onSay = { [weak self] in
            self?.hasSaidLocked = true
            self?.onSpokenNotice?($0)
        }
        self.camera = camera
        camera.start()
    }

    private func listen(to service: GPTLiveSessionService) {
        let record = GPTLiveSessionFigures.Recorder()
        service.onSessionReport = { [weak self, weak service] report in
            guard let self, let service, self.service === service else { return }
            self.reported(report)
        }
        service.onTurn = { [weak self, weak service] turn in
            guard let self, let service, self.service === service else { return }
            // Before the turn is passed on: the reply check may stop it again as it ends.
            if case .model = turn { self.endSilence() }
            self.deliver(self.turns.ended(turn))
        }
        service.onFragment = { [weak self, weak service] speaker, text in
            guard let self, let service, self.service === service else { return }
            if speaker == .wearer, !self.turns.isWearerSpeaking { self.endSilence() }
            self.deliver(self.turns.fragment(speaker, text))
        }
        service.onToolCall = { [weak self, weak service] call in
            guard let self, let service, self.service === service else { return }
            self.onToolCall?(call)
        }
        service.onEvent = { record.note($0) }
        service.onEnd = { [weak self, weak service] reason in
            guard let service else { return }
            Self.closing[ObjectIdentifier(service)] = nil
            let isCurrent = self?.service === service
            let frames = isCurrent ? self?.camera?.framesSent : record.framesAtStop
            record.finish(reason: reason, videoAccepted: service.videoAccepted,
                          confirmed: service.finalUsageConfirmed, framesSent: frames ?? 0)
            if isCurrent { self?.ended(reason) }
        }
        recorder = record
    }

    private func reported(_ report: GPTLiveSessionMachine.Report) {
        switch report {
        case .ready:
            connectionState = .ready
            starting?.resume(returning: true)
            starting = nil
        case .videoUnavailable: videoRefused = true
        case .awake: camera?.sessionResumed()
        case .standby, .lost, .ended: break
        }
    }

    // MARK: - Ending

    /// Returns at once. OpenAI's goodbye, with the final cost, is waited for in the background.
    func disconnect() {
        isStopped = true
        cancelRetry?()
        cancelRetry = nil
        reconnecting = false
        connectionState = .disconnected
        guard let service else { return }
        recorder?.framesAtStop = camera?.framesSent ?? 0
        transport?.stopAudio()
        drop()
        Self.closing[ObjectIdentifier(service)] = service
        service.stop()
        finishStarting(false)
    }

    private func ended(_ reason: GPTLiveSessionMachine.EndReason) {
        lastEnd = reason
        guard !isStarting else {
            return fail(GPTLiveConnectionCheck.problem(for: reason, started: false))
        }
        drop()
        connectionState = .disconnected
        if GPTLiveRecovery.shouldRetry(attempt: 1, reason: reason) {
            // Set first: the manager reads it to tell a pause from an end.
            reconnecting = true
            onDisconnected?(nil)
            retry(attempt: 1)
            return
        }
        if reason == .content { onSpokenNotice?(Self.contentLine) }
        let line = reason == .content ? Self.contentLine
            : GPTLiveConnectionCheck.problem(for: reason, started: true) ?? String(localized: "OpenAI closed the session.")
        onDisconnected?(line)
    }

    private func fail(_ message: String?) {
        drop()
        connectionState = .error(message ?? GPTLiveStartFailure.unreachable.spokenReason)
        finishStarting(false)
    }

    private func finishStarting(_ started: Bool) {
        isStarting = false
        starting?.resume(returning: started)
        starting = nil
    }

    private func drop() {
        earlierFrames += camera?.framesSent ?? 0
        camera?.stop()
        camera = nil
        // The next session has a transport of its own, which starts out heard.
        cancelSilenceLimit?()
        cancelSilenceLimit = nil
        service = nil
        transport = nil
        recorder = nil
        turns = GPTLiveTurnMapper()
    }

    // MARK: - Recovery

    private func retry(attempt: Int) {
        guard let delay = GPTLiveRecovery.policy.delay(forAttempt: attempt) else { return giveUp() }
        PrivacyLog.realtimeReconnectScheduled(.openai, attempt: attempt, of: GPTLiveRecovery.policy.maxAttempts,
                                              delaySeconds: delay)
        cancelRetry = seams.schedule(delay) { [weak self] in
            Task { @MainActor in await self?.reopen(attempt: attempt) }
        }
    }

    private func reopen(attempt: Int) async {
        guard !isStopped, reconnecting, service == nil else { return }
        let started = await open()
        guard !isStopped else { return }
        if started {
            reconnecting = false
            onReconnected?()
        } else if let lastEnd, GPTLiveRecovery.shouldRetry(attempt: attempt + 1, reason: lastEnd) {
            retry(attempt: attempt + 1)
        } else {
            giveUp()
        }
    }

    private func giveUp() {
        reconnecting = false
        PrivacyLog.realtimeReconnectExhausted(.openai, attempts: GPTLiveRecovery.policy.maxAttempts)
        onReconnectExhausted?()
    }

    // MARK: - Audio

    /// Starts the microphone and the model's voice on the audio session the manager has set up.
    func startAudio() {
        transport?.startAudio()
        transport?.setMicrophoneEnabled(!isMuted)
    }

    func stopAudio() { transport?.stopAudio() }

    func setMuted(_ muted: Bool) { setMuted(muted, force: false) }

    private func setMuted(_ muted: Bool, force: Bool) {
        guard force || muted != isMuted else { return }
        isMuted = muted
        transport?.setMicrophoneEnabled(!muted)
        send(muted ? .mute(eventID: nextID()) : .unmute(eventID: nextID()))
    }

    // MARK: - Camera

    /// A tool has started or finished with the camera.
    func setCameraHeld(_ held: Bool) {
        if held { camera?.hold() } else { camera?.resume() }
    }

    // MARK: - Text

    /// The wearer's typed words, in the form OpenAI documents for them. An announcement is an
    /// instruction instead: nobody typed it, and it must not start a tool call.
    func sendText(_ text: String, completeTurn: Bool, toolsAllowed: Bool) {
        guard completeTurn else { return inform(text) }
        guard toolsAllowed else { return instruct(text) }
        inform("The wearer typed \"\(text)\". Reply aloud now.")
    }

    /// Context the model should know and not speak about. An instruction could cut its speech off.
    func inform(_ text: String) {
        for chunk in GPTLiveContextChunker.chunks(text) {
            send(.thinkingAppend(content: chunk, delegationID: nil, eventID: nextID()))
        }
    }

    /// The app's own reply check has stopped this reply. The model takes a moment to obey, so its
    /// voice is silenced here first.
    func cancelResponse() {
        guard connectionState == .ready else { return }
        transport?.setOutputSilenced(true)
        cancelSilenceLimit?()
        cancelSilenceLimit = seams.schedule(Self.silenceLimit) { [weak self] in self?.endSilence() }
        instruct("Stop speaking now. Say nothing more until the wearer speaks again.")
    }

    private func endSilence() {
        guard let cancel = cancelSilenceLimit else { return }
        cancelSilenceLimit = nil
        cancel()
        transport?.setOutputSilenced(false)
    }

    func toolFinished(callID: String, output: String) {
        service?.toolFinished(callID: callID, output: output)
    }

    private func instruct(_ text: String) {
        for chunk in GPTLiveContextChunker.chunks(text) {
            send(.instructionsAppend(content: chunk, delegationID: nil, eventID: nextID()))
        }
    }

    private func send(_ command: GPTLiveCommand) {
        guard connectionState == .ready else { return }
        service?.send(command)
    }

    private func nextID() -> String {
        sentCommands += 1
        return "app_\(sentCommands)"
    }

    private func deliver(_ outputs: [GPTLiveTurnMapper.Output]) {
        for output in outputs {
            switch output {
            case .speechStarted: onUserSpeechStarted?()
            case .input(let text): onInputTranscription?(text)
            case .output(let text): onOutputTranscription?(text)
            case .interrupted: onInterrupted?()
            case .turnComplete: onTurnComplete?()
            }
        }
    }
}
