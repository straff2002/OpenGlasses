import Foundation
import SwiftUI
import UIKit
import AVFoundation

/// Shared conversation lifecycle, audio, camera, tool dispatch and recovery coordination.
/// RealtimeProviderSession supplies the selected provider's protocol behavior.
@MainActor
class RealtimeSessionManager: ObservableObject {
    @Published var isActive: Bool = false
    /// The wearer muted the mic without ending the session (a temple tap, Plan GJ P3). Capture
    /// keeps running; nothing is sent while this is set. Cleared when a session starts or stops,
    /// so a mute never outlives the session it was made in.
    @Published var micMuted: Bool = false {
        // Plan HY P1: muting or unmuting is the wearer touching the session — a temple tap or the
        // control — and so is activity, whichever way it went.
        didSet {
            guard micMuted != oldValue else { return }
            idleClock.noteActivity()
            // WebRTC captures for GPT-Live, so no capture callback carries the mute to it.
            providerSession?.live?.setMuted(micMuted)
        }
    }
    /// Plan FF P1/PR4 — which session this is. Bumped on every start, so work begun for one
    /// session (a sharp capture in flight) can tell that it came back to a different one.
    private(set) var sessionIdentity: Int = 0
    @Published var connectionState: RealtimeConnectionState = .disconnected
    @Published var isModelSpeaking: Bool = false
    @Published var userTranscript: String = ""
    @Published var aiTranscript: String = ""
    @Published var toolCallStatus: ToolCallStatus = .idle
    @Published var openClawConnectionState: OpenClawConnectionState = .notConfigured
    @Published var reconnecting: Bool = false
    @Published var errorMessage: String?
    /// Plan HY P1 — why the last session ended, kept after the stop so the status card can say it
    /// ("Session ended after 10 minutes without activity"). Cleared when the next session starts.
    @Published private(set) var endReason: LiveSessionEndReason?

    /// Plan HY P1 — ends a session nobody is using. Fed by the wearer's activity only; see
    /// ``LiveIdlePolicy`` for what counts and why model speech does not.
    let idleClock = LiveIdleClock()
    /// Test seam for the idle warning. `nil` in the app, where the line goes through the session's
    /// own voice (``speakIdleWarning(_:)``).
    var idleWarningSpeaker: ((String) -> Void)?

    /// Plan NH: the daily allowance. AppState sets `AllowanceService.shared`; nil (tests, previews)
    /// meters nothing. Checked at start, then a one-second meter while connected.
    var allowance: AllowanceService?
    /// Whether this manager's session holds the allowance's Live meter. Both managers share one
    /// service, so a stop here must never end the other manager's meter.
    private var holdsAllowanceMeter = false

    // Shared OpenClaw bridge (injected from AppState)
    var openClawBridge: OpenClawBridge?

    // Native tool router (injected from AppState)
    var nativeToolRouter: NativeToolRouter?

    /// The guided job flow, applied to this backend (Plan FO P3a). The same object the OpenAI
    /// Realtime manager owns: one seam, two backends, so what the model is told about a job cannot
    /// depend on which provider answered.
    let jobBridge = LiveJobBridge()

    // Internal components
    private var providerSession: RealtimeProviderSession!
    private var audioManager = RealtimeAudioEngine(config: .geminiLive)
    private let legacyMode: AppMode?
    private(set) var sessionMode: AppMode = .geminiLive
    private(set) var sessionModel: RealtimeModelConfig?
    init(legacyMode: AppMode? = nil) { self.legacyMode = legacyMode }
    var supportsVision: Bool { interpreterPair == nil && (sessionModel?.capabilities?.vision ?? true) }
    /// Whether this session turns the glasses camera on: a model that can see, and Audio-Only Mode
    /// off (`LiveSessionCameraPolicy`). Read at each camera start, so a toggle takes effect at the
    /// next session or recovery.
    var startsCamera: Bool {
        LiveSessionCameraPolicy.startsCamera(modelSupportsVision: supportsVision,
                                             audioOnly: Config.audioOnlyMode)
    }
    var supportsTextInjection: Bool { sessionModel?.capabilities?.textInjection ?? true }
    var supportsContextUpdates: Bool { sessionModel?.capabilities?.contextUpdate ?? true }
    var supportsSuppliedSpeech: Bool { sessionModel?.capabilities?.suppliedSpeech ?? false }
    private var logProvider: PrivacyLog.RealtimeProvider {
        switch sessionModel?.profile {
        case .geminiLiveV1: return .gemini
        case .qwenOmniV1, .qwenAudioV1: return .qwen
        case .doubaoDuplexV3: return .doubao
        default: return sessionModel?.providerID == "openai" ? .openai : .compatible
        }
    }
    private var memoryRoute: MemoryContextSnapshot.Route { sessionModel?.profile == .geminiLiveV1 ? .liveGemini : .liveOpenAI }
    private let frameThrottler = FrameThrottler()
    private var toolCallRouter: ToolCallRouter?
    private var stateObservation: Task<Void, Never>?

    /// Plan FF P1/PR5 — the phone's own bounded, in-memory record of this session's turns, and the
    /// object that decides what a reconnect actually restored. Both live and die with the session.
    private let conversationRecorder = LiveConversationRecorder()
    private var recoveryDriver: LiveRecoveryDriver?
    /// When this session started. Bounds the journal read a handover makes: the journal is durable
    /// and outlives sessions, and an operation from last week is not part of this conversation.
    private var sessionStartedAt: Date?

    /// Local, network-independent speech for terminal session cues (Plan BD) — never ElevenLabs,
    /// since the network may be exactly what failed.
    private let localCueSynth = AVSpeechSynthesizer()

    /// `text` is in the app's language, and so is the voice. With no voice installed for it, the
    /// English one says `english` where there is one: it cannot read most other languages.
    private func speakLocalCue(_ text: String, english: String? = nil) {
        let voice = TextToSpeechService.appLineVoice()
        let line = voice == nil ? english ?? text : text
        let utterance = AVSpeechUtterance(string: SpeechPronunciation.spokenForm(of: line))
        utterance.voice = voice ?? AVSpeechSynthesisVoice(language: "en-US")
        localCueSynth.speak(utterance)
    }

    /// Plan FF P0/PR2 — report lifecycle facts to the audible-lifecycle coordinator.
    ///
    /// Returns whether the coordinator took responsibility for telling the wearer. The local cues
    /// below stay exactly as they were whenever it did not: this manager still owns the spoken
    /// fallback for every wearer who has not selected the Blind Assistant preset, and two voices
    /// saying the same thing is the failure the return value exists to prevent.
    var onLifecycle: ((AudibleLifecycleCoordinator.Signal) -> Bool)?

    /// The goodbye has been said and heard. AppState stops the session the way the wearer's other
    /// controls do; with nobody listening, the session stops itself.
    var onSaidGoodbye: (() -> Void)?
    /// A GPT-Live session is being built: AppState gives it the camera (`AppState+GPTLive`).
    var onGPTLiveBackend: ((GPTLiveBackend) -> Void)?
    private var voiceEnd = LiveVoiceEndTracker()
    /// The wearer told this session to go to sleep (Plan ON). Called once it has stopped.
    var onAskedToSleep: (() -> Void)?
    private var sleepAsked = false
    /// Whether the model has said anything in the turn under way.
    private var turnHadReply = false
    /// The idle warning is being spoken by the model, so its audio answers nobody.
    private var idleWarningInTurn = false

    /// Plan NA §5: the reply check over this session's answers (`LiveReplyWatch`). Built at each
    /// start; nil for the spoken interpreter and with the check off.
    private var replyWatch: LiveReplyWatch?
    /// Plan NA: says the check's correction in the app's own voice (AppState: the speech service,
    /// `SpeechSource.replyCheck`). Nil falls back to the local cue voice.
    var onReplyCheckLine: ((String) -> Void)?

    /// The watch mode this session runs, when its live mode is one (Plan OR). It decides; the
    /// extension at the foot of this file acts.
    private var watch: WatchSessionDriver?
    /// Counts the questions put to the model, so a reply that comes after its question was given
    /// up is not taken for the answer to the next one.
    private var watchAskSerial = 0
    /// The short sound that says a watch command was heard. Unset, a command makes no sound.
    var onWatchConfirm: (() -> Void)?
    /// A streaming provider (Gemini Live) can send the last of the wearer's words after it has
    /// said the turn is complete. The finished turn is held for a short grace so those words are
    /// filed with it, then finalised (``LateInputAttribution``). Never for the interpreter.
    private var lateInput = LateInputAttribution()
    /// Pairs a complete transcript with its turn's end, for a provider that sends one transcript
    /// per turn, so a finished turn can be reported with whether the model replied to it.
    private var completeTranscripts = CompleteTranscriptPairing()
    /// The conversation-reset generation the wearer's turn under way began under, stamped at the
    /// turn's first sign. Lets the new-topic backstop tell that the model already reset this turn.
    private var turnResetGeneration: UInt64?
    /// Reads the conversation-reset generation. AppState: `conversationReset.currentGeneration`.
    var resetGeneration: (() -> UInt64)?
    /// A wearer turn is final: its words are complete and the turn has ended. AppState runs the
    /// live new-topic backstop on it (`LiveNewTopicBackstop`). Never sent for the interpreter, and
    /// never once the session is stopping.
    var onWearerTurnFinished: ((LiveWearerTurn) -> Void)?

    /// Set before a start to make that session the spoken interpreter. Consumed by the start.
    var interpreterRequest: InterpreterPair?
    /// The languages this session is interpreting between, or `nil` for any other session. It takes
    /// nothing from the wearer's context and leaves nothing behind: no camera, no tools but the
    /// ending, none of the app's prompt, and no record of what was said, because half of it comes
    /// from someone who never chose the app.
    private(set) var interpreterPair: InterpreterPair?
    private var interpreterRouter: InterpreterTurnRouter?
    /// The interpreter is connected and has the audio route. Nothing else may speak until it ends:
    /// the speaker flips line by line, so a message read out now could go to the room.
    private(set) var interpreterIsOpen = false
    /// An interpreter session ended, for any reason. AppState puts back the mode it came from.
    var onInterpreterEnded: (() -> Void)?
    /// Plan GE P3: the conversation carried on on the phone while the signal was gone; the next
    /// start opens with this handover block (``LiveContextHandover``) so the session picks up where
    /// the phone left off. Consumed by that start.
    var pendingResumeContext: String?

    /// Plan HY P0 — the turns a mode switch carries into the next session, read while this one is
    /// still up: `stopSession()` resets the record, so the switch reads it before its teardown.
    /// The same bounded window a reconnect handover uses, in-flight turns included.
    var handoverTurns: [LiveTurnRecord] {
        conversationRecorder.recentTurns(LiveContextHandover.maxTurns)
    }

    /// Plan LC §5: the turn as the lens needs it — the wearer speaking, the model's transcript, the
    /// turn's end — for `LiveAnswerCardFeed`, which puts each model turn on the answer card. Sent
    /// from the same places the session already hears them, for every provider alike. Never for
    /// the spoken interpreter, whose words are the other person's as often as the wearer's.
    var onAnswerEvent: ((LiveAnswerEvent) -> Void)?

    /// An answer event from a callback the provider delivers synchronously, queued behind the
    /// transcript callbacks (which hop to the main actor) so the lens hears them in the order they
    /// happened: an interruption must not land before the text it cut.
    private func sendAnswerEvent(_ event: LiveAnswerEvent, identity: Int) {
        Task { @MainActor [weak self] in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            self.onAnswerEvent?(event)
        }
    }

    // Camera frame source — set by AppState to the existing CameraService's periodic captures
    var onRequestVideoFrame: (() async -> UIImage?)?

    // Location context — set by AppState from LocationService
    var locationContext: (() -> String?)?

    // Camera streaming control — set by AppState to start/check camera streaming
    var onRequestStartCamera: (() async -> Bool)?
    var cameraFailureNotice: (() -> String?)?

    /// Awaited as a session starts, before the camera, the audio session or the socket are touched
    /// — the moment `AppState` says "Connecting to Avenkin AI." through the app's own voice, once
    /// per launch (Plan HP P2 item 10). Before the session takes the audio route, so the line is
    /// not captured by the microphone and sent to the model as speech.
    var onWillConnect: (() async -> Void)?

    /// A start was asked for and nothing has been opened yet: whoever has the microphone gives it up
    /// here (Plan OU). Called for every start, whatever asked, before any audio is taken.
    var onWillStart: (() async -> Void)?
    /// A start is over and there is no session: refused, failed (`errorMessage` says why, and `saidAlready`
    /// whether that was heard), or stopped on the way up.
    var onStartEndedWithoutSession: ((_ saidAlready: Bool) -> Void)?
    /// A session is going down. Called once for each that was up, before anything is torn down, so what
    /// is told about it is settled first.
    var onWillEnd: ((LiveSessionEndReason) -> Void)?
    /// That session is down and has given the microphone back.
    var onDidEnd: (() -> Void)?
    /// Starts being carried out. A start that was stopped is still one until its last `await` returns,
    /// and may still be opening the audio session it is about to give back.
    private var startsInFlight = 0
    var isStarting: Bool { startsInFlight > 0 }
    /// Stops asked for. A start still handing the microphone over isn't `isActive` yet, so this is how
    /// it learns that it was called off meanwhile.
    private var stopCount = 0
    /// Why the start under way did not come up has been said aloud.
    private var failureSaid = false
    /// This session's own lines are being said by the phone's voice.
    var isSayingLocalCue: Bool { localCueSynth.isSpeaking }

    /// Give back the camera this session started. Plan EW: the session takes a stream claim
    /// rather than starting the camera outright, so ending — or failing to start — releases
    /// exactly the stream it opened and leaves alone one the wearer opened themselves.
    var onRequestStopCamera: (() async -> Void)?

    /// Whether the camera is actively streaming frames (used to conditionalise the vision prompt).
    /// Goes false mid-session when the pictures stop; ``cameraClaimed`` remembers the claim.
    var isCameraStreaming: Bool = false {
        didSet { if isCameraStreaming { cameraClaimed = true } }
    }
    /// Whether this session has had the camera at all, so the end gives the claim back and a
    /// reconnect still looks for pictures even when the camera has stopped in between.
    private var cameraClaimed = false
    /// Set once startup is done with the camera; from then on a change in the pictures refreshes
    /// the model's instructions (`followCamera`).
    private var followsCamera = false
    private var cameraWatch = LiveCameraWatch()
    /// What the model's instructions last said about having pictures.
    private var toldItHasPictures = false
    /// The handover block the instructions carry, kept so a refresh does not drop it.
    private var instructionHandover: String?

    /// Plan OT: whether the app is in front and whether faces can be blurred, supplied by AppState.
    var lockedSession: (() -> LockedSessionPolicy.Reading)?
    /// A line about the pictures is owed to the wearer. The app says it when the session is quiet.
    var onLockedLine: ((LockedSessionWatch.Line) -> Void)?
    private var lockedWatch = LockedSessionWatch()
    /// The cause the model's instructions last gave for having no pictures.
    private var toldLockedCause: LockedSessionPolicy.Cause?

    /// Why this session has no pictures, or `nil` while it has them. Never for the interpreter,
    /// which takes none.
    var cameraAbsence: LiveCameraAbsence? {
        guard interpreterPair == nil, !isCameraStreaming else { return nil }
        return .current(modelTakesPictures: supportsVision, audioOnly: Config.audioOnlyMode,
                        hadPictures: cameraClaimed, phase: cameraReadiness?().phase,
                        notice: cameraFailureNotice?(), locked: lockedWatch.cause)
    }

    /// The camera's own readiness snapshot (Plan FD P0), supplied by AppState. Read on reconnect to
    /// decide whether a camera start is even permissible — a paused stream is waited out, never
    /// started into (Plan FD P1 / `LiveRecoveryCameraPolicy`).
    var cameraReadiness: (() -> CameraReadiness)?

    /// Whether to use iPhone audio mode (voiceChat with echo suppression) or glasses mode (videoChat).
    /// When true: aggressive echo cancellation + mic muting during model speech (co-located speaker/mic).
    /// When false: mild AEC suitable for remote mic on glasses (speaker on phone, mic on glasses).
    var useIPhoneAudioMode: Bool = true

    // Diagnostic counters
    private var submittedFrameCount = 0
    private var droppedNotActive = 0
    private var droppedNotReady = 0

    /// Submit a video frame directly (called from CameraService's continuous streaming callback).
    /// This bypasses the polling timer for lower latency.
    func submitVideoFrame(_ image: UIImage) {
        guard startsCamera else { return }
        guard isActive else {
            droppedNotActive += 1
            if droppedNotActive <= 3 {
                PrivacyLog.realtimeSession(logProvider, .frameDropped,
                                           detail: PrivacyToken("notActive"), count: droppedNotActive)
            }
            return
        }
        cameraWatch.notePicture()
        lockedWatch.notePicture()
        if !isCameraStreaming {
            isCameraStreaming = true
            PrivacyLog.realtimeSession(logProvider, .firstCameraFrame)
        }
        guard connectionState == .ready else {
            droppedNotReady += 1
            if droppedNotReady <= 5 || droppedNotReady % 30 == 0 {
                PrivacyLog.realtimeSession(logProvider, .frameDropped,
                                           detail: PrivacyToken("notReady"),
                                           state: PrivacyToken(String(describing: connectionState)),
                                           count: droppedNotReady)
            }
            return
        }
        submittedFrameCount += 1
        if submittedFrameCount <= 3 || submittedFrameCount % 30 == 0 {
            PrivacyLog.realtimeSession(logProvider, .frameForwarded, count: submittedFrameCount)
        }
        // Stretch the frame interval under battery/thermal pressure (Plan BV P2). Same-actor read,
        // refreshed per submitted frame so a posture change takes effect immediately.
        frameThrottler.powerIntervalMultiplier = PowerPolicyService.shared.posture.frameIntervalMultiplier
        frameThrottler.submit(image)
    }

    // Timer for periodic frame capture
    private var frameTimer: Task<Void, Never>?

    /// Plan CE: after an unpin the next live frame must reach the model as a keyframe — reset
    /// the throttler's dedup gate so it isn't dropped as "same scene" as the pinned frame.
    func resetFrameGateAfterPin() {
        frameThrottler.reset()
    }

    // MARK: - Session Lifecycle

    func startSession() async {
        guard !isActive else { return }
        startsInFlight += 1
        failureSaid = false
        let stopsBefore = stopCount
        await onWillStart?()
        // Another start may have come up while the microphone was being handed over, or a stop, a mode
        // switch or a disconnect may have called this one off: then nothing is opened.
        if !isActive, stopCount == stopsBefore { await openSession() }
        startsInFlight -= 1
        if !isActive, startsInFlight == 0 { onStartEndedWithoutSession?(failureSaid) }
    }

    private func openSession() async {
        // An earlier session's error is not this start's.
        errorMessage = nil

        let mode = legacyMode ?? Config.appMode
        guard let model = Config.realtimeModel(for: mode) else {
            errorMessage = String(localized: "Add a realtime model in Settings first.")
            return
        }
        do { try GPTLiveConnection.check(model); _ = try model.request(); try MedicalEgressGuard.check(model.route) }
        catch { errorMessage = error.localizedDescription; return }
        // Plan NH: with today's allowance used, the session does not open; the line is said.
        if let line = allowance?.liveConnectRefusal() {
            errorMessage = line
            failureSaid = true
            speakLocalCue(line)
            return
        }
        let interpreter = interpreterRequest ?? selectedInterpreterPair
        interpreterRequest = nil
        if let interpreter, let refusal = InterpreterGate.refusal(
            Config.interpreterGateInputs(pair: interpreter, usesGeminiLive: model.profile == .geminiLiveV1)) {
            PrivacyLog.realtimeSession(logProvider, .interpreterRefused, detail: PrivacyToken(refusal.rawValue))
            errorMessage = refusal.spokenReason
            failureSaid = true
            speakLocalCue(refusal.spokenReason)
            return
        }
        sessionMode = mode
        sessionModel = model
        providerSession = RealtimeProviderSession(model: model)
        if let live = providerSession.live {
            live.onSpokenNotice = { [weak self] in self?.speakLocalCue($0) }
            onGPTLiveBackend?(live)
        }
        audioManager = RealtimeAudioEngine(config: model.profile!.audioConfiguration)
        // Settled at audio setup below (Plan LC §5: `LensMicPolicy.liveAudio`); set here too so
        // nothing reads a stale route before then.
        audioManager.route = interpreter == nil ? .standard : .interpreter
        interpreterPair = interpreter
        interpreterRouter = interpreter.map(InterpreterTurnRouter.init)
        replyWatch = makeReplyWatch(interpreting: interpreter != nil, model: model)

        isActive = true
        micMuted = false
        sessionIdentity += 1
        let identity = sessionIdentity
        errorMessage = nil
        // FF P1/PR5: a session's record belongs to that session and to nothing else.
        conversationRecorder.reset()
        lateInput = LateInputAttribution()
        completeTranscripts = CompleteTranscriptPairing()
        turnResetGeneration = nil
        sessionStartedAt = Date()
        // Plan HY P1: the quiet spell starts with the session. Started this early so a start that
        // hangs (a cue that never finishes, a connect that never answers) is still bounded.
        endReason = nil
        startIdleClock(identity: identity)
        startWatch(model: model)

        await onWillConnect?()
        // Stopped while the cue played.
        guard isActive, sessionIdentity == identity else { return }

        // Ensure camera streaming is active (may have failed on mode switch if glasses weren't connected).
        // If startCamera succeeds, trust that frames will arrive — the user has approved camera permission
        // through the Meta companion app dialog, so we should build the vision prompt immediately rather
        // than waiting for the first frame (which may take seconds after permission approval).
        if startsCamera, let startCamera = onRequestStartCamera {
            let cameraOk = await startCamera()
            guard isActive, sessionIdentity == identity else { return }
            PrivacyLog.realtimeSession(self.logProvider, .cameraStarted, success: cameraOk)
            if cameraOk {
                isCameraStreaming = true
            }
        }

        // Configure the selected provider with instructions, vision context, location and tools.
        // Only declare OpenClaw tools if the gateway is actually connected (prevents the live model
        // from attempting tool calls that will fail when gateway is unreachable).
        let resumeContext = pendingResumeContext
        pendingResumeContext = nil
        instructionHandover = resumeContext
        let systemInstruction = buildSystemInstruction(recoveredContext: resumeContext)
        // The instruction embeds location, the mode prefix and the live contexts (vault, visual
        // state, project, reading) — its length is what a context-overflow report needs, and all
        // of it that may be persisted. Wearer memory is *not* among them; see the record at the
        // end of `buildSystemInstruction`.
        PrivacyLog.realtimeSession(self.logProvider, .systemInstructionBuilt,
                                   detail: PrivacyToken(isCameraStreaming ? "vision" : "audioOnly"),
                                   characters: systemInstruction.count)
        let openClawConnected = openClawBridge?.connectionState == .connected
        // BK P0: expose the gateway `execute` tool only when it's an active agentic capability
        // (configured AND Agent Mode on) — Gemini Live had the same isOpenClawConfigured-only gap
        // as Direct mode, handing the model an execute schema + full-machine-access prompt.
        let includeOpenClaw = Config.isOpenClawAgentActive && openClawConnected
        if Config.isOpenClawAgentActive && !openClawConnected {
            PrivacyLog.realtimeSession(self.logProvider, .gatewayToolOmitted)
        }
        let toolDefs = sessionToolDeclarations(includeOpenClaw: includeOpenClaw)
        providerSession.configure(systemInstruction: systemInstruction, toolDeclarations: toolDefs)
        toldItHasPictures = isCameraStreaming

        // Wire microphone capture to the selected provider
        // Echo suppression is a policy of the reached duplex tier (Plan CC), not a blanket mute:
        // with voice processing alive the mic stays open while the model speaks (real barge-in via
        // server VAD); on the half-duplex fallback this is the old mute — drop iPhone-mode buffers
        // during model speech so the co-located loudspeaker can't feed the model its own voice.
        audioManager.onAudioCaptured = { [weak self] data in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            Task { @MainActor in
                guard self.isActive, self.sessionIdentity == identity else { return }
                let forward: Bool
                if let router = self.interpreterRouter {
                    // The half-duplex tier, with the speaker in the model's place: the model
                    // talking in the wearer's ear doesn't stop the other person being heard.
                    forward = EchoSuppressionPolicy.shouldForwardCapturedBuffer(
                        wearerMuted: self.micMuted, capability: .halfDuplex, iPhoneMode: true,
                        modelSpeaking: !router.micOpen)
                } else {
                    forward = EchoSuppressionPolicy.shouldForwardCapturedBuffer(
                        wearerMuted: self.micMuted,
                        capability: self.audioManager.duplexCapability,
                        iPhoneMode: self.useIPhoneAudioMode,
                        modelSpeaking: self.providerSession.isModelSpeaking)
                }
                self.providerSession.setMuted(!forward)
                guard forward else { return }
                self.providerSession.sendAudio(data: data)
            }
        }

        providerSession.playedAudioMilliseconds = { [weak self] in self?.audioManager.confirmedPlayedMilliseconds ?? 0 }
        providerSession.onOperationRejected = { [weak self] message in self?.errorMessage = message }
        audioManager.onVoiceInterrupt = { [weak self] in
            Task { @MainActor in
                guard let self, self.isActive, self.sessionIdentity == identity else { return }
                // Plan HY P1: the local VAD heard the wearer start speaking over the model.
                self.idleClock.noteSpeechHeard()
                self.providerSession.cancelResponse()
            }
        }
        audioManager.onPlaybackDiscarded = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isActive, self.sessionIdentity == identity else { return }
                self.providerSession.cancelResponse()
            }
        }
        // Plan HY P1: the server's voice-activity speech-start — the wearer began talking, before
        // any transcript of it exists.
        providerSession.onAskAnswered = { [weak self] tag, text in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            self.watchAnswered(text, tag: tag)
        }
        providerSession.onUserSpeechStarted = { [weak self] in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            self.idleClock.noteSpeechHeard()
            self.applyWatch(self.watch?.wearerBeganSpeaking(at: self.watchNow))
            // Plan LC §5: through the main actor's queue, behind the transcript already on it.
            if self.interpreterRouter == nil { self.sendAnswerEvent(.wearerSpeechStarted, identity: identity) }
            // Plan NA: a new request; the last one's reading evidence is not its.
            ReadingEvidenceBoard.shared.clear()
            // A JSON provider's whole transcript can land after its turn ended. Left in place, it
            // would be read as the wearer's words at the end of the next turn, which is the
            // difference between a question answered and a session ended on an old "bye".
            if !self.providerSession.inputTranscriptionIsDelta { self.userTranscript = "" }
            // A new turn: a held turn is final now. Through the main actor's queue, behind any
            // late words of the held turn already on it.
            Task { @MainActor [weak self] in
                guard let self, self.isActive, self.sessionIdentity == identity else { return }
                self.noteNewTurnBegan(identity: identity)
                guard self.interpreterRouter == nil else { return }
                if self.providerSession.inputTranscriptionIsDelta {
                    if self.turnResetGeneration == nil { self.turnResetGeneration = self.resetGeneration?() }
                } else {
                    self.completeTranscripts.speechStarted()
                    self.turnResetGeneration = self.resetGeneration?()
                }
            }
        }
        // Wire provider audio → playback
        providerSession.onAudioReceived = { [weak self] data in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            self.noteModelReply()
            self.watch?.assistantSpoke(at: self.watchNow)
            // Model audio after a turn boundary is a new response, so a held turn is final.
            if self.lateInput.isHolding { self.queueNewTurnBegan(identity: identity) }
            if self.interpreterRouter != nil {
                self.applyInterpreter(self.interpreterRouter?.audio(data, now: Date()))
            } else if self.replyWatch?.isMuted != true {   // Plan NA: a stopped answer stays stopped
                self.audioManager.playAudio(data: data)
            }
        }

        // Wire interruption → stop playback
        providerSession.onInterrupted = { [weak self] in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            if self.lateInput.isHolding { self.queueNewTurnBegan(identity: identity) }
            self.audioManager.stopPlayback()
            self.applyReplyWatch(self.replyWatch?.interrupted())
            self.applyInterpreter(self.interpreterRouter?.interrupted())
            // FF P1/PR5: an answer the wearer spoke over is committed marked. What they heard of it
            // is unknown, and a handover must never present it as delivered.
            self.conversationRecorder.noteInterruption()
            if self.interpreterRouter == nil { self.sendAnswerEvent(.interrupted, identity: identity) }
            // The answer spoken over is not a reply to whatever was said over it, and a wearer who
            // cuts the idle warning off is answered as usual.
            self.turnHadReply = false
            self.idleWarningInTurn = false
        }

        // Wire turn complete
        providerSession.onTurnComplete = { [weak self] in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            Task { @MainActor in
                guard self.isActive, self.sessionIdentity == identity else { return }
                // A second boundary is a new turn's: a turn still held from the last one is final
                // before this one touches the record or the goodbye check.
                self.noteNewTurnBegan(identity: identity)
                self.audioManager.resetPlaybackProgress()
                self.watch?.assistantFinished()
                let interpreting = self.interpreterRouter != nil
                // Plan NA: the answer's last sentence is checked, then the turn's owed line and note.
                self.applyReplyWatch(self.replyWatch?.turnComplete(
                    question: self.userTranscript, evidence: ReadingEvidenceBoard.shared.current,
                    noManual: FieldSessionService.shared.noManualEvidence(
                        question: self.userTranscript, canSee: self.isCameraStreaming)))
                // Plan NN §5: after the check, so these words and tools were this answer's.
                if !interpreting {
                    NoManualEvidenceBoard.shared.noteTurn(words: self.userTranscript,
                                                          jobId: FieldSessionService.shared.activeSession?.id)
                }
                if !interpreting { self.conversationRecorder.completeTurn() }
                // Plan LC §5: the idle warning is the session talking, not an answer.
                if !interpreting { self.onAnswerEvent?(.turnComplete(publishes: !self.idleWarningInTurn)) }
                self.applyInterpreter(self.interpreterRouter?.turnComplete(now: Date()))
                let wearer = self.userTranscript
                self.userTranscript = ""
                // Delta-based transcripts finish at the turn boundary, but the provider can still
                // send the last of them after it: the wearer's half of the turn is held for
                // `LateInputAttribution.grace` and finalised then (`finaliseHeldTurn`), or at
                // once when a new turn begins. What does not read the wearer's words — playback,
                // the record's commit, the lens, the reply flag — happens here as before.
                if !interpreting, self.providerSession.inputTranscriptionIsDelta {
                    let replied = self.closeTurnForVoiceEnd()
                    let hold = self.lateInput.turnCompleted(
                        wearer: wearer, modelReplied: replied,
                        resetGeneration: self.turnResetGeneration, now: Date())
                    self.turnResetGeneration = nil
                    if let earlier = hold.finaliseFirst { self.finaliseHeldTurn(earlier, identity: identity) }
                    self.scheduleLateInputGrace(token: hold.token, identity: identity)
                    return
                }
                // JSON adapters already recorded their complete input transcript when that event
                // arrived.
                let replied = self.finishTurnForVoiceEnd(wearer: wearer)
                guard !interpreting else { return }
                if let turn = self.completeTranscripts.turnEnded(modelReplied: replied) {
                    self.noteSleepIfAsked(wearer: turn.text, modelReplied: turn.modelReplied)
                    self.onWearerTurnFinished?(turn)
                }
                await self.jobBridge.turnCompleted()
            }
        }

        // Wire transcriptions
        // Script-aware joining (Plan BY): live transcription arrives in word-segmented chunks
        // with separator spaces — naive += rendered Chinese as "你手里 拿的 是". The joiner
        // collapses the seam only when both neighbours are CJK, so Latin spacing is untouched.
        providerSession.onInputTranscription = { [weak self] heard in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            Task { @MainActor in
                guard self.isActive, self.sessionIdentity == identity else { return }
                // Plan HY P1: not activity yet. It counts once the model answers it.
                self.idleClock.noteSpeechHeard()
                // The interpreter's words stop at the screen. They are the other person's as often
                // as the wearer's, so neither a job nor a handover gets them.
                let interpreting = self.interpreterRouter != nil
                let isDelta = self.providerSession.inputTranscriptionIsDelta
                // The name as the wearer would write it. In the interpreter the words may be the
                // other person's, so only spellings that can't be a name change. A fragment is left
                // for the whole turn below: the name can arrive in two pieces.
                let named: @MainActor (String) -> String = {
                    interpreting ? RecognizedBrandName.corrected($0) : RecognizedBrandName.correctedForWearer($0)
                }
                let text = isDelta ? heard : named(heard)
                if isDelta, !interpreting {
                    // Late words of the turn that just ended are that turn's, and nothing else
                    // hears them: they are not the start of the next turn.
                    switch self.lateInput.fragment(text, now: Date()) {
                    case .finishedTurn:
                        return
                    case .currentTurn(let finaliseFirst):
                        if let finaliseFirst { self.finaliseHeldTurn(finaliseFirst, identity: identity) }
                    }
                    if self.turnResetGeneration == nil { self.turnResetGeneration = self.resetGeneration?() }
                }
                // Plan NA: the wearer is asking again; the last reading belongs to the last request.
                // Late words of a turn that has ended returned above, so they never clear it.
                ReadingEvidenceBoard.shared.clear()
                self.userTranscript = isDelta ? named(ScriptAwareJoiner.join(self.userTranscript, text)) : text
                if !interpreting, !isDelta {
                    self.watchHeard(text)
                    let generation = self.turnResetGeneration ?? self.resetGeneration?()
                    self.turnResetGeneration = nil
                    let consumed = await self.jobBridge.handleTranscript(text, sourceID: "realtime-\(identity)-\(UUID().uuidString)")
                    if self.isActive, self.sessionIdentity == identity,
                       let turn = self.completeTranscripts.transcriptArrived(
                        text, resetGeneration: generation, consumedByJob: consumed) {
                        self.noteSleepIfAsked(wearer: turn.text, modelReplied: turn.modelReplied)
                        self.onWearerTurnFinished?(turn)
                    }
                }
                self.aiTranscript = ""
                // FF P1/PR5: the phone's own record. Passed the whole accumulated string so it
                // shares this joiner rather than re-implementing it.
                if !interpreting { self.conversationRecorder.setWearerTurn(self.userTranscript) }
                if !interpreting { self.onAnswerEvent?(.wearerWords(self.userTranscript)) }
                // BR P1: a user turn resets the runaway-tool-call window.
                self.toolCallRouter?.noteUserTurn()
                // The wearer is asking about what is in front of them *now*. With the content gate
                // on, a still scene forwards nothing between heartbeats, so the answer could be
                // built on a frame up to twelve seconds old. Force one through.
                self.frameThrottler.requestFreshFrame()
            }
        }

        providerSession.onOutputTranscription = { [weak self] text in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            Task { @MainActor in
                guard self.isActive, self.sessionIdentity == identity else { return }
                // Plan NA: the rest of a stopped answer is neither shown nor recorded.
                if self.replyWatch?.isMuted == true { return }
                // Not a new-turn signal for a held turn (`LateInputAttribution`): the model's
                // transcript lags its audio the way the wearer's does, and its last words can land
                // after the boundary too. A new response announces itself by its audio first.
                self.noteModelReply()
                self.aiTranscript = RecognizedBrandName.corrected(ScriptAwareJoiner.join(self.aiTranscript, text))
                self.applyReplyWatch(self.replyWatch?.outputTranscript(
                    self.aiTranscript, question: self.userTranscript,
                    evidence: ReadingEvidenceBoard.shared.current,
                    noManual: FieldSessionService.shared.noManualEvidence(
                        question: self.userTranscript, canSee: self.isCameraStreaming)))
                if self.replyWatch?.isMuted == true { return }
                if self.interpreterRouter != nil {
                    self.applyInterpreter(self.interpreterRouter?.transcript(text, now: Date()))
                    self.advanceInterpreter()
                } else {
                    self.conversationRecorder.setAssistantTurn(self.aiTranscript)
                    self.onAnswerEvent?(.assistantText(text))
                }
            }
        }

        // Wire disconnection
        providerSession.onDisconnected = { [weak self] reason in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            Task { @MainActor in
                guard self.isActive, self.sessionIdentity == identity else { return }
                guard self.isActive else { return }
                // FF P1/PR5: whatever was being said when the socket went is now unfinished, and a
                // handover has to say so rather than hand the answer back as though it landed.
                self.conversationRecorder.noteInterruption()
                if !self.providerSession.reconnecting {
                    // Report the loss before the teardown: after `stopSession()` there is no
                    // session left for the cue to be about.
                    let claimed = self.onLifecycle?(.connectionLost) ?? false
                    self.stopSession(reason: .connectionLost)
                    self.failureSaid = true
                    self.errorMessage = String(localized: "Connection lost: \(reason ?? String(localized: "Unknown error"))")
                    // Voice-first: the phone may be pocketed, so a visual banner isn't enough (Plan BD).
                    if !claimed {
                        self.speakLocalCue(String(localized: "Voice session disconnected.", comment: "Spoken when a live voice session loses its connection."),
                                           english: "Voice session disconnected.")
                    }
                }
            }
        }

        // Reconnection exhausted → terminal. Speak an audible cue and surface the error.
        providerSession.onReconnectExhausted = { [weak self] in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            Task { @MainActor in
                guard self.isActive, self.sessionIdentity == identity else { return }
                guard self.isActive else { return }
                let claimed = self.onLifecycle?(.reconnectExhausted) ?? false
                self.stopSession(reason: .connectionLost)
                self.failureSaid = true
                self.errorMessage = String(localized: "Voice session lost — couldn't reconnect.")
                if !claimed {
                    self.speakLocalCue(String(localized: "Voice session lost. I couldn't reconnect.", comment: "Spoken when a live voice session has ended for good."),
                                       english: "Voice session lost. I couldn't reconnect.")
                }
            }
        }

        // Wire reconnection. Plan FF P1/PR5: the decisions live in `LiveRecoveryDriver`, which is
        // constructible headlessly; this is the wiring that gives it the real session to act on.
        recoveryDriver = LiveRecoveryDriver(seams: makeRecoverySeams())
        providerSession.onReconnected = { [weak self] in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            Task { @MainActor in
                guard self.isActive, self.sessionIdentity == identity else { return }
                PrivacyLog.realtimeSession(self.logProvider, .reconnected)
                await self.recoveryDriver?.handleReconnected()
            }
        }

        // Wire tool calls — native tools always available, OpenClaw only as an active agentic
        // capability (BK P0: configured AND Agent Mode on).
        let hasNativeTools = nativeToolRouter != nil
        let hasOpenClaw = Config.isOpenClawAgentActive && openClawBridge != nil

        if hasNativeTools || hasOpenClaw {
            if let bridge = openClawBridge, hasOpenClaw {
                await bridge.checkConnection()
                guard isActive, sessionIdentity == identity else { return }
                // BR P4: no resetSession() here — the gateway session key is stable now, so
                // the OpenClaw-side agent keeps context across Live sessions. Reset is a
                // deliberate user action, not a side effect of starting a session.
            }

            let bridge = openClawBridge ?? OpenClawBridge()
            toolCallRouter = ToolCallRouter(bridge: bridge)
            toolCallRouter?.supportsNonBlockingResponses = model.profile == .geminiLiveV1
            toolCallRouter?.nativeToolRouter = nativeToolRouter
            toolCallRouter?.allowedToolNames = interpreterPair == nil ? nil : [LiveVoiceEndPolicy.toolName]
            toolCallRouter?.onEndLiveSession = { [weak self] in
                guard let self, self.isActive, self.sessionIdentity == identity else { return }
                self.voiceEnd.request(now: Date())
            }
            toolCallRouter?.showResultPhoto = { [weak self] jpeg in
                guard let self, self.isActive, self.sessionIdentity == identity else { return false }
                return self.showToolPhoto(jpeg)
            }
            toolCallRouter?.onSessionTool = { [weak self] name, args in
                guard let self, self.isActive, self.sessionIdentity == identity else { return nil }
                return self.runWatchTool(name: name, args: args)
            }

            // Pause/resume camera streaming during tool execution to prevent instability
            // (VisionClaw issue #11: tool-call stability during Gemini Live)
            toolCallRouter?.onToolExecutionStarted = { [weak self] in
                guard let self, self.isActive, self.sessionIdentity == identity else { return }
                PrivacyLog.realtimeSession(self.logProvider, .toolExecutionPaused)
                self.frameThrottler.pause()
                self.providerSession?.live?.setCameraHeld(true)
            }
            toolCallRouter?.onToolExecutionFinished = { [weak self] in
                guard let self, self.isActive, self.sessionIdentity == identity else { return }
                PrivacyLog.realtimeSession(self.logProvider, .toolExecutionResumed)
                self.frameThrottler.resume()
                self.providerSession?.live?.setCameraHeld(false)
            }

            providerSession.onToolCall = { [weak self] toolCall in
                guard let self, self.isActive, self.sessionIdentity == identity else { return }
                Task { @MainActor in
                    guard self.isActive, self.sessionIdentity == identity else { return }
                    // A tool call after a turn boundary belongs to a new turn.
                    self.noteNewTurnBegan(identity: identity)
                    // Plan HY P1: a tool call is the session doing the wearer's work, and so is its
                    // result coming back below.
                    self.idleClock.noteActivity()
                    // Input transcription can lag tool calls. A lookup in this batch also
                    // identifies the turn as help, including on providers sending calls together.
                    let appHelpTurn = self.interpreterRouter == nil
                        && (AppHelp.request(self.userTranscript) != nil
                            || toolCall.functionCalls.contains { $0.name == AppHelpTool.toolName })
                    for call in toolCall.functionCalls {
                        // `self` is already strongly held by the enclosing handler (guard let self
                        // above) for the duration of this response, so a redundant inner [weak self]
                        // only tripped the ownership-mismatch warning.
                        self.toolCallRouter?.handleToolCall(call, appHelpTurn: appHelpTurn) { response in
                            guard self.isActive, self.sessionIdentity == identity else { return }
                            self.idleClock.noteActivity()
                            self.providerSession.sendToolResponse(response)
                        }
                    }
                }
            }

            providerSession.onToolCallCancellation = { [weak self] cancellation in
                guard let self, self.isActive, self.sessionIdentity == identity else { return }
                Task { @MainActor in
                guard self.isActive, self.sessionIdentity == identity else { return }
                    self.toolCallRouter?.cancelToolCalls(ids: cancellation.ids)
                }
            }
        }

        // Observe the selected provider and OpenClaw state every 100ms
        stateObservation = Task { [weak self] in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, self.isActive, self.sessionIdentity == identity else { break }
                self.advanceInterpreter()
                self.tickWatch()
                if self.voiceEnd.isPending,
                   self.voiceEnd.shouldStop(
                    now: Date(), toolRunning: self.toolCallRouter?.hasInFlightCalls ?? false,
                    playbackPending: self.providerSession.isModelSpeaking || self.audioManager.hasPendingPlayback
                        || self.interpreterRouter?.holdsAudio == true) {
                    self.finishVoiceEnd()
                    break
                }
                // Assign only on change — an unconditional write fires objectWillChange at 10 Hz for
                // the whole session, re-evaluating every observing SwiftUI view (Plan: perf bucket A).
                if self.connectionState != self.providerSession.connectionState {
                    self.connectionState = self.providerSession.connectionState
                }
                if self.isModelSpeaking != self.providerSession.isModelSpeaking {
                    self.isModelSpeaking = self.providerSession.isModelSpeaking
                    self.audioManager.modelSpeaking = self.isModelSpeaking
                }
                if self.reconnecting != self.providerSession.reconnecting {
                    self.reconnecting = self.providerSession.reconnecting
                    // The retry ladder starting is the moment the wearer lost the assistant; the
                    // terminal `onDisconnected` path above cannot fire for this drop, because it
                    // guards on exactly this flag.
                    if self.reconnecting {
                        _ = self.onLifecycle?(.connectionLost)
                        self.applyInterpreter(self.interpreterRouter?.interrupted())
                    }
                }
                self.followCamera(now: Date())
                if let bridge = self.openClawBridge {
                    if self.toolCallStatus != bridge.lastToolCallStatus {
                        self.toolCallStatus = bridge.lastToolCallStatus
                    }
                    if self.openClawConnectionState != bridge.connectionState {
                        self.openClawConnectionState = bridge.connectionState
                    }
                }
            }
        }

        // Wire the shared frame throttler to the selected provider
        frameThrottler.reset()
        VisualStateService.shared.reset()
        frameThrottler.onThrottledFrame = { [weak self] image in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            self.providerSession.sendVideoFrame(image: image)
            LockedSessionLedger.shared.notePictureSent(self.lockedSession?().presence)
        }
        // Feed genuine scene-change keyframes to Visual State Memory (Plan AV).
        // No-op unless visualStateMemoryEnabled; fires only when the content gate is active.
        frameThrottler.onKeyframe = { image in
            VisualStateService.shared.considerKeyframe(image)
        }

        // Audio setup — use iPhone mode when camera NOT streaming (no glasses connected),
        // use glasses/videoChat mode when camera IS streaming (mic is on remote device).
        // Plan LC §5: that glasses mic is the Glasses Mic route, so while the Meta Display is on it
        // is the iPhone mic instead (its hands-free link ends the display session).
        let audio = LensMicPolicy.liveAudio(cameraOnGlasses: isCameraStreaming,
                                            interpreting: interpreterPair != nil,
                                            lensOn: Config.lensIsOn, keepPhoneMic: Config.lensKeepsPhoneMic)
        audioManager.route = audio.route
        useIPhoneAudioMode = audio.useIPhoneMode
        PrivacyLog.realtimeSession(self.logProvider, .audioModeSelected,
                                   detail: PrivacyToken(audio.route == .lensPhoneMic ? "lens-iPhone"
                                                        : useIPhoneAudioMode ? "iPhone" : "glasses"))
        do {
            try await audioManager.setupAudioSession(useIPhoneMode: useIPhoneAudioMode)
        } catch {
            guard isActive, sessionIdentity == identity else { return }
            // Plan EW: a failed start has to give back everything a finished one does. It used
            // to hand-roll a partial teardown and set `isActive = false`, which made every
            // `if isActive { stopSession() }` call site in the app skip the real teardown — so
            // the tool router, the frame timer, the microphone lease and the camera stayed held.
            let message = String(localized: "Audio setup failed: \(error.localizedDescription)")
            stopSession(reason: .startFailed)
            errorMessage = message
            return
        }

        guard isActive, sessionIdentity == identity else { return }

        // Connect to the selected provider
        let setupOk = await providerSession.connect()
        guard isActive, sessionIdentity == identity else { return }

        // Immediately sync connection state so submitVideoFrame doesn't block
        // waiting for the next 100ms poll cycle
        connectionState = providerSession.connectionState
        PrivacyLog.realtimeSession(self.logProvider, .postConnectState,
                                   state: PrivacyToken(String(describing: connectionState)),
                                   count: providerSession.videoFramesSent)

        if !setupOk {
            var errorStateMessage: String?
            if case .error(let err) = providerSession.connectionState { errorStateMessage = err }
            let msg = model.profile == .geminiLiveV1
                ? GeminiLiveFailureCopy.message(errorStateMessage: errorStateMessage, lastCloseReason: providerSession.lastCloseReason)
                : (errorStateMessage ?? String(localized: "Failed to connect to the realtime service."))
            stopSession(reason: .startFailed)   // Plan EW — the same teardown a finished session gets
            errorMessage = msg
            NoticeCenter.shared.post(msg, severity: .error, source: .liveSession)
            return
        }

        // Start mic capture
        do {
            if let live = providerSession.live { live.startAudio() } else { try audioManager.startCapture() }
        } catch {
            let message = String(localized: "Mic capture failed: \(error.localizedDescription)")
            stopSession(reason: .startFailed)   // Plan EW — the same teardown a finished session gets
            errorMessage = message
            return
        }

        if interpreterPair != nil {
            PrivacyLog.realtimeSession(logProvider, .interpreterStarted)
            interpreterIsOpen = true
            announceInterpreterToOtherPerson()
        }

        // Late camera retry: if camera failed initially (SDK wasn't ready),
        // Try again after connection setup has given the SDK time to register.
        if startsCamera, !isCameraStreaming, let startCamera = onRequestStartCamera {
            let cameraOk = await startCamera()
            guard isActive, sessionIdentity == identity else { return }
            PrivacyLog.realtimeSession(self.logProvider, .lateCameraRetried, success: cameraOk)
            if cameraOk {
                isCameraStreaming = true
                // Refresh instructions now that camera frames are available
                refreshInstructionForCamera(includeOpenClaw: hasOpenClaw)
                // Switch to glasses audio mode since camera implies glasses are connected
                if audioManager.route == .lensPhoneMic {
                    // Plan LC §5: the lens keeps the mic on the phone; the camera changes nothing.
                    PrivacyLog.realtimeSession(self.logProvider, .audioModeUnchanged,
                                               detail: PrivacyToken("lens-iPhone"))
                } else if !useIPhoneAudioMode {
                    PrivacyLog.realtimeSession(self.logProvider, .audioModeUnchanged,
                                               detail: PrivacyToken("glasses"))
                } else {
                    useIPhoneAudioMode = false
                    PrivacyLog.realtimeSession(self.logProvider, .audioModeSwitched,
                                               detail: PrivacyToken("glasses"))
                    do {
                        try await audioManager.setupAudioSession(useIPhoneMode: false)
                        providerSession?.live?.startAudio()
                    } catch {
                        PrivacyLog.realtimeSession(self.logProvider, .audioModeSwitchFailed,
                                                   error: SafeErrorSummary(error))
                    }
                }
            }
        }

        guard isActive, sessionIdentity == identity else { return }

        // Start periodic camera frame capture
        startFrameCapture()

        // Plan FF P0/PR2: "usable" is all three facts, not the socket alone — everything above had
        // to succeed to reach here, and the connection state is re-read rather than assumed.
        _ = onLifecycle?(.sessionStarted(.init(audioSessionActive: true,
                                           sessionConnected: providerSession.connectionState == .ready,
                                           microphoneListening: true)))
        // Said once, here, and after the session is usable: a session that cannot see says why.
        if providerSession.connectionState == .ready, let absence = cameraAbsence {
            _ = onLifecycle?(.startedWithoutPictures(absence))
        }
        followsCamera = startsCamera
        startAllowanceMeter(identity: identity)
    }

    // MARK: - Camera changes mid-session

    /// Keep the model's instructions in step with the camera: once when the pictures stop, once
    /// when they come back. Read from the 100 ms observation loop, so nothing here is per frame.
    private func followCamera(now: Date) {
        guard followsCamera else { return }
        followLockedSession(now: now)
        if isCameraStreaming, cameraWatch.hasLostPictures(phase: cameraReadiness?().phase, now: now) {
            isCameraStreaming = false
        }
        let busy = isBusyForInjection || toolCallRouter?.hasInFlightCalls == true
            || recoveryDriver?.isRecovering == true
        guard LiveInstructionRefreshPolicy.isDue(
            toldItHasPictures: toldItHasPictures, hasPictures: isCameraStreaming, sessionActive: isActive,
            connectionReady: providerSession.connectionState == .ready, busy: busy,
            reasonChanged: toldLockedCause != lockedWatch.cause) else { return }
        refreshInstructionForCamera(includeOpenClaw: Config.isOpenClawAgentActive && openClawBridge != nil)
    }

    /// The pictures while the app is not in front (`LockedSessionPolicy`). Not private so a test can
    /// drive it without a connection.
    func followLockedSession(now: Date) {
        guard cameraClaimed, let reading = lockedSession?() else { return }
        lockedWatch.follow(reading, now: now)
        if isCameraStreaming, lockedWatch.cause != nil { isCameraStreaming = false }
        if let line = lockedWatch.takeNewlyOwed() { onLockedLine?(line) }
    }

    func owesLockedLine(_ line: LockedSessionWatch.Line) -> Bool { isActive && lockedWatch.owed == line }

    func noteLockedLine(_ line: LockedSessionWatch.Line, heard: Bool) {
        lockedWatch.noteSpoken(line, heard: heard)
    }

    /// Connected, with nobody speaking and none of the reply left to play. Gemini reports no speech
    /// of the wearer's, so there only the assistant's side is known.
    var isQuietForLockedLine: Bool {
        connectionState == .ready && !isBusyForInjection && !audioManager.hasPendingPlayback
    }

    /// Rebuild the instructions for the camera as it is now and hand them to the provider. The JSON
    /// protocols take them at once; Gemini Live has no such message, so there they are what the
    /// next connection opens with.
    private func refreshInstructionForCamera(includeOpenClaw: Bool) {
        providerSession.configure(
            systemInstruction: buildSystemInstruction(recoveredContext: instructionHandover),
            toolDeclarations: withoutSuspendedTools(sessionToolDeclarations(includeOpenClaw: includeOpenClaw)))
        toldItHasPictures = isCameraStreaming
        toldLockedCause = lockedWatch.cause
        PrivacyLog.realtimeSession(logProvider, .visionReconfigured, success: isCameraStreaming)
    }

    // MARK: - Daily allowance (Plan NH)

    /// Count every second the session stays connected. At a minute left, one line in the session's
    /// own voice; at zero, the answer under way finishes, then the session closes (within 60 s) and
    /// the line is said.
    private func startAllowanceMeter(identity: Int) {
        guard let allowance else { return }
        holdsAllowanceMeter = true
        allowance.startLiveMeter(.init(
            isConnected: { [weak self] in
                guard let self, self.isActive, self.sessionIdentity == identity else { return false }
                return self.providerSession?.connectionState == .ready
            },
            answerInProgress: { [weak self] in
                guard let self, self.isActive, self.sessionIdentity == identity else { return false }
                return self.isModelSpeaking || (self.providerSession?.isModelSpeaking ?? false)
                    || (self.providerSession?.isUserSpeaking ?? false) || self.toolCallStatus.isActive
            },
            warn: { [weak self] line in
                guard let self, self.isActive, self.sessionIdentity == identity else { return }
                PrivacyLog.realtimeSession(self.logProvider, .allowanceWarned)
                self.speakAllowanceWarning(line)
            },
            close: { [weak self] line in
                guard let self, self.isActive, self.sessionIdentity == identity else { return }
                PrivacyLog.realtimeSession(self.logProvider, .allowanceEnded)
                self.stopSession(reason: .allowanceUsed)
                self.speakLocalCue(line)
            }))
    }

    /// The warning in the session's own voice where the provider has an exact-speech lane, and the
    /// local cue voice otherwise. Never a model turn: the warning must not start an answer.
    private func speakAllowanceWarning(_ line: String) {
        if interpreterRouter == nil, canInject, supportsSuppliedSpeech {
            idleWarningInTurn = true
            providerSession.speakText(line)
        } else {
            speakLocalCue(line)
        }
    }

    /// End the session and give back everything it holds.
    ///
    /// - Parameter reason: why. Kept as ``endReason`` after the stop, for the status card; every
    ///   ordinary stop is `.stopped`, and the idle end (Plan HY P1) is the one that says more.
    func stopSession(reason: LiveSessionEndReason = .stopped) {
        stopCount += 1
        // A wearer turn still held for late words ended before this stop. It is flushed now, while
        // the session's state is still up: its goodbye check (so the end reason is right) and its
        // job transcript (a job's record outlives the session) run as they would have at the end of
        // the grace. What needs the session afterwards — the job's next question, the new-topic
        // backstop — is dropped: there is nothing left to ask into or to reset.
        if let held = lateInput.sessionEnded() {
            finaliseHeldTurn(held, identity: sessionIdentity, sessionEnding: true)
        }
        // The model may end the session before the turn that asked for it is filed.
        noteSleepIfAsked(wearer: userTranscript, modelReplied: false)
        let sleeps = sleepAsked
        sleepAsked = false
        let wasActive = isActive
        let ended: LiveSessionEndReason = sleeps ? .askedToSleep : voiceEnd.isPending ? .saidGoodbye : reason
        if wasActive { onWillEnd?(ended) }
        completeTranscripts = CompleteTranscriptPairing()
        turnResetGeneration = nil
        idleClock.stop()
        if holdsAllowanceMeter {
            holdsAllowanceMeter = false
            allowance?.stopLiveMeter()
        }
        replyWatch = nil
        ReadingEvidenceBoard.shared.clear()
        PrivacyLog.realtimeSession(logProvider, .sessionStopped, count: submittedFrameCount)
        PrivacyLog.realtimeSession(logProvider, .frameDropped, detail: PrivacyToken("notActive"),
                                   count: droppedNotActive)
        PrivacyLog.realtimeSession(logProvider, .frameDropped, detail: PrivacyToken("notReady"),
                                   count: droppedNotReady)
        // Plan FC P3: the connect-time snapshot describes a session that no longer exists. Drop it
        // rather than let a diagnostics export age it forever.
        MemoryContextRecorder.forgetLive(memoryRoute)
        let hadCameraClaim = cameraClaimed
        toolCallRouter?.cancelAll()
        toolCallRouter = nil
        // FF P1/PR5: a stop cancels a recovery still working, and forgets the record it would have
        // rebuilt from. Ending a session is the same act as forgetting it.
        recoveryDriver?.noteStop()
        recoveryDriver = nil
        conversationRecorder.reset()
        // Plan FO P3a — nothing the session was told about the job survives the session.
        jobBridge.sessionEnded()
        sessionStartedAt = nil
        frameTimer?.cancel()
        frameTimer = nil
        providerSession?.live?.stopAudio()
        audioManager.stopCapture()
        providerSession?.disconnect()
        stateObservation?.cancel()
        stateObservation = nil
        isActive = false
        micMuted = false
        isCameraStreaming = false
        cameraClaimed = false
        followsCamera = false
        cameraWatch = LiveCameraWatch()
        lockedWatch = LockedSessionWatch()
        toldLockedCause = nil
        toldItHasPictures = false
        instructionHandover = nil
        connectionState = .disconnected
        isModelSpeaking = false
        userTranscript = ""
        aiTranscript = ""
        toolCallStatus = .idle
        errorMessage = nil
        submittedFrameCount = 0
        droppedNotActive = 0
        droppedNotReady = 0
        endReason = ended
        voiceEnd = LiveVoiceEndTracker()
        turnHadReply = false
        idleWarningInTurn = false
        onAnswerEvent?(.sessionEnded)
        let wasInterpreting = interpreterPair != nil
        if wasInterpreting { localCueSynth.stopSpeaking(at: .immediate) }
        interpreterPair = nil
        interpreterRouter = nil
        interpreterIsOpen = false

        // Plan EW: give the camera claim back last, after `isActive` is false. The release asks
        // whether anything else is still consuming the stream, and an active live session is one
        // of the things that counts — asking any earlier would have this session veto its own
        // release. A claim it never started, or one the wearer started first, is left running.
        if hadCameraClaim, let stopCamera = onRequestStopCamera {
            Task { await stopCamera() }
        }
        if wasActive { onDidEnd?() }
        if wasInterpreting { onInterpreterEnded?() }
        if sleeps { onAskedToSleep?() }
    }

    // MARK: - Idle end (Plan HY P1)

    /// The wearer did something the session's own events cannot see — typed a message, touched a
    /// live control. Resets the quiet spell; a no-op outside a session.
    func noteWearerActivity() {
        guard isActive else { return }
        idleClock.noteActivity()
    }

    /// The model produced speech or a transcript of it.
    private func noteModelReply() {
        turnHadReply = true
        // An interpreter replies to anything it hears, a TV included, so a reply proves nothing.
        // There the conversation changing direction is the activity (`InterpreterTurnRouter`).
        if !idleWarningInTurn, interpreterRouter == nil { idleClock.noteModelReplied() }
    }

    private func startIdleClock(identity: Int) {
        idleClock.onWarn = { [weak self] in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            PrivacyLog.realtimeSession(self.logProvider, .idleWarned)
            self.speakIdleWarning(self.idleClock.policy?.spokenWarning ?? LiveIdlePolicy.warningLine)
        }
        idleClock.onEnd = { [weak self] in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            let minutes = self.idleClock.policy?.idleMinutes ?? Config.liveIdleMinutes
            self.endForIdle(minutes: minutes)
        }
        idleClock.start(policy: LiveWatchPolicy.idlePolicy(presetID: Config.activeLiveAIMode.id,
                                                           onLiveEngine: sessionModel?.profile == .openAILiveV1,
                                                           configured: LiveIdlePolicy.configured()))
    }

    private func endForIdle(minutes: Int) {
        PrivacyLog.realtimeSession(logProvider, .idleEnded, count: minutes)
        stopSession(reason: .idleEnded(minutes: minutes))
    }

    /// Say the warning through the session's own voice: the provider's exact-speech lane when it
    /// has one, a model turn asked to say the line when it can take text, and the local cue voice
    /// only when the session can do neither (not ready, or a protocol with no text lane). Never
    /// ElevenLabs — this is the session talking, not the app.
    private func speakIdleWarning(_ line: String) {
        if let idleWarningSpeaker { idleWarningSpeaker(line); return }
        // Given to the model, the warning would be translated and could come out of the speaker.
        if interpreterRouter != nil { speakLocalCue(line); return }
        if canInject, supportsSuppliedSpeech {
            idleWarningInTurn = true
            providerSession.speakText(line)
        } else if canInject, supportsTextInjection {
            idleWarningInTurn = true
            // Plan HY P3: an announcement — the warning must not start a tool call.
            providerSession.sendText(LiveIdlePolicy.warningInstruction(saying: line), completeTurn: true,
                                     toolsAllowed: false)
        } else {
            speakLocalCue(line)
        }
    }

    // MARK: - Ending by voice

    /// Turn boundary: either the turn a goodbye was waiting on, or a goodbye the model did not act
    /// on. The backstop reads a turn that has already ended, so nothing is left to wait for.
    ///
    /// - Returns: whether the model replied in the turn.
    @discardableResult
    private func finishTurnForVoiceEnd(wearer: String) -> Bool {
        let replied = closeTurnForVoiceEnd()
        applyVoiceEndBackstop(wearer: wearer, modelReplied: replied)
        return replied
    }

    /// The half of the turn boundary that does not read the wearer's words: the reply flag is
    /// taken and cleared for the next turn, and a goodbye already asked for learns its turn ended.
    private func closeTurnForVoiceEnd() -> Bool {
        let replied = turnHadReply
        turnHadReply = false
        idleWarningInTurn = false
        voiceEnd.noteTurnComplete()
        return replied
    }

    /// The goodbye backstop on a finished turn's words.
    private func applyVoiceEndBackstop(wearer: String, modelReplied replied: Bool) {
        // Before the pending check: the model may have ended the session for the same words.
        noteSleepIfAsked(wearer: wearer, modelReplied: replied)
        guard !voiceEnd.isPending else { return }
        let parser = VoiceCommandParser.default.named(Config.assistantName)
        if LiveVoiceEndPolicy.backstopApplies(
            transcript: wearer, modelReplied: replied,
            jobActive: FieldSessionService.shared.activeSession != nil,
            interpreting: interpreterRouter != nil, parser: parser) {
            voiceEnd.request(now: Date(), turnAlreadyEnded: true)
        }
    }

    /// "Go to sleep" in the wearer's own words (Plan ON). It ends the session as a goodbye does,
    /// and the assistant sleeps once the session has stopped.
    private func noteSleepIfAsked(wearer: String, modelReplied replied: Bool) {
        guard !sleepAsked, !wearer.isEmpty, LiveVoiceEndPolicy.asksForSleep(
            transcript: wearer, modelReplied: replied, sessionEnding: voiceEnd.isPending,
            jobActive: FieldSessionService.shared.activeSession != nil,
            interpreting: interpreterRouter != nil, parser: .wearers) else { return }
        sleepAsked = true
        voiceEnd.request(now: Date(), turnAlreadyEnded: true)
    }

    // MARK: - Late input (streaming providers)

    /// Something showed a new turn has begun: a turn held for late words is final now.
    private func noteNewTurnBegan(identity: Int) {
        if let held = lateInput.newTurnBegan() { finaliseHeldTurn(held, identity: identity) }
    }

    /// The same, from a callback the provider delivers synchronously: queued behind the
    /// transcript callbacks (which hop to the main actor), so a late word already on its way is
    /// filed with the held turn before the turn is finalised.
    private func queueNewTurnBegan(identity: Int) {
        Task { @MainActor [weak self] in
            guard let self, self.isActive, self.sessionIdentity == identity else { return }
            self.noteNewTurnBegan(identity: identity)
        }
    }

    private func scheduleLateInputGrace(token: Int, identity: Int) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(LateInputAttribution.grace * 1_000_000_000))
            guard let self, self.isActive, self.sessionIdentity == identity,
                  let held = self.lateInput.graceElapsed(token: token) else { return }
            self.finaliseHeldTurn(held, identity: identity)
        }
    }

    /// A held wearer turn is final: what reads the wearer's whole turn runs now, in the order the
    /// turn boundary used to run it — the handover record, the goodbye check, the job transcript
    /// and the job's turn end, then the new-topic backstop.
    ///
    /// - Parameter sessionEnding: the session is stopping (``stopSession(reason:)``). The job
    ///   transcript is still recorded; the job's turn end and the backstop are not.
    private func finaliseHeldTurn(_ turn: LateInputAttribution.FinishedTurn, identity: Int,
                                  sessionEnding: Bool = false) {
        if turn.lateFragments > 0 {
            // Length only: whether this happens on real hardware is what a support trace needs.
            PrivacyLog.realtimeSession(logProvider, .lateInputAttributed,
                                       count: turn.lateFragments, characters: turn.lateCharacters)
            conversationRecorder.reviseCompletedWearerTurn(turn.wearer)
        }
        applyVoiceEndBackstop(wearer: turn.wearer, modelReplied: turn.modelReplied)
        if !sessionEnding { watchHeard(turn.wearer) }
        let bridge = jobBridge
        let sourceID = "realtime-\(identity)-\(UUID().uuidString)"
        Task { @MainActor [weak self] in
            let consumed = await bridge.handleTranscript(turn.wearer, sourceID: sourceID)
            guard !sessionEnding, let self, self.isActive, self.sessionIdentity == identity else { return }
            self.onWearerTurnFinished?(LiveWearerTurn(
                text: turn.wearer, modelReplied: turn.modelReplied,
                resetGeneration: turn.resetGeneration, consumedByJob: consumed))
            await bridge.turnCompleted()
        }
    }

    private func finishVoiceEnd() {
        PrivacyLog.realtimeSession(logProvider, .saidGoodbye)
        if let onSaidGoodbye {
            onSaidGoodbye()
        } else {
            stopSession(reason: .saidGoodbye)
        }
    }

    // MARK: - Interpreter

    /// The Interpreter preset, selected from a Shortcut rather than asked for by voice.
    private var selectedInterpreterPair: InterpreterPair? {
        guard Config.activeLiveAIModeId == LiveAIMode.interpreterID else { return nil }
        return InterpreterPair(wearer: Config.translationLanguageA, other: Config.translationLanguageB)
    }

    private func applyInterpreter(_ effects: [InterpreterTurnRouter.Effect]?) {
        for effect in effects ?? [] {
            switch effect {
            case .setOutput(let output): audioManager.setOutput(output)
            case .play(let data): audioManager.playAudio(data: data)
            case .exchanged: idleClock.noteActivity()
            }
        }
    }

    private func advanceInterpreter() {
        guard interpreterRouter != nil else { return }
        let pending = audioManager.hasPendingPlayback || localCueSynth.isSpeaking
        applyInterpreter(interpreterRouter?.tick(now: Date(), playbackPending: pending))
    }

    /// Tell the other person what this is, from the speaker, in their language, as the session
    /// opens. Not `announceTranslationStarted(spokenAloud:)`: that goes wherever the app's voice is
    /// routed, which with glasses on is the wearer's ear, and only once a launch. The person this
    /// is for is in a new conversation every session.
    private func announceInterpreterToOtherPerson() {
        guard let pair = interpreterPair,
              let effects = interpreterRouter?.disclose(now: Date()), !effects.isEmpty else { return }
        applyInterpreter(effects)
        let utterance = AVSpeechUtterance(string: TranslationDisclosureLanguage.listenerLine(forTarget: pair.other))
        utterance.voice = AVSpeechSynthesisVoice(language: TranslationDisclosureLanguage.localization(
            forTarget: pair.other, available: Bundle.main.localizations))
        localCueSynth.speak(utterance)
    }

    // MARK: - Recovery (Plan FF P1/PR5)

    /// Hand the recovery driver this session's real world.
    ///
    /// The tool re-declaration and the instruction rebuild stay here because they are this
    /// backend's wire shapes; what the driver owns is the *order* they happen in, the stop checks
    /// between them and what is claimed afterwards.
    private func makeRecoverySeams() -> LiveRecoveryDriver.Seams {
        let identity = sessionIdentity
        return LiveRecoveryDriver.Seams(
            isSessionActive: { [weak self] in self?.isActive == true && self?.sessionIdentity == identity },
            resumedOnServer: { [weak self] in self?.providerSession.lastConnectResumedContext ?? false },
            recentTurns: { [weak self] limit in
                self?.conversationRecorder.recentTurns(limit) ?? []
            },
            interruptedOperations: { [weak self] in
                guard let self, let journal = self.nativeToolRouter?.operationJournal else { return [] }
                return LiveContextHandover.interruptedSideEffectingOperations(
                    in: journal, since: self.sessionStartedAt)
            },
            cameraReadiness: { [weak self] in self?.cameraReadiness?() },
            sessionNeedsVision: { [weak self] in self?.cameraClaimed ?? false },
            reconfigure: { [weak self] handover in
                guard let self else { return }
                // Re-configure with current settings (including fresh location).
                let includeOpenClaw = Config.isOpenClawAgentActive   // BK P0: gate on Agent Mode too
                let toolDefs = self.withoutSuspendedTools(
                    self.sessionToolDeclarations(includeOpenClaw: includeOpenClaw))
                self.instructionHandover = handover
                self.providerSession.configure(
                    systemInstruction: self.buildSystemInstruction(recoveredContext: handover),
                    toolDeclarations: toolDefs, recoveredContext: handover)
                self.toldItHasPictures = self.isCameraStreaming
                self.toldLockedCause = self.lockedWatch.cause
            },
            restartMicrophone: { [weak self] in
                guard let self else { return }
                if let live = self.providerSession.live { live.startAudio(); return }
                try self.audioManager.startCapture()
            },
            restartFrameCapture: { [weak self] in self?.startFrameCapture() },
            startCamera: { [weak self] in
                guard let self, self.startsCamera, let startCamera = self.onRequestStartCamera else { return false }
                let ok = await startCamera()
                guard self.isActive, self.sessionIdentity == identity else { return false }
                if ok { self.isCameraStreaming = true }
                PrivacyLog.realtimeSession(self.logProvider, .cameraStarted, success: ok)
                return ok
            },
            report: { [weak self] signal in _ = self?.onLifecycle?(signal) })
    }

    private func sessionToolDeclarations(includeOpenClaw: Bool) -> [[String: Any]] {
        if interpreterPair != nil {
            return canHandleToolCalls ? [LiveVoiceEndPolicy.declaration] : []
        }
        var declarations: [[String: Any]]
        if isOpenAIShape {
            declarations = builtInToolDeclarations()
        } else {
            declarations = LiveConversationTool.removed(from: ToolDeclarations.allDeclarations(
                registry: nativeToolRouter?.registry, includeOpenClaw: includeOpenClaw))
        }
        if canHandleToolCalls { declarations.append(LiveVoiceEndPolicy.declaration) }
        declarations += watchToolDeclarations
        return declarations
    }

    private var isOpenAIShape: Bool { sessionModel?.profile?.isOpenAIShape == true }

    /// The built-in tools this session declares. The one answer both the declarations and the
    /// prompt's TOOLS section are made from. An OpenAI-shape session gets a short list
    /// (`OpenAIShapeLiveTools`); every other one gets the registry's.
    private func builtInToolDeclarations() -> [[String: Any]] {
        guard isOpenAIShape else {
            return LiveConversationTool.removed(
                from: ToolDeclarations.nativeToolDeclarations(registry: nativeToolRouter?.registry))
        }
        return OpenAIShapeLiveTools.declarations(registry: nativeToolRouter?.registry, takesCamera: startsCamera,
                                                 suspended: toolCallRouter?.suspendedToolNames ?? [])
    }

    /// BR P1: breaker-suspended tools stay out of a re-declared list — it must not re-offer what
    /// this session already tripped on.
    private func withoutSuspendedTools(_ declarations: [[String: Any]]) -> [[String: Any]] {
        guard let suspended = toolCallRouter?.suspendedToolNames, !suspended.isEmpty else { return declarations }
        return declarations.filter { declaration in
            guard let name = declaration["name"] as? String else { return true }
            return !suspended.contains(name)
        }
    }

    /// Stand in for the model a start would pick, so what a session declares and is told can be read
    /// without one. Test-only.
    func useModelForTesting(_ model: RealtimeModelConfig?) { sessionModel = model }

    /// The tools a session would declare now, without the gateway. Test-only.
    func toolDeclarationsForTesting() -> [[String: Any]] { sessionToolDeclarations(includeOpenClaw: false) }

    /// Whether a tool call from the model has anywhere to go: the condition `onToolCall` is wired
    /// on, read before that wiring has run.
    private var canHandleToolCalls: Bool {
        nativeToolRouter != nil || (Config.isOpenClawAgentActive && openClawBridge != nil)
    }

    // MARK: - System Instruction

    /// Build the selected live model's system instruction, including vision capabilities,
    /// tool usage instructions, and the user's current location.
    ///
    /// - Parameter recoveredContext: Plan FF P1/PR5's locally rebuilt handover, when a reconnect
    ///   could not resume the conversation server-side. Composed with the other injected contexts,
    ///   after the preset prefix and the precedence note, so PR1's composition order is unchanged.
    private func buildSystemInstruction(recoveredContext: String? = nil) -> String {
        // The whole prompt: the wearer's prompt, location, jobs and tools are no business of someone
        // who only wants a sentence translated, and a model hearing them can be talked into using
        // them. A recovery's handover is left out too; the recorder holds nothing for one.
        if let interpreterPair {
            return TranslationPromptBuilder.spokenInstruction(pair: interpreterPair, canEndSession: canHandleToolCalls)
                + PromptInjectionPolicy.systemPromptPolicy
        }

        // Apply the LiveAI mode prefix (e.g. museum guide, Blind Assistant, translator) through
        // the shared seam, so this backend and the OpenAI Realtime one compose the preset in the
        // same order — prefix, then the configured prompt, then the blind-assistance precedence
        // note when that preset is the selected one (Plan FF P0).
        let mode = Config.activeLiveAIMode
        var prompt = BlindAssistanceContract.composeLiveInstruction(
            modePrefix: LiveWatchPolicy.prefix(of: mode, onLiveEngine: sessionModel?.profile == .openAILiveV1),
            basePrompt: Config.systemPrompt(device: LLMService.deviceInUse()),   // Plan FY F3: read once per session
            modeID: mode.id)

        prompt += "\n\n" + SpeechPronunciation.liveVoiceInstruction
        prompt += "\n\n" + MaoriPronunciation.liveVoiceInstruction

        let addressing = LiveAddressingInstruction.block(modeID: mode.id, canEndSession: canHandleToolCalls)
        if !addressing.isEmpty { prompt += "\n\n" + addressing }

        // Vision prompt depends on whether camera frames are actually flowing.
        // When streaming: full vision instructions.
        // When not streaming, explain camera availability and avoid inventing a view —
        // do NOT describe things you cannot see. This prevents hallucinated vision.
        if isCameraStreaming {
            prompt += """


            VISION:
            You are connected to the camera on the user's smart glasses. You can see through their \
            camera and have a voice conversation. You receive live video frames from the glasses camera approximately \
            once per second. When the user asks you to look at something or asks "what do you see?", answer from the \
            most recent frames about what they are looking at. \(SystemPromptBuilder.visionWordingLine) \
            \(SystemPromptBuilder.visionAmbiguityLine)
            """
        } else {
            prompt += LiveCameraFailureInstruction.unavailable(cameraAbsence ?? .startFailedWithoutNotice)
        }

        // Where the assistant's own settings live — the same block Direct Mode carries.
        prompt += "\n\n" + SystemPromptBuilder.appGuide(appName: RegistrationFlow.appName)
        // And how a spoken reply is shaped. The live model speaks with its own multilingual voice,
        // so the reply follows the user's language.
        prompt += "\n\n" + SystemPromptBuilder.spokenManners(
            replyLanguage: ReplyLanguagePolicy.clause(for: .liveModel))

        // Add tool instructions
        let hasNativeTools = nativeToolRouter != nil
        // BK P0: don't advertise the gateway with Agent Mode off. Plan KE: nor on a vault-only job.
        let hasOpenClaw = Config.isOpenClawAgentActive && !VaultOnlyPolicy.jobIsSealed
        if isOpenAIShape {
            // Only what is declared: no custom tools, Shortcuts or gateway, which this session lacks.
            prompt += OpenAIShapeLiveTools.promptSection(for: builtInToolDeclarations())
        } else if hasNativeTools || hasOpenClaw {
            var toolSection = """


            TOOLS:
            You have access to tools. Use the appropriate tool when the user's request matches its capability.
            """

            if let router = nativeToolRouter {
                // Plan GD3: the list the declarations beside it carry (the field-mode profile),
                // read from those declarations.
                let names = builtInToolDeclarations().compactMap { $0["name"] as? String }
                toolSection += "\nBuilt-in tools: \(names.joined(separator: ", "))."
                // Plan BG P1: generated from each NativeTool's own `description` — the single source
                // shared with Direct Mode and the tool schemas, so the three can no longer drift.
                let descriptions = router.registry.toolDescriptions(for: names)
                if !descriptions.isEmpty {
                    toolSection += "\n\n" + SystemPromptBuilder.toolLines(descriptions)
                }
                // Plan BM P4: domains the model must route through a tool, never self-answer.
                let routingRules = SystemPromptBuilder.routingRules(
                    toolNames: names, hiddenTrades: FieldTradeGate.promptHiddenTrades)
                if !routingRules.isEmpty {
                    toolSection += "\n\nMANDATORY ROUTING:\n" + routingRules
                }

                // Inject user-defined custom tool descriptions
                let customTools = VaultOnlyPolicy.jobIsSealed ? [] : Config.customTools.filter { Config.isToolEnabled($0.name) }
                for ct in customTools {
                    toolSection += "\n            - \(ct.name): \(ct.description)"
                }

                // Inject the user's Siri Shortcuts so run_shortcut targets real names (Plan Z)
                if let shortcuts = ShortcutsCatalog.shared.promptBlock() {
                    toolSection += "\n\n            \(shortcuts.replacingOccurrences(of: "\n", with: "\n            "))"
                }
            }

            if hasOpenClaw {
                toolSection += """

            You also have an "execute" tool for the OpenClaw assistant gateway for actions \
            the built-in tools cannot handle.
            """
            }

            toolSection += """

            TOOL USAGE RULES:
            1. ALWAYS speak a brief verbal acknowledgment BEFORE calling any tool (e.g. "Let me check that", \
            "One moment", "Looking that up"). This prevents awkward silence while the tool runs.
            2. MULTI-STEP CHAINS: You can call multiple tools in sequence. After getting a result, \
            call another tool if needed. Example: lookup_contact → phone_call, or find_nearby → get_directions.
            3. Calendar proactive alerts automatically notify the user before events.
            4. If a tool takes a long time, you may hear "still working" updates — do not repeat them, just wait for the result.
            """

            // On GPT-Live another model runs the tools, so their rules go to that one.
            if let live = providerSession?.live { live.toolRules = toolSection } else { prompt += toolSection }
        }

        // Add location context if available
        if let location = locationContext?() {
            prompt += "\n\nUSER LOCATION: \(location)"
        }

        // Inject Field Assist vault content when a session is active.
        // Ground the live model in domain knowledge with source attribution.
        if let vaultContext = FieldSessionService.shared.promptContext() {
            prompt += "\n\n\(vaultContext)"
        }

        // Plan FO P3a — the bounded job block. The vault context above is assembled once, at
        // connect, and never again: a job started, numbered or re-scoped mid-session was invisible
        // to the model for the rest of that session. This block is small enough to re-inject, and
        // `LiveJobBridge` is what re-injects it.
        if let jobBlock = jobBridge.setupBlock() {
            prompt += "\n\n\(jobBlock)"
        }
        // Plan FO P3b — a debrief in progress, usually on a finished job, so not behind the job
        // block: which job it is about and what the model may not do during one.
        if let debriefBlock = jobBridge.setupDebriefBlock() {
            prompt += "\n\n\(debriefBlock)"
        }

        // Inject rolling visual scene memory (Plan AV) when enabled — temporal
        // awareness of what the user was just looking at. No-op when disabled.
        if let visualContext = VisualStateService.shared.promptContext() {
            prompt += "\n\n\(visualContext)"
        }

        // Inject the active project's knowledge-base grounding when it has documents (Plan AN).
        if let projectContext = ProjectContextService.shared.promptContext() {
            prompt += "\n\n\(projectContext)"
        }

        // Inject the pages read so far when a reading session is live (Plan BT). Without this,
        // Live mode had the reading_session tool but no corpus or spoiler rule — book questions
        // were answered from the model's world knowledge, the exact spoiler the feature exists to
        // prevent. The instruction is rebuilt on connect/reconnect (not per turn), so pages
        // captured mid-Live-session appear on the next reconnect; the spoiler rule itself is
        // present from the start, and stale-but-spoiler-safe beats absent.
        if let readingContext = ReadingCompanionService.shared.promptContext() {
            prompt += "\n\n\(readingContext)"
        }

        // Plan OR: what a watch mode adds where the phone asks its questions or takes its tools.
        if let watch, let watchBlock = WatchModeInstructions.sessionBlock(
            for: watch.mode, drive: watch.drive, takesTools: canHandleToolCalls) {
            prompt += "\n\n\(watchBlock)"
        }

        // Plan FF P1/PR5: the bounded handover that stands in for a conversation the server would
        // not resume. Last of the contexts, nearest the turn it is about.
        if let recoveredContext, !recoveredContext.isEmpty {
            prompt += "\n\n\(recoveredContext)"
        }

        if let always = StandingApprovalStore.shared.promptLine { prompt += "\n\n" + always }

        // Security baseline: untrusted-content / prompt-injection policy (mirrors Direct Mode).
        prompt += PromptInjectionPolicy.systemPromptPolicy

        // Plan FC P3. Two facts about this instruction, recorded rather than assumed:
        // it carries **no** wearer-memory block — no call to the memory store exists on this path,
        // unlike Direct mode — and it is assembled here, once per connect/reconfigure, then reused
        // for every turn of the session. A live turn is therefore never fresh per-turn retrieval,
        // and a "Live mode doesn't remember me" report is answered by the first fact instead of
        // sending someone after a retrieval bug.
        MemoryContextRecorder.recordLive(
            .notInjected(at: Date(), freshness: .connectSnapshot(age: 0)), route: memoryRoute)

        return prompt
    }

    /// The instruction a session would be configured with now. Test-only.
    func systemInstructionForTesting() -> String { buildSystemInstruction() }

    // MARK: - Frame Capture

    /// Periodically request frames from the camera and submit to the throttler.
    /// This is a fallback polling mechanism — the primary path is direct push via submitVideoFrame().
    private func startFrameCapture() {
        guard startsCamera else { return }
        frameTimer?.cancel()
        PrivacyLog.realtimeSession(logProvider, .framePollingStarted)
        let identity = sessionIdentity
        frameTimer = Task { [weak self] in
            guard let self else { return }
            var pollCount = 0
            while !Task.isCancelled && self.isActive && self.sessionIdentity == identity {
                if let image = await self.onRequestVideoFrame?() {
                    guard !Task.isCancelled, self.isActive, self.sessionIdentity == identity else { return }
                    pollCount += 1
                    if pollCount <= 3 || pollCount % 10 == 0 {
                        PrivacyLog.realtimeSession(logProvider, .framePolled, count: pollCount)
                    }
                    self.frameThrottler.submit(image)
                }
                // Sleep for half the frame interval so throttler can do its job
                let sleepMs = UInt64(Config.geminiLiveVideoFrameInterval * 500_000_000)
                try? await Task.sleep(nanoseconds: sleepMs)
            }
        }
    }
}

// MARK: - Live injection (Plan CB)

extension RealtimeSessionManager: LiveSessionInjecting {
    /// Never into an interpreter: it would translate whatever it was handed, possibly aloud.
    var canInject: Bool { isActive && connectionState == .ready && interpreterPair == nil }

    var liveSessionIdentity: Int { sessionIdentity }

    /// Gemini reports assistant activity; JSON adapters also expose input speech activity.
    var isBusyForInjection: Bool { (providerSession?.isModelSpeaking ?? false) || (providerSession?.isUserSpeaking ?? false) }

    /// Whether the session is in the middle of something now (someone speaking, a tool running),
    /// as opposed to merely open. Gemini reports no speech of the wearer's, so there it starts
    /// with the reply. Audio already handed to the player plays off the main thread and isn't
    /// asked about: that answer waits on the audio queue, and this is read between passages.
    var isExchangeUnderWay: Bool {
        isActive && (isBusyForInjection || toolCallRouter?.hasInFlightCalls == true)
    }

    func injectSharpImage(jpegData: Data) {
        guard supportsVision else { errorMessage = String(localized: "This realtime model does not support images."); return }
        providerSession?.sendHighResImage(jpegData: jpegData)
        LockedSessionLedger.shared.notePictureSent(lockedSession?().presence)
    }
    /// A photo a tool handed back (`capture_photo`, `photo_log`, `identify_money`), put in the
    /// model's view like `look_closely`'s still. The tool took it through the privacy chokepoint.
    /// A model with a small image limit gets it shrunk to fit. False when this session cannot take
    /// it, so the tool's result says a picture was left out instead of carrying it as text.
    func showToolPhoto(_ jpegData: Data) -> Bool {
        guard supportsVision else { return false }
        var jpeg = jpegData
        if let maximum = sessionModel?.profile?.mediaPolicy.imageMaxBase64Bytes,
           (jpeg.count + 2) / 3 * 4 > maximum {
            jpeg = LLMImagePreparer.prepared(jpeg, limits: .init(
                maxLongEdge: 1024, maxBytes: maximum / 4 * 3,
                qualitySteps: LLMImagePreparer.Limits.apiCeiling.qualitySteps))
        }
        guard (try? validateSharpImage(jpeg)) != nil else { return false }
        injectSharpImage(jpegData: jpeg)
        return true
    }
    func validateSharpImage(_ jpegData: Data) throws {
        guard supportsVision, sessionModel?.profile != .openAILiveV1 else { throw RealtimeAdapterError.unsupportedOperation(String(localized: "images")) }
        let media = sessionModel?.profile?.mediaPolicy ?? .init()
        if media.imageRequiresAudio, providerSession?.hasSentAudio != true {
            throw RealtimeAdapterError.imageBeforeAudio
        }
        if let maximum = media.imageMaxBase64Bytes, (jpegData.count + 2) / 3 * 4 > maximum {
            throw RealtimeAdapterError.imageTooLarge
        }
    }

    func injectText(_ text: String, completeTurn: Bool) {
        if !completeTurn { updateAppContext(text, key: "background"); return }
        guard supportsTextInjection else { errorMessage = String(localized: "This realtime model does not support text injection."); return }
        providerSession?.sendText(text, completeTurn: completeTurn)
    }
    /// Plan HY P3 — an announcement: answered now, with tools off for that response.
    func injectAnnouncement(_ text: String) {
        guard supportsTextInjection else { errorMessage = String(localized: "This realtime model does not support text injection."); return }
        providerSession?.sendText(text, completeTurn: true, toolsAllowed: false)
    }
    // MARK: - Reply check (Plan NA §5)

    private func makeReplyWatch(interpreting: Bool, model: RealtimeModelConfig) -> LiveReplyWatch? {
        guard !interpreting else { return nil }
        var scope = BlindReplyScreen.Scope.forTurn(activeModeId: Config.activeLiveAIModeId,
                                                   enabled: Config.blindReplyCheckEnabled)
        // Plan NN §5. A job can start mid-session, so whether one needs it is asked as it goes.
        scope.noManual = Config.fieldAssistActive
        guard !scope.isOff else { return nil }
        return LiveReplyWatch(provider: model.profile == .geminiLiveV1 ? .gemini : .json, scope: scope,
                              appLanguageIsEnglish: BlindReplyScreen.appLanguageIsEnglish)
    }

    /// Carry out what the watch decided. Every decision is the watch's; this only acts on them.
    private func applyReplyWatch(_ effects: [LiveReplyWatch.Effect]?) {
        guard let effects, !effects.isEmpty else { return }
        let provider = PrivacyToken(logProvider.rawValue)
        for effect in effects {
            switch effect {
            case .stopPlayback:
                let pending = audioManager.pendingPlaybackMilliseconds
                audioManager.stopPlayback()
                let line = effects.lazy.compactMap { effect -> BlindReplyLine? in
                    if case .speakLine(let line) = effect { return line } else { return nil }
                }.first ?? .safety
                BlindReplyCheckRecorder.recordLiveStop(provider: provider, pendingMilliseconds: pending, line: line)
            case .cancelResponse:
                providerSession.cancelResponse()
            case .muteUntilTurnEnd:
                break   // the watch's own latch (`isMuted`) gates the audio and the transcript
            case .markInterrupted:
                conversationRecorder.noteInterruption()
                sendAnswerEvent(.interrupted, identity: sessionIdentity)
            case .speakLine(let line):
                let text = line.text(live: true)
                if let onReplyCheckLine { onReplyCheckLine(text) } else { speakLocalCue(text) }
            case .noteForModel(let line):
                updateAppContext(line.modelNote, key: "replyCheck")
                BlindReplyCheckRecorder.recordModelNoted(provider: provider, line: line)
            case .record(let items):
                BlindReplyCheckRecorder.record(items, surface: .live, provider: provider)
            }
        }
    }

    func updateAppContext(_ text: String, key: String) {
        guard canInject, supportsContextUpdates else { return }
        providerSession?.updateContext(text, key: key)
    }
    func speakSuppliedText(_ text: String) {
        guard canInject, supportsSuppliedSpeech else { return }
        providerSession?.speakText(text)
    }
}

// MARK: - Conversation reset

/// Reset cycles the connection and clears local context plus any provider resumption handle.
extension RealtimeSessionManager: RealtimeSessionResetting {
    var isSessionActive: Bool { isActive }
    var holdsResumableContext: Bool { providerSession?.hasResumptionHandle ?? false }
    func stopLiveSession() { stopSession() }
    func startLiveSession() async { await startSession() }
}

// MARK: - Watch modes (Plan OR P1)

extension RealtimeSessionManager {
    private var watchNow: TimeInterval { Date().timeIntervalSinceReferenceDate }

    /// A watch mode's driver for this session, when the live mode is one and the session can keep
    /// its promise. Otherwise the mode's prefix stands by itself, which promises nothing unasked.
    ///
    /// GPT-Live runs the watch modes under its own watch block and speaks by itself. This driver
    /// does not steer it: quiet, carry on and a named thing reach it once that has been run
    /// against the model.
    private func startWatch(model: RealtimeModelConfig) {
        watch = nil
        frameThrottler.onFrameHash = nil
        guard interpreterPair == nil, model.profile != .openAILiveV1,
              let mode = WatchMode(liveModeID: Config.activeLiveAIMode.id) else { return }
        let drive = LiveModeOffer.Engine(model: model).drive
        guard WatchDrive.offered(mode, drive: drive, seesFrames: startsCamera) else { return }
        watch = WatchSessionDriver(mode: mode, drive: drive,
                                   powerMultiplier: PowerPolicyService.shared.posture.frameIntervalMultiplier)
        watchAskSerial = 0
        // Gemini Live is the engine here that speaks by itself, and only when its setup asks.
        providerSession?.wantsProactiveVideo = model.profile == .geminiLiveV1 && drive == .engine && mode.speaksUnasked
        // A hash of the frame the filter already passed. No image leaves the throttler for this.
        // Only a drive that produces an unasked line reads it.
        if drive != .none {
            frameThrottler.onFrameHash = { [weak self] hash in
                guard let self else { return }
                self.watch?.frame(hash: hash, at: self.watchNow)
            }
        }
        // A watch session is quiet by design, so it is not ended for being quiet. The clock already
        // runs: this only lengthens its limit, and keeps the warning time it was started with.
        idleClock.start(policy: WatchIdleRule.policy(running: idleClock.policy))
    }

    private var watchToolDeclarations: [[String: Any]] {
        guard canHandleToolCalls, let watch else { return [] }
        return WatchSessionTool.declarations(for: watch.mode)
    }

    /// The result of one of the watch mode's own tools, or nil when the name is not one of them.
    private func runWatchTool(name: String, args: [String: Any]) -> String? {
        guard let mode = watch?.mode,
              let call = WatchSessionTool.call(name: name, args: args, mode: mode),
              let outcome = watch?.tool(call, at: watchNow) else { return nil }
        applyWatch(outcome.effects)
        return outcome.result
    }

    /// A finished line of the wearer's.
    private func watchHeard(_ text: String) {
        guard watch != nil, !text.isEmpty else { return }
        applyWatch(watch?.wearerSaid(text, names: [Config.assistantName],
                                     assistantSpeaking: providerSession?.isModelSpeaking ?? false,
                                     at: watchNow))
    }

    /// The model answered a question from `ask`. A line is said only into a quiet session: sent
    /// while the model is speaking, the request would be refused and its text left in the
    /// conversation for the model to read later.
    private func watchAnswered(_ text: String, tag: String) {
        guard watch != nil, tag == WatchSilentAsk.tag(watchAskSerial) else { return }
        let busy = (providerSession?.isModelSpeaking ?? false) || (toolCallRouter?.hasInFlightCalls ?? false)
        applyWatch(watch?.cueAnswered(text, wearerSpeaking: providerSession?.isUserSpeaking ?? false,
                                      assistantBusy: busy, at: watchNow))
    }

    private func tickWatch() {
        guard watch != nil else { return }
        watch?.setPowerMultiplier(PowerPolicyService.shared.posture.frameIntervalMultiplier)
        let session = UnaskedSpeechGate.Session(
            cameraOn: isCameraStreaming,
            wearerSpeaking: providerSession?.isUserSpeaking ?? false,
            assistantSpeaking: providerSession?.isModelSpeaking ?? false,
            toolRunning: toolCallRouter?.hasInFlightCalls ?? false)
        applyWatch(watch?.tick(at: watchNow, session: session))
    }

    /// Carry out what the driver decided. Every decision is the driver's; this only acts on them.
    private func applyWatch(_ effects: [WatchSessionDriver.Effect]?) {
        guard let effects, !effects.isEmpty else { return }
        for effect in effects {
            switch effect {
            case .ask(let cue):
                // Reached only on a drive that asks (`LiveModeOffer.asksSilently`).
                guard canInject else { break }
                watchAskSerial += 1
                providerSession.askSilently(cue.text, tag: WatchSilentAsk.tag(watchAskSerial))
            case .speakLine(let line):
                // An ordinary response, so the line is in the conversation and the model knows it
                // said it. No tool may be called for it.
                guard canInject, supportsTextInjection else { break }
                providerSession.sendText(WatchModeInstructions.sayExactly(line), completeTurn: true, toolsAllowed: false)
            case .say(let line):
                if canInject, supportsSuppliedSpeech {
                    providerSession.speakText(line)
                } else {
                    speakLocalCue(line)
                }
            case .cutSpeech:
                audioManager.stopPlayback()
                providerSession.cancelResponse()
            case .confirmSound:
                onWatchConfirm?()
            case .noteForModel(let note):
                updateAppContext(note, key: "watch")
            }
        }
    }
}
