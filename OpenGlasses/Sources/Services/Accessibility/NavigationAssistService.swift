import Foundation
import QuartzCore
import UIKit

/// Low-Vision Navigation Assist (Plan J): an Assistive-Mode variant tuned for mobility. Periodically
/// captures the glasses view, asks the LLM for movement-relevant hazards/landmarks in clock-position
/// phrasing, and speaks them — escalating urgency for immediate hazards (A2). Reuses `AssistiveAdvice`
/// + `LLMService.analyzeFrame`. Deps are configured by AppState; a tool starts/stops it.
///
/// This is an assistive aid, NOT a primary mobility device — surfaced in the activation disclaimer.
@MainActor
final class NavigationAssistService: ObservableObject {
    static let shared = NavigationAssistService()

    @Published private(set) var isActive = false
    @Published private(set) var lastAdvice: AssistiveAdvice?

    /// Faster than A3 scene mode — mobility hazards are time-sensitive.
    var interval: TimeInterval = 2.5

    /// The still source, typed as the privacy chokepoint (W04.1).
    weak var camera: (any FilteredStillProviding)?

    /// Ask the model about one frame. Nil, or a nil answer, means it did not answer.
    var askModel: ((Data) async -> String?)?
    /// Say a line and report how playback ended. `onDevice` keeps it off the cloud voice.
    var say: ((_ text: String, _ urgency: TextToSpeechService.SpeechUrgency, _ onDevice: Bool) async -> SpeechDeliveryOutcome)?
    var isSpeaking: () -> Bool = { false }

    /// Take a claim on the camera stream, starting it if nothing else has. Returns whether frames
    /// can be expected. Unwired (nil) means somebody else is responsible for the camera.
    var claimCamera: (() async -> Bool)?
    /// Give the claim back. Stops the stream only if this claim started it and nothing else wants it.
    var releaseCamera: (() async -> Void)?

    /// Set by AppState — mirrors guidance to the in-lens HUD (no-op without a display).
    weak var glassesDisplay: GlassesDisplayService?

    private var timer: Timer?
    private var analyzing = false
    private var announcing = false

    /// Tells the wearer when the loop can no longer warn them.
    private(set) var watch = HazardAlertWatch()
    private var repeats = HazardRepeatRule()

    private var holdsCameraClaim = false
    private(set) var isStartingCamera = false

    /// Injected monotonic clock, seconds. Frame age is measured on it, so tests drive time directly.
    var clock: () -> TimeInterval = { CACurrentMediaTime() }

    /// Callouts dropped this session because their frame had gone stale (`NavigationAdviceFreshness`).
    private(set) var staleAdviceDrops = 0

    /// Plan NA: the reply check's correction has been said in this loop session (once per session,
    /// decision 3). Reset on start.
    private(set) var replyCheckCorrected = false

    /// Internal rather than private so tests can use a fresh instance; the app uses `shared`.
    init() {}

    func configure(camera: any FilteredStillProviding, llm: LLMService, tts: TextToSpeechService) {
        self.camera = camera
        askModel = { [weak llm] data in
            await llm?.analyzeFrame(systemPrompt: Self.systemPrompt,
                                    userText: "What hazards or landmarks should I know about right now?",
                                    imageData: data, maxTokens: 80)
        }
        say = { [weak tts] text, urgency, onDevice in
            guard let tts else { return .failed(reason: "no voice") }
            return await tts.speakReporting(text, source: .navigation, urgency: urgency,
                                            mirrorToHUD: false, onDeviceOnly: onDevice)
        }
        isSpeaking = { [weak tts] in tts?.isSpeaking ?? false }
    }

    var isConfigured: Bool { camera != nil && askModel != nil && say != nil }

    /// The mobility prompt, plus the shared blind-assistance contract's environment fragments.
    ///
    /// The urgency ladder used to grade its own floor as *"low = clear path"*, which handed the
    /// model a phrase this service must never produce: the loop sees one filtered still every few
    /// seconds, and grading a frame as a clear path asserts something about the ground, the traffic
    /// and the next few seconds that no single frame can support. Low now means only what it can
    /// mean — nothing hazardous was observed *in this view* — and the ladder says outright that
    /// this is not the same claim. The JSON shape is untouched; `AssistiveAdvice.parse` and the
    /// "view unclear" sentinel `tick()` filters on both depend on it (Plan FF P0).
    static let systemPrompt = BlindAssistanceContract.applying(
        BlindAssistanceContract.environmentFragments, to: """
    You are a mobility aid for a low-vision user who is walking. Report ONLY movement-relevant \
    hazards and landmarks: steps, drop-offs, curbs, doors, obstacles, oncoming people or vehicles. \
    Use clock positions and rough distance (e.g. "step down, two o'clock, about one meter"). One \
    sentence, at most 15 words. Respond ONLY in valid JSON: \
    {"advice": string, "urgency": "low"|"medium"|"high", "followup": string optional}. \
    urgency: low = no hazard observed in view, medium = obstacle to navigate, high = immediate \
    hazard (drop-off, vehicle, collision). Seeing no hazard in one frame does not establish that \
    the way ahead is clear, empty or safe — never say or imply that it is. If the view is \
    unclear, set advice to "view unclear" with urgency low. No markdown.
    """)

    // MARK: - Lifecycle

    @discardableResult
    func start() -> Bool {
        guard isConfigured else { return false }
        guard !isActive else { return true }
        isActive = true
        lastAdvice = nil
        staleAdviceDrops = 0
        replyCheckCorrected = false
        watch = HazardAlertWatch()
        repeats = HazardRepeatRule()
        takeCamera()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        PrivacyLog.vision(.navigationAssist, .started)
        return true
    }

    func stop() {
        guard isActive else { return }
        isActive = false
        timer?.invalidate()
        timer = nil
        glassesDisplay?.clear()
        giveBackCamera()
        PrivacyLog.vision(.navigationAssist, .stopped)
    }

    /// The loop reads frames the camera is already delivering, so it has to make sure something is
    /// delivering them: on its own it would otherwise watch nothing and say nothing.
    private func takeCamera() {
        guard let claimCamera else { return }
        holdsCameraClaim = true
        // A claim already in flight, from a start the wearer stopped and restarted, lands for us.
        guard !isStartingCamera else { return }
        isStartingCamera = true
        Task { [weak self] in
            let started = await claimCamera()
            guard let self else { return }
            self.isStartingCamera = false
            if !started {
                self.holdsCameraClaim = false
                self.watch.noteMiss(.cameraFailed)
                PrivacyLog.vision(.navigationAssist, .cameraClaimFailed)
            } else if !self.holdsCameraClaim {
                // Stopped while the camera was still starting: the release waited for this.
                await self.releaseCamera?()
            }
        }
    }

    private func giveBackCamera() {
        guard holdsCameraClaim else { return }
        holdsCameraClaim = false
        guard !isStartingCamera, let releaseCamera else { return }
        Task { await releaseCamera() }
    }

    // MARK: - Loop

    /// One pass of the loop. Internal so tests drive it without a timer.
    func tick() async {
        guard isActive, let camera, let askModel else { return }
        let speaking = isSpeaking()
        // Counted on every tick, including while an answer is pending: a model that hangs is the
        // silence this exists to break.
        watch.advance(to: clock(), counting: !speaking && !isStartingCamera)
        if speaking || announcing || isStartingCamera { return }
        if let notice = watch.due {
            await announce(notice)
            return
        }
        guard !analyzing else { return }

        analyzing = true
        defer { analyzing = false }

        // Stamped before the still is fetched, so the age includes filtering as well as the model.
        let capturedAt = clock()
        guard let data = await usableFrameData(camera) else {
            watch.noteMiss(.noView)
            return
        }
        guard let advice = await freshAdvice(capturedAt: capturedAt, analyze: { await askModel(data) }) else {
            watch.noteMiss(.noAnswer)
            return
        }
        guard isActive else { return }

        // "View unclear" is not worth saying once, but a run of them is a loop that cannot see.
        if advice.advice.lowercased().contains("view unclear") && advice.urgency == .low {
            watch.noteMiss(.noView)
            return
        }
        watch.noteAnswer()
        await deliver(advice)
    }

    /// Say a callout unless it repeats the last one, and remember it only once it has been said.
    func deliver(_ advice: AssistiveAdvice) async {
        guard let say, !repeats.isRepeat(advice, now: clock()) else { return }
        lastAdvice = advice
        // Plan NA: checked before the HUD and the voice. A low-urgency callout that says the way
        // is clear is dropped — this loop's silence already means nothing was observed.
        guard let spoken = screenedForSpeech(advice) else {
            repeats.forget()
            return
        }
        // Mirror to the HUD with an urgency-appropriate icon; suppress the plain TTS
        // mirror so this richer rendering is what stays on screen.
        let hudIcon: GlassesDisplayService.HUDIcon = advice.urgency == .high ? .hazard : .navigation
        glassesDisplay?.showNavigation(spoken, icon: hudIcon)
        let outcome = await say(spoken, advice.urgency.speechUrgency, false)
        if outcome.isCompleted { repeats.noteSaid(advice, now: clock()) }
    }

    /// Tell the wearer alerts have stopped or are back. Said with the phone's own voice: a dropped
    /// connection is the likeliest cause, and a cloud voice would fail with it.
    private func announce(_ notice: HazardAlertWatch.Notice) async {
        guard let say else { return }
        announcing = true
        defer { announcing = false }
        let line = notice.line
        glassesDisplay?.showNavigation(line, icon: notice == .resumed ? .navigation : .hazard)
        let outcome = await say(line, notice == .resumed ? .medium : .high, true)
        guard isActive else { return }
        watch.noteSaid(notice, completed: outcome.isCompleted)
        switch notice {
        case .resumed:
            PrivacyLog.vision(.navigationAssist, .resumed)
        case .stopped(let reason):
            PrivacyLog.vision(.navigationAssist, .halted, reason: PrivacyToken(reason.rawValue))
            // The line says alerts are off, so they are, once it has been heard to the end.
            if reason == .cameraFailed, outcome.isCompleted { stop() }
        }
    }

    /// Plan NA §4: what of this callout is shown and said once the reply check has read it — nil
    /// when nothing is. Recorded in the tally. Internal so tests drive it without a camera, a
    /// model or a voice.
    func screenedForSpeech(_ advice: AssistiveAdvice) -> String? {
        let whole = BlindReplyScreen.screenAmbient(
            advice.advice, surface: .navigation, urgency: advice.urgency,
            enabled: Config.blindReplyCheckEnabled, alreadyCorrected: &replyCheckCorrected,
            appLanguageIsEnglish: BlindReplyScreen.appLanguageIsEnglish)
        BlindReplyCheckRecorder.record(whole.screened, surface: .navigation)
        return whole.text.isEmpty ? nil : whole.text
    }

    /// Ask the model about a frame captured at `capturedAt` and return its advice only if that frame
    /// is still fresh now that the reply is back. Nothing awaits between this check and the HUD and
    /// speech in `tick()`, so the age checked here is the age at speak time.
    ///
    /// A stale reply is dropped whatever its urgency, counted, and logged as its age and the
    /// session's drop count — never its words. Internal so tests can drive it with a slow model fake.
    func freshAdvice(capturedAt: TimeInterval,
                     analyze: () async -> String?) async -> AssistiveAdvice? {
        guard let raw = await analyze(), let advice = AssistiveAdvice.parse(raw) else { return nil }
        let now = clock()
        guard NavigationAdviceFreshness.isFresh(capturedAt: capturedAt, now: now) else {
            staleAdviceDrops += 1
            let age = NavigationAdviceFreshness.age(capturedAt: capturedAt, now: now)
            PrivacyLog.vision(.navigationAssist, .adviceExpired, count: staleAdviceDrops,
                              milliseconds: age.isFinite ? Int((min(max(age, -86_400), 86_400) * 1000).rounded()) : nil)
            return nil
        }
        return advice
    }

    /// The frame this loop will send, or nil if there isn't one worth sending.
    ///
    /// Filtered first, then judged: the quality check reads the same pixels that will be sent, so
    /// there is no window in which an unfiltered frame exists outside the chokepoint. Internal
    /// rather than private so the privacy routing can be driven without a model or a voice.
    func usableFrameData(_ camera: any FilteredStillProviding) async -> Data? {
        guard let still = await camera.filteredStill(for: .assistiveGuidance).still,
              let cg = still.image.cgImage else { return nil }
        // Skip dark/flat frames to save tokens and avoid confident wrong calls.
        guard Self.isFrameUsable(cg) else { return nil }
        return still.jpegData(compressionQuality: 0.7)
    }

    // MARK: - Frame quality (pure, testable)

    /// A frame is usable if it isn't too dark and isn't near-uniform (flat/blurred). Samples an
    /// 8×8 grayscale downscale and checks mean luminance + variance.
    static func isFrameUsable(_ cgImage: CGImage, minMean: Double = 0.06, minVariance: Double = 0.0008) -> Bool {
        let size = 8
        var pixels = [UInt8](repeating: 0, count: size * size)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: size, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return true }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        let values = pixels.map { Double($0) / 255.0 }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return mean >= minMean && variance >= minVariance
    }

    /// Token-overlap similarity to suppress repeating the same callout.
    nonisolated static func isSimilar(_ a: String, _ b: String, threshold: Double = 0.6) -> Bool {
        let setA = Set(a.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }))
        let setB = Set(b.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }))
        guard !setA.isEmpty, !setB.isEmpty else { return a == b }
        return Double(setA.intersection(setB).count) / Double(setA.union(setB).count) >= threshold
    }
}
