import Foundation
import Speech
import Combine

/// Provides real-time ambient captions — continuous transcription of surrounding speech.
/// Runs independently of the wake word / AI conversation pipeline.
/// Subscribes to audio buffers from WakeWordService's shared audio engine.
@MainActor
class AmbientCaptionService: ObservableObject {
    @Published var isActive = false
    @Published var currentCaption = ""
    @Published var captionHistory: [CaptionEntry] = []

    struct CaptionEntry: Identifiable, CaptionSequenced {
        let id = UUID()
        let text: String
        let timestamp: Date
        /// Monotonic id assigned on insert. `captionHistory` is capped, so consumers cannot track
        /// their position by array count — they track this instead (see `CaptionCursor`).
        let seq: UInt64
        /// Diarized speaker id (`nil` = unlabeled / single-speaker path). Resolve to a display
        /// name via `speakerRegistry`.
        var speaker: Int? = nil
        /// The speaker's label as it stood when this line's connection ended. `speaker` is only a
        /// number, and means somebody else on the next connection, so a settled line never asks the
        /// registry again.
        var settledSpeakerLabel: String? = nil
        /// Source-language transcript when `text` is a translation (BY P2) — the show-original
        /// ribbon. Nil on plain transcription paths.
        var original: String? = nil
        /// Detected source language of a translated caption (BY P3) — routes the entry to its
        /// leg in the two-way split view. Nil on plain transcription paths.
        var language: String? = nil

        /// The line a transcript, a recording or a meeting summary keeps: `Alice: …` for a named
        /// speaker, `Speaker 2: …` for a diarized one nobody has named yet, and the bare text when
        /// the caption was not diarized. The chips already showed who was talking; the places that
        /// outlive the chips dropped it.
        func labeledText(registry: SpeakerRegistry) -> String {
            speakerLabel(registry: registry).map { "\($0): \(text)" } ?? text
        }

        /// Who said it, as shown: the settled label, or the registry's for a live connection. Nil
        /// when the caption was not diarized.
        func speakerLabel(registry: SpeakerRegistry) -> String? {
            settledSpeakerLabel ?? speaker.map { registry.displayLabel(for: $0) }
        }
    }

    private var recognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    /// Live diarized provider, used instead of `SFSpeechRecognizer` when
    /// `Config.isDiarizationConfigured`. Nil on the default (unlabeled) path.
    private var diarizer: DeepgramSTTService?

    /// Long-form on-device recogniser (iOS 26 `SpeechAnalyzer`) for the plain path, when
    /// `CaptionEnginePolicy` picks it. One per recognition session; it never restarts itself.
    private var analyzerEngine: SpeechAnalyzerCaptionEngine?

    /// Set when the analyzer could not run in this captions session (unsupported locale, model
    /// not installed, a start or stream error): the plain path stays on `SFSpeechRecognizer`
    /// until captions stop. Cleared by `start()`.
    private var analyzerFellBack = false

    /// Translated-caption provider, cloud tier (BY P2). Nil unless the session picked it.
    private var translator: GeminiTranslationProvider?

    /// Translated-caption provider, on-device tier (BY P3): SenseVoice → Apple Translation.
    private var onDeviceTranslator: OnDeviceTranslationProvider?

    /// Translated-caption provider for one chosen language (Plan OH): Apple's recogniser for it,
    /// then the Translation role's translator.
    private var chosenLanguageTranslator: ChosenLanguageTranslationProvider?

    /// The language these captions are listening for, or nil when it is detected or not translated.
    @Published private(set) var listeningFor: String?
    /// Why these captions are not being translated though they were meant to be.
    @Published private(set) var translationProblem: TranslationUnavailable?
    /// Set only across the restart that follows a chosen language's recogniser failing.
    private var languageFailed = false
    /// The wearer's own switch of language, for this captions session only.
    private var languageOverride: String?
    /// Set by AppState: the language the tour in use is in, if it names one.
    var tourLanguage: () -> String? = { nil }
    /// Set by AppState: (saved model id, text, system prompt) → that model's answer.
    var completeWithModel: (@MainActor (String, String, String) async throws -> String)?

    /// The direction the live translation session was started with; nil when not translating.
    private var translationDirection: TranslationDirectionPolicy?

    /// Set by AppState — the Apple Translation engine (hosted in the app root) the on-device
    /// tier translates through, and reachability for the offline → on-device tier rule.
    weak var translationEngine: AppleTranslationEngine?
    weak var reachability: Reachability?

    /// Own ASR engine instance (model presence is filesystem state; the ~240 MB model itself
    /// loads lazily inside the recognizer, shared via the model directory).
    private let onDeviceASR = OnDeviceASREngine()

    /// Whether the live session is a translation session (either tier) — drives the two-way
    /// split overlay.
    var translationActive: Bool { translator != nil || onDeviceTranslator != nil || chosenLanguageTranslator != nil }

    /// Called each time a translated-caption session starts (either tier) — where the app says,
    /// once per launch, that an AI translation is starting (Plan HP P2 item 10). Recognition
    /// restarts call it again; the disclosure ledger is what keeps it to once.
    var onTranslationSessionStarted: (() -> Void)?

    /// Maps diarization speaker ids to names/colours for the caption chips. Names last as long as the
    /// connection that numbered the speakers (`settleSpeakerNames`).
    let speakerRegistry = SpeakerRegistry()

    /// Presence-suspended (Plan W v2): captions stay user-`isActive` but the recognition session is
    /// torn down while the user is *away* (disconnected/backgrounded), auto-resuming on return. Never
    /// triggered by mere idle — a user reading captions silently is still engaged.
    private(set) var presenceSuspended = false

    /// Whether a live recognition session is actually running: user-`isActive` minus the presence
    /// suspension, which tears the session down without the wearer switching anything off.
    var isTranscribing: Bool { isActive && !presenceSuspended }

    /// Fired when `isTranscribing` changes. Set by AppState so continuous scene narration knows
    /// the ear is spoken for (Plan CV).
    ///
    /// Captions never speak, so this is not two voices competing — it is two things narration
    /// must not do while a transcript is being made: put its own synthesized voice into the
    /// wearer's caption history (this path runs `.playAndRecord`/`.default` with no voice
    /// processing, so narration's output is transcribed as if a person had said it, and flows on
    /// into summaries, Spotlight and Brain), and speak one sentence at a wearer who is reading a
    /// different one. Captions win because a caption is another person talking and cannot be
    /// repeated; a description of a room can wait, and `FrameGate` will describe the room again
    /// if it changes meanwhile.
    var onTranscribingChanged: ((Bool) -> Void)?

    /// Last value handed to `onTranscribingChanged`, so it fires on genuine edges only.
    private var lastTranscribing = false

    /// Plan KP P5: called once when captions stop, with everything said since they started; not
    /// called when nothing was. AppState hands it to `CaptionSessionStore`, which writes it only
    /// while **Keep caption sessions** is on and never in Medical Compliance mode.
    var onSessionEnded: ((CaptionSession) -> Void)?

    /// Whether sessions are being kept. Read at every final caption, so no session is collected for
    /// the disk while the switch is off (the in-memory `meetingTranscript` is not a kept session),
    /// and a switch turned on mid-session keeps what follows. False in Medical Compliance mode.
    var keepsSessions: () -> Bool = { Config.keepCaptionSessions }

    /// The session being collected, while sessions are kept. A presence suspension is not a stop,
    /// so it carries on through one.
    private var sessionRecorder: CaptionSessionRecorder?

    /// Called with the session so far every `checkpointInterval`, when the app goes away and when
    /// the mode changes, so a crash or a kill keeps what was said; with nil when a checkpoint
    /// written earlier must go (the switch went off, Medical Compliance mode came on, or the
    /// session ended with nothing to keep). AppState hands it to `CaptionSessionStore`, which
    /// writes only under the same switch and never in Medical Compliance mode. Never called while
    /// sessions are not kept, unless to remove a checkpoint this service caused.
    var onSessionCheckpoint: ((CaptionSession?) -> Void)?

    static let checkpointInterval: TimeInterval = 30

    private var checkpointTask: Task<Void, Never>?
    /// What the last checkpoint held, for `CaptionCheckpointPolicy`.
    private var checkpointState = CaptionCheckpointPolicy.State()

    /// Reference to the wake word service for audio buffer forwarding
    weak var wakeWordService: WakeWordService?

    /// Set by AppState to `CaptureAudioRouter.captionGate` (Plan MO §6): every caption consumer
    /// hears silence while the assistant speaks on the phone speaker, whatever "Include Assistant
    /// Voice" says, so a reply is never transcribed as if a person had said it.
    weak var assistantVoiceGate: (any AssistantVoiceGating)?

    /// Extra words for `SFSpeechRecognizer` to listen for (Plan MO §8): a live-hints session's
    /// keywords and its documents' titles, set for the session and restored at its stop. Read at
    /// every recognition (re)start, so a change applies from the next request. Empty by default.
    /// Only that recogniser is given them. `SpeechAnalyzer`, which most captions run on, takes no
    /// list (`SpeechAnalyzerCaptionEngine.start`), so nothing may promise the wearer they help.
    var sessionContextualStrings: [String] = []

    /// Plan JI §7a: the session's captions must be recognised on the phone (a talk-through session
    /// on a job sealed to its vault, in Medical Compliance mode, Medical Local Only or a Private
    /// Conversation). While set, the plain recogniser is asked to stay on the device, and the
    /// translated and diarized paths, which send audio to a server, are not taken. Read at every
    /// recognition (re)start; set for the session and lifted at its stop. False by default.
    var sessionRequiresOnDeviceRecognition = false

    /// The id every caption path registers its mic consumer under.
    static let audioConsumerId = "ambient_captions"

    /// Set by AppState — the live caption line is mirrored to the in-lens HUD when the
    /// Glasses Display feature is on. No-ops on glasses without a display.
    weak var glassesDisplay: GlassesDisplayService?

    /// Previous buffer forwarder (if transcription was using it)
    private var previousForwarder: ((AVAudioPCMBuffer) -> Void)?

    /// Timer to detect silence and finalize captions
    private var silenceTimer: Timer?
    private let silenceThreshold: TimeInterval = 2.0

    /// Max history entries to keep
    private let maxHistory = 50

    /// Every final caption of this session, oldest first: what a meeting summary reads, so it
    /// covers the whole meeting and not just the last `maxHistory` lines (`MeetingTranscriptBuffer`).
    /// Memory only, like `captionHistory`: never written down, logged or kept past the process.
    /// Emptied when captions start and by `clearHistory()`; kept through `stop()`, because the
    /// summary is usually asked for after captions stop.
    private(set) var meetingTranscript = MeetingTranscriptBuffer()

    /// Ever-increasing caption id. Never reset — a consumer holding an older `seq` must not have
    /// it silently reused, or it would stop seeing new captions.
    private var nextSeq: UInt64 = 0

    private func makeSeq() -> UInt64 {
        nextSeq += 1
        return nextSeq
    }

    /// Rolling transcript for current utterance
    private var lastFinalizedText = ""

    // Plan BY P1 — caption mechanics behind `Config.captionCompactionEnabled` (default on;
    // behavior-preserving for short utterances by construction — a single-segment caption renders
    // and finalizes identically). The compactor keeps one caption entry accumulating across the
    // recognizer's premature endpoints; the debouncer decides which endpoints were premature.
    private var compactor = CaptionCompactor()
    private var endpointDebouncer = EndpointDebouncer()
    private var endpointCommitTask: Task<Void, Never>?

    init() {
        recognizer = SFSpeechRecognizer(locale: SpeechLocaleResolver.current)
    }

    // MARK: - Public API

    func start() {
        guard !isActive else { return }
        guard let recognizer = recognizer, recognizer.isAvailable else {
            PrivacyLog.speech(.ambientCaptions, .recognizerUnavailable)
            return
        }

        isActive = true
        currentCaption = ""
        analyzerFellBack = false
        meetingTranscript.removeAll()
        sessionRecorder = keepsSessions() ? CaptionSessionRecorder(startedAt: Date()) : nil
        checkpointState = CaptionCheckpointPolicy.State()
        startCheckpointing()
        startRecognitionSession()
        syncTranscribing()
        PrivacyLog.speech(.ambientCaptions, .started)
    }

    func stop() {
        isActive = false
        presenceSuspended = false
        languageOverride = nil
        translationProblem = nil
        stopRecognitionSession()
        currentCaption = ""
        glassesDisplay?.clear()
        syncTranscribing()
        PrivacyLog.speech(.ambientCaptions, .stopped)
        // After the teardown, which commits a caption still pending, so the last line is kept too.
        endSession()
    }

    /// Hand the finished session on, with each diarised line named as the registry names it now.
    /// Keeping it replaces its checkpoint; with nothing to keep, a checkpoint this session wrote
    /// is removed.
    private func endSession() {
        checkpointTask?.cancel()
        checkpointTask = nil
        let wroteCheckpoint = checkpointState.onDisk
        checkpointState = CaptionCheckpointPolicy.State()
        let recorder = sessionRecorder
        sessionRecorder = nil
        let registry = speakerRegistry
        if let session = recorder?.finish(at: Date(), speakerLabel: { registry.displayLabel(for: $0) }) {
            onSessionEnded?(session)
        } else if wroteCheckpoint {
            onSessionCheckpoint?(nil)
        }
    }

    // MARK: - Checkpoint

    private func startCheckpointing() {
        checkpointTask?.cancel()
        checkpointTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.checkpointInterval * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.checkpointSession()
            }
        }
    }

    /// Write the session so far, if sessions are kept and something new was said since the last
    /// checkpoint; remove the last checkpoint if sessions are no longer kept. Called on the
    /// interval, when the app goes to the background, on a presence suspension and on a mode
    /// change. A no-op when captions are not running a session.
    func checkpointSession() {
        let keeps = keepsSessions()
        if !keeps { sessionRecorder = nil }
        let action = CaptionCheckpointPolicy.action(
            keepsSessions: keeps, turns: sessionRecorder?.pending.count ?? 0, state: checkpointState)
        switch action {
        case .none:
            return
        case .clear:
            checkpointState = CaptionCheckpointPolicy.State()
            onSessionCheckpoint?(nil)
        case .write(let turns):
            guard let recorder = sessionRecorder, let last = recorder.pending.last else { return }
            let registry = speakerRegistry
            let session = recorder.finish(at: last.at, speakerLabel: { registry.displayLabel(for: $0) })
            checkpointState = CaptionCheckpointPolicy.State(turns: turns, onDisk: true)
            onSessionCheckpoint?(session)
        }
    }

    /// Presence-aware suspend (Plan W v2): a user-started caption stream pauses only when the user is
    /// fully *away* (disconnected/backgrounded) — never on mere idle, since they may be silently
    /// reading. Keeps `isActive` true so it knows to resume. No-op unless captions are active.
    func suspendForPresence() {
        guard isActive, !presenceSuspended else { return }
        presenceSuspended = true
        stopRecognitionSession()
        currentCaption = ""
        glassesDisplay?.clear()
        syncTranscribing()
        PrivacyLog.speech(.ambientCaptions, .suspended, detail: PrivacyToken("presenceAway"))
        // Away is when an app is most likely to be killed: keep what was said so far.
        checkpointSession()
    }

    /// Resume a presence-suspended caption stream when the user returns. No-op otherwise.
    func resumeForPresence() {
        guard isActive, presenceSuspended else { return }
        presenceSuspended = false
        startRecognitionSession()
        syncTranscribing()
        PrivacyLog.speech(.ambientCaptions, .resumed, detail: PrivacyToken("presence"))
    }

    /// Fire `onTranscribingChanged` if the live-session state actually changed. Called from every
    /// path that starts or tears one down, rather than from the recognizer callbacks: a session
    /// restarting for continuous recognition is not a gap anyone downstream should react to.
    private func syncTranscribing() {
        let now = isTranscribing
        guard now != lastTranscribing else { return }
        lastTranscribing = now
        onTranscribingChanged?(now)
    }

    /// Re-pick the transcription backend after a mode/config change (e.g. HIPAA toggled). If a
    /// session is live, tear it down and restart on the now-correct path: under HIPAA the cloud
    /// diarizer is gone and the on-device `SFSpeechRecognizer` takes over, so any Deepgram socket
    /// closes deterministically instead of waiting for the next audio buffer. No-op when inactive
    /// or presence-suspended (the suspend path already picks the right backend on resume).
    func reconfigureForModeChange() {
        // Medical Compliance mode turning on takes the checkpoint with it, at once.
        if isActive { checkpointSession() }
        guard isActive, !presenceSuspended else { return }
        stopRecognitionSession()
        startRecognitionSession()
        PrivacyLog.speech(.ambientCaptions, .reconfigured, detail: PrivacyToken("modeChange"))
    }

    func clearHistory() {
        captionHistory.removeAll()
        meetingTranscript.removeAll()
    }

    // MARK: - Recognition Session

    private func startRecognitionSession() {
        // Plan W v2: never (re)start while presence-suspended — guards the continuous-recognition
        // self-restart paths (final-result / no-speech / error) from reviving a suspended stream.
        guard !presenceSuspended else { return }
        stopRecognitionSession()

        // Translated-caption path (BY P2/P3 — opt-in): tier picked per session — HIPAA/offline
        // route on-device, else cloud (`TranslationRoutePolicy`). Takes precedence over
        // diarization (whether the two compose is an open BY decision, deferred with the
        // speaker-chip rail). An unavailable tier falls through to plain transcription.
        // A tour in another language asks for translation by itself, on the phone only (Plan OH §7).
        translationProblem = nil
        let wantsTranslation = heardChoice() != nil
        if wantsTranslation, !sessionRequiresOnDeviceRecognition, startTranslationSession() {
            onTranslationSessionStarted?()
            return
        }

        // Diarized path (opt-in, keyed, non-HIPAA): label captions with speaker chips via
        // Deepgram. When off/unconfigured this is skipped entirely and the on-device
        // SFSpeechRecognizer path below runs exactly as before.
        if Config.isDiarizationConfigured, !sessionRequiresOnDeviceRecognition {
            startDiarizedSession()
            return
        }

        // Plain captions: iOS 26's long-form recogniser when the locale's model is here
        // (`CaptionEnginePolicy`), which hears a meeting end to end with no restarts; otherwise,
        // and after any failure of it this session, `SFSpeechRecognizer` below.
        if CaptionEnginePolicy.shouldTry(enabled: Config.captionSpeechAnalyzerEnabled,
                                         fellBackThisSession: analyzerFellBack) {
            startAnalyzerSession()
            return
        }

        startSpeechRecognizerSession()
    }

    /// The plain path on `SFSpeechRecognizer`: restarts itself after each final result and error.
    private func startSpeechRecognizerSession() {
        let recognition = MedicalSystemRequestGuard.recognition(
            wantsOnDevice: sessionRequiresOnDeviceRecognition,
            localeSupportsOnDevice: recognizer?.supportsOnDeviceRecognition ?? false)
        guard recognition != .refused else {
            NoticeCenter.shared.post(SystemRequestRefusal.speechMessage, severity: .warning, source: .app)
            stop()
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if !sessionContextualStrings.isEmpty {
            request.contextualStrings = sessionContextualStrings
        }
        request.requiresOnDeviceRecognition = recognition == .onDevice
        self.recognitionRequest = request

        // Hook into the shared audio engine's buffer stream (named consumer)
        addCaptionAudioConsumer { [weak self] buffer in
            Task { @MainActor in
                self?.recognitionRequest?.append(buffer)
            }
        }

        recognitionTask = recognizer?.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self = self, self.isActive else { return }

                if let result = result {
                    let text = RecognizedBrandName.corrected(result.bestTranscription.formattedString)
                    if Config.captionCompactionEnabled {
                        // Tokens arriving cancel a held endpoint: the previous "final" was a
                        // premature split, and this session's text continues the same caption.
                        if self.endpointDebouncer.tokensArrived(now: Date()) {
                            self.endpointCommitTask?.cancel()
                            self.compactor.beginContinuation()
                        }
                        self.compactor.acceptSegmentInterim(text)
                        let rendered = self.compactor.rendered
                        self.currentCaption = rendered
                        self.showOnLens(rendered)
                    } else {
                        self.currentCaption = text
                        self.showOnLens(text)
                    }
                    self.resetSilenceTimer()

                    if result.isFinal {
                        if Config.captionCompactionEnabled {
                            self.holdEndpointThenCommit()
                        } else {
                            self.finalizeCaption(text)
                        }
                        // Restart for continuous recognition
                        if self.isActive {
                            self.startRecognitionSession()
                        }
                    }
                }

                if let error = error {
                    let nsError = error as NSError
                    // Ignore cancellation errors and "no speech detected"
                    if nsError.domain == "kAFAssistantErrorDomain" && nsError.code == 1110 {
                        // No speech detected — restart
                        if self.isActive {
                            self.restartAfterDelay()
                        }
                    } else if nsError.code != 216 { // 216 = cancelled
                        PrivacyLog.speech(.ambientCaptions, .recognitionFailed,
                                          error: SafeErrorSummary(error))
                        if self.isActive {
                            self.restartAfterDelay()
                        }
                    }
                }
            }
        }
    }

    /// The plain path on `SpeechAnalyzer`, fed by the same shared-engine buffer fan-out and the
    /// same assistant-voice gate as every caption path (no second mic session). The engine checks
    /// the locale and its model first; if it cannot run, or fails at any point, this session falls
    /// back to `SFSpeechRecognizer` (and a supported locale's model is asked for in the background,
    /// for the next session). Device-pending; the policy and the result mapping are unit-tested.
    ///
    /// Compaction (`Config.captionCompactionEnabled`) is deliberately not applied here, and neither
    /// is the silence timer. Both exist for `SFSpeechRecognizer`, whose "final" is often a premature
    /// endpoint (the compactor and debouncer join those back into one caption) and which can leave a
    /// partial unfinalised in silence (the timer commits it). The analyzer's finals are its own
    /// settled segments and it finalises after silence itself: holding each final for the debounce
    /// would only delay it and merge separate segments into one entry, and committing a volatile
    /// line from a timer would commit it twice once the analyzer finalised it.
    private func startAnalyzerSession() {
        let engine = SpeechAnalyzerCaptionEngine()
        let locale = SpeechLocaleResolver.current
        engine.onEvent = { [weak self, weak engine] event in
            guard let self, let engine, self.analyzerEngine === engine, self.isActive else { return }
            switch event {
            case .volatile(let heard):
                let text = RecognizedBrandName.corrected(heard)
                self.currentCaption = text
                if !text.isEmpty { self.showOnLens(text) }
            case .final(let text):
                self.finalizeCaption(text)
            }
        }
        engine.onUnavailable = { [weak self, weak engine] availability in
            guard let self, let engine, self.analyzerEngine === engine else { return }
            let decision = CaptionEnginePolicy.decide(enabled: true, fellBackThisSession: false,
                                                      availability: availability)
            if decision == .sfSpeech(installAssets: true) {
                SpeechAnalyzerCaptionEngine.installAssetsInBackground(for: locale)
            }
            PrivacyLog.speech(.ambientCaptions, .engineSelected, language: PrivacyToken(locale.identifier),
                              detail: PrivacyToken(availability == .unsupported ? "sfSpeech.unsupported"
                                                                                 : "sfSpeech.notInstalled"))
            self.fallBackFromAnalyzer()
        }
        engine.onFailure = { [weak self, weak engine] error in
            guard let self, let engine, self.analyzerEngine === engine else { return }
            PrivacyLog.speech(.ambientCaptions, .engineFailed, detail: PrivacyToken("speechAnalyzer"),
                              error: SafeErrorSummary(error))
            self.fallBackFromAnalyzer()
        }
        analyzerEngine = engine
        let feed = engine.feed
        addCaptionAudioConsumer { buffer in
            feed.append(buffer)
        }
        engine.start(locale: locale)
    }

    /// The analyzer cannot run, or stopped working: `SFSpeechRecognizer` for the rest of this
    /// captions session. Restarting tears the analyzer down first, committing its live line.
    private func fallBackFromAnalyzer() {
        analyzerFellBack = true
        guard isActive, !presenceSuspended else { return }
        startRecognitionSession()
    }

    /// Translated captions (BY P2/P3), fed by the same shared-engine buffer fan-out (no second
    /// mic session). Picks the tier per session and returns false when none is usable, so the
    /// caller falls through to plain transcription in the same invocation. Device-pending; the
    /// tier policy, stream folding, and utterance segmentation it relies on are unit-tested.
    private func startTranslationSession() -> Bool {
        guard let choice = heardChoice() else { return false }
        let translationRole = Config.translationRole
        let route = TranslationRoutePolicy.route(.init(
            hipaa: Config.hipaaMode,
            offline: !(reachability?.isOnline ?? true),
            phoneOnly: choice.phoneOnly,
            twoWay: Config.translationTwoWayEnabled,
            choice: translationRole,
            language: choice.language,
            languageInstalled: choice.language.map { SpokenLanguageStore.shared.isInstalled($0) } ?? false,
            languageFailed: languageFailed,
            geminiConfigured: Config.isTranslationCloudConfigured,
            detectorReady: onDeviceASR.isReady))
        let direction = TranslationRouting.currentDirection()
        listeningFor = nil

        switch route {
        case .geminiLive:
            let translator = GeminiTranslationProvider()
            translator.onSegment = { [weak self] segment in
                self?.handleTranslationSegment(segment)
            }
            do {
                try translator.start(direction: direction)
            } catch {
                PrivacyLog.speech(.liveTranslation, .providerUnavailable,
                                  detail: PrivacyToken("cloud"), error: SafeErrorSummary(error))
                return false
            }
            self.translator = translator
            translationDirection = direction
            addCaptionAudioConsumer { [weak self] buffer in
                Task { @MainActor in self?.translator?.sendAudio(buffer) }
            }
            return true

        case .phone(.language(let language), let kind):
            guard let words = textTranslator(kind) else { return false }
            let provider = ChosenLanguageTranslationProvider(language: language, translator: words)
            provider.onSegment = { [weak self] segment in self?.handleTranslationSegment(segment) }
            provider.onHearing = { [weak self] text in
                // The words as said, on the phone only: the lens shows what has been translated.
                guard let self, self.isActive else { return }
                self.currentCaption = RecognizedBrandName.corrected(text)
            }
            provider.onUnavailable = { [weak self, weak provider] modelMissing in
                guard let self, let provider, self.chosenLanguageTranslator === provider else { return }
                // Out for this restart, so it can't come straight back here. A later one tries again.
                if modelMissing { SpokenLanguageStore.shared.noteMissing(language) } else { self.languageFailed = true }
                if self.isActive { self.startRecognitionSession() }
                self.languageFailed = false
                if modelMissing { Task { await SpokenLanguageStore.shared.refresh() } }
            }
            do {
                try provider.start(direction: direction)
            } catch {
                PrivacyLog.speech(.liveTranslation, .providerUnavailable,
                                  detail: PrivacyToken("chosenLanguage"), error: SafeErrorSummary(error))
                return false
            }
            chosenLanguageTranslator = provider
            translationDirection = direction
            listeningFor = language
            let feed = provider.feed
            addCaptionAudioConsumer { buffer in feed.append(buffer) }
            return true

        case .phone(.detecting, let kind):
            guard let words = textTranslator(kind) else { return false }
            let provider = OnDeviceTranslationProvider(asr: onDeviceASR, engine: words)
            provider.onSegment = { [weak self] segment in
                self?.handleTranslationSegment(segment)
            }
            do {
                try provider.start(direction: direction)
            } catch {
                PrivacyLog.speech(.liveTranslation, .providerUnavailable,
                                  detail: PrivacyToken("onDevice"), error: SafeErrorSummary(error))
                return false
            }
            onDeviceTranslator = provider
            translationDirection = direction
            addCaptionAudioConsumer { [weak self] buffer in
                Task { @MainActor in self?.onDeviceTranslator?.sendAudio(buffer) }
            }
            return true

        case .unavailable(let reason):
            translationProblem = reason
            PrivacyLog.speech(.liveTranslation, .translationUnavailable)
            return false
        }
    }

    /// The Translation role's translator for words the phone heard. A saved model falls back to
    /// Apple's translation, line by line.
    private func textTranslator(_ kind: TranslationRoute.Translator) -> (any CaptionTextTranslator)? {
        guard case .model(let id) = kind, let completeWithModel else { return translationEngine }
        return ModelTextTranslator(fallback: translationEngine) { text, system in
            try await completeWithModel(id, text, system)
        }
    }

    /// What these captions listen for: the wearer's switch for this session, the tour's, the setting.
    private func heardChoice() -> HeardLanguagePolicy.Choice? {
        HeardLanguagePolicy.choice(translateOn: Config.translationCaptionsEnabled, setting: Config.heardLanguage,
                                   tour: tourLanguage(), override: languageOverride)
    }

    /// The tour moved somewhere with another language: a switch made for the last place is over.
    func tourLanguageChanged() {
        languageOverride = nil
        reconfigureForModeChange()
    }

    /// Listen for another language until these captions stop (Plan OH §8). Nil detects it.
    func listen(for language: String?) {
        languageOverride = language ?? HeardLanguagePolicy.detect
        reconfigureForModeChange()
    }

    /// Both tiers land here. The phone surface shows every leg; the in-lens HUD shows only the
    /// wearer's leg — in two-way, the line addressed to *them* (BY P3). Finals repeat the HUD
    /// text (a no-op for the cloud tier, where final == last interim; the only text the
    /// interim-less on-device tier ever shows). Not private: the simulated Display hands it lines,
    /// because the Simulator can't recognise speech.
    func handleTranslationSegment(_ segment: TranslationSegment) {
        guard isActive else { return }
        let direction = translationDirection ?? .oneWay(target: Config.translationTargetLanguage)
        let wearerLeg = TranslationRouting.isWearerLeg(
            detected: segment.language, direction: direction,
            wearerLanguage: Config.translationWearerLanguage)
        if segment.isFinal {
            let renderLanguage = direction.renderLanguage(forDetected: segment.language)
                ?? Config.translationWearerLanguage
            if wearerLeg { showOnLens(segment.text) }
            finalizeCaption(segment.text, original: segment.original,
                            language: segment.language, expectedLocale: renderLanguage)
        } else {
            currentCaption = segment.text
            if wearerLeg { showOnLens(segment.text) }
            resetSilenceTimer()
        }
    }

    /// Live diarized recognition via Deepgram, fed by the same shared-engine buffer fan-out the
    /// SFSpeech path uses (no second mic session). Device-pending; the JSON→segment parsing it
    /// relies on is unit-tested.
    private func startDiarizedSession() {
        let diarizer = DeepgramSTTService()
        diarizer.onSegment = { [weak self] segment in
            guard let self, self.isActive else { return }
            // The live line names the speaker too, so the HUD shows who is talking, not only what.
            let text = RecognizedBrandName.corrected(segment.text)
            let liveLine = segment.speaker.map { "\(self.speakerRegistry.displayLabel(for: $0)): \(text)" } ?? text
            self.currentCaption = liveLine
            // Plan LC §6: on the lens the speaker is its own meta line over the words.
            self.showOnLens(text, speaker: segment.speaker)
            self.resetSilenceTimer()
            if segment.isFinal {
                self.finalizeCaption(text, speaker: segment.speaker)
            }
        }
        self.diarizer = diarizer
        diarizer.start()

        addCaptionAudioConsumer { [weak self] buffer in
            Task { @MainActor in self?.diarizer?.sendAudio(buffer) }
        }
    }

    /// Registers a caption path's mic consumer, through the caption voice gate (Plan MO §6). The
    /// only place captions take mic audio: `CaptionAudioGateTests` fails on any other registration.
    private func addCaptionAudioConsumer(_ append: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        wakeWordService?.addAudioBufferConsumer(
            id: Self.audioConsumerId,
            handler: Self.captionAudioConsumer(gate: assistantVoiceGate, append: append))
    }

    /// A caption consumer behind the gate: each buffer, or a silent one of the same shape, on to
    /// `append`. The recorder's wrapper, so both paths treat a buffer identically.
    nonisolated static func captionAudioConsumer(
        gate: (any AssistantVoiceGating)?,
        append: @escaping @Sendable (AVAudioPCMBuffer) -> Void
    ) -> @Sendable (AVAudioPCMBuffer) -> Void {
        AudioRecordingService.gatedConsumer(gate: gate, append: append)
    }

    /// Plan LC §6: the live text as the lens's caption frame (`HUDCaptionBuilder`): up to three
    /// rows, the last few finals of the same speaker carried in front of it, the speaker's label
    /// when diarization gives one, and the mic mark while capture is live. The visual notes a
    /// recording inserts into the history are not speech and are never carried.
    private func showOnLens(_ live: String, speaker: Int? = nil) {
        guard let glassesDisplay else { return }
        let registry = speakerRegistry
        let label = speaker.map { registry.displayLabel(for: $0) }
        let recent = captionHistory.prefix(HUDCaptionBuilder.carriedFinals).reversed()
            .filter { !$0.text.hasPrefix("[Visual:") }
            .map { entry in
                HUDCaptionBuilder.Final(text: entry.text, at: entry.timestamp,
                                        speaker: entry.speakerLabel(registry: registry))
            }
        guard let caption = HUDCaptionBuilder.caption(live: live, speaker: label, recent: recent,
                                                      now: Date(), listening: isTranscribing) else { return }
        glassesDisplay.showCaption(caption)
    }

    private func stopRecognitionSession() {
        // Session teardown commits any pending caption rather than dropping it — the analyzer's
        // live line too, since its stop does not wait for results still in flight.
        if let engine = analyzerEngine {
            analyzerEngine = nil
            let pending = engine.volatileText
            engine.stop()
            if !pending.isEmpty { finalizeCaption(pending) }
        }
        endpointCommitTask?.cancel()
        endpointCommitTask = nil
        if Config.captionCompactionEnabled {
            endpointDebouncer.committed()
            let pending = compactor.finalize()
            if !pending.isEmpty { finalizeCaption(pending) }
        }
        silenceTimer?.invalidate()
        silenceTimer = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        diarizer?.stop()
        diarizer = nil
        translator?.stop()
        translator = nil
        onDeviceTranslator?.stop()
        onDeviceTranslator = nil
        chosenLanguageTranslator?.stop()
        chosenLanguageTranslator = nil
        listeningFor = nil
        translationDirection = nil
        wakeWordService?.removeAudioBufferConsumer(id: Self.audioConsumerId)
        settleSpeakerNames()
    }

    /// The connection that numbered the speakers is gone, and the next one numbers them afresh. Each
    /// line already said keeps the label it had, on screen, in the meeting transcript and in the
    /// session being kept; then every name is forgotten. Part of every teardown, so a pause, a mode
    /// change and a stop all end the names the same way.
    private func settleSpeakerNames() {
        let registry = speakerRegistry
        if captionHistory.contains(where: { $0.speaker != nil && $0.settledSpeakerLabel == nil }) {
            captionHistory = captionHistory.map { entry in
                var settled = entry
                settled.settledSpeakerLabel = entry.speakerLabel(registry: registry)
                return settled
            }
        }
        meetingTranscript.settleSpeakers { registry.displayLabel(for: $0) }
        sessionRecorder?.settleSpeakers { registry.displayLabel(for: $0) }
        registry.forgetAll()
    }

    private func restartAfterDelay() {
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000) // 0.5s
            if self.isActive {
                self.startRecognitionSession()
            }
        }
    }

    // MARK: - Caption Management

    /// Inject a visual description (photo caption) into the caption history.
    /// Used when a photo is taken during an audio recording so the meeting
    /// transcript and assistant have context about what was seen.
    func insertVisualNote(_ description: String) {
        let note = "[Visual: \(description)]"
        let entry = CaptionEntry(text: note, timestamp: Date(), seq: makeSeq())
        captionHistory.insert(entry, at: 0)
        meetingTranscript.append(.init(text: entry.text, timestamp: entry.timestamp))
        if captionHistory.count > maxHistory {
            captionHistory = Array(captionHistory.prefix(maxHistory))
        }
        PrivacyLog.speech(.ambientCaptions, .noteInserted)
    }

    /// Hold the endpoint for the debounce window; commit only if no more tokens arrive (Plan BY).
    /// A premature endpoint is cancelled by `tokensArrived` in the recognition callback, and the
    /// caption keeps accumulating instead of splitting mid-sentence.
    private func holdEndpointThenCommit() {
        endpointDebouncer.endpointSignaled(now: Date())
        endpointCommitTask?.cancel()
        endpointCommitTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: UInt64(self.endpointDebouncer.holdInterval * 1_000_000_000))
            guard !Task.isCancelled, self.endpointDebouncer.shouldCommit(now: Date()) else { return }
            self.endpointDebouncer.committed()
            let final = self.compactor.finalize()
            self.finalizeCaption(final)
        }
    }

    private func finalizeCaption(_ text: String, speaker: Int? = nil, original: String? = nil,
                                 language: String? = nil, expectedLocale: String? = nil) {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        // BS P1: captions feed summaries, the Spotlight index, and Brain — drop
        // unmistakable silence-decode artifacts regardless of which engine produced them
        // (the filter is conservative; real speech passes). Translated captions pass their
        // target language as the expected locale — judging Chinese output against the device's
        // STT locale would flag every caption as a CJK hallucination (BY P2).
        let locale = expectedLocale ?? Config.speechRecognitionLocale
        guard TranscriptGuard.filter(text, expectedLocaleIdentifier: locale) != nil else {
            // The rejected text is still a transcript of what someone near the wearer said;
            // failing a quality filter does not reclassify it.
            PrivacyLog.speech(.ambientCaptions, .artifactDropped,
                              language: PrivacyToken(locale), characters: text.count)
            return
        }

        // Only add if it's meaningfully different from the last finalized text
        let trimmed = RecognizedBrandName.corrected(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard trimmed != lastFinalizedText else { return }

        lastFinalizedText = trimmed
        let entry = CaptionEntry(text: trimmed, timestamp: Date(), seq: makeSeq(),
                                 speaker: speaker, original: original, language: language)
        captionHistory.insert(entry, at: 0)
        meetingTranscript.append(.init(text: entry.text, timestamp: entry.timestamp, speaker: entry.speaker,
                                       original: entry.original, language: entry.language))
        recordForSession(entry)

        // Trim history
        if captionHistory.count > maxHistory {
            captionHistory = Array(captionHistory.prefix(maxHistory))
        }

        currentCaption = ""
    }

    /// Plan KP P5: add a final caption to the session being kept. With the switch off nothing is
    /// held; turned on mid-session, the session starts here. During `stop()`'s teardown (no longer
    /// active) a pending caption joins a session already running but never starts one.
    private func recordForSession(_ entry: CaptionEntry) {
        guard keepsSessions() else {
            sessionRecorder = nil
            return
        }
        if sessionRecorder == nil, isActive {
            sessionRecorder = CaptionSessionRecorder(startedAt: entry.timestamp)
        }
        sessionRecorder?.append(text: entry.text, original: entry.original, speaker: entry.speaker,
                                at: entry.timestamp)
    }

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: silenceThreshold, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                if !self.currentCaption.isEmpty {
                    // On the translation path the caption is target-language text — judge it
                    // against that locale, not the device STT locale (BY P2; see finalizeCaption).
                    let translating = self.translator != nil || self.onDeviceTranslator != nil
                    let locale = translating ? Config.translationWearerLanguage : nil
                    self.finalizeCaption(self.currentCaption, expectedLocale: locale)
                }
            }
        }
    }
}

/// When the caption service writes, replaces or removes its in-progress checkpoint (pure).
enum CaptionCheckpointPolicy {

    /// What the last checkpoint this session wrote held.
    struct State: Equatable {
        var turns = 0
        var onDisk = false
    }

    enum Action: Equatable {
        case none
        /// Write the session so far, `turns` lines long.
        case write(turns: Int)
        /// Remove the checkpoint written earlier.
        case clear
    }

    /// Sessions not kept: remove a checkpoint this session wrote, otherwise touch nothing.
    /// Kept: write when there are lines the last checkpoint did not have.
    static func action(keepsSessions: Bool, turns: Int, state: State) -> Action {
        guard keepsSessions else { return state.onDisk ? .clear : .none }
        guard turns > 0, turns != state.turns else { return .none }
        return .write(turns: turns)
    }
}

extension AmbientCaptionService: MedicalSpeechListener {
    /// Only the Apple recogniser's own request can be on a server here, and it is the one that is
    /// open; the analyzer and the translators keep their sessions.
    func medicalLocalOnlyChanged(enforcing: Bool) {
        guard enforcing, recognitionRequest?.requiresOnDeviceRecognition == false else { return }
        reconfigureForModeChange()
    }
}
