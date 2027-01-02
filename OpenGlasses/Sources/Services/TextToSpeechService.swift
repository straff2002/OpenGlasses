import Foundation
import AVFoundation
import NaturalLanguage

/// Text-to-speech service using ElevenLabs for natural voice
/// Falls back to iOS AVSpeechSynthesizer if no API key or quota exhausted
@MainActor
class TextToSpeechService: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {

    /// The ElevenLabs model every reply is sent to. Multilingual, so the reply-language rule lets
    /// the user's own language through (`ReplyLanguagePolicy`).
    nonisolated static let elevenLabsModelID = "eleven_flash_v2_5"
    /// The model a Māori reply is sent to: `elevenLabsModelID`'s published languages leave Māori out.
    /// v3 is slower to answer. v4 and v4 Turbo list Māori too, but ElevenLabs offers them on its
    /// dialogue endpoints, not the speech one used here.
    nonisolated static let elevenLabsMaoriModelID = "eleven_v3"

    @Published var isSpeaking: Bool = false

    /// When true, TTS only speaks when glasses are connected (privacy mode).
    /// Set to false to allow phone speaker output without glasses.
    var requireGlassesForSpeech: Bool = true

    /// Checked before speaking — set by AppState when glasses connect/disconnect.
    var glassesConnected: Bool = false

    /// The system voice. A `var` behind a factory (Plan GB P4): a wedged synthesizer is replaced,
    /// not waited on, and a media-services reset leaves the old one unusable anyway.
    private var synthesizer: any SpeechSynthesizing
    private let synthesizerFactory: @MainActor () -> any SpeechSynthesizing

    /// Plan GB P4 — the system-voice utterance being watched, and when it last showed signs of life.
    private struct SystemUtteranceWatch {
        let utterance: ObjectIdentifier
        var speakAt: Date
        var didStartAt: Date?
        var lastBoundaryAt: Date?
        /// How far into the spoken form the voice is, 0…1.
        var fraction: Double = 0
        let characters: Int
        let rate: Float
    }
    private var systemWatch: SystemUtteranceWatch?
    /// Set by the watchdog when it released a wedged utterance; read by the retry loop.
    private var systemWatchVerdict: SynthesizerHealthPolicy.Verdict?
    /// Watchdog timings; injectable so a test can run a wedge in a fraction of a second.
    var synthesizerHealthTiming = SynthesizerHealthPolicy.Timing.default
    /// When the system engine last failed (wedged, or lost to a media-services reset). The app reads
    /// it to replay an utterance held behind the failure rather than dropping it as stale.
    private(set) var lastEngineFailureAt: Date?
    /// How many times the synthesizer has been rebuilt — diagnostics and tests.
    private(set) var synthesizerRebuilds = 0
    /// Synthesizers this service has replaced. A callback already in flight from one of them when
    /// it was retired must not record an outcome for the utterance now being retried (FE P4).
    /// Held strongly (and bounded) so a retired one's address cannot be reused by a new one while
    /// it is still on this list.
    private var retiredSynthesizers: [any SpeechSynthesizing] = []

    private func isRetired(_ source: ObjectIdentifier) -> Bool {
        retiredSynthesizers.contains { ObjectIdentifier($0) == source }
    }
    private var mediaResetObserver: NSObjectProtocol?
    private var audioPlayer: AVAudioPlayer?
    /// The tones' players, kept apart from speech so neither ends the other.
    private let tones = TonePlayerKeeper()
    /// Builds a tone from its sound. Tests replace it to hold on to the tones the service plays.
    var makeTone: @MainActor (_ data: Data, _ volume: Float) throws -> any ToneSound = {
        try TonePlayer(data: $0, volume: $1)
    }
    private var speechContinuation: CheckedContinuation<Void, Never>?

    /// Tracks the current speech task so concurrent calls can be cancelled
    private var currentSpeechTask: Task<Void, Never>?

    /// Generation counter — incremented on each speak() call. Delegate callbacks
    /// check this to ignore stale completions from a previous speech session.
    private var speechGeneration: Int = 0

    /// Plan FE P4 — how each utterance actually ended (see `SpeechDeliveryLedger`).
    ///
    /// Internal rather than private, and deliberately so: the simulator has no speech engine and
    /// no audio route, so the only way to assert that `didFinish`, `didCancel`, the player's
    /// success flag and a refused `play()` each land on the right outcome is to drive those
    /// callbacks against this. It holds no audio and no text — only generations and outcomes.
    var deliveryLedger = SpeechDeliveryLedger()

    // MARK: - Speech-reactive visual activity (Plan FE P5)

    /// The bounded `0…1` playback-activity level the voice visuals scale themselves by.
    ///
    /// Purely decorative: it is never spoken, never announced, never logged and never persisted,
    /// and it runs only while something is actually playing *and* an on-screen animation is there
    /// to consume it (`PlaybackActivityGate`). Nothing else in the app reads it.
    let playbackActivity = PlaybackActivityMonitor()

    /// The utterance the activity monitor is animating, plus the object identity that proves a
    /// delegate callback belongs to it.
    ///
    /// The identity check is the load-bearing half. A generation alone cannot decide a late
    /// callback, because by the time an older utterance's `didFinish` reaches the main actor the
    /// service's own counter has already moved to the utterance that replaced it — so the *object*
    /// the engine handed back is the only thing that still knows which utterance it was.
    private var activityGeneration: Int?
    private weak var activityPlayer: AVAudioPlayer?
    private weak var activityUtterance: AVSpeechUtterance?

    /// Playback has actually begun — start the animation for the live generation.
    ///
    /// The player path hands the monitor a real meter; the system-synthesizer path hands it `nil`,
    /// which selects the explicitly approximate word pulse. Metering is switched on inside the
    /// monitor and only if it is going to sample, so a gated-off animation never asks the player
    /// to compute power at all.
    private func beginPlaybackActivity(player: AVAudioPlayer?, utterance: AVSpeechUtterance?) {
        let generation = speechGeneration
        activityGeneration = generation
        activityPlayer = player
        activityUtterance = utterance
        let meter: PlaybackMeterSource? = player.map { player in
            PlaybackMeterSource(
                enable: { [weak player] in player?.isMeteringEnabled = true },
                sample: { [weak player] in
                    guard let player, player.isPlaying else { return nil }
                    player.updateMeters()
                    return Double(player.averagePower(forChannel: 0))
                })
        }
        playbackActivity.playbackDidStart(generation: generation, meter: meter)
    }

    /// A callback says playback ended. Honoured only when the object it names is still the one
    /// being animated; anything older is a late callback and changes nothing.
    private func endPlaybackActivity(player: AVAudioPlayer? = nil, utterance: AVSpeechUtterance? = nil) {
        guard let generation = activityGeneration else { return }
        if let player, player !== activityPlayer { return }
        if let utterance, utterance !== activityUtterance { return }
        playbackActivity.playbackDidEnd(generation: generation)
        clearPlaybackActivityIdentity()
    }

    /// Teardown: the audio is already gone, so the animation goes with it rather than running a
    /// tail over silence.
    private func stopPlaybackActivity() {
        playbackActivity.stopImmediately()
        clearPlaybackActivityIdentity()
    }

    private func clearPlaybackActivityIdentity() {
        activityGeneration = nil
        activityPlayer = nil
        activityUtterance = nil
    }

    /// Route/policy gate consulted before anything is played (Plan FE P4).
    ///
    /// The default reproduces exactly the check this service already made — glasses-only audio
    /// with no glasses connected — and adds nothing. It is a seam rather than a constant so a host
    /// that gates speech ahead of this service (muted, silent/push-to-talk, backgrounded) can say
    /// *which* gate it was, and so those branches are exercised in tests rather than described.
    var suppressionCheck: (() -> SpeechDeliveryOutcome.SuppressionReason?)?

    /// Whether a session holds the audio route, so nothing else may speak. Asked before this
    /// service does anything else: on a phone-only route it sets the speaker itself.
    var routeHeld: (() -> Bool)?

    /// The cloud voices that said their account is out of credit this session (ElevenLabs's
    /// quota_exceeded, OpenAI's insufficient_quota), so we skip further calls to them and go
    /// straight to the next engine. One latch per voice: one account running dry says nothing
    /// about another.
    private(set) var quotaExhausted: Set<TTSEngine> = []

    /// The cloud voices whose vendor said the voice model is gone this session (Plan KB), skipped
    /// the same way. Kept apart from `quotaExhausted` because nothing the wearer tops up clears it.
    private(set) var modelUnavailable: Set<TTSEngine> = []

    /// The cloud voices whose vendor did not accept the key this process, for that key only
    /// (Plan KL P3), skipped the same way and with no request. Published so the voice settings can
    /// say so while it holds.
    @Published private(set) var keyLatch = CloudVoiceKeyLatch()

    /// Whether `engine` has already refused `key` this process.
    func keyNotAccepted(_ engine: TTSEngine, key: String) -> Bool {
        keyLatch.isLatched(engine, key: key)
    }

    /// Whether asking `engine` again, with `key`, can only fail this session: out of credit, its
    /// model gone, or that key refused. What the engine chain reads as not ready.
    func isLatchedOff(_ engine: TTSEngine, key: String) -> Bool {
        quotaExhausted.contains(engine) || modelUnavailable.contains(engine)
            || keyLatch.isLatched(engine, key: key)
    }

    /// Why a cloud voice turned down the request in flight, when it is something only the wearer
    /// can fix. Set where the response is read, consumed where the chain falls through.
    private var pendingCloudVoiceRejection: CloudVoiceNotice?
    private var cloudVoiceAnnouncer = CloudVoiceFallbackAnnouncer()
    /// The first such rejection of each kind from each cloud voice this session, for the screen.
    /// Wired by `AppState`.
    var onCloudVoiceRejected: ((CloudVoiceNotice) -> Void)?
    private var cloudVoiceRejectionsShown: Set<String> = []

    /// A voice available on the user's ElevenLabs account (from GET /v1/voices).
    struct ElevenLabsVoice: Identifiable, Hashable, Codable {
        let voiceId: String
        let name: String
        let category: String?

        var id: String { voiceId }

        enum CodingKeys: String, CodingKey {
            case voiceId = "voice_id"
            case name
            case category
        }
    }

    private struct ElevenLabsVoicesResponse: Codable {
        let voices: [ElevenLabsVoice]
    }

    /// Fetch the voices the given API key can actually use. Public-library voices are
    /// often rejected on free accounts, so the picker loads the account's own voices.
    static func fetchElevenLabsVoices(apiKey: String) async throws -> [ElevenLabsVoice] {
        try MedicalEgressGuard.check(.elevenLabsVoiceCatalog)
        guard let url = URL(string: "https://api.elevenlabs.io/v1/voices") else {
            throw TTSError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            PrivacyLog.tts(.voicesRequestFailed, engine: PrivacyToken("elevenLabs"),
                           bytes: data.count, status: code)
            throw CloudVoiceRequestRejected.reading(engine: .elevenLabs, statusCode: code, body: data)
        }
        return try JSONDecoder().decode(ElevenLabsVoicesResponse.self, from: data).voices
    }

    /// Fetch the voices the xAI key or sign-in may use, for the picker (Plan ID item 5). OpenAI
    /// has no such list; its voices are fixed (`CloudVoiceRequests.openAIVoices`).
    static func fetchXAIVoices(credential: String) async throws -> [CloudVoiceRequests.XAIVoice] {
        try MedicalEgressGuard.check(.xaiVoiceCatalog)
        let request = CloudVoiceRequests.xaiVoiceCatalog(credential: credential)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            PrivacyLog.tts(.voicesRequestFailed, engine: PrivacyToken(TTSEngine.xai.rawValue),
                           bytes: data.count, status: code)
            throw CloudVoiceRequestRejected.reading(engine: .xai, statusCode: code, body: data)
        }
        return try CloudVoiceRequests.parseXAIVoices(data)
    }

    /// Fetch the speech models the Gemini key may use, for the picker (Plan JZ). Only speech
    /// models come back: the key's list also holds chat, image, embedding and Live models.
    static func fetchGeminiSpeechModels(apiKey: String) async throws -> [CloudVoiceRequests.GeminiSpeechModel] {
        try MedicalEgressGuard.check(.geminiSpeechModelCatalog)
        let request = CloudVoiceRequests.geminiSpeechModelCatalog(apiKey: apiKey)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            PrivacyLog.tts(.voicesRequestFailed, engine: PrivacyToken(TTSEngine.gemini.rawValue),
                           bytes: data.count, status: code)
            throw CloudVoiceRequestRejected.reading(engine: .gemini, statusCode: code, body: data)
        }
        return try CloudVoiceRequests.parseGeminiSpeechModels(data)
    }

    /// Fetch the voices the Murf key may use, for the picker (Plan PN).
    static func fetchMurfVoices(apiKey: String) async throws -> [ListedCloudVoice] {
        try MedicalEgressGuard.check(.murfVoiceCatalog)
        return try KeyedVoiceRequests.parseMurfVoices(
            await voiceCatalog(KeyedVoiceRequests.murfVoiceCatalog(apiKey: apiKey), engine: .murf))
    }

    /// Fetch the voices the Inworld key may use, for the picker (Plan PN).
    static func fetchInworldVoices(apiKey: String) async throws -> [ListedCloudVoice] {
        try MedicalEgressGuard.check(.inworldVoiceCatalog)
        return try KeyedVoiceRequests.parseInworldVoices(
            await voiceCatalog(KeyedVoiceRequests.inworldVoiceCatalog(apiKey: apiKey), engine: .inworld))
    }

    private static func voiceCatalog(_ request: URLRequest, engine: TTSEngine) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            PrivacyLog.tts(.voicesRequestFailed, engine: PrivacyToken(engine.rawValue),
                           bytes: data.count, status: code)
            throw CloudVoiceRequestRejected.reading(engine: engine, statusCode: code, body: data)
        }
        return data
    }

    /// A voice list for the picker, through the key latch (Plan KL P3): a key this voice already
    /// refused fetches nothing, and a list refused for the key latches it, so synthesis does not
    /// ask again either. `key` is what the latch is keyed on — the xAI sign-in has none the picker
    /// can see, so it passes the typed key or empty, and an empty key is never latched.
    ///
    /// Throws `CloudVoiceKeyNotAccepted` for a known-bad or newly refused key; every other failure
    /// as the fetch threw it.
    func fetchVoiceList<List>(_ engine: TTSEngine, key: String,
                              _ fetch: () async throws -> List) async throws -> List {
        if keyLatch.isLatched(engine, key: key) {
            PrivacyLog.tts(.voicesRequestSkipped, engine: PrivacyToken(engine.rawValue),
                           detail: PrivacyToken(CloudVoiceRejection.keyNotAccepted.rawValue))
            throw CloudVoiceKeyNotAccepted(engine: engine)
        }
        do {
            return try await fetch()
        } catch let rejected as CloudVoiceRequestRejected where rejected.rejection == .keyNotAccepted {
            latchKeyNotAccepted(engine, key: key)
            throw CloudVoiceKeyNotAccepted(engine: engine)
        }
    }

    init(synthesizerFactory: @escaping @MainActor () -> any SpeechSynthesizing = { AVSpeechSynthesizer() }) {
        self.synthesizerFactory = synthesizerFactory
        self.synthesizer = synthesizerFactory()
        super.init()
        synthesizer.delegate = self
        // Plan GB P4: after a media-services reset every AVFoundation speech object is dead. The
        // old synthesizer would never call back again, so the waiting turn would wait for ever.
        mediaResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleMediaServicesReset() }
        }
    }

    deinit {
        if let mediaResetObserver { NotificationCenter.default.removeObserver(mediaResetObserver) }
    }

    // MARK: - Synthesizer health (Plan GB P4)

    /// Replace the system synthesizer. Never touches the audio session or its lease (plan AS):
    /// the new synthesizer is inert until something speaks through the normal path, which takes
    /// the session exactly as before. The old one's delegate is detached first, so a late
    /// callback from it cannot record a second outcome for an utterance (FE P4).
    private func rebuildSynthesizer(reason: String) {
        let old = synthesizer
        old.delegate = nil
        old.stopSpeaking(at: .immediate)
        retiredSynthesizers.append(old)
        if retiredSynthesizers.count > 4 { retiredSynthesizers.removeFirst() }
        synthesizer = synthesizerFactory()
        synthesizer.delegate = self
        synthesizerRebuilds += 1
        PrivacyLog.tts(.synthesizerRebuilt, engine: PrivacyToken("system"), detail: PrivacyToken(reason))
    }

    /// Media services were reset: rebuild, and release a system-voice utterance that was waiting
    /// on the dead engine as a failure (first terminal outcome wins, so a teardown already recorded
    /// for it stands).
    func handleMediaServicesReset() {
        rebuildSynthesizer(reason: "mediaServicesReset")
        guard systemWatch != nil else { return }
        lastEngineFailureAt = Date()
        systemWatch = nil
        record(.engineReset)
        speechContinuation?.resume()
        speechContinuation = nil
    }

    // MARK: - Audio pause hold
    //
    // Music/podcasts should fully pause while the agent speaks and resume after. The
    // actual session swap lives in WakeWordService.pauseOtherAudio/resumeOtherAudio and
    // is reference-counted there, so this pairs cleanly with the conversation flow's
    // own pause holds — Music/Podcasts stay paused for the whole interaction even when
    // multiple TTS utterances and the mic-active period overlap.

    /// Set by AppState — TTS service holds a weak reference so it can pause/resume
    /// the same shared session the wake-word listener uses.
    weak var wakeWordService: WakeWordService?
    private var didHoldPause = false

    /// Set by AppState — spoken text is mirrored to the in-lens HUD when the Glasses
    /// Display feature is on. The service no-ops on glasses without a display.
    weak var glassesDisplay: GlassesDisplayService?

    /// Set by AppState (Plan KP P1) — answers (`HUDAnswerCard.takesAnswers(from:)`) are collected
    /// into the answer card instead of being mirrored a sentence at a time.
    weak var answerCard: HUDAnswerCard?

    /// Mirror a line to the HUD: an answer to the answer card when it takes it, everything else
    /// (and an answer it can't take, such as one over a task card) as today's line, which flashes
    /// over a held screen.
    private func mirrorToGlasses(_ text: String, source: SpeechSource, streamed: Bool) {
        if HUDAnswerCard.takesAnswers(from: source),
           answerCard?.absorb(text, streamed: streamed) == true {
            return
        }
        glassesDisplay?.showText(text, flashWhileInteractive: true)
    }

    /// Plan KP §8 rule 5: whether the busy hint is owed after a line from `source` was spoken: an
    /// answer, while another app has the Display, with speech not being withheld, the setting on,
    /// and not yet in this stretch. Taking it uses it up.
    func takeDisplayBusyHint(afterLineFrom source: SpeechSource) -> Bool {
        guard let glassesDisplay else { return false }
        return glassesDisplay.claimBusyHint(afterLineFrom: source,
                                            speechSuppressed: currentSuppression() != nil)
    }

    /// Say the busy hint after an answer, when it is owed. Not mirrored: the lens is not ours.
    private func speakDisplayBusyHintIfOwed(afterLineFrom source: SpeechSource) async {
        guard takeDisplayBusyHint(afterLineFrom: source) else { return }
        await speak(DisplayBusyHint.line, source: .statusNotice, mirrorToHUD: false)
    }

    /// Set by AppState — lets the engine selector know whether we're online, so a configured
    /// ElevenLabs key isn't preferred while offline. Nil (unwired) is treated as online, preserving
    /// the historical "just try ElevenLabs and fall back on network error" behaviour.
    weak var reachability: Reachability?

    /// On-device neural voice (Additional Capabilities #1). A no-op until the model is downloaded
    /// *and* the `KOKORO_ENABLED` binary is compiled in, so in the shipped build `isReady` is false
    /// and the selector falls through to ElevenLabs/AVSpeech exactly as before.
    let kokoroEngine = KokoroTTSEngine()
    /// The NeuTTS on-device voice (Plan PP). Not ready until its model is downloaded.
    let neuTTSEngine = NeuTTSEngine()

    /// Coexisting hold with the audio-session coordinator for the span of TTS playback. TTS is an
    /// output rider under the current owner (it ducks other apps via `pauseOtherAudio`, it doesn't
    /// own the mic), so it registers as non-exclusive — never preempting or deactivating the session.
    private var coexistToken: UUID?

    /// Whether the hold now in place took the conversation route (`pauseOtherAudio`). A live hint
    /// (Plan MO §6) rides the idle session as it is and takes nothing.
    private var heldPauseTookConversationRoute = true

    private func beginPause(takingConversationRoute: Bool = true, forUnpromptedLine: Bool = false) async {
        guard !didHoldPause else { return }
        didHoldPause = true   // set before the await so a concurrent beginPause can't double-hold
        heldPauseTookConversationRoute = takingConversationRoute
        if takingConversationRoute { await wakeWordService?.pauseOtherAudio(forUnpromptedLine: forUnpromptedLine) }
        coexistToken = AudioSessionCoordinator.shared.beginCoexisting(.textToSpeech)
    }

    private func endPause() async {
        guard didHoldPause else { return }
        didHoldPause = false
        if let token = coexistToken {
            coexistToken = nil
            AudioSessionCoordinator.shared.endCoexisting(token)
        }
        guard heldPauseTookConversationRoute else { return }
        // BJ PR2: await the resume so a teardown (barge-in / stopSpeaking) doesn't return before
        // other audio is actually restored (was fire-and-forget).
        await wakeWordService?.resumeOtherAudio()
    }

    // MARK: - Public API

    /// Reset the ElevenLabs quota cache (call when API key changes or credits are added).
    func resetElevenLabsQuota() {
        resetCloudVoiceQuota(.elevenLabs)
    }

    /// The wearer changed one cloud voice's key: clear its key latch as well (Plan KL P3). A new
    /// key is not latched anyway, since the latch holds the refused key's fingerprint, but editing
    /// the field is also how a wearer asks for the same key to be tried again.
    func cloudVoiceKeyChanged(_ engine: TTSEngine) {
        keyLatch.clear(engine)
        resetCloudVoiceQuota(engine)
    }

    /// Reset one cloud voice's quota latch and its rejection episode (call when its key or voice
    /// changes or credit is added): the next rejection from it is news again. A refused key stays
    /// latched (Plan KL P3): a voice change leaves the key the one refused.
    func resetCloudVoiceQuota(_ engine: TTSEngine) {
        quotaExhausted.remove(engine)
        modelUnavailable.remove(engine)
        cloudVoiceAnnouncer.episodeEnded(for: engine)
        cloudVoiceRejectionsShown = cloudVoiceRejectionsShown.filter {
            CloudVoiceNotice.engine(ofToken: $0) != engine
        }
        PrivacyLog.tts(.quotaCacheReset, engine: PrivacyToken(engine.rawValue))
    }

    /// Speaks `text` with a verbal urgency: higher urgency speeds up the iOS voice and prepends a
    /// spoken cue (e.g. "Important: "). Universal — any caller can opt in; defaults to neutral.
    /// Mapping adapted from the neurobridge project.
    enum SpeechUrgency {
        case low, medium, high

        var rateMultiplier: Float {
            switch self {
            case .low: return 1.0
            case .medium: return 1.15
            case .high: return 1.3
            }
        }

        var prefix: String {
            switch self {
            case .low, .medium: return ""
            case .high: return "Important: "
            }
        }
    }

    /// Multiplier applied to the iOS speech rate for the current utterance (driven by urgency).
    private var activeRateMultiplier: Float = 1.0

    /// The last thing the assistant actually said. CO Item 4 reads it to decide how long to wait
    /// for a reply — a question earns a longer window than a statement. Recorded before the
    /// glasses-only suppression check below, because whether it reached a speaker is irrelevant to
    /// whether the app is now expecting an answer.
    private(set) var lastSpokenText: String?

    /// Speak `text`, discarding how it went. Kept as the signature every existing caller uses —
    /// most of them (a tone's companion line, a progress narration) genuinely have nothing to do
    /// with the answer.
    ///
    /// `source` says what kind of line this is (Plan KL P4) and is logged beside its length. It has
    /// no default, so every caller names one. Set `onDeviceOnly` to use a local voice.
    func speak(_ text: String, source: SpeechSource, urgency: SpeechUrgency = .low,
               mirrorToHUD: Bool = true, onDeviceOnly: Bool = false) async {
        _ = await speakReporting(text, source: source, urgency: urgency, mirrorToHUD: mirrorToHUD,
                                 onDeviceOnly: onDeviceOnly)
    }

    /// Speak `text` and report **how playback actually ended** (Plan FE P4).
    ///
    /// The awaited value is terminal: by the time it returns, playback has finished, been cut
    /// short, been withheld, or broken. `completed` means the audio ran to its end — never that
    /// the wearer heard or understood it, and callers that forward it to a backend must say so
    /// (see `AgentDeliveryAck`).
    ///
    /// `onDeviceOnly` takes the cloud voice out of the engine chain for this utterance, for text
    /// the app has promised not to send off the phone — a health summary spoken while sharing
    /// Health data is off. Kokoro and the iOS voice still speak it.
    ///
    /// `source` (Plan KL P4) is what kind of line this is, logged on the `speaking` line beside its
    /// length. No default: see `SpeechSource`.
    ///
    /// `takesConversationRoute` false (Plan MO §6, a live hint) speaks over the idle session as it
    /// stands: no conversation mic is taken, other audio is not paused (the live-hints session ducks
    /// it), and the output is never moved to the loudspeaker. The caller has already checked the
    /// route is not the phone's speaker.
    ///
    /// A line nobody asked for (`SpeechSource.isUnprompted`) pauses a podcast without the conversation
    /// mic, whenever the session is free for that (`SpokenLineSession`).
    @discardableResult
    func speakReporting(_ text: String, source: SpeechSource, urgency: SpeechUrgency = .low,
                        mirrorToHUD: Bool = true,
                        onDeviceOnly: Bool = false,
                        takesConversationRoute: Bool = true) async -> SpeechDeliveryOutcome {
        // Plan KZ §6: no web address is read aloud or put on the lens — a link keeps its words,
        // citation markers and bare addresses go.
        let unlinked = CitationMarkupStripper.strip(text)
        guard !unlinked.isEmpty else { return .failed(reason: "nothing to say") }
        // Markup with no words in it — a table's rule line, a lone "---" — leaves nothing to say
        // once it is taken out, and an empty request is an error to a cloud voice.
        guard !SpokenSymbolExpander.spokenForm(of: unlinked).isEmpty else {
            return .failed(reason: "nothing to say")
        }
        // A finished reply long enough to take a cloud voice a while is said in parts, so its first
        // sentence is heard while the rest is synthesised (`WholeReplyParts`).
        if source == .reply, urgency == .low, mirrorToHUD, !onDeviceOnly, takesConversationRoute,
           let outcome = await speakFinishedReplyInParts(unlinked) {
            return outcome
        }
        lastSpokenText = unlinked
        activeRateMultiplier = urgency.rateMultiplier
        let text = urgency.prefix + unlinked

        // Mirror spoken text to the in-lens HUD (additive; no-op without a display).
        // Callers that render a richer HUD treatment themselves pass mirrorToHUD: false.
        if mirrorToHUD { mirrorToGlasses(text, source: source, streamed: false) }

        // Withhold when the route says so. Reported rather than silently dropped: a suppressed
        // result is still owed to the wearer, and somebody has to be able to offer it again.
        if let reason = currentSuppression() {
            PrivacyLog.tts(.suppressed, detail: PrivacyToken(reason.rawValue))
            let outcome = SpeechDeliveryLedger.outcome(for: .withheld(reason), teardownCause: nil)
            PrivacyLog.tts(.playbackReported, detail: PrivacyToken(outcome.token))
            return outcome
        }

        // In a playAndRecord session with nothing better attached, speak from the loudspeaker
        // rather than the earpiece. Never over a real output: AirPods, headphones, a car or the
        // glasses are where the reply belongs, glasses connected or not.
        let session = AVAudioSession.sharedInstance()
        if takesConversationRoute, session.category == .playAndRecord,
           MicRoutePolicy.shouldOverrideToSpeaker(outputs: session.currentRoute.outputs.map(\.portType)) {
            try? session.overrideOutputAudioPort(.speaker)
        }

        // Whatever was speaking is about to be replaced. Record that first — synchronously, so
        // the engine's own late `didCancel` cannot claim it later for a different reason.
        deliveryLedger.teardownCause = .newUtterance
        deliveryLedger.record(.superseded, liveGeneration: speechGeneration)

        // Cancel any in-progress speech (including in-flight network requests)
        // Do this BEFORE bumping generation so stopSpeaking()'s increment doesn't
        // invalidate the generation we're about to capture.
        currentSpeechTask?.cancel()
        currentSpeechTask = nil
        endStreamedReply(.newUtterance)
        audioPlayer?.stop()
        audioPlayer = nil
        synthesizer.stopSpeaking(at: .immediate)
        speechContinuation?.resume()
        speechContinuation = nil
        releaseHold()
        stopThinkingSound()
        stopPlaybackActivity()

        // Bump generation AFTER cleanup — capture the new value
        speechGeneration += 1
        let gen = speechGeneration
        deliveryLedger.teardownCause = nil

        try? await Task.sleep(nanoseconds: 50_000_000)

        // Check cancellation after the sleep — a newer speak() may have started
        guard !Task.isCancelled, gen == speechGeneration else {
            PrivacyLog.tts(.staleGeneration, detail: PrivacyToken("beforeStart"))
            deliveryLedger.record(.superseded, for: gen, liveGeneration: speechGeneration)
            return finishOutcome(for: gen, fallback: .interrupted(by: .newUtterance))
        }

        isSpeaking = true
        speakingSource = source
        await beginPause(takingConversationRoute: takesConversationRoute, forUnpromptedLine: source.isUnprompted)

        // Wrap the actual speech work in a trackable task
        let task = Task { @MainActor [weak self] in
            guard let self, gen == self.speechGeneration else {
                PrivacyLog.tts(.staleGeneration, detail: PrivacyToken("beforeTask"))
                return
            }
            await self.playAnswerSoundIfOwed(before: source)
            // The sound takes up to a second, and something newer may have taken the floor in it.
            guard gen == self.speechGeneration else {
                PrivacyLog.tts(.staleGeneration, detail: PrivacyToken("duringAnswerSound"))
                return
            }
            await self.speakThroughEngineChain(text: text, source: source, urgency: urgency,
                                               generation: gen, onDeviceOnly: onDeviceOnly)
        }
        currentSpeechTask = task

        // Wait for the speech task to finish
        await task.value

        // Only clear isSpeaking if this generation is still current
        if gen == speechGeneration {
            isSpeaking = false
            await endPause()
            PrivacyLog.tts(.finished)
        }

        // Nothing recorded an outcome for this generation and it is no longer current: a newer
        // utterance took the floor. That is an interruption, not a completion.
        let fallback: SpeechDeliveryOutcome = gen == speechGeneration
            ? .failed(reason: "no engine spoke it")
            : SpeechDeliveryLedger.outcome(for: .superseded,
                                           teardownCause: deliveryLedger.teardownCause)
        let outcome = finishOutcome(for: gen, fallback: fallback)
        // Plan KP §8 rule 5: an answer heard to its end while the display is busy is followed once
        // by the hint. Not after one cut short: the wearer has moved on.
        if outcome == .completed, gen == speechGeneration {
            await speakDisplayBusyHintIfOwed(afterLineFrom: source)
        }
        return outcome
    }

    /// Say a finished reply in parts through a streamed-reply queue: the first sentence is
    /// synthesised alone and plays while the next parts are prepared. Nil when there is nothing to
    /// gain or the whole-utterance path must decide — one part, speech withheld, or a chain that
    /// starts with the system voice (it speaks live, with no synthesis to wait for) — and the
    /// caller says the reply whole, as before.
    ///
    /// The reply goes to the lens whole first, exactly as `speakReporting` mirrors it; the parts are
    /// not mirrored again. An utterance already playing finishes first (`beginStreamedPlayback`).
    private func speakFinishedReplyInParts(_ reply: String) async -> SpeechDeliveryOutcome? {
        guard currentSuppression() == nil,
              let firstEngine = engineChain(urgency: .low, onDeviceOnly: false).first,
              firstEngine != .system else { return nil }
        let parts = WholeReplyParts.parts(of: reply)
        guard parts.count > 1 else { return nil }
        PrivacyLog.tts(.wholeReplyInParts, engine: PrivacyToken(firstEngine.rawValue),
                       characters: reply.count, count: parts.count)
        lastSpokenText = reply
        mirrorToGlasses(reply, source: .reply, streamed: false)
        let queue = beginStreamedReply(source: .reply)
        queue.mirrorsSentences = false
        for part in parts { queue.enqueue(part) }
        let record = await queue.finish()
        // Playback stops the thinking sound as it begins; a reply cut off before then stops it here.
        stopThinkingSound()
        let outcome = WholeReplyParts.outcome(of: record)
        PrivacyLog.tts(.playbackReported, detail: PrivacyToken(outcome.token))
        return outcome
    }

    // MARK: - Delivery outcome bookkeeping (Plan FE P4)

    /// The route/policy reason to withhold speech right now, or `nil` to go ahead.
    private func currentSuppression() -> SpeechDeliveryOutcome.SuppressionReason? {
        if let suppressionCheck { return suppressionCheck() }
        if routeHeld?() == true { return .routeHeld }
        return Config.glassesOnlyAudio && GlassesSupportPolicy.isSupported && !glassesConnected ? .noRoute : nil
    }

    /// Record one engine signal against the utterance the callbacks belong to.
    private func record(_ signal: SpeechDeliveryLedger.EngineSignal) {
        deliveryLedger.record(signal, liveGeneration: speechGeneration)
    }

    /// Take the recorded outcome for a generation, or `fallback` when nothing recorded one.
    private func finishOutcome(for generation: Int,
                               fallback: SpeechDeliveryOutcome) -> SpeechDeliveryOutcome {
        let outcome = deliveryLedger.take(generation: generation, fallback: fallback,
                                          liveGeneration: speechGeneration)
        PrivacyLog.tts(.playbackReported, detail: PrivacyToken(outcome.token))
        return outcome
    }

    // MARK: - Engine selection

    /// Speak `text` by walking the `TTSEngineSelector` fallback chain (ElevenLabs → Kokoro →
    /// AVSpeech): try each engine in turn, advancing to the next on failure. `.system` is the
    /// guaranteed terminal — it never throws, so the chain always produces audio (or is cancelled).
    private func speakThroughEngineChain(text: String, source: SpeechSource, urgency: SpeechUrgency,
                                         generation gen: Int, onDeviceOnly: Bool = false) async {
        // Any engine callback from here on belongs to this generation (Plan FE P4).
        deliveryLedger.beginUtterance(generation: gen)
        // What is actually spoken: the reply with its symbols written out as words
        // (no engine can be trusted with "22°C" or "80 km/h"), plus a one-off line when the cloud voice has
        // just turned it down for a reason the wearer has to act on.
        var text = SpokenSymbolExpander.spokenForm(of: CitationMarkupStripper.strip(text))
        let elevenLabsKey = Config.elevenLabsAPIKey
        let chain = engineChain(urgency: urgency, onDeviceOnly: onDeviceOnly)
        // One notice per utterance, however many cloud voices turn it away.
        var noticeAppended = false
        // The utterance is the assistant's half of the conversation — as private as the
        // wearer's half — so only its length goes to the log. The chain is public operation
        // class and is the thing an "it came out in the wrong voice" report actually needs. The
        // source (Plan KL P4) says which kind of line it was, so a report can name each one.
        PrivacyLog.tts(.speaking, engine: PrivacyToken(chain.map(\.rawValue).joined(separator: "-")),
                       characters: text.count, source: source.token,
                       detail: PrivacyToken(quotaExhausted.isEmpty ? "quotaOk" : "quotaExhausted"))

        for engine in chain {
            guard !Task.isCancelled, gen == speechGeneration else {
                PrivacyLog.tts(.cancelled, detail: PrivacyToken("midChain"))
                deliveryLedger.record(.superseded, for: gen, liveGeneration: speechGeneration)
                return
            }
            do {
                try Task.checkCancellation()
                // Plan CU P1: which engine is speaking, which is not the configured preference —
                // any engine here can fall through to the next at runtime (offline, no quota, no
                // Kokoro model), and a cloud round trip and an on-device synthesis are not
                // comparable numbers. Tagged on the way *in*, because the playback marks happen
                // inside the call below; last-wins means an engine that throws is simply
                // overwritten by the next one to try.
                TurnRecorder.noteSpeechEngine(engine)
                switch engine {
                case .elevenLabs:
                    pendingCloudVoiceRejection = nil
                    try await speakWithElevenLabs(text: text, apiKey: elevenLabsKey)
                case .murf:
                    pendingCloudVoiceRejection = nil
                    try await speakWithMurf(text: text, apiKey: Config.murfAPIKey)
                case .inworld:
                    pendingCloudVoiceRejection = nil
                    try await speakWithInworld(text: text, apiKey: Config.inworldAPIKey)
                case .openAI:
                    pendingCloudVoiceRejection = nil
                    try await speakWithOpenAI(text: text, apiKey: openAISpeechKey())
                case .xai:
                    pendingCloudVoiceRejection = nil
                    try await speakWithXAI(text: text, credential: await xaiSpeechCredential())
                case .gemini:
                    pendingCloudVoiceRejection = nil
                    try await speakWithGemini(text: text, apiKey: geminiSpeechKey())
                case .neutts:
                    try await speakWithNeuTTS(text: text)
                case .kokoro:
                    try await speakWithKokoro(text: text)
                case .system:
                    await speakWithiOS(text: text)
                }
                return  // engine succeeded
            } catch is CancellationError {
                PrivacyLog.tts(.cancelled)
                deliveryLedger.record(.cancelledMidChain, for: gen, liveGeneration: speechGeneration)
                return
            } catch is CloudProcessingRefusal {
                guard !Task.isCancelled, gen == speechGeneration else { return }
                // Refusing one recipient must not prompt or transmit to another cloud voice.
                TurnRecorder.noteSpeechEngine(.system)
                await speakWithiOS(text: text)
                return
            } catch {
                // Only advance to the next engine if we weren't cancelled AND this is still current.
                guard !Task.isCancelled, gen == speechGeneration else {
                    PrivacyLog.tts(.cancelled, detail: PrivacyToken("duringFallback"))
                    deliveryLedger.record(.superseded, for: gen, liveGeneration: speechGeneration)
                    return
                }
                PrivacyLog.tts(.engineFallback, engine: PrivacyToken(engine.rawValue),
                               error: SafeErrorSummary(error))
                if engine.isCloud, var notice = pendingCloudVoiceRejection {
                    pendingCloudVoiceRejection = nil
                    notice.nextIsCloud = Self.cloudVoiceFollows(engine, in: chain)
                    if cloudVoiceRejectionsShown.insert(notice.announcementToken).inserted {
                        onCloudVoiceRejected?(notice)
                    }
                    if !noticeAppended, let line = cloudVoiceAnnouncer.lineToSpeak(
                        for: notice, plainReply: urgency == .low && !onDeviceOnly) {
                        text += " " + line
                        noticeAppended = true
                    }
                }
                continue
            }
        }
        // Every engine in the chain threw. `.system` never does, so this is the empty-chain case —
        // still recorded rather than left to a fallback, because "nothing could speak it" is a
        // failure and must not be reported as anything gentler.
        deliveryLedger.record(.noEngineAvailable, for: gen, liveGeneration: speechGeneration)
    }

    /// Whether another cloud voice comes after `engine` in `chain` — what the wearer hears next
    /// when `engine` turns a reply away.
    nonisolated static func cloudVoiceFollows(_ engine: TTSEngine, in chain: [TTSEngine]) -> Bool {
        guard let index = chain.firstIndex(of: engine) else { return false }
        return chain[(index + 1)...].contains(where: \.isCloud)
    }

    /// The engines to try for one utterance, best first.
    private func engineChain(urgency: SpeechUrgency, onDeviceOnly: Bool) -> [TTSEngine] {
        // A cloud voice is "ready" only with its credential, online, and not quota-exhausted.
        // Kokoro is "ready" only with the model present *and* the binary compiled in (always false
        // in the shipped build → the chain collapses to the cloud voices/AVSpeech exactly as before).
        //
        // Medical local-only removes every cloud voice from the chain rather than failing the
        // utterance: Kokoro and the iOS voice are already the fallback, and a wearer in a clinical
        // setting still needs to be spoken to.
        let online = reachability?.isOnline ?? true
        let medicalMode = MedicalEgressGuard.currentMode()
        let savedModels = Config.savedModels
        // The key each voice would send, as far as it can be read without asking a sign-in for a
        // token: a voice whose vendor already refused that key is not ready (Plan KL P3). An xAI
        // sign-in has no key here; its refused token is stopped before sending instead.
        let keys: [TTSEngine: String] = [
            .elevenLabs: Config.elevenLabsAPIKey,
            .murf: Config.murfAPIKey,
            .inworld: Config.inworldAPIKey,
            .openAI: CloudVoiceCredentials.openAIKey(savedModels: savedModels, legacyKey: Config.openAIAPIKey),
            .xai: CloudVoiceCredentials.xaiModelKey(savedModels: savedModels),
            .gemini: CloudVoiceCredentials.geminiKey(savedModels: savedModels)
        ]
        func ready(_ engine: TTSEngine, hasCredential: Bool) -> Bool {
            let origins: [TTSEngine: String] = [.elevenLabs: "https://api.elevenlabs.io",
                                                .murf: KeyedVoiceRequests.murfSpeechURL.absoluteString,
                                                .inworld: KeyedVoiceRequests.inworldSpeechURL.absoluteString,
                                                .openAI: "https://api.openai.com",
                                                .xai: "https://api.x.ai", .gemini: "https://generativelanguage.googleapis.com"]
            if Config.ttsEnginePreference.rawValue != engine.rawValue, let origin = origins[engine], let url = URL(string: origin),
               !CloudProcessingConsent.shared.hasApproval(url: url, scope: .speechOutput) { return false }
            return TTSEngineSelector.cloudVoiceReady(engine, hasCredential: hasCredential,
                                              quotaExhausted: isLatchedOff(engine, key: keys[engine] ?? ""),
                                              onDeviceOnly: onDeviceOnly, online: online,
                                              medicalMode: medicalMode)
        }
        let availability = TTSEngineSelector.Availability(
            elevenLabsReady: ready(.elevenLabs, hasCredential: !(keys[.elevenLabs] ?? "").isEmpty),
            kokoroReady: kokoroEngine.isReady,
            openAIReady: ready(.openAI, hasCredential: !(keys[.openAI] ?? "").isEmpty),
            xaiReady: ready(.xai, hasCredential: CloudVoiceCredentials.xaiSource(
                savedModels: savedModels, accountConnected: XAIOAuthService.shared.isConnected) != .none),
            geminiReady: ready(.gemini, hasCredential: !(keys[.gemini] ?? "").isEmpty),
            murfReady: ready(.murf, hasCredential: !(keys[.murf] ?? "").isEmpty),
            inworldReady: ready(.inworld, hasCredential: !(keys[.inworld] ?? "").isEmpty),
            neuTTSReady: neuTTSEngine.isReady
        )
        return TTSEngineSelector.chain(
            preference: Config.ttsEnginePreference,
            availability: availability,
            urgency: urgency
        )
    }

    // MARK: - Kokoro on-device TTS

    /// Speak via the on-device Kokoro engine: synthesize a WAV off the main actor, then play it
    /// through the same path as ElevenLabs. Throws when the engine isn't ready (model absent or the
    /// binary isn't compiled in) or synthesis fails, so the caller falls through to the next engine.
    private func speakWithKokoro(text: String) async throws {
        let data = try await kokoroEngine.synthesize(text)
        try Task.checkCancellation()
        try await playAudioData(data)
    }

    /// The same for NeuTTS. It also throws for a language NeuTTS does not speak.
    private func speakWithNeuTTS(text: String) async throws {
        let data = try await neuTTSEngine.synthesize(text)
        try Task.checkCancellation()
        try await playAudioData(data)
    }

    // MARK: - Streaming TTS (OpenClaw)

    /// Sentences of the gateway's stream not yet complete (Plan HZ: the same splitter the Direct
    /// turn uses, so "2.5 mm" and "Dr. Patel" no longer split mid-phrase here either).
    private var openClawSplitter = SentenceStreamSplitter()
    /// The gateway reply being spoken.
    private var openClawReply: StreamedReplyQueue?
    /// The gateway has no end-of-stream signal, so a sentence still waiting on what follows it is
    /// released once the stream has been quiet this long.
    static let streamIdleFlushDelay: TimeInterval = 0.8
    private var openClawIdleFlush: Task<Void, Never>?

    /// Queue a partial text chunk for streaming speech. Sentences are spoken as they complete,
    /// with synthesis running ahead of playback, through the same queue as a streamed Direct reply.
    /// `source` (Plan KL P4) is carried by the queue to every sentence it plays; a chunk joins the
    /// reply already open, which keeps the source it was opened with.
    func speakStreaming(_ chunk: String, source: SpeechSource) async {
        enqueueOpenClaw(openClawSplitter.ingest(chunk), source: source)
        openClawIdleFlush?.cancel()
        openClawIdleFlush = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.streamIdleFlushDelay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.enqueueOpenClaw(self.openClawSplitter.flushIfComplete(), source: source)
            // Everything waiting has been released: close the reply so it ends when it has played.
            if self.openClawSplitter.isEmpty, let reply = self.openClawReply {
                self.openClawReply = nil
                await reply.finish()
            }
        }
    }

    /// Flush any remaining buffered text and speak it, then wait for the reply to finish.
    func flushStreamBuffer() async {
        openClawIdleFlush?.cancel()
        openClawIdleFlush = nil
        // The tail joins the reply already open; only a reply with nothing open yet needs the
        // source here, and the gateway stream is the only caller.
        enqueueOpenClaw(openClawSplitter.flush(), source: openClawReply?.source ?? .reply)
        if let reply = openClawReply {
            openClawReply = nil
            await reply.finish()
        }
    }

    private func enqueueOpenClaw(_ sentences: [String], source: SpeechSource) {
        guard !sentences.isEmpty else { return }
        if openClawReply == nil || openClawReply?.isCancelled == true {
            openClawReply = beginStreamedReply(source: source)
        }
        sentences.forEach { openClawReply?.enqueue($0) }
    }

    // MARK: - Streamed replies (Plan HZ P1)

    /// The streamed reply that has the floor, if any.
    private(set) var activeStreamedReply: StreamedReplyQueue?
    /// How the last streamed reply ended: how many sentences were heard, and the unheard rest —
    /// where a replay starts. In memory only.
    private(set) var lastStreamedReply: StreamedReplyRecord?
    /// A closed reply still playing out when a new one began; the new one waits for it.
    private var drainingStreamedReply: StreamedReplyQueue?
    /// Sentences synthesising ahead of the one playing. Plan HZ P2 settles 2 or 3 on device.
    var streamedPrefetchDepth = StreamedReplySchedule.defaultPrefetchDepth

    /// Start a reply that will be spoken a sentence at a time. A streamed reply already speaking
    /// is superseded. `isCurrent` is checked before each sentence plays. `source` (Plan KL P4) is
    /// logged on each of its sentences.
    @discardableResult
    func beginStreamedReply(source: SpeechSource,
                            isCurrent: @escaping @MainActor () -> Bool = { true }) -> StreamedReplyQueue {
        // A reply that is closed and only playing out what it has is not cut off: the new one
        // starts when it ends (a gateway that paused long enough to close its reply, then went
        // on). One still open is superseded.
        if let current = activeStreamedReply, current.isClosed, !current.isCancelled {
            activeStreamedReply = nil
            drainingStreamedReply = current
        } else {
            cancelStreamedReplies(.newUtterance)
        }
        let queue = StreamedReplyQueue(backend: self, source: source,
                                       prefetchDepth: streamedPrefetchDepth, isCurrent: isCurrent)
        activeStreamedReply = queue
        return queue
    }

    /// Something else takes the floor: stop the streamed reply and drop the gateway text not yet
    /// spoken, as `speak` always dropped the old streamer's buffer.
    private func endStreamedReply(_ interruption: SpeechDeliveryOutcome.Interruption) {
        openClawIdleFlush?.cancel()
        openClawIdleFlush = nil
        openClawSplitter.reset()
        openClawReply = nil
        cancelStreamedReplies(interruption)
    }

    /// Stop the streamed replies that hold the floor, recording why and how much was heard.
    private func cancelStreamedReplies(_ interruption: SpeechDeliveryOutcome.Interruption) {
        if let draining = drainingStreamedReply {
            drainingStreamedReply = nil
            draining.cancel(interruption)
        }
        guard let reply = activeStreamedReply else { return }
        activeStreamedReply = nil
        reply.cancel(interruption)
        if reply.sentenceCount > 0 { lastStreamedReply = reply.record }
    }

    /// `ScanAssistSpeaking`'s requirement, and every caller that just wants silence.
    func stopSpeaking() { stopSpeaking(interruption: .stop) }

    /// Stop whatever is speaking, saying **why** (Plan FE P4).
    ///
    /// The reason is the difference between "the wearer talked over the answer" and "the app tore
    /// the audio down", which used to be the same call. It decides what the interrupted utterance
    /// is recorded as, and therefore whether a result is offered for replay as something they
    /// chose to cut off or something they never got.
    func stopSpeaking(interruption: SpeechDeliveryOutcome.Interruption) {
        stopThinkingSound()
        // Record before the teardown: `AVAudioPlayer.stop()` fires no delegate callback, so this
        // is the only place the reason is known.
        deliveryLedger.teardownCause = interruption
        record(.tornDown(interruption))
        // Bump generation so any in-flight delegate callbacks are ignored
        speechGeneration += 1
        currentSpeechTask?.cancel()
        currentSpeechTask = nil
        endStreamedReply(interruption)
        audioPlayer?.stop()
        audioPlayer = nil
        synthesizer.stopSpeaking(at: .immediate)
        releaseHold()
        isSpeaking = false
        stopPlaybackActivity()
        // BJ PR2: the immediate teardown above stays synchronous (barge-in must stop *now*); the
        // resume-other-audio is inherently off-main now, so dispatch it without blocking the stop.
        Task { await endPause() }
        speechContinuation?.resume()
        speechContinuation = nil
    }

    // MARK: - Waiting for the wearer

    /// What the line being spoken is, while one is.
    private(set) var speakingSource: SpeechSource?
    /// The voice is paused because the wearer said "hold on". Still `isSpeaking`: the reply has the
    /// floor and the turn is not over.
    private(set) var isHeld = false
    private var heldAt: Date?
    private var holdWaiters: [CheckedContinuation<Void, Never>] = []

    /// Pause what is being said, where it is. Anything about to start waits as well.
    func holdSpeech() {
        // Between two sentences of a streamed reply nothing is playing, and the next one waits.
        guard isSpeaking || activeStreamedReply != nil, !isHeld else { return }
        isHeld = true
        heldAt = Date()
        if let audioPlayer {
            audioPlayer.pause()
        } else if systemWatch != nil {
            synthesizer.pauseSpeaking(at: .word)
        }
    }

    /// Carry on from where `holdSpeech()` stopped.
    func goOnSpeaking() {
        guard isHeld else { return }
        let waited = heldAt.map { Date().timeIntervalSince($0) } ?? 0
        releaseHold()
        if let audioPlayer {
            guard !audioPlayer.play() else { return }
            // Nothing will report the end of a player that did not start again.
            record(.playbackDidNotStart)
            endPlaybackActivity(player: audioPlayer)
            self.audioPlayer = nil
            speechContinuation?.resume()
            speechContinuation = nil
        } else if let watch = systemWatch {
            // The watchdog measures the voice, not the wait.
            systemWatch?.didStartAt = watch.didStartAt?.addingTimeInterval(waited)
            systemWatch?.speakAt = watch.speakAt.addingTimeInterval(waited)
            systemWatch?.lastBoundaryAt = watch.lastBoundaryAt?.addingTimeInterval(waited)
            synthesizer.continueSpeaking()
        }
    }

    private func releaseHold() {
        isHeld = false
        heldAt = nil
        let waiting = holdWaiters
        holdWaiters.removeAll()
        waiting.forEach { $0.resume() }
    }

    private func waitOutHold() async {
        guard isHeld else { return }
        await withCheckedContinuation { holdWaiters.append($0) }
    }

    /// A model's reply has the floor, a gap between two of its sentences included.
    var isSayingReply: Bool {
        activeStreamedReply?.source == .reply || isSpeaking && speakingSource == .reply
    }

    /// How much of the reply being spoken has been heard, or nil when what is being said is not one.
    func heardOfReply() -> ReplyHeard? {
        guard isSayingReply else { return nil }
        var fraction = systemWatch?.fraction ?? 0
        if let audioPlayer, audioPlayer.duration > 0 {
            fraction = audioPlayer.currentTime / audioPlayer.duration
        }
        guard let queue = activeStreamedReply, queue.source == .reply else {
            return lastSpokenText.map { ReplyHeard($0, fraction: fraction) }
        }
        let unheard = queue.record.unheardSentences
        return ReplyHeard(before: queue.heardSentences(from: 0).joined(separator: " "),
                          playing: unheard.first ?? "", fraction: fraction,
                          after: unheard.dropFirst().joined(separator: " "))
    }

    /// Soft bing — photo captured silently (e.g. during a meeting recording).
    /// Short, gentle, higher-pitched with a fast decay so it's unobtrusive.
    func playPhotoTone() {
        do {
            let toneData = try Self.generateToneData(frequency: 1200, duration: 0.12, sampleRate: 44100, peakVolume: 0.35)
            tones.play(try makeTone(toneData, 0.45))
        } catch {
            PrivacyLog.tts(.toneFailed, detail: PrivacyToken("photo"), error: SafeErrorSummary(error))
        }
    }

    /// Rising pair — the mic is live, talk now (`ListeningCuePolicy.start`).
    func playAcknowledgmentTone() {
        playEarcon(ListeningCuePolicy.start, label: "listenStart")
    }

    /// Falling pair — your words are taken, the answer is coming (`ListeningCuePolicy.end`).
    func playEndListeningTone() {
        playEarcon(ListeningCuePolicy.end, label: "listenEnd")
    }

    // MARK: - The wearer's sounds (Plan OO)

    /// What each moment of a conversation plays. Everything outside this section is fixed.
    lazy var conversationSounds = ConversationSoundPlayer()
    private var answerSound = AnswerSoundGate()
    /// When the heard sound last began, and its length: the working sound waits for a long one.
    private var heardSound: (at: Date, seconds: TimeInterval)?
    /// How long the last ended sound runs, 0 when it was silent: the hand-back waits for it.
    private(set) var endedSoundSeconds: TimeInterval = 0

    /// Play a moment's sound: the one the wearer chose, or the one the app has always made. Returns
    /// how long it runs, 0 for none. `.working` is `startThinkingSound()`, because it repeats.
    @discardableResult
    func playConversationSound(_ moment: ConversationSound) -> TimeInterval {
        let seconds = play(conversationSounds.playback(for: moment), for: moment)
        switch moment {
        case .heard:
            answerSound.requestBegan()
            heardSound = (Date(), seconds)
        case .ended:
            endedSoundSeconds = seconds
        case .listening, .working, .answer, .asleep:
            break
        }
        return seconds
    }

    /// Play a sound once as a moment would, for the play buttons in Settings.
    func preview(_ playback: ConversationSoundPlayer.Playback, for moment: ConversationSound) {
        play(playback, for: moment)
    }

    @discardableResult
    private func play(_ playback: ConversationSoundPlayer.Playback, for moment: ConversationSound) -> TimeInterval {
        switch playback {
        case .silent:
            return 0
        case .standard:
            return playStandardSound(moment)
        case .clip(let clip):
            do {
                tones.play(try makeTone(clip.data, clip.volume))
                return clip.seconds
            } catch {
                PrivacyLog.tts(.toneFailed, detail: PrivacyToken("chosenSound"), error: SafeErrorSummary(error))
                // A cue is never lost to a sound that won't play.
                let other = conversationSounds.substitute(for: moment)
                return other == playback ? 0 : play(other, for: moment)
            }
        }
    }

    /// The sound a moment has always had.
    private func playStandardSound(_ moment: ConversationSound) -> TimeInterval {
        switch moment {
        case .listening:
            playAcknowledgmentTone()
            return ListeningCuePolicy.seconds(ListeningCuePolicy.start)
        case .heard:
            playEndListeningTone()
            return ListeningCuePolicy.seconds(ListeningCuePolicy.end)
        case .ended:
            playDisconnectTone()
            return Self.disconnectToneSeconds
        case .asleep:
            return playYawn()
        case .working:
            // One breath of the pad, for its play button.
            do {
                tones.play(try makeTone(ThinkingSoundVoicing.current.wavData(), ThinkingSoundVoicing.playerVolume))
            } catch {
                PrivacyLog.tts(.toneFailed, detail: PrivacyToken("thinking"), error: SafeErrorSummary(error))
            }
            return ThinkingSoundVoicing.duration
        case .answer:
            return 0   // `SoundSetCatalog` makes every set's answer sound.
        }
    }

    /// The answer sound, where the wearer has chosen one: before the first words of a reply they
    /// asked for, and before nothing else (`AnswerSoundGate`). Returns once it has sounded.
    private func playAnswerSoundIfOwed(before source: SpeechSource) async {
        guard answerSound.take(before: source) else { return }
        let seconds = playConversationSound(.answer)
        guard seconds > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64((seconds + 0.05) * 1_000_000_000))
    }

    // MARK: - Sounds that never change

    /// A picture is being taken. The listening pair, whatever the wearer chose for listening:
    /// people nearby may know it as the shutter.
    func playShutterTone() { playAcknowledgmentTone() }

    /// An agent has a message. The same pair, for the same reason: it isn't the wearer's wake sound.
    func playAgentMessageChime() { playAcknowledgmentTone() }

    /// Play a fixed sound once, for the list in Settings.
    func preview(_ sound: FixedSound) {
        switch sound {
        case .photo: playShutterTone()
        case .agentMessage: playAgentMessageChime()
        case .done: playEarcon(QuietDoneCue.notes, label: "quietDone", volume: QuietDoneCue.volume)
        case .glassesConnected: playConnectTone()
        case .glassesLost: playLinkLostTone()
        case .connectionBack: playRecoveryTone()
        case .failed: playFailureTone()
        }
    }

    /// Plan LA §5: the done tone — what the wearer hears instead of a spoken reply when everything
    /// they asked for has happened (`QuietDoneCue`). It goes the way speech goes, so it reaches the
    /// glasses on the same route, and waits (briefly) for anything still speaking to finish rather
    /// than playing over it.
    func playQuietDoneTone() async {
        // It stands in for the reply, so there is none for the answer sound to come before.
        answerSound.close()
        var waited = 0
        while isSpeaking, waited < 60 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 1
        }
        playEarcon(QuietDoneCue.notes, label: "quietDone", volume: QuietDoneCue.volume)
        // Returns once it has sounded, so the next cue (the listening tone as the mic reopens)
        // follows it rather than landing on top of it.
        try? await Task.sleep(nanoseconds: UInt64((QuietDoneCue.seconds + 0.15) * 1_000_000_000))
    }

    /// The assistant going to sleep (Plan ON): the wearer's sound for it, or the yawn. Returns once
    /// it has sounded, so the line about waking it doesn't talk over it. A cue played meanwhile
    /// replaces it, as with every other tone.
    func playSleepCue() async {
        let seconds = playConversationSound(.asleep)
        guard seconds > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64((seconds + 0.15) * 1_000_000_000))
    }

    /// The recorded yawn, or `SleepCuePolicy.notes` when the file can't be read. Returns its length.
    private func playYawn() -> TimeInterval {
        do {
            guard let url = SleepCuePolicy.recordingURL else { throw CocoaError(.fileNoSuchFile) }
            tones.play(try makeTone(try Data(contentsOf: url), SleepCuePolicy.volume))
            return SleepCuePolicy.recordingSeconds
        } catch {
            PrivacyLog.tts(.toneFailed, detail: PrivacyToken("sleepYawn"), error: SafeErrorSummary(error))
            playEarcon(SleepCuePolicy.notes, label: "sleep", volume: SleepCuePolicy.volume)
            return SleepCuePolicy.seconds
        }
    }

    /// Play a short earcon as one sound. One buffer rather than a tone per note: a new
    /// tone cuts off the one before it, so a second note on a timer could cut the first short.
    private func playEarcon(_ notes: [GlassesLinkCuePolicy.Note], label: String, volume: Float = 0.7) {
        do {
            let toneData = try Self.generateEarconData(notes: notes, sampleRate: 44100)
            tones.play(try makeTone(toneData, volume))
        } catch {
            PrivacyLog.tts(.toneFailed, detail: PrivacyToken(label), error: SafeErrorSummary(error))
            if let first = notes.first { playTone(frequency: first.frequency, duration: first.duration) }
        }
    }

    /// Short, crisp click that paces CPR compressions (First-Aid / Emergency Assist).
    func playMetronomeTick() {
        playTone(frequency: 1000, duration: 0.045)
    }

    /// How long the disconnect tone lasts (`generateDescendingToneData`: 0.1 s, a 0.04 s gap, 0.1 s).
    static let disconnectToneSeconds: TimeInterval = 0.24

    /// Descending two-note tone — conversation ended, back to wake word
    func playDisconnectTone() {
        do {
            let toneData = try Self.generateDescendingToneData(sampleRate: 44100)
            tones.play(try makeTone(toneData, 0.7))
        } catch {
            PrivacyLog.tts(.toneFailed, detail: PrivacyToken("disconnect"), error: SafeErrorSummary(error))
            // Single-note fallback
            playTone(frequency: 330, duration: 0.15)
        }
    }

    /// Ascending "glasses connected" cue (counterpart to playDisconnectTone).
    func playConnectTone() {
        playTone(frequency: 660, duration: 0.10)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.playTone(frequency: 990, duration: 0.14)
        }
    }

    /// Rising triad — the session is usable again after a drop (Plan FF P0/PR2).
    ///
    /// Deliberately three notes rather than two: `playConnectTone` already owns the rising pair, and
    /// a wearer navigating by sound has to be able to tell "the glasses attached" from "the session
    /// you lost came back" without looking at anything.
    func playRecoveryTone() {
        playTone(frequency: 523, duration: 0.09)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
            self?.playTone(frequency: 659, duration: 0.09)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            self?.playTone(frequency: 784, duration: 0.14)
        }
    }

    /// Slow three-note fall — the glasses' link dropped and nobody asked it to (Plan HX P0).
    ///
    /// Its own sound, not `playDisconnectTone`: that pair ends every conversation, so a link that
    /// dropped mid-conversation sounded like the conversation ending. The notes, and why they
    /// cannot be taken for any other cue here, are `GlassesLinkCuePolicy.lostEarcon`.
    func playLinkLostTone() {
        for note in GlassesLinkCuePolicy.lostEarcon {
            guard note.start > 0 else {
                playTone(frequency: note.frequency, duration: note.duration)
                continue
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + note.start) { [weak self] in
                self?.playTone(frequency: note.frequency, duration: note.duration)
            }
        }
    }

    /// Low double — something did not work and will not fix itself (Plan FF P0/PR2). Flat rather
    /// than falling, so it is not mistaken for the descending disconnect pair.
    func playFailureTone() {
        playTone(frequency: 311, duration: 0.14)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.playTone(frequency: 311, duration: 0.2)
        }
    }

    /// The one place the audible-lifecycle earcons become sounds. Kept next to the tones so adding
    /// a cue and giving it a voice is a single edit.
    func playLifecycleEarcon(_ earcon: AudibleLifecyclePolicy.Earcon) {
        switch earcon {
        case .ready: playConnectTone()
        case .lost: playDisconnectTone()
        case .restored: playRecoveryTone()
        case .captured: playPhotoTone()
        case .failed: playFailureTone()
        case .done: playEarcon(QuietDoneCue.notes, label: "quietDone", volume: QuietDoneCue.volume)
        }
    }

    /// Internal (was private) so CO Item 3 can give a rejected or held utterance an audible cue —
    /// the whole point of that item is that the user hears something.
    func playTone(frequency: Double, duration: Double) {
        do {
            let toneData = try Self.generateToneData(frequency: frequency, duration: duration, sampleRate: 44100)
            tones.play(try makeTone(toneData, 0.7))
        } catch {
            PrivacyLog.tts(.toneFailed, detail: PrivacyToken("simple"), error: SafeErrorSummary(error))
            AudioServicesPlaySystemSound(1054)
        }
    }

    /// Which way a walking route goes (Plan PB).
    func playDirectionSound(_ sound: DirectionSound) {
        do {
            tones.play(try makeTone(DirectionSoundWave.wav(sound), 0.7))
        } catch {
            PrivacyLog.tts(.toneFailed, detail: PrivacyToken("direction"), error: SafeErrorSummary(error))
        }
    }

    /// Generate a short WAV tone in memory
    private static func generateToneData(frequency: Double, duration: Double, sampleRate: Double, peakVolume: Double = 0.8) throws -> Data {
        let numSamples = Int(sampleRate * duration)
        var samples = [Int16]()
        samples.reserveCapacity(numSamples)

        for i in 0..<numSamples {
            let t = Double(i) / sampleRate
            // Apply a quick fade-in/fast-decay envelope to avoid clicks
            let envelope: Double
            let fadeIn = 0.008   // 8ms fade in
            let fadeOut = 0.04   // 40ms fade out (longer decay = softer, more bell-like)
            if t < fadeIn {
                envelope = t / fadeIn
            } else if t > duration - fadeOut {
                envelope = (duration - t) / fadeOut
            } else {
                envelope = 1.0
            }
            let sample = sin(2.0 * .pi * frequency * t) * envelope * peakVolume
            samples.append(Int16(sample * Double(Int16.max)))
        }

        // Build a minimal WAV file in memory
        var data = Data()
        let dataSize = UInt32(numSamples * 2)
        let fileSize = UInt32(36 + dataSize)

        // RIFF header
        data.append(contentsOf: "RIFF".utf8)
        data.append(contentsOf: withUnsafeBytes(of: fileSize.littleEndian) { Array($0) })
        data.append(contentsOf: "WAVE".utf8)

        // fmt chunk
        data.append(contentsOf: "fmt ".utf8)
        data.append(contentsOf: withUnsafeBytes(of: UInt32(16).littleEndian) { Array($0) })  // chunk size
        data.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })   // PCM
        data.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })   // mono
        data.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { Array($0) })  // sample rate
        data.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate * 2).littleEndian) { Array($0) })  // byte rate
        data.append(contentsOf: withUnsafeBytes(of: UInt16(2).littleEndian) { Array($0) })   // block align
        data.append(contentsOf: withUnsafeBytes(of: UInt16(16).littleEndian) { Array($0) })  // bits per sample

        // data chunk
        data.append(contentsOf: "data".utf8)
        data.append(contentsOf: withUnsafeBytes(of: dataSize.littleEndian) { Array($0) })
        for sample in samples {
            data.append(contentsOf: withUnsafeBytes(of: sample.littleEndian) { Array($0) })
        }

        return data
    }

    /// Render `notes` into one mono WAV: each note a sine with the same short fade in and out as
    /// `generateToneData`, silence between them.
    nonisolated static func generateEarconData(notes: [GlassesLinkCuePolicy.Note], sampleRate: Double,
                                   peakVolume: Double = 0.8) throws -> Data {
        let totalSeconds = notes.map(\.end).max() ?? 0
        let totalSamples = Int(sampleRate * totalSeconds)
        var buffer = [Double](repeating: 0, count: totalSamples)
        let fadeIn = 0.008
        for note in notes {
            let first = Int(sampleRate * note.start)
            let count = Int(sampleRate * note.duration)
            let fadeOut = min(0.03, note.duration / 2)
            for i in 0..<count where first + i < totalSamples {
                let t = Double(i) / sampleRate
                let envelope: Double
                if t < fadeIn {
                    envelope = t / fadeIn
                } else if t > note.duration - fadeOut {
                    envelope = max(0, (note.duration - t) / fadeOut)
                } else {
                    envelope = 1.0
                }
                buffer[first + i] += sin(2.0 * .pi * note.frequency * t) * envelope * peakVolume
            }
        }
        let samples = buffer.map { Int16(max(-1, min(1, $0)) * Double(Int16.max)) }
        return wavData(samples: samples, sampleRate: sampleRate)
    }

    /// A minimal 16-bit mono PCM WAV around `samples`.
    nonisolated static func wavData(samples: [Int16], sampleRate: Double) -> Data {
        var data = Data()
        let dataSize = UInt32(samples.count * 2)
        func append<T: FixedWidthInteger>(_ value: T) {
            data.append(contentsOf: withUnsafeBytes(of: value.littleEndian) { Array($0) })
        }
        data.append(contentsOf: "RIFF".utf8)
        append(UInt32(36) + dataSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        append(UInt32(16))                       // chunk size
        append(UInt16(1))                        // PCM
        append(UInt16(1))                        // mono
        append(UInt32(sampleRate))               // sample rate
        append(UInt32(sampleRate * 2))           // byte rate
        append(UInt16(2))                        // block align
        append(UInt16(16))                       // bits per sample
        data.append(contentsOf: "data".utf8)
        append(dataSize)
        for sample in samples { append(sample) }
        return data
    }

    /// Generate a descending two-note WAV tone (440Hz → 330Hz) for disconnect
    private static func generateDescendingToneData(sampleRate: Double) throws -> Data {
        let note1Freq = 440.0  // A4
        let note2Freq = 330.0  // E4 (a fourth down — pleasant interval)
        let noteDuration = 0.1
        let gapDuration = 0.04
        let fadeLen = 0.008

        let note1Samples = Int(sampleRate * noteDuration)
        let gapSamples = Int(sampleRate * gapDuration)
        let note2Samples = Int(sampleRate * noteDuration)
        let totalSamples = note1Samples + gapSamples + note2Samples

        var samples = [Int16]()
        samples.reserveCapacity(totalSamples)

        // Note 1: 440Hz
        for i in 0..<note1Samples {
            let t = Double(i) / sampleRate
            let envelope: Double
            if t < fadeLen { envelope = t / fadeLen }
            else if t > noteDuration - fadeLen { envelope = (noteDuration - t) / fadeLen }
            else { envelope = 1.0 }
            let sample = sin(2.0 * .pi * note1Freq * t) * envelope * 0.8
            samples.append(Int16(sample * Double(Int16.max)))
        }

        // Gap: silence
        for _ in 0..<gapSamples {
            samples.append(0)
        }

        // Note 2: 330Hz (lower)
        for i in 0..<note2Samples {
            let t = Double(i) / sampleRate
            let envelope: Double
            if t < fadeLen { envelope = t / fadeLen }
            else if t > noteDuration - fadeLen { envelope = (noteDuration - t) / fadeLen }
            else { envelope = 1.0 }
            let sample = sin(2.0 * .pi * note2Freq * t) * envelope * 0.8
            samples.append(Int16(sample * Double(Int16.max)))
        }

        // Build WAV
        var data = Data()
        let dataSize = UInt32(totalSamples * 2)
        let fileSize = UInt32(36 + dataSize)

        data.append(contentsOf: "RIFF".utf8)
        data.append(contentsOf: withUnsafeBytes(of: fileSize.littleEndian) { Array($0) })
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.append(contentsOf: withUnsafeBytes(of: UInt32(16).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate * 2).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt16(2).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt16(16).littleEndian) { Array($0) })
        data.append(contentsOf: "data".utf8)
        data.append(contentsOf: withUnsafeBytes(of: dataSize.littleEndian) { Array($0) })
        for sample in samples {
            data.append(contentsOf: withUnsafeBytes(of: sample.littleEndian) { Array($0) })
        }

        return data
    }

    // MARK: - ElevenLabs TTS

    /// Whether `elevenLabsModelID` reads the language of `text`. Its published language list has no
    /// Hebrew, so text mostly in Hebrew letters goes to the next voice in the chain.
    nonisolated static func elevenLabsReads(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { $0.properties.isAlphabetic }
        let hebrew = letters.filter { (0x05D0...0x05EA).contains($0.value) }
        return hebrew.count * 2 <= letters.count
    }

    /// What ElevenLabs is asked to say. Māori names its language as well as its model, because the
    /// vendor would otherwise guess it, and short replies are easily guessed wrong.
    nonisolated static func elevenLabsBody(for text: String) -> [String: Any] {
        var body: [String: Any] = [
            "text": text,
            "model_id": elevenLabsModelID,
            "voice_settings": [
                "stability": 0.5,
                "similarity_boost": 0.75,
                "style": 0.3
            ]
        ]
        if MaoriText.isMaori(text) {
            body["model_id"] = elevenLabsMaoriModelID
            body["language_code"] = MaoriText.languageCode
        }
        return body
    }

    /// Internal rather than private so the medical egress canary can drive the exact point where
    /// the ElevenLabs request is built, instead of inferring it from playback.
    func speakWithElevenLabs(text: String, apiKey: String) async throws {
        try await speakCloudAudio { try await self.fetchElevenLabsAudio(text: text, apiKey: apiKey) }
    }

    /// Fetch one cloud voice's audio and play it, keeping a classified refusal for the chain.
    private func speakCloudAudio(_ fetch: () async throws -> Data) async throws {
        let data: Data
        do {
            data = try await fetch()
        } catch let rejected as CloudVoiceRequestRejected {
            pendingCloudVoiceRejection = rejected.notice
            throw TTSError.apiError(statusCode: rejected.statusCode)
        }
        // Play the MP3 audio
        try await playAudioData(data)
    }

    /// A cloud voice answered with something other than audio. Carries the classified reason so
    /// the caller decides what to do with it — a streamed reply synthesises several sentences at
    /// once, so a single shared "pending rejection" slot would be overwritten by whichever came
    /// back last.
    struct CloudVoiceRequestRejected: LocalizedError {
        let engine: TTSEngine
        let statusCode: Int
        let rejection: CloudVoiceRejection?

        var notice: CloudVoiceNotice? {
            rejection.map { CloudVoiceNotice(engine: engine, rejection: $0) }
        }

        /// A non-200, classified from its body. The body is read here and dropped.
        static func reading(engine: TTSEngine, statusCode: Int, body: Data) -> CloudVoiceRequestRejected {
            CloudVoiceRequestRejected(
                engine: engine, statusCode: statusCode,
                rejection: CloudVoiceRejection.classify(statusCode: statusCode,
                                                        body: String(data: body, encoding: .utf8) ?? "",
                                                        engine: engine))
        }

        /// Said as the plain API error always was, so a voice list's failure reads the same.
        var errorDescription: String? { TTSError.apiError(statusCode: statusCode).errorDescription }
    }

    /// The vendor did not accept `key`: latch that voice off for it, and when it replaces another
    /// refused key, make the refusal news again (Plan KL P3).
    private func latchKeyNotAccepted(_ engine: TTSEngine, key: String) {
        PrivacyLog.tts(.keyNotAccepted, engine: PrivacyToken(engine.rawValue))
        if keyLatch.latch(engine, key: key) {
            cloudVoiceAnnouncer.episodeEnded(for: engine)
            cloudVoiceRejectionsShown = cloudVoiceRejectionsShown.filter {
                CloudVoiceNotice.engine(ofToken: $0) != engine
            }
        }
    }

    /// The quiet refusal for a key already latched: nothing is sent and nothing is announced again.
    private func refuseLatchedKey(_ engine: TTSEngine, key: String) throws {
        guard keyLatch.isLatched(engine, key: key) else { return }
        PrivacyLog.tts(.engineFailed, engine: PrivacyToken(engine.rawValue),
                       detail: PrivacyToken(CloudVoiceRejection.keyNotAccepted.rawValue))
        throw CloudVoiceRequestRejected(engine: engine, statusCode: 0, rejection: nil)
    }

    /// Read a cloud voice's answer: audio on a 200; otherwise classify the refusal, latch the voice
    /// off for the session when its account is out of credit or its model is gone, or for `key`
    /// when the vendor did not accept it (Plan KL P3), and throw. The audio is returned
    /// untouched, and the reply text is never logged — only its engine, size and status.
    private func cloudVoiceAudio(engine: TTSEngine, key: String, data: Data, response: URLResponse,
                                 startedAt startTime: Date) throws -> Data {
        let elapsed = Date().timeIntervalSince(startTime)
        PrivacyLog.tts(.received, engine: PrivacyToken(engine.rawValue), bytes: data.count,
                       seconds: elapsed)

        // Check cancellation after network wait — a newer speak() may have started
        try Task.checkCancellation()

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            PrivacyLog.tts(.engineFailed, engine: PrivacyToken(engine.rawValue), status: statusCode)
            let rejected = CloudVoiceRequestRejected.reading(engine: engine, statusCode: statusCode, body: data)
            // Skip this voice for the rest of this session when asking again can only fail.
            switch rejected.rejection {
            case .outOfCredit:
                PrivacyLog.tts(.quotaExhausted, engine: PrivacyToken(engine.rawValue))
                quotaExhausted.insert(engine)
            case .modelUnavailable:
                PrivacyLog.tts(.modelUnavailable, engine: PrivacyToken(engine.rawValue))
                modelUnavailable.insert(engine)
            case .keyNotAccepted:
                latchKeyNotAccepted(engine, key: key)
            case .refused, nil:
                break
            }
            throw rejected
        }

        // The cloud voice answered: whatever turned it away before is over.
        cloudVoiceAnnouncer.episodeEnded(for: engine)
        return data
    }

    /// Request one utterance's audio from ElevenLabs without playing it (Plan HZ: a streamed reply
    /// synthesises the next sentences while one plays). Throws `CloudVoiceRequestRejected` for a
    /// non-200.
    func fetchElevenLabsAudio(text: String, apiKey: String) async throws -> Data {
        let voiceId = Config.elevenLabsVoiceId
        let urlString = "https://api.elevenlabs.io/v1/text-to-speech/\(voiceId)"

        guard let url = URL(string: urlString) else {
            throw TTSError.invalidURL
        }

        // Defence in depth: the engine chain already drops ElevenLabs in local-only mode, but the
        // request is built here, so the refusal belongs here too. Throwing advances the chain.
        try MedicalEgressGuard.check(.elevenLabsSpeechSynthesis)
        guard Self.elevenLabsReads(text) else { throw TTSError.languageNotSpoken }
        // Shadowed on purpose: nothing below may send the written form.
        let text = MaoriPronunciation.spokenForm(of: text, for: .elevenLabs)
        // The chain skips a refused key already; a streamed reply's sentences in flight do not.
        try refuseLatchedKey(.elevenLabs, key: apiKey)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")

        request.httpBody = try JSONSerialization.data(withJSONObject: Self.elevenLabsBody(for: text))

        PrivacyLog.tts(.requested, engine: PrivacyToken("elevenLabs"), characters: text.count)
        let startTime = Date()

        let (data, response) = try await URLSession.shared.consentedData(for: request, scope: .speechOutput)
        return try cloudVoiceAudio(engine: .elevenLabs, key: apiKey, data: data, response: response,
                                   startedAt: startTime)
    }

    // MARK: - Murf and Inworld TTS (Plan PN)

    func speakWithMurf(text: String, apiKey: String) async throws {
        try await speakCloudAudio { try await self.fetchMurfAudio(text: text, apiKey: apiKey) }
    }

    /// One utterance's audio from Murf. A reply in a language the chosen voice does not read is not
    /// sent, so the next voice says it. Throws `CloudVoiceRequestRejected` for a non-200.
    func fetchMurfAudio(text: String, apiKey: String) async throws -> Data {
        let voice = Config.murfTTSVoice
        guard case .read(let locale) = MurfVoiceLanguage.decide(
            text: text, language: Self.confidentLanguage(of: text), native: voice.locale, locales: voice.locales) else {
            throw TTSError.languageNotSpoken
        }
        let spoken = MaoriPronunciation.spokenForm(of: text, for: .murf)
        return try await fetchKeyedVoiceAudio(.murf, route: .murfSpeechSynthesis, text: spoken, apiKey: apiKey,
                                              limit: KeyedVoiceRequests.murfTextLimit) { piece, format in
            try KeyedVoiceRequests.murfSpeech(text: piece, apiKey: apiKey, voice: voice.id, locale: locale,
                                              format: format)
        }
    }

    func speakWithInworld(text: String, apiKey: String) async throws {
        try await speakCloudAudio { try await self.fetchInworldAudio(text: text, apiKey: apiKey) }
    }

    /// One utterance's audio from Inworld, which detects the language itself. Throws
    /// `CloudVoiceRequestRejected` for a non-200, and an `InworldFailure` for a 200 with no audio.
    func fetchInworldAudio(text: String, apiKey: String) async throws -> Data {
        let voice = Config.inworldTTSVoice
        let spoken = MaoriPronunciation.spokenForm(of: text, for: .inworld)
        return try await fetchKeyedVoiceAudio(.inworld, route: .inworldSpeechSynthesis, text: spoken, apiKey: apiKey,
                                              limit: KeyedVoiceRequests.inworldTextLimit,
                                              audio: KeyedVoiceRequests.inworldAudio) { piece, format in
            try KeyedVoiceRequests.inworldSpeech(text: piece, apiKey: apiKey, voice: voice, format: format)
        }
    }

    /// The text's audio from a voice with a limit on each request: one MP3, or for a longer text
    /// the pieces' WAVs fetched in order and joined, so it is all there before any of it plays.
    private func fetchKeyedVoiceAudio(_ engine: TTSEngine, route: NetworkRoute, text: String, apiKey: String,
                                      limit: Int, audio: (Data) throws -> Data = { $0 },
                                      request: (String, KeyedVoiceRequests.Format) throws -> URLRequest) async throws -> Data {
        // Defence in depth, as for ElevenLabs: the chain already drops this voice in local-only
        // mode, but the request is built here, so the refusal belongs here too.
        try MedicalEgressGuard.check(route)
        guard !apiKey.isEmpty else {
            throw CloudVoiceRequestRejected(engine: engine, statusCode: 0, rejection: nil)
        }
        try refuseLatchedKey(engine, key: apiKey)
        let pieces = KeyedVoiceRequests.pieces(of: text, limit: limit)
        var answers: [Data] = []
        for piece in pieces {
            let built = try request(piece, pieces.count > 1 ? .wav : .mp3)
            PrivacyLog.tts(.requested, engine: PrivacyToken(engine.rawValue), characters: piece.count)
            let startTime = Date()
            let (data, response) = try await URLSession.shared.consentedData(for: built, scope: .speechOutput)
            let answer = try cloudVoiceAudio(engine: engine, key: apiKey, data: data, response: response,
                                             startedAt: startTime)
            do {
                answers.append(try audio(answer))
            } catch {
                PrivacyLog.tts(.engineFailed, engine: PrivacyToken(engine.rawValue), error: SafeErrorSummary(error))
                throw error
            }
        }
        return try SpeechWAVJoiner.join(answers)
    }

    /// The language `text` is in, when there is enough of it for the recognizer to be sure.
    nonisolated static func confidentLanguage(of text: String) -> String? {
        if MaoriText.isMaori(text) { return MaoriText.languageCode }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage else { return nil }
        let detected = TTSVoiceResolver.DetectedLanguage(
            code: language.rawValue, confidence: recognizer.languageHypotheses(withMaximum: 2)[language] ?? 0)
        let (letters, logographic) = TTSVoiceResolver.letterCount(of: text)
        return TTSVoiceResolver.wantsLanguageSwitch(chosenLanguage: nil, detected: detected, letters: letters,
                                                    logographic: logographic)
            ? RecognisedLanguage.settled(language.rawValue) : nil
    }

    // MARK: - OpenAI and xAI TTS (Plan ID item 5)

    /// Internal rather than private so the medical egress canary and the request-shape tests can
    /// drive the exact point where the request is built.
    func speakWithOpenAI(text: String, apiKey: String) async throws {
        try await speakCloudAudio { try await self.fetchOpenAIAudio(text: text, apiKey: apiKey) }
    }

    /// One utterance's MP3 from OpenAI's speech endpoint, with the OpenAI API key — never a
    /// ChatGPT sign-in, which the endpoint refuses. Always the standard address: a custom base URL
    /// on the OpenAI model is not followed. Throws `CloudVoiceRequestRejected` for a non-200.
    func fetchOpenAIAudio(text: String, apiKey: String) async throws -> Data {
        // Defence in depth, as for ElevenLabs: the chain already drops this voice in local-only
        // mode, but the request is built here, so the refusal belongs here too.
        try MedicalEgressGuard.check(.openAISpeechSynthesis)
        guard !apiKey.isEmpty else {
            throw CloudVoiceRequestRejected(engine: .openAI, statusCode: 0, rejection: nil)
        }
        try refuseLatchedKey(.openAI, key: apiKey)
        let request = try CloudVoiceRequests.openAISpeech(text: MaoriPronunciation.spokenForm(of: text, for: .openAI),
                                                          apiKey: apiKey,
                                                          voice: Config.openAITTSVoice)
        PrivacyLog.tts(.requested, engine: PrivacyToken(TTSEngine.openAI.rawValue), characters: text.count)
        let startTime = Date()
        let (data, response) = try await URLSession.shared.consentedData(for: request, scope: .speechOutput)
        return try cloudVoiceAudio(engine: .openAI, key: apiKey, data: data, response: response,
                                   startedAt: startTime)
    }

    func speakWithXAI(text: String, credential: String) async throws {
        try await speakCloudAudio { try await self.fetchXAIAudio(text: text, credential: credential) }
    }

    /// One utterance's MP3 from xAI's speech endpoint, with the saved xAI key or the connected
    /// account's token. Throws `CloudVoiceRequestRejected` for a non-200.
    func fetchXAIAudio(text: String, credential: String) async throws -> Data {
        try MedicalEgressGuard.check(.xaiSpeechSynthesis)
        guard !credential.isEmpty else {
            throw CloudVoiceRequestRejected(engine: .xai, statusCode: 0, rejection: nil)
        }
        // Keyed on what is sent, so a refused sign-in token is not sent again either, and the
        // token it is refreshed to is a new credential that is.
        try refuseLatchedKey(.xai, key: credential)
        let request = try CloudVoiceRequests.xaiSpeech(text: MaoriPronunciation.spokenForm(of: text, for: .xai),
                                                       credential: credential,
                                                       voice: Config.xaiTTSVoice)
        PrivacyLog.tts(.requested, engine: PrivacyToken(TTSEngine.xai.rawValue), characters: text.count)
        let startTime = Date()
        let (data, response) = try await URLSession.shared.consentedData(for: request, scope: .speechOutput)
        return try cloudVoiceAudio(engine: .xai, key: credential, data: data, response: response,
                                   startedAt: startTime)
    }

    // MARK: - Gemini TTS (Plan JZ)

    func speakWithGemini(text: String, apiKey: String) async throws {
        try await speakCloudAudio { try await self.fetchGeminiAudio(text: text, apiKey: apiKey) }
    }

    /// One utterance's audio from the Gemini speech model, as WAV, with the key saved on the Gemini
    /// model. Always Google's own address, the key in a header. Throws `CloudVoiceRequestRejected`
    /// for a non-200, and a `GeminiSpeechAudio.Failure` for a 200 that carries no playable audio.
    func fetchGeminiAudio(text: String, apiKey: String) async throws -> Data {
        try MedicalEgressGuard.check(.geminiSpeechSynthesis)
        guard !apiKey.isEmpty else {
            throw CloudVoiceRequestRejected(engine: .gemini, statusCode: 0, rejection: nil)
        }
        try refuseLatchedKey(.gemini, key: apiKey)
        let request = try CloudVoiceRequests.geminiSpeech(text: MaoriPronunciation.spokenForm(of: text, for: .gemini),
                                                          apiKey: apiKey,
                                                          model: Config.geminiTTSModel,
                                                          voice: Config.geminiTTSVoice)
        PrivacyLog.tts(.requested, engine: PrivacyToken(TTSEngine.gemini.rawValue), characters: text.count)
        let startTime = Date()
        let (data, response) = try await URLSession.shared.consentedData(for: request, scope: .speechOutput)
        let answer = try cloudVoiceAudio(engine: .gemini, key: apiKey, data: data, response: response,
                                         startedAt: startTime)
        do {
            return try GeminiSpeechAudio.playableAudio(from: answer)
        } catch {
            PrivacyLog.tts(.engineFailed, engine: PrivacyToken(TTSEngine.gemini.rawValue),
                           error: SafeErrorSummary(error))
            throw error
        }
    }

    /// The Gemini key the voice uses (`CloudVoiceCredentials.geminiKey`).
    private func geminiSpeechKey() -> String {
        CloudVoiceCredentials.geminiKey(savedModels: Config.savedModels)
    }

    /// The OpenAI key the voice uses (`CloudVoiceCredentials.openAIKey`).
    private func openAISpeechKey() -> String {
        CloudVoiceCredentials.openAIKey(savedModels: Config.savedModels, legacyKey: Config.openAIAPIKey)
    }

    /// The xAI credential the voice uses: the saved key, else the connected account's token.
    private func xaiSpeechCredential() async -> String {
        await CloudVoiceCredentials.resolveXAICredential(savedModels: Config.savedModels,
                                                         account: .shared)
    }

    private func playAudioData(_ data: Data) async throws {
        // If glasses disconnected between network download and playback, discard the audio.
        // This closes the race where stopSpeaking() ran before audioPlayer was assigned.
        guard !Task.isCancelled else {
            record(.cancelledMidChain)
            return
        }
        if let reason = currentSuppression() {
            PrivacyLog.tts(.discarded, detail: PrivacyToken(reason.rawValue))
            record(.withheld(reason))
            return
        }

        await waitOutHold()
        guard !Task.isCancelled else {
            record(.cancelledMidChain)
            return
        }

        let player = try AVAudioPlayer(data: data)
        self.audioPlayer = player
        player.prepareToPlay()

        // BJ PR2: ensure the session is active off-main *before* play(), which would otherwise
        // implicitly activate it on the main thread when no exclusive owner has (CarPlay / call-active,
        // where wake word's pause early-returns). Idempotent when already active.
        await AudioSessionCoordinator.shared.ensureActiveOffMain()

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.speechContinuation = continuation
            player.delegate = self
            let started = player.play()
            // Plan CU P1: the closest honest "the wearer is hearing this" on the ElevenLabs/Kokoro
            // path. `AVAudioPlayer` has no did-start callback, so this is `play()` accepting the
            // request rather than the first sample reaching the speaker — a fixed, small optimism
            // that the iOS-voice path (a real `didStart`) does not share, so cross-engine
            // first-audio comparisons carry it.
            if started {
                TurnRecorder.markPlaybackStart(at: Date())
                // Plan FE P5: the player path has a real meter, so this is measured level.
                self.beginPlaybackActivity(player: player, utterance: nil)
                if self.isHeld { player.pause() }
            }
            PrivacyLog.tts(.playing, engine: PrivacyToken("elevenLabs"),
                           seconds: player.duration, success: started)
            if !started {
                // `play()` refused, so no delegate callback is ever coming. Previously this left
                // the continuation installed and the caller awaiting an utterance that had not
                // begun; now it is a reported failure and the await returns.
                self.record(.playbackDidNotStart)
                self.endPlaybackActivity(player: player)
                self.audioPlayer = nil
                self.speechContinuation = nil
                continuation.resume()
            }
        }
    }

    // MARK: - iOS Fallback TTS

    private func speakWithiOS(text: String) async {
        await waitOutHold()
        guard !Task.isCancelled else { return }
        // Plan GB P4: one retry on a fresh synthesizer when the engine never started or stalled.
        for attempt in 1...2 {
            let verdict = await speakOnceWithiOS(text: text)
            guard verdict != .healthy else { return }
            lastEngineFailureAt = Date()
            PrivacyLog.tts(.engineUnresponsive, engine: PrivacyToken("system"),
                           detail: PrivacyToken(verdict.rawValue))
            rebuildSynthesizer(reason: verdict.rawValue)
            // A newer utterance or a stop took the floor while this one hung: nothing to retry.
            guard !Task.isCancelled else { return }
            if attempt == 2 {
                record(verdict == .neverStarted ? .engineNeverStarted : .engineStalled)
            }
        }
    }

    /// Speak one utterance through the current synthesizer and report whether the engine stayed
    /// alive. The continuation is resumed by `didFinish`/`didCancel` as before — or by the
    /// watchdog, which is what stops a wedged engine holding the turn for ever.
    private func speakOnceWithiOS(text: String) async -> SynthesizerHealthPolicy.Verdict {
        // Respect the saved voice and device language order before voice quality — then switch to
        // an installed voice for the reply's own language when it is confidently another one, so
        // a Spanish answer is not read in an English voice.
        let voice = Self.replyVoice(for: text, chosen: Self.bestAvailableVoice())
        let utterance = AVSpeechUtterance(string: Self.systemVoiceText(text, voiceLanguage: voice?.language))
        utterance.voice = voice
        // A voice identifier is treated as an identifier, not a catalog name: a wearer who has
        // installed a custom or personal voice is identifiable by it.
        PrivacyLog.tts(.voiceSelected, engine: PrivacyToken("system"),
                       quality: voice?.quality.rawValue ?? -1,
                       voice: voice.map { PrivateIdentifier($0.identifier) })

        let scaledRate = AVSpeechUtteranceDefaultSpeechRate * activeRateMultiplier
        utterance.rate = min(max(scaledRate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0

        let id = ObjectIdentifier(utterance)
        systemWatch = SystemUtteranceWatch(utterance: id, speakAt: Date(), didStartAt: nil,
                                           lastBoundaryAt: nil,
                                           characters: SynthesizerHealthPolicy.spokenLength(of: text),
                                           rate: utterance.rate)
        systemWatchVerdict = nil
        let timing = synthesizerHealthTiming
        let watchdog = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(timing.pollInterval * 1_000_000_000))
                guard let self, let watch = self.systemWatch, watch.utterance == id else { return }
                guard !self.isHeld else { continue }
                let verdict = SynthesizerHealthPolicy.assess(
                    speakAt: watch.speakAt, didStartAt: watch.didStartAt, lastBoundaryAt: watch.lastBoundaryAt,
                    characters: watch.characters, rate: watch.rate, now: Date(), timing: timing)
                guard verdict != .healthy else { continue }
                self.systemWatchVerdict = verdict
                self.systemWatch = nil
                self.endPlaybackActivity(utterance: nil)
                self.speechContinuation?.resume()
                self.speechContinuation = nil
                return
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.speechContinuation = continuation
            // Plan FE P5: held so the word-boundary and finish/cancel callbacks can prove which
            // utterance they belong to. Weak — the synthesizer owns it.
            self.activityUtterance = utterance
            synthesizer.speak(utterance)
        }
        watchdog.cancel()
        if systemWatch?.utterance == id { systemWatch = nil }
        return systemWatchVerdict ?? .healthy
    }

    /// What an iOS voice is handed. Only an English one needs its Māori words changed: another
    /// language's voice has other sounds.
    nonisolated static func systemVoiceText(_ text: String, voiceLanguage: String?) -> String {
        voiceLanguage?.hasPrefix("en") == false ? text : MaoriPronunciation.spokenForm(of: text, for: .system)
    }

    /// Test seam (Plan GB P4): drive the system-voice path directly — the simulator's real
    /// synthesizer cannot be made to wedge on demand. Returns the recorded outcome.
    func speakWithSystemVoiceForTesting(_ text: String) async -> SpeechDeliveryOutcome {
        speechGeneration += 1
        let gen = speechGeneration
        deliveryLedger.beginUtterance(generation: gen)
        await speakWithiOS(text: text)
        return finishOutcome(for: gen, fallback: .failed(reason: "no engine spoke it"))
    }

    /// Resolve the iOS TTS voice — uses saved preference or auto-selects best available.
    private static func bestAvailableVoice() -> AVSpeechSynthesisVoice? {
        // Use saved preference if set
        let preferred = Config.iosTTSVoiceId
        if !preferred.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: preferred) {
            return voice
        }

        let allVoices = AVSpeechSynthesisVoice.speechVoices()
        if let selected = TTSVoiceResolver.resolve(
            savedIdentifier: preferred,
            preferredLanguages: Locale.preferredLanguages,
            voices: allVoices.map(voiceDescriptor)
        ) {
            return allVoices.first { $0.identifier == selected.identifier }
        }
        return AVSpeechSynthesisVoice(language: "en-US")
    }

    /// The voice for one reply: `chosen`, or an installed voice for the reply's language when the
    /// recognizer is confident it is one `chosen` does not speak (`TTSVoiceResolver.voiceForReply`).
    /// One recognizer pass per utterance; the installed voices are listed only when a switch is in
    /// question.
    static func replyVoice(for text: String, chosen: AVSpeechSynthesisVoice?) -> AVSpeechSynthesisVoice? {
        // iOS has no Māori voice, and the recognizer would name another language's.
        if MaoriText.isMaori(text) { return chosen }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let detected = recognizer.dominantLanguage.map { language in
            TTSVoiceResolver.DetectedLanguage(
                code: RecognisedLanguage.settled(language.rawValue),
                confidence: recognizer.languageHypotheses(withMaximum: 2)[language] ?? 0)
        }
        let (letters, logographic) = TTSVoiceResolver.letterCount(of: text)
        guard TTSVoiceResolver.wantsLanguageSwitch(chosenLanguage: chosen?.language, detected: detected,
                                                   letters: letters, logographic: logographic) else { return chosen }
        let all = AVSpeechSynthesisVoice.speechVoices()
        guard let picked = TTSVoiceResolver.voiceForReply(
            chosen: chosen.map(voiceDescriptor), detected: detected, letters: letters, logographic: logographic,
            preferredLanguages: Locale.preferredLanguages, voices: all.map(voiceDescriptor)),
              picked.identifier != chosen?.identifier,
              let voice = all.first(where: { $0.identifier == picked.identifier }) else { return chosen }
        // The language is a case name, never the words; the voice is fingerprinted as above.
        PrivacyLog.tts(.voiceLanguageSwitched, engine: PrivacyToken("system"),
                       quality: voice.quality.rawValue, voice: PrivateIdentifier(voice.identifier),
                       detail: PrivacyToken(detected?.code ?? "unknown"))
        return voice
    }

    /// Installed voices in the user's languages, plus English and their saved voice.
    static func availableVoices() -> [AVSpeechSynthesisVoice] {
        var allVoices = AVSpeechSynthesisVoice.speechVoices()
        let saved = Config.iosTTSVoiceId
        if !saved.isEmpty, !allVoices.contains(where: { $0.identifier == saved }),
           let voice = AVSpeechSynthesisVoice(identifier: saved) {
            allVoices.append(voice)
        }
        return TTSVoiceResolver.available(
            savedIdentifier: saved,
            preferredLanguages: Locale.preferredLanguages,
            voices: allVoices.map(voiceDescriptor)
        ).compactMap { descriptor in allVoices.first { $0.identifier == descriptor.identifier } }
    }

    /// Whether the system voice the app would use could be bettered by a download, and in which
    /// language — see `TTSVoiceResolver.qualityAdvice`.
    static func systemVoiceQualityAdvice() -> TTSVoiceResolver.QualityAdvice? {
        TTSVoiceResolver.qualityAdvice(
            savedIdentifier: Config.iosTTSVoiceId,
            preferredLanguages: Locale.preferredLanguages,
            voices: AVSpeechSynthesisVoice.speechVoices().map(voiceDescriptor)
        )
    }

    /// The voice for a line in the app's own language, spoken without the network. Nil when none is
    /// installed (`TTSVoiceResolver.appLineVoice`).
    static func appLineVoice() -> AVSpeechSynthesisVoice? {
        let appLanguage = Bundle.main.preferredLocalizations.first ?? "en"
        if appLanguage.hasPrefix("en") { return AVSpeechSynthesisVoice(language: "en-US") }
        let allVoices = AVSpeechSynthesisVoice.speechVoices()
        let chosen = TTSVoiceResolver.appLineVoice(
            appLanguage: appLanguage, preferredLanguages: Locale.preferredLanguages,
            voices: allVoices.map(voiceDescriptor))
        return chosen.flatMap { voice in allVoices.first { $0.identifier == voice.identifier } }
    }

    private static func voiceDescriptor(_ voice: AVSpeechSynthesisVoice) -> TTSVoiceResolver.Voice {
        .init(identifier: voice.identifier, language: voice.language,
              quality: voice.quality.rawValue, name: voice.name)
    }

    // MARK: - AVSpeechSynthesizerDelegate (iOS fallback)

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        // Plan CU P1: stamped before the main-actor hop, so the measurement is the callback rather
        // than the callback plus however long the main actor took to get to us.
        let startedAt = Date()
        let source = ObjectIdentifier(synthesizer)
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            // Plan GB P4: a callback from a synthesizer that has since been replaced is ignored.
            guard !self.isRetired(source) else { return }
            if self.systemWatch?.utterance == id { self.systemWatch?.didStartAt = startedAt }
            PrivacyLog.tts(.started, engine: PrivacyToken("system"))
            self.isSpeaking = true
            // Asked to wait between `speak` and its first word, when there was nothing to pause.
            if self.isHeld { self.synthesizer.pauseSpeaking(at: .immediate) }
            TurnRecorder.markPlaybackStart(at: startedAt)
            // Plan FE P5: the system voice exposes no audio to meter, so its animation is the
            // approximate word pulse — started here, at the engine's own "I have begun".
            guard utterance === self.activityUtterance else { return }
            self.beginPlaybackActivity(player: nil, utterance: utterance)
        }
    }

    /// Word boundaries — the *only* signal the system voice offers about what it is doing
    /// (Plan FE P5).
    ///
    /// Deliberately timing-only for the pulse: a word's *length* is not its loudness either, and
    /// using it would dress the guess up as more of a measurement than it is. The range says only
    /// how far the voice has got (`heardOfReply`). Each callback moves the pulse origin; the single
    /// cadence samples the envelope. Nothing is scheduled here, so a fast talker cannot accumulate
    /// tasks.
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        let at = Date()
        let id = ObjectIdentifier(utterance)
        // Up to the word it is about to say, which has not been heard yet.
        let fraction = Double(characterRange.location) / Double(max(utterance.speechString.utf16.count, 1))
        Task { @MainActor in
            // Plan GB P4: a word boundary is the watchdog's proof of life.
            if self.systemWatch?.utterance == id {
                self.systemWatch?.lastBoundaryAt = at
                self.systemWatch?.fraction = fraction
            }
            guard utterance === self.activityUtterance,
                  let generation = self.activityGeneration else { return }
            self.playbackActivity.wordBoundary(generation: generation)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finishedAt = Date()
        let source = ObjectIdentifier(synthesizer)
        Task { @MainActor in
            guard !self.isRetired(source) else { return }
            self.systemWatch = nil
            PrivacyLog.tts(.playbackFinished, engine: PrivacyToken("system"), success: true)
            TurnRecorder.markPlaybackEnd(at: finishedAt)
            // The iOS voice reached the end of the utterance. Plan FE P4's `completed`, and only
            // that: the words came out of a speaker, which is all any of this can ever know.
            self.record(.systemFinished)
            self.endPlaybackActivity(utterance: utterance)
            self.speechContinuation?.resume()
            self.speechContinuation = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let source = ObjectIdentifier(synthesizer)
        Task { @MainActor in
            guard !self.isRetired(source) else { return }
            self.systemWatch = nil
            PrivacyLog.tts(.cancelled, engine: PrivacyToken("system"))
            // `didCancel` is the engine noticing a teardown somebody else started, so the reason
            // was recorded there and wins. `.newUtterance` is the fallback because a cancel with
            // no recorded cause is a `speak` that replaced this one.
            self.record(.systemCancelled)
            self.endPlaybackActivity(utterance: utterance)
            self.speechContinuation?.resume()
            self.speechContinuation = nil
        }
    }

    // MARK: - Thinking Sound

    /// Play a subtle sound while the AI is processing.
    private var thinkingPlayer: AVAudioPlayer?
    private var thinkingTimer: Timer?

    /// Whether the processing pad is actually looping right now.
    ///
    /// Published because it is the app's own "I'm working on it" cue, and the accessibility
    /// announcer subtracts it: a VoiceOver "Thinking" spoken over the pad is two voices saying
    /// one thing. Set from the two functions below rather than inferred from `isProcessing`,
    /// because a silent route or a failed player is exactly the case where the pad is *not*
    /// audible and the spoken line is the only signal left.
    @Published private(set) var isPlayingThinkingSound: Bool = false

    /// Start the processing pad, unless the wearer has turned it off (`Config.thinkingSoundEnabled`).
    ///
    /// Off, nothing plays and `isPlayingThinkingSound` stays false, so the announcer still gives a
    /// VoiceOver user its spoken "Thinking". The voicing is read from the route at every start: on a
    /// Bluetooth call link the low pad turns into a buzz, so it plays in the speech band there
    /// (`ThinkingSoundVoicing`). Plan OO: a sound the wearer chose plays in its place, repeated in
    /// the same way.
    ///
    /// `resuming` is a request already under way whose sound was interrupted: it doesn't owe the
    /// answer sound a second time.
    func startThinkingSound(resuming: Bool = false) {
        stopThinkingSound()
        if !resuming { answerSound.requestBegan() }
        guard Config.thinkingSoundEnabled else { return }

        let sound: SoundClip
        switch conversationSounds.playback(for: .working) {
        case .silent:
            return
        case .standard:
            // Gentle ambient breath — a soft pad with a slow swell, not a bleep.
            sound = SoundClip(data: ThinkingSoundVoicing.current.wavData(), volume: ThinkingSoundVoicing.playerVolume,
                              seconds: ThinkingSoundVoicing.duration)
        case .clip(let clip):
            sound = clip
        }
        // A heard sound longer than the standard pair finishes first. 0 for the standard one.
        let delay = heardSound.map {
            ConversationSoundTiming.workingDelay(heardSeconds: $0.seconds, sinceHeard: Date().timeIntervalSince($0.at))
        } ?? 0

        do {
            thinkingPlayer = try AVAudioPlayer(data: sound.data)
            thinkingPlayer?.volume = sound.volume

            // Soft ambient breath every 2 seconds; a longer sound every time it has finished.
            if delay > 0, let player = thinkingPlayer {
                player.play(atTime: player.deviceCurrentTime + delay)
            } else {
                thinkingPlayer?.play()
            }
            isPlayingThinkingSound = true
            // The wait is in every period, so the first repeat can't cut a delayed start short.
            let period = ConversationSoundTiming.workingPeriod(seconds: sound.seconds) + delay
            thinkingTimer = Timer.scheduledTimer(withTimeInterval: period, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.thinkingPlayer?.currentTime = 0
                    self?.thinkingPlayer?.play()
                }
            }
        } catch {
            PrivacyLog.tts(.toneFailed, detail: PrivacyToken("thinking"), error: SafeErrorSummary(error))
        }
    }

    /// Stop the thinking sound.
    func stopThinkingSound() {
        thinkingTimer?.invalidate()
        thinkingTimer = nil
        thinkingPlayer?.stop()
        thinkingPlayer = nil
        isPlayingThinkingSound = false
    }
}

// MARK: - AVAudioPlayerDelegate (ElevenLabs)

extension TextToSpeechService: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedAt = Date()
        Task { @MainActor in
            PrivacyLog.tts(.playbackFinished, engine: PrivacyToken("elevenLabs"), success: flag)
            // Plan CU P1: only the clean finish is `spokeDone`. The decode-error path below resumes
            // the same continuation the same way, so the *caller* can't tell them apart — which is
            // exactly why the mark has to be made here and not where the continuation resumes.
            if flag { TurnRecorder.markPlaybackEnd(at: finishedAt) }
            // Plan FE P4: the player's own success flag. `false` means playback stopped before the
            // end of the audio for a reason the player owns — a failure, not a completion. A
            // teardown we caused has already recorded its interruption and wins over this.
            self.record(.playerFinished(success: flag))
            self.endPlaybackActivity(player: player)
            self.audioPlayer = nil
            self.speechContinuation?.resume()
            self.speechContinuation = nil
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            PrivacyLog.tts(.decodeFailed, engine: PrivacyToken("elevenLabs"),
                           error: error.map(SafeErrorSummary.init))
            self.record(.playerDecodeFailed)
            self.endPlaybackActivity(player: player)
            self.audioPlayer = nil
            self.speechContinuation?.resume()
            self.speechContinuation = nil
        }
    }
}

// MARK: - Streamed replies (Plan HZ P1)

extension TextToSpeechService: StreamedSpeechBackend, StreamedReplySpeaking {

    func streamedSpeechChain() -> [TTSEngine] {
        engineChain(urgency: .low, onDeviceOnly: false)
    }

    /// Prepare one sentence. Each sentence of a streamed reply is said exactly as `speak` would say
    /// it — symbols written out as words — and walks the same engines; only the system voice has
    /// nothing to prepare, because it speaks live.
    func synthesizeStreamedSentence(_ text: String, engine: TTSEngine) async throws -> StreamedSpeechAudio {
        let spoken = SpokenSymbolExpander.spokenForm(of: text)
        guard !spoken.isEmpty else { throw TTSError.audioPlaybackFailed }
        switch engine {
        case .elevenLabs, .murf, .inworld, .openAI, .xai, .gemini:
            do {
                return .audio(try await fetchCloudAudio(spoken, engine: engine))
            } catch is CloudProcessingRefusal {
                return .live
            } catch let rejected as CloudVoiceRequestRejected {
                // Same handling as the one-shot chain: the first rejection of each kind reaches the
                // screen, and the one-off spoken notice rides on the sentence the next engine says.
                var line: String?
                if var notice = rejected.notice {
                    notice.nextIsCloud = Self.cloudVoiceFollows(engine, in: streamedSpeechChain())
                    if cloudVoiceRejectionsShown.insert(notice.announcementToken).inserted {
                        onCloudVoiceRejected?(notice)
                    }
                    line = cloudVoiceAnnouncer.lineToSpeak(for: notice, plainReply: true)
                }
                throw StreamedSynthesisFailure(lineToAppend: line)
            }
        case .neutts:
            return .audio(try await neuTTSEngine.synthesize(spoken))
        case .kokoro:
            return .audio(try await kokoroEngine.synthesize(spoken))
        case .system:
            return .live
        }
    }

    /// One sentence's audio from the cloud voice `engine`, with that voice's credential.
    private func fetchCloudAudio(_ text: String, engine: TTSEngine) async throws -> Data {
        switch engine {
        case .elevenLabs: return try await fetchElevenLabsAudio(text: text, apiKey: Config.elevenLabsAPIKey)
        case .murf: return try await fetchMurfAudio(text: text, apiKey: Config.murfAPIKey)
        case .inworld: return try await fetchInworldAudio(text: text, apiKey: Config.inworldAPIKey)
        case .openAI: return try await fetchOpenAIAudio(text: text, apiKey: openAISpeechKey())
        case .xai: return try await fetchXAIAudio(text: text, credential: await xaiSpeechCredential())
        case .gemini: return try await fetchGeminiAudio(text: text, apiKey: geminiSpeechKey())
        case .neutts, .kokoro, .system: throw TTSError.audioPlaybackFailed   // not a cloud voice
        }
    }

    func beginStreamedPlayback() async {
        // A reply still playing out goes first, then it is this one's turn.
        if let draining = drainingStreamedReply {
            await draining.finish()
            if drainingStreamedReply === draining { drainingStreamedReply = nil }
        }
        // An utterance already playing — a model-switch notice — finishes rather than being cut off.
        if let current = currentSpeechTask { await current.value }
        stopThinkingSound()
        activeRateMultiplier = 1.0
        isSpeaking = true
        await beginPause()
    }

    func playStreamedSentence(_ text: String, audio: StreamedSpeechAudio, engine: TTSEngine,
                              source: SpeechSource, mirror: Bool) async -> SpeechDeliveryOutcome {
        lastSpokenText = text
        if mirror { mirrorToGlasses(text, source: source, streamed: true) }
        if let reason = currentSuppression() {
            PrivacyLog.tts(.suppressed, detail: PrivacyToken(reason.rawValue))
            return SpeechDeliveryLedger.outcome(for: .withheld(reason), teardownCause: nil)
        }
        let session = AVAudioSession.sharedInstance()
        if session.category == .playAndRecord,
           MicRoutePolicy.shouldOverrideToSpeaker(outputs: session.currentRoute.outputs.map(\.portType)) {
            try? session.overrideOutputAudioPort(.speaker)
        }

        // Each sentence is its own utterance to the engine callbacks, exactly as a `speak` is.
        speechGeneration += 1
        let gen = speechGeneration
        deliveryLedger.beginUtterance(generation: gen)
        isSpeaking = true
        speakingSource = source
        TurnRecorder.noteSpeechEngine(engine)
        PrivacyLog.tts(.speaking, engine: PrivacyToken(engine.rawValue), characters: text.count,
                       source: source.token, detail: PrivacyToken("streamed"))
        let spoken = SpokenSymbolExpander.spokenForm(of: text)
        let task = Task { @MainActor [weak self] in
            guard let self, gen == self.speechGeneration else { return }
            await self.playAnswerSoundIfOwed(before: source)
            guard !Task.isCancelled, gen == self.speechGeneration else { return }
            switch audio {
            case .audio(let data):
                do {
                    try await self.playAudioData(data)
                } catch {
                    // Audio the player cannot open: the system voice is the terminal fallback, as
                    // it is for the one-shot chain.
                    guard !Task.isCancelled, gen == self.speechGeneration else { return }
                    PrivacyLog.tts(.engineFallback, engine: PrivacyToken(engine.rawValue),
                                   error: SafeErrorSummary(error))
                    TurnRecorder.noteSpeechEngine(.system)
                    await self.speakWithiOS(text: spoken)
                }
            case .live:
                TurnRecorder.noteSpeechEngine(.system)
                await self.speakWithiOS(text: spoken)
            }
        }
        currentSpeechTask = task
        await task.value
        let fallback: SpeechDeliveryOutcome = gen == speechGeneration
            ? .failed(reason: "no engine spoke it")
            : SpeechDeliveryLedger.outcome(for: .superseded, teardownCause: deliveryLedger.teardownCause)
        return finishOutcome(for: gen, fallback: fallback)
    }

    func streamedReplyDidEnd(_ queue: StreamedReplyQueue, record: StreamedReplyRecord,
                             playbackBegan: Bool) async {
        if record.sentenceCount > 0 { lastStreamedReply = record }
        guard activeStreamedReply === queue else { return }
        activeStreamedReply = nil
        if openClawReply === queue { openClawReply = nil }
        guard playbackBegan else { return }
        isSpeaking = false
        await endPause()
        PrivacyLog.tts(.finished, detail: PrivacyToken("streamed"))
        // Plan KP §8 rule 5: a streamed answer heard to its end is followed once by the hint, as a
        // whole one is.
        if record.interruption == nil, record.heardCount > 0 {
            await speakDisplayBusyHintIfOwed(afterLineFrom: queue.source)
        }
    }

    /// `DirectReplySpeechStream`'s reply, streamed or spoken whole: everything it speaks is the
    /// reply (Plan KL P4).
    func beginStreamedReply(isCurrent: @escaping @MainActor () -> Bool) -> StreamedReplyQueue {
        beginStreamedReply(source: .reply, isCurrent: isCurrent)
    }

    func speakWholeReply(_ text: String) async {
        await speak(text, source: .reply)
    }
}

// MARK: - Errors

enum TTSError: LocalizedError {
    case invalidURL
    case apiError(statusCode: Int)
    case audioPlaybackFailed
    /// The voice does not speak the text's language; nothing was sent.
    case languageNotSpoken

    var errorDescription: String? {
        switch self {
        case .invalidURL: return String(localized: "Invalid cloud voice URL")
        case .apiError(let code): return String(localized: "Cloud voice API error: \(code)", comment: "The value is an HTTP status number.")
        case .audioPlaybackFailed: return String(localized: "Audio playback failed")
        case .languageNotSpoken: return String(localized: "The voice does not speak this language")
        }
    }
}
