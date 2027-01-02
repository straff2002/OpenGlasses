import Foundation
import Speech
import AVFoundation

/// Continuous live translation: listens to spoken foreign language and translates in real-time.
/// Uses on-device speech recognition + translation, with TTS output in the target language.
///
/// Translation goes through `translateText` — in the app, Apple's on-device Translation framework
/// (`AppleTranslationEngine`, Plan BY P3), so nothing leaves the phone. Until Plan HP P2 this
/// returned "[es→en] original text" and the app spoke the *untranslated* words to the person in
/// front of the wearer as if they were a translation. Now a sentence is spoken only once it has
/// actually been translated: with no translator, or when translation fails, nothing is said.
@MainActor
final class LiveTranslationService: ObservableObject {
    @Published var isActive = false
    @Published var sourceLanguage: String = "auto"  // Auto-detect or explicit (e.g. "es", "ja")
    @Published var targetLanguage: String = "en"    // Translate into this language
    @Published var lastDetectedLanguage: String = ""
    @Published var lastTranslation: String = ""
    @Published var translationCount: Int = 0

    private var speechRecognizer: SFSpeechRecognizer?
    private var audioEngine: AVAudioEngine? {
        didSet { if oldValue !== audioEngine { AudioEngineRetirement.retire(oldValue) } }
    }
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    /// Coexisting hold with the audio-session coordinator. Translation runs *under* the current
    /// owner (the wake-word listener that triggered it) using `.measurement`/`.mixWithOthers`, so it
    /// registers as a non-exclusive rider rather than acquiring the session — it must not preempt
    /// or deactivate it.
    private var coexistToken: UUID?
    private var routeChangeObserver: NSObjectProtocol?

    /// Callback when a translation is ready to be spoken
    var onTranslation: ((String) -> Void)?

    /// Translates one recognised sentence: text, source language (nil when it could not be
    /// detected), target language. Throws when it cannot, and then nothing is spoken. Injected by
    /// `AppState` (the on-device Apple engine) and by tests; nil means no translator, and nothing
    /// is ever spoken.
    var translateText: (@MainActor (String, String?, String) async throws -> String)?

    /// Called once a session has started listening, with its target language — where the app says
    /// that an AI translation is starting (Plan HP P2 item 10).
    var onSessionStarted: ((String) -> Void)?

    /// Debounce: don't translate the same partial result repeatedly
    private var lastTranslatedText: String = ""
    private var silenceTimer: Task<Void, Never>?

    /// Why the last start didn't listen, when Local LLM Only stopped it.
    private(set) var startRefusal: SystemRequestRefusal?
    /// Whether the open recogniser may be heard on Apple's servers.
    private var recognizerMayUseServer = false

    private func recognition() -> MedicalSystemRequestGuard.Recognition {
        MedicalSystemRequestGuard.recognition(
            localeSupportsOnDevice: speechRecognizer?.supportsOnDeviceRecognition ?? false)
    }

    // MARK: - Start/Stop

    func start(from source: String = "auto", to target: String = "en") async {
        guard !isActive else { return }
        startRefusal = nil
        sourceLanguage = source
        targetLanguage = target

        // Pick speech recognizer for source language
        let locale: Locale
        if source == "auto" {
            locale = Locale(identifier: "en-US")  // Default, will detect language from content
        } else {
            locale = Locale(identifier: source)
        }

        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            PrivacyLog.speech(.liveTranslation, .recognizerUnavailable,
                              language: PrivacyToken(locale.identifier))
            return
        }

        speechRecognizer = recognizer
        guard recognition() != .refused else {
            startRefusal = SystemRequestRefusal(request: .speechRecognition)
            NoticeCenter.shared.post(SystemRequestRefusal.speechMessage, severity: .warning, source: .app)
            return
        }
        isActive = true
        translationCount = 0
        lastTranslatedText = ""

        await startListening()
        coexistToken = AudioSessionCoordinator.shared.beginCoexisting(.liveTranslation)

        // Rebuild the engine + tap when the hardware route changes (CJ item 5): the glasses
        // dropping off Bluetooth mid-translation left the tap pinned to a dead route — the one
        // engine in the app with no route-change handling. Same recovery every other engine uses.
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = reasonValue.flatMap(AVAudioSession.RouteChangeReason.init) ?? .unknown
            guard reason == .oldDeviceUnavailable || reason == .newDeviceAvailable else { return }
            Task { @MainActor in
                guard let self, self.isActive else { return }
                PrivacyLog.audio(.translation, .routeChanged)
                self.restartListening()
            }
        }
        PrivacyLog.speech(.liveTranslation, .started, language: PrivacyToken(source),
                          detail: PrivacyToken(target))
        if isActive { onSessionStarted?(target) }
    }

    func stop() {
        isActive = false
        if let observer = routeChangeObserver {
            NotificationCenter.default.removeObserver(observer)
            routeChangeObserver = nil
        }
        silenceTimer?.cancel()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        if let token = coexistToken {
            coexistToken = nil
            AudioSessionCoordinator.shared.endCoexisting(token)
        }
        PrivacyLog.speech(.liveTranslation, .stopped, count: translationCount)
    }

    // MARK: - Speech Recognition

    private func startListening() async {
        // Asked at every restart too: the mode can change while a translation runs.
        let recognition = recognition()
        guard recognition != .refused else {
            stop()
            NoticeCenter.shared.post(SystemRequestRefusal.speechMessage, severity: .warning, source: .app)
            return
        }
        // Configure audio session based on mic source preference
        do {
            let usePhoneMic = Config.usePhoneMicForTranslation
            let options: AVAudioSession.CategoryOptions = usePhoneMic
                ? [.mixWithOthers, .defaultToSpeaker]
                : [.mixWithOthers, .allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]
            // .default, not .measurement (Plan BE): as a coexisting rider we must not leave the
            // shared session in a state the owner didn't choose. .measurement disables output
            // processing and makes iPhone-speaker TTS extremely quiet, and it was never restored on
            // stop. .default matches the wake-word baseline so audio coexists cleanly.
            // BJ PR2 follow-up: the blocking setCategory→setActive runs off-main via the coordinator.
            try await AudioSessionCoordinator.shared.reconfigure(
                category: .playAndRecord, mode: .default, options: options)
            PrivacyLog.audio(.translation, .modeSelected,
                             detail: PrivacyToken(usePhoneMic ? "iPhone" : "glasses"))
        } catch {
            PrivacyLog.audio(.translation, .sessionConfigureFailed,
                             error: SafeErrorSummary(error))
        }

        let engine = AVAudioEngine()
        defer { if audioEngine !== engine { AudioEngineRetirement.retire(engine) } }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognition == .onDevice
        recognizerMayUseServer = recognition == .serverAllowed

        let inputNode = engine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        // Validate the live hardware format before installing the tap (CJ item 5): a mid-route
        // Bluetooth transition can briefly report a zero format, or one still at the previous
        // route's rate, and installing then crashes. Same guard as WakeWordService; retry via the
        // normal restart path.
        if let refusal = AudioFormatFactory.inputTapRefusal(tap: recordingFormat,
                                                            hardware: inputNode.inputFormat(forBus: 0)) {
            PrivacyLog.audio(.translation, .formatInvalid,
                             detail: refusal == .staleRate ? PrivacyToken(refusal.token) : nil)
            if isActive { restartListening() }
            return
        }

        // The route can still move between the check above and the tap: a refused tap is the same
        // failed attempt as a refusal above.
        do {
            try inputNode.installTapCatchingRefusal(onBus: 0, bufferSize: 1024, format: recordingFormat,
                                                    subsystem: .translation, context: "microphone input") { buffer, _ in
                request.append(buffer)
            }
        } catch {
            if isActive { restartListening() }
            return
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            PrivacyLog.audio(.translation, .engineStartFailed, error: SafeErrorSummary(error))
            isActive = false
            return
        }

        audioEngine = engine
        recognitionRequest = request

        recognitionTask = speechRecognizer?.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.isActive else { return }

                if let result {
                    let text = RecognizedBrandName.corrected(result.bestTranscription.formattedString)
                    self.handlePartialTranscription(text, isFinal: result.isFinal)
                }

                if error != nil || (result?.isFinal ?? false) {
                    // Restart recognition for continuous translation
                    if self.isActive {
                        self.restartListening()
                    }
                }
            }
        }
    }

    private func restartListening() {
        recognitionTask?.cancel()
        recognitionRequest?.endAudio()
        audioEngine?.inputNode.removeTap(onBus: 0)

        // Brief pause then restart
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if isActive {
                await startListening()
            }
        }
    }

    // MARK: - Translation

    private func handlePartialTranscription(_ text: String, isFinal: Bool) {
        guard !text.isEmpty else { return }

        // Debounce: wait for silence or final result before translating
        silenceTimer?.cancel()

        if isFinal {
            Task { await self.translateAndSpeak(text) }
        } else {
            // Wait 1.5 seconds of no new text before translating partial results
            silenceTimer = Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !Task.isCancelled {
                    await self.translateAndSpeak(text)
                }
            }
        }
    }

    /// Translate one recognised sentence and hand the translation to `onTranslation`. Internal so a
    /// test can drive it through an injected `translateText` without a microphone or a recogniser.
    func translateAndSpeak(_ text: String) async {
        // Don't re-translate the same text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != lastTranslatedText else { return }

        // Only translate if enough new content (at least 3 words)
        let words = trimmed.split(separator: " ")
        guard words.count >= 3 else { return }

        lastTranslatedText = trimmed

        // Detect language
        let detectedLang = detectLanguage(trimmed)
        lastDetectedLanguage = detectedLang

        // Don't translate if already in target language
        if detectedLang == targetLanguage {
            return
        }

        // Translate. Nothing is spoken unless this produced a real translation — speaking the
        // original words as though they were translated is worse than a gap.
        guard let translateText else {
            PrivacyLog.speech(.liveTranslation, .translationUnavailable, detail: PrivacyToken("noTranslator"))
            return
        }
        let target = targetLanguage
        let translation: String
        do {
            let source = detectedLang == "unknown" ? nil : detectedLang
            translation = try await translateText(trimmed, source, target)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            PrivacyLog.speech(.liveTranslation, .translationUnavailable,
                              detail: PrivacyToken("onDevice"), error: SafeErrorSummary(error))
            return
        }
        // Stopped, or switched to another language, while the translation was in flight.
        guard isActive, target == targetLanguage, !translation.isEmpty else { return }
        lastTranslation = translation
        translationCount += 1

        // Both halves were user content: the utterance and its translation. Language tags are
        // a property of the session, so those stay; the sentences do not.
        PrivacyLog.speech(.liveTranslation, .translated, language: PrivacyToken(detectedLang),
                          characters: trimmed.count, count: translation.count,
                          detail: PrivacyToken(target))
        onTranslation?(translation)
    }

    private func detectLanguage(_ text: String) -> String {
        MaoriText.dominantLanguageCode(of: text) ?? "unknown"  // e.g. "en", "es", "ja", "fr"
    }
}

extension LiveTranslationService: MedicalSpeechListener {
    /// The restart asks the guard again: it goes on on the phone, or ends.
    func medicalLocalOnlyChanged(enforcing: Bool) {
        guard enforcing, isActive, recognizerMayUseServer else { return }
        restartListening()
    }
}
