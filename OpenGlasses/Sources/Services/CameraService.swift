import AVFoundation
import Combine
import Foundation
import Photos
import UIKit

/// Backend-neutral camera coordinator.
///
/// Plan CQ P1 split this in two. Everything that talks to a *device* — sessions, streams,
/// permissions, stall recovery — moved behind `GlassesCameraBackend` (`MetaCameraBackend` is the
/// DAT implementation, extracted unchanged). What stayed here is everything that is true no
/// matter which glasses are connected: the published state features observe, the iPhone-camera
/// fallback, the photo-library write, and the cached frame.
///
/// The public surface is deliberately identical to what it was before the split — roughly fifty
/// files consume this type, and none of them should have to know a backend exists.
@MainActor
class CameraService: ObservableObject, FilteredStillProviding {
    @Published var lastPhoto: UIImage?
    @Published var isCaptureInProgress: Bool = false
    @Published var isStreaming: Bool = false

    /// Something the wearer can fix right now — currently a stream paused by a doff. Cleared when
    /// streaming resumes, so a stale notice cannot outlive the condition it describes.
    @Published var streamingNotice: String?

    /// A failed start is not a camera still connecting. Live prompts and UI read this reason.
    @Published private(set) var streamingFailureNotice: String?

    /// True while `startStreaming()` is in flight. The glasses camera cold-starts in seconds — a
    /// session, then a stream, then the first frame — and device-traced 2026-08-23 that was up to
    /// 20 s of a button that said "Camera" and looked broken, so the wearer pressed it repeatedly.
    /// Work that takes that long has to say it is working.
    @Published var isStartingStream: Bool = false
    @Published var streamingStatus: CameraStreamingStatus = .stopped

    // MARK: - Readiness (Plan FD P0)

    /// The single answer to "is the camera ready?", for consumers that used to each have their own.
    ///
    /// `isStreaming`, a non-nil cached still, `isStartingStream` and user intent are four different
    /// facts, and reading any one of them as "ready" is what let a control bar say **Streaming**
    /// over a frozen preview and let a vision turn answer from a picture taken in the previous
    /// room. `CameraReadiness` keeps them apart: a phase to show, an age for evidence, a session
    /// identity, and the intent flag that Start/Connect decisions read instead of frames.
    /// Its `frameAge` is as at the moment the snapshot was taken, which is what a view wants: a
    /// view re-renders when the snapshot changes, and the phase is what it shows.
    @Published private(set) var readiness: CameraReadiness = .cleared(session: 0)

    /// The same snapshot with the freshness clock read **now**.
    ///
    /// The two exist separately for one reason: `@Published` fires on an event, and time passing is
    /// not an event. A gate that asked the published snapshot whether its picture was fresh would
    /// really be asking how old that picture was *when the last event happened* — which, for a
    /// stream that simply stopped delivering, is always "brand new". Actions that need to see
    /// something read this; displays read the published one.
    var readinessNow: CameraReadiness { makeReadiness() }

    /// A monotonic clock, injectable so a test can age a frame without waiting.
    ///
    /// `systemUptime` rather than `Date()` deliberately: this measures how long ago something
    /// happened, and a wall clock that a time-zone change or an NTP correction can move backwards
    /// would make a frame look newer than it is.
    var monotonicClock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// When the newest *fresh* picture of this session was published, on `monotonicClock`. A held
    /// picture — the decoder handing the previous one over again — does not move it.
    private var lastFreshPictureAt: TimeInterval?

    /// The backend's last reported reason for not delivering pictures. Never inferred here.
    private var waitReason: CameraWaitReason?

    /// Whether continuous streaming is still wanted, as this coordinator was asked. Not a second
    /// owner of the session: the backend keeps its own intent for its recovery ladder, and this is
    /// simply the record of what the app asked *this* object for, which is what a UI gate needs.
    private var userWantsStream = false

    /// Which camera session the service is on. Bumped by every stop, so a snapshot from before a
    /// replacement is recognisably about a camera that no longer exists.
    var streamSessionIdentity: Int { startGeneration.sessionIdentity }

    /// Whether `snapshot` still describes the camera that is running now.
    func isCurrent(_ snapshot: CameraReadiness) -> Bool {
        snapshot.describes(session: streamSessionIdentity)
    }

    private func makeReadiness() -> CameraReadiness {
        CameraReadiness.derive(
            waitReason: waitReason,
            streamIsUp: isStreaming,
            startIsPending: isStartingStream,
            userWantsStream: userWantsStream,
            frameAge: lastFreshPictureAt.map { monotonicClock() - $0 },
            session: streamSessionIdentity)
    }

    private func refreshReadiness() { readiness = makeReadiness() }

    /// Forget everything known about this session's pictures. Called where the camera the pictures
    /// came from has gone away — a cleared cache, a stop, a teardown — so that "no picture yet"
    /// and "a picture from the session before last" can never be the same answer.
    private func clearFrameEvidence() {
        lastFreshPictureAt = nil
        latestFrame = nil
    }

    /// Kept as a nested name for the call sites that grew up with it.
    typealias StreamingStatus = CameraStreamingStatus

    /// BR P2: actionable compatibility copy ("update the Meta AI app…") when the device layer
    /// reports an update requirement. Nil when compatible. Observed by AppState for a
    /// one-time announcement.
    @Published private(set) var compatibilityNotice: String?

    /// `FilteredStillProviding`: the standing refusal, for a still reader to pass on.
    func cameraRefusalNotice() async -> String? { compatibilityNotice }

    // MARK: - A build the glasses refuse (Plan HX P1)

    /// Whether the glasses have refused this build of the app. Set when the backend's device
    /// session reports it (`.sdkRefused`) and never cleared: see `SDKRefusalLatch`.
    private(set) var sdkRefusal = SDKRefusalLatch()

    /// Fail a glasses camera start at once when the glasses have refused this build, before the
    /// backend is asked for a session that can only be refused again.
    private func refuseIfSDKRefused() throws {
        guard !backend.judgesItsOwnLink, let refusal = sdkRefusal.startRefusal else { return }
        PrivacyLog.camera(.glasses, .startRefusedByLatch)
        throw CameraError.incompatible(refusal)
    }

    /// The stop the refusal asked for, kept so a test can wait for it.
    private(set) var sdkRefusalStandDown: Task<Void, Never>?

    /// The glasses have just refused this build: end whatever the camera still has going by
    /// itself, through the door a wearer's Stop uses.
    ///
    /// The latch above stops the coordinator *asking*. It does nothing for work the backend
    /// already has under way: a reconnect ladder or a stall recovery climbing for a stream that
    /// was running, each rung of which builds a session for the glasses to refuse again, for up
    /// to a minute and a half. A stop ends the intent those ladders read, and a start still in
    /// flight releases instead of publishing. Sent whether or not this coordinator believes
    /// anything is running: a reconnect is exactly when it believes nothing is.
    ///
    /// A task, because the event arrives synchronously from inside the backend's own work.
    private func standDownAfterSDKRefusal() {
        sdkRefusalStandDown = Task { @MainActor [weak self] in
            await self?.stopStreaming()
            self?.sdkRefusalStandDown = nil
        }
    }

    /// The device-facing half. Injectable so tests can drive the coordinator without hardware
    /// (and without touching `Wearables`, which traps in a unit-test process).
    /// Replaced only by `replaceBackendIfIdle(with:)` (Plan OC).
    private var backend: GlassesCameraBackend
    private var backendEvents: AnyCancellable?
    /// Plan NC §3: the glasses still owe a photo (`PhotoCaptureLedger`).
    var isPhotoOwed: Bool { backend.isPhotoOwed }

    /// Callback for continuous video frames (used by Gemini Live mode)
    var onVideoFrame: ((UIImage) -> Void)?

    /// Debug event callback for connection status logging
    var onDebugEvent: ((String) -> Void)?

    /// Combine publisher for video frames (used by recording/broadcast services).
    let framePublisher = PassthroughSubject<UIImage, Never>()

    /// The most recent video frame captured from the glasses camera.
    ///
    /// **Raw pixels.** Only the consumers `OutboundFrameConsumer` lists under an unfiltered scope
    /// may read this — the on-device Vision taps and the phone's own preview. Every
    /// reader that sends a still to a model, writes one to disk or Photos, or hands one to another
    /// process goes through `filteredStill(for:source:)` instead, and
    /// `OutboundFrameConsumerTests` fails the build for a reader that does neither.
    private(set) var latestFrame: UIImage?

    /// Whether a still exists at all, without handing anyone the pixels. What a liveness or
    /// readiness check actually wants — reading `latestFrame != nil` for it puts a raw-pixel read
    /// in a file that has no business holding one.
    var hasLatestStill: Bool { latestFrame != nil }

    /// The dimensions of the latest still, without the pixels. Video bitrate and output size are
    /// derived from this; the frame itself is not needed and must not be taken.
    var latestStillSize: CGSize? { latestFrame?.size }

    /// The still-image blur chokepoint. Wired by `AppState`, which owns the filter.
    ///
    /// Weak, and deliberately optional: absent, every filtered scope returns
    /// `.unavailable(.filterNotWired)` rather than raw pixels, so forgetting the wiring costs the
    /// feature rather than the bystander.
    weak var privacyFilter: (any StillImageFiltering)?

    /// Optional callback to report SDK registration progress (state 0–3) back to UI.
    var onRegistrationProgress: ((Int) -> Void)?

    /// What a camera start learned about the Meta camera permission on its way (Plan HX P3).
    /// Wired by `AppState` to `GlassesConnectionService`, which keeps the published status.
    var onGlassesCameraPermission: ((GlassesCameraPermission) -> Void)?

    /// Whether camera permission has been granted (cached to avoid re-checking).
    var permissionGranted: Bool {
        get { backend.permissionGranted }
        set { backend.permissionGranted = newValue }
    }

    /// iPhone back-camera fallback, used when the glasses camera is unavailable. Injectable for
    /// the same reason `backend` is: this is the branch taken whenever the glasses camera can't
    /// serve a capture, so a test of *that* decision otherwise reaches real AVFoundation and, on
    /// a simulator with an unresolved camera privacy decision, hangs waiting for a prompt.
    private let phoneSource: PhoneCameraCapturing

    /// `nil` means the default Meta/DAT backend and the real iPhone camera. The backend is built
    /// here rather than as a default argument because a default argument expression is evaluated
    /// nonisolated, and the backend is main-actor bound; the phone source takes the same shape so
    /// both halves of the capture decision are substituted the same way.
    init(backend: GlassesCameraBackend? = nil, phoneCamera: PhoneCameraCapturing? = nil) {
        let backend = backend ?? GlassesBackendFactory.camera()
        self.backend = backend
        self.phoneSource = phoneCamera ?? PhoneCameraSource()
        backendEvents = self.backend.events.sink { [weak self] event in
            self?.handle(event)
        }
    }

    // MARK: - Capabilities (Plan CQ P1)

    /// Whether nothing of the camera is running, starting, claimed or scheduled.
    var isIdle: Bool {
        !isStreaming && !isCaptureInProgress && !hasStreamClaims && scheduledCameraWorkCount == 0
    }

    /// Hand the camera to another backend, when the wearer chooses another glasses family and the
    /// camera is idle (Plan OC). The old backend is torn down first and keeps nothing; a camera
    /// with anything running, starting, claimed or scheduled is left as it is, and the answer is
    /// false. The maker runs only for a swap that happens.
    @discardableResult
    func replaceBackendIfIdle(with makeBackend: () -> GlassesCameraBackend) async -> Bool {
        guard isIdle else { return false }
        await tearDown()
        // The teardown suspends: something may have claimed the camera meanwhile.
        guard isIdle else { return false }
        let next = makeBackend()
        // A refusal or update notice belongs to the glasses that gave it, not to the next ones.
        sdkRefusalStandDown?.cancel()
        sdkRefusalStandDown = nil
        sdkRefusal = SDKRefusalLatch()
        compatibilityNotice = nil
        backend = next
        backendEvents = next.events.sink { [weak self] event in
            self?.handle(event)
        }
        next.readConnectedDevice(from: connectedGlassesDeviceId)
        refreshReadiness()
        return true
    }

    /// What the current backend can do. Static per backend.
    var capabilities: CameraCapabilities { backend.capabilities }

    /// Capabilities of the glasses camera *if one is reachable right now*, else nil. This is the
    /// input `GlassesTierPolicy` wants: "connected but limited" and "not connected" are different
    /// statements and Settings must not collapse them.
    ///
    /// Side-effect-free, because this is read from view bodies — see
    /// `GlassesCameraBackend.isReady(configuringIfNeeded:)`.
    var activeCapabilities: CameraCapabilities? {
        glassesCameraReachable(configuringIfNeeded: false) ? backend.capabilities : nil
    }

    /// Whether the glasses' link is up, from the app's connection owner
    /// (`GlassesConnectionService.isConnected`, wired by `AppState`). The backend's own readiness
    /// is registration, which a pair in its case still has — so without this a registered pair
    /// with no link was tried, and failed, instead of falling back to the phone. Defaults to
    /// "up" so a camera built without a connection owner (tests, previews) is judged by its
    /// backend alone.
    var isGlassesLinkUp: () -> Bool = { true }

    /// Photo entry points must use the installed camera's link, even when no Meta pair
    /// has ever been registered. Meta can still ask for permission after connecting.
    var hasPhotoLink: Bool {
        if backend.judgesItsOwnLink {
            return backend.capabilities.stillCapture && backend.isReady(configuringIfNeeded: false)
        }
        return isGlassesLinkUp()
    }

    var waitsForMetaLink: Bool { !backend.judgesItsOwnLink }

    /// The listed device whose link is connected, from the same owner (wired by `AppState`), handed
    /// to the backend so its session binds to the pair being worn rather than the first listed.
    /// Defaults to "none", which leaves the backend's own choice — tests, previews.
    var connectedGlassesDeviceId: () -> String? = { nil } {
        didSet { backend.readConnectedDevice(from: connectedGlassesDeviceId) }
    }

    /// The glasses camera can serve this request: the link is up and the backend is ready.
    /// The link is asked first, so a pair that is away never configures the SDK to find out.
    /// A backend with a link of its own (Plan IG P4) is not on Meta's connection owner's books, so
    /// its readiness alone answers.
    private func glassesCameraReachable(configuringIfNeeded: Bool) -> Bool {
        (backend.judgesItsOwnLink || isGlassesLinkUp()) && backend.isReady(configuringIfNeeded: configuringIfNeeded)
    }

    /// Whether a feature that needs the camera can run on the connected glasses, and if not,
    /// what to tell the user. Prefer this over discovering the answer as a thrown error.
    func availability(of feature: CameraDependentFeature) -> CameraFeatureAvailability {
        CameraFeatureGate.availability(of: feature, given: backend.capabilities)
    }

    // MARK: - Where the app is (Plan HJ P1)

    /// The two signals iOS gives, kept so either can arrive alone. The camera hears the presence
    /// they describe (`StreamEndRecoveryPolicy.presence`), and only when it changes.
    private var scenePhase: PrivacyFilterAvailability.Phase = .active
    private var protectedDataAvailable = true
    private(set) var presence: StreamEndRecoveryPolicy.Presence = .foreground

    /// Fed from the app's scene-phase handler.
    func notePresence(scenePhase: PrivacyFilterAvailability.Phase) {
        self.scenePhase = scenePhase
        forwardPresence()
    }

    /// Fed from `UIApplication.protectedDataWillBecomeUnavailable` / `…DidBecomeAvailable`.
    func notePresence(protectedDataAvailable: Bool) {
        self.protectedDataAvailable = protectedDataAvailable
        forwardPresence()
    }

    private func forwardPresence() {
        let next = StreamEndRecoveryPolicy.presence(scenePhase: scenePhase,
                                                    protectedDataAvailable: protectedDataAvailable,
                                                    previous: presence)
        guard next != presence else { return }
        presence = next
        backend.notePresence(next)
    }

    // MARK: - Backend events

    private func handle(_ event: CameraBackendEvent) {
        switch event {
        case .frame(let image, let fresh):
            guard let image else {
                // The backend invalidated the cache: the session that produced those pixels is
                // gone, so the age of its last picture is not a fact about any camera any more.
                clearFrameEvidence()
                refreshReadiness()
                return
            }
            latestFrame = image
            // Only a freshly produced picture moves the clock. The app keeps seeing a held one —
            // that is why one is held — but it is not a new view of the world, and the whole point
            // of the age is that it answers "how long since the camera last saw something".
            if fresh { lastFreshPictureAt = monotonicClock() }
            refreshReadiness()
            onVideoFrame?(image)
            framePublisher.send(image)
        case .status(let status):
            streamingStatus = status
            refreshReadiness()
        case .waitReason(let reason):
            waitReason = reason
            refreshReadiness()
        case .streamingChanged(let streaming):
            if isStreaming, !streaming { LockedSessionLedger.shared.noteStreamEnded(presence) }
            isStreaming = streaming
            if streaming {
                streamingNotice = nil
                streamingFailureNotice = nil
                NoticeCenter.shared.clear(source: .camera)   // the condition has cleared
            }
            refreshReadiness()
        case .debug(let message):
            onDebugEvent?(message)
        case .compatibilityNotice(let reported):
            // The backend takes its notice back at the start of every session cycle. That clear
            // still clears everything else; a refusal of this build stands through it.
            let notice = sdkRefusal.notice(afterBackendReported: reported)
            compatibilityNotice = notice
            if let notice {
                NoticeCenter.shared.post(notice, severity: .warning, source: .glasses)
            } else {
                NoticeCenter.shared.clear(source: .glasses)
            }
        case .sdkRefused:
            if sdkRefusal.latch() {
                PrivacyLog.camera(.glasses, .sdkRefusalLatched)
                standDownAfterSDKRefusal()
            }
        case .transientNotice(let notice):
            streamingNotice = notice
            onDebugEvent?("Camera: notice shown")
            NoticeCenter.shared.post(notice, severity: .advisory, source: .camera)
        case .registrationProgress(let state):
            onRegistrationProgress?(state)
        case .cameraPermission(let status):
            onGlassesCameraPermission?(status)
        }
    }

    // MARK: - Permission

    func ensurePermission() async throws {
        try await backend.ensurePermission()
    }

    /// The Meta camera permission as it stands, asked for only when `asking`
    /// (`GlassesCameraPermissionSource`). `GlassesConnectionService` is the caller: it checks when
    /// registration lands, and asks only for the wearer's own Connect or "Allow camera access".
    func cameraPermission(asking: Bool) async -> GlassesCameraPermission {
        await backend.cameraPermission(asking: asking)
    }

    // MARK: - Photo Capture

    /// Plan OD P4: the wearer pressed for a question about what they see. Start the glasses camera
    /// now, so it is up by the time the question is asked. Returns at once and takes no photo; it
    /// does nothing without a glasses camera that could take one, and never touches the phone's.
    func prepareForGlassesPhoto() {
        guard glassesCameraReachable(configuringIfNeeded: true), backend.capabilities.stillCapture,
              (try? refuseIfSDKRefused()) != nil else { return }
        backend.prepareForCapture()
    }

    /// The question ended without needing the picture.
    func endGlassesPhotoPreparation() { backend.endCapturePreparation() }

    /// Capture a photo. Returns the photo as its camera encoded it: JPEG, or possibly HEIC for a
    /// full-size one.
    /// EVERY captured image is saved to the photo library ("Glasses" album) for later review —
    /// centralized here so no capture path can forget it.
    ///
    /// Deliberately NOT privacy-filtered (product decision, 2026-09-10): this is the wearer's own
    /// framed photograph, their record to keep. The bystander blur applies to ambient and automatic
    /// captures, which go through `filteredStill(for:source:)`; a reader that wants the shutter
    /// image filtered asks for it with `source: .photoOnly` on that accessor instead of calling here.
    ///
    /// - Parameter allowPhoneFallback: `false` for a capture the wearer triggered without looking
    ///   at the phone (a temple tap, Plan GJ): the glasses camera or nothing. A phone in a pocket
    ///   must never take a hidden shot of the pocket, so this throws `GlassesOnlyCaptureError`
    ///   instead of swapping cameras.
    ///
    /// Plan GV: with a tool executing (`ToolInvocationScope.current`), the phone branch never takes
    /// a headless shot. `PhoneCapturePolicy` routes the tool to the phone camera on screen — the
    /// user frames and shoots, and the call waits — or refuses it as glasses-only. Calls with no
    /// tool in scope (the app's own photo paths, which announce the swap) keep the headless shot.
    ///
    /// The photo comes back as it was taken. The wearer's own can also have a landscape version
    /// (`captureShapedPhoto`), which is what Photos shows.
    func capturePhoto(allowPhoneFallback: Bool = true) async throws -> Data {
        try await captureShapedPhoto(allowPhoneFallback: allowPhoneFallback).original
    }

    /// `capturePhoto`, with the landscape version too when the wearer's photos are saved that way or
    /// they asked for this one so (Plan PI).
    func captureShapedPhoto(allowPhoneFallback: Bool = true) async throws -> ShapedPhoto {
        let photo = try await takeShapedPhoto(allowPhoneFallback: allowPhoneFallback)
        fileCaptureToLibrary(photo)
        return photo
    }

    /// "Take a photo and save it": the wearer's own photo, and whether Photos has it, for the reply
    /// that says so. An explicit photo is filed in a private conversation too (Plan LU decision 3).
    func captureAndSavePhoto() async throws -> (photo: ShapedPhoto, save: PhotoLibrarySaveResult) {
        let photo = try await CaptureLibraryScope.$explicitPhoto.withValue(true) {
            try await takeShapedPhoto(allowPhoneFallback: true)
        }
        return (photo, await savePhotoReporting(photo))
    }

    /// Save a photo the wearer asked to have saved, and say how it went. The first save of all waits
    /// on the system's question, on a phone that may be in a pocket: the save goes on by itself, and
    /// this answers `.notPermitted(.notDetermined)` at once rather than hold the turn open.
    func savePhotoReporting(_ photo: ShapedPhoto) async -> PhotoLibrarySaveResult {
        guard photoLibraryStatus() != .notDetermined else {
            saveToPhotoLibrary(photo)
            return .notPermitted(.notDetermined)
        }
        return await writeToPhotoLibrary(photo)
    }

    private func takeShapedPhoto(allowPhoneFallback: Bool) async throws -> ShapedPhoto {
        // When the glasses camera is offline / not connected (link down) / not registered, capture from the
        // iPhone back camera instead so the vision tools keep working without glasses. This is
        // also what lets them work on a device (or simulator) where the glasses SDK never came up.
        //
        // But when the glasses ARE usable, a failed glasses capture must FAIL — not silently
        // swap to the phone camera. Live-traced: the phone was on the desk, every "photo"
        // showed the desk, and the assistant confidently described it while the user pointed
        // their glasses at something else. A wrong-camera photo is worse than an error.
        //
        // Plan CQ P1: a backend that cannot capture stills at all falls the same way as one that
        // isn't ready — the phone is the only camera left, and callers announce the swap.
        let data: Data
        if glassesCameraReachable(configuringIfNeeded: true) && backend.capabilities.stillCapture {
            // Plan HX P1. Still a glasses capture that fails, not a swap to the phone: the wearer
            // is pointing the glasses at something, and the sentence says what to do about it.
            try refuseIfSDKRefused()
            isCaptureInProgress = true
            defer { isCaptureInProgress = false }
            data = try await glassesStill()
            lastCaptureSource = .glasses
            if let image = UIImage(data: data) {
                lastPhoto = image
            }
        } else {
            PrivacyLog.camera(.glasses, .unavailable)
            guard allowPhoneFallback else { throw GlassesOnlyCaptureError.glassesCameraUnavailable }
            if let toolName = ToolInvocationScope.current?.name {
                // Plan GV: a tool is asking. Never the headless back camera — the phone is as
                // likely to be in a pocket as pointing at anything — so the table decides.
                data = try await phoneStill(forTool: toolName)
            } else {
                data = try await phoneSource.capturePhoto()
            }
            lastCaptureSource = .phone
        }
        let shape = PhotoShapePolicy.shape(isWearersPhoto: Self.isWearersPhoto,
                                           isFromGlasses: lastCaptureSource == .glasses,
                                           asked: PhotoShapeScope.asked, setting: Config.photoShape)
        return await LandscapePhotoCutter.shaped(data, as: shape)
    }

    /// Whether the capture in flight is a photo the wearer took and keeps. One that a private
    /// conversation keeps out of Photos is neither full size nor cut to a shape: nobody keeps it.
    private static var isWearersPhoto: Bool {
        let isKept = filesCaptureToLibrary(
            explicitPhoto: CaptureLibraryScope.explicitPhoto,
            skipsPhotoTurn: PrivateConversationGate.skips(.photoTurnToLibrary))
        return isKept && (CaptureLibraryScope.explicitPhoto || WearersPhotoScope.isActive)
    }

    /// The glasses' still, at full size where that is offered and the photo is the wearer's own
    /// (Plan OX); the ordinary one, which leaves the video running, for everything else.
    ///
    /// The size is worth waiting for only in a photo that is kept, so one a private conversation
    /// keeps out of Photos is the ordinary one.
    private func glassesStill() async throws -> Data {
        let choice = FullSizePhotoPolicy.choice(
            wearersPhoto: Self.isWearersPhoto,
            offered: backend.takesFullSizePhotos,
            videoInUse: FullSizePhotoPolicy.videoInUse(unclaimedConsumers: otherStreamConsumersActive(),
                                                       holders: streamClaims.owners))
        switch choice {
        case .fullSize: return try await backend.captureFullSizePhoto()
        case .quick: return try await backend.capturePhoto()
        }
    }

    /// Apply the Photos policy to an immediate or deferred capture. A deferred save carries
    /// the privacy decision from its turn because that conversation may have ended by now.
    func fileCaptureToLibrary(_ photo: ShapedPhoto, fromPrivateTurn: Bool = false) {
        lastFiling = nil
        if Self.filesCaptureToLibrary(explicitPhoto: CaptureLibraryScope.explicitPhoto,
                                      skipsPhotoTurn: fromPrivateTurn || PrivateConversationGate.skips(.photoTurnToLibrary)) {
            captureLibrarySink(photo)
        }
    }

    func fileCaptureToLibrary(_ data: Data, fromPrivateTurn: Bool = false) {
        fileCaptureToLibrary(ShapedPhoto(original: data), fromPrivateTurn: fromPrivateTurn)
    }

    /// Whether a capture goes to the Photos album. Pure (Plan LU decision 3): always, except a photo
    /// turn's capture while a private conversation is open. An explicit "take a photo" — the
    /// capture paths that run inside `CaptureLibraryScope.$explicitPhoto` — is always filed.
    nonisolated static func filesCaptureToLibrary(explicitPhoto: Bool, skipsPhotoTurn: Bool) -> Bool {
        explicitPhoto || !skipsPhotoTurn
    }

    /// Where `fileCaptureToLibrary` files captures: the Photos album. Replaceable for tests only — a
    /// decodable image reaching the album asks the simulator for library access nobody can grant.
    lazy var captureLibrarySink: (ShapedPhoto) -> Void = { [weak self] photo in
        self?.saveToPhotoLibrary(photo)
    }

    /// Plan GV: the phone camera on screen, which a tool's still waits on when no glasses camera
    /// can serve it. Wired by `AppState`; nil (tests, previews) means no camera can be shown, and a
    /// tool then gets `.couldNotPresent` rather than a hidden shot.
    weak var phonePhotos: (any PhonePhotoRequesting)?

    /// A tool's still from the phone, by the tool's route in `PhoneCapturePolicy`. Records the
    /// outcome on the call's ledger, and refuses at once — without opening the camera again — when
    /// an earlier request in the same call ended without a photo.
    private func phoneStill(forTool toolName: String) async throws -> Data {
        switch PhoneCapturePolicy.route(forTool: toolName) {
        case .glassesOnly:
            throw GlassesOnlyCaptureError.glassesCameraUnavailable
        case .askOnPhone:
            let ledger = PhoneCaptureScope.ledger
            if let earlier = ledger?.failure { throw PhonePhotoError(outcome: earlier) }
            let outcome: PhonePhotoOutcome
            if let phonePhotos {
                outcome = await phonePhotos.requestPhoto(PhonePhotoRequest(
                    toolName: toolName, hint: PhoneCapturePolicy.framingHint(forTool: toolName)))
            } else {
                outcome = .couldNotPresent
            }
            ledger?.record(outcome)
            guard let data = outcome.photo else { throw PhonePhotoError(outcome: outcome) }
            PrivacyLog.camera(.phone, .photoCaptured, bytes: data.count)
            return data
        }
    }

    /// Plan GV: whether a stream-frame request from the executing tool should be served by a photo
    /// instead. With the glasses link down there is no stream to have held a frame, and an
    /// ask-on-phone tool (`scan_code`, `qr_context`) would otherwise answer "no frame".
    private var streamFrameRequestBecomesPhoto: Bool {
        guard !isGlassesLinkUp(), let toolName = ToolInvocationScope.current?.name else { return false }
        return PhoneCapturePolicy.route(forTool: toolName) == .askOnPhone
    }

    /// Why a glasses-only capture refused (Plan GJ).
    enum GlassesOnlyCaptureError: LocalizedError {
        case glassesCameraUnavailable
        var errorDescription: String? { String(localized: "The glasses camera isn't available.") }
    }

    /// Which camera actually served the last successful `capturePhoto()`. Callers use this to
    /// ANNOUNCE a phone-camera capture — a silently swapped camera made the assistant describe
    /// the desk the phone was lying on while the user pointed the glasses elsewhere.
    enum CaptureSource { case glasses, phone }
    private(set) var lastCaptureSource: CaptureSource = .glasses

    // MARK: - Continuous Video Streaming

    /// Which start the stream is currently obeying. See `StreamStartGeneration`: the glasses
    /// camera cold-starts in up to 20 s, and a stop issued inside that window used to be lost.
    private var startGeneration = StreamStartGeneration()

    /// The start currently in flight, if any. Plan FD P1 — see `startStreaming()`.
    private var inFlightStart: Task<Bool, Error>?

    /// Plan FD P1 — automatic camera work currently armed, across the coordinator and its backend.
    ///
    /// The assertion behind "stop leaves nothing running": after a stop this is zero, and a late
    /// callback has nothing left to land on. Counts the coordinator's in-flight start plus
    /// whatever the backend reports (retry rungs, stall and idle timers, transitions in flight).
    var scheduledCameraWorkCount: Int {
        backend.scheduledWorkCount + (inFlightStart == nil ? 0 : 1)
    }

    /// Start continuous video streaming, coalescing onto a start already in flight.
    ///
    /// Plan FD P1. Two features can reach for the camera at the same moment — the wearer's own
    /// control and a live session's claim, a claim and a narration session — and the glasses
    /// camera cold-starts for up to twenty seconds, which is a very wide window to be second in.
    /// Both callers used to get their own trip through the backend: two device sessions, two
    /// `addCamera` calls racing for one process-wide capability, and whichever lost threw
    /// `capabilityAlreadyActive` at a caller that had done nothing wrong. Now the second caller
    /// awaits the first start's outcome and gets the same answer, including `false` for a start a
    /// stop superseded.
    ///
    /// - Returns: whether the stream actually came up. `false` means a stop landed while the
    ///   camera was still cold-starting: the start released what it had acquired and is a no-op,
    ///   rather than an error the caller should show anybody. A caller holding something that
    ///   depends on the stream — a claim, a session flag — has to put it back when this is `false`.
    @discardableResult
    func startStreaming() async throws -> Bool {
        // Plan CQ P1: refuse with a readable reason on hardware that has no live feed at all,
        // rather than letting the backend fail in a way the caller has to interpret. Checked
        // before coalescing: it is a fact about the hardware, not about this attempt.
        if case .unavailable(let reason) = availability(of: .livePreview) {
            throw CameraError.unsupported(reason)
        }
        // Plan HX P1: likewise a fact that no attempt changes, once the glasses have said it.
        try refuseIfSDKRefused()
        if let existing = inFlightStart { return try await existing.value }
        let start = Task { @MainActor [weak self] in
            guard let self else { return false }
            defer { self.inFlightStart = nil }
            return try await self.performStart()
        }
        inFlightStart = start
        return try await start.value
    }

    private func performStart() async throws -> Bool {
        let token = startGeneration.beginStart()
        isStartingStream = true
        streamingFailureNotice = nil
        // Intent is recorded *before* the await, and it is what keeps the cold-start window honest:
        // for up to twenty seconds there is no stream and no frame, and the only true statement
        // about the camera in that window is that somebody wants it on.
        userWantsStream = true
        refreshReadiness()
        defer {
            isStartingStream = false
            refreshReadiness()
        }
        do {
            try await backend.startStreaming()
        } catch {
            if startGeneration.finish(token) == .commit {
                userWantsStream = false
                // Only app-owned recovery text may enter a live model's instructions.
                let notice = (error as? CameraError)?.errorDescription
                    ?? DeviceSessionFailureReason(error)?.notice
                    ?? "The camera couldn't start. Check the camera status in the app, then try again."
                streamingFailureNotice = notice
                NoticeCenter.shared.post(notice, severity: .warning, source: .camera)
            }
            throw error
        }
        // Plan EW. Everything above this line took seconds, and a stop may have landed inside it.
        // If one did, this start has been superseded: release the stream the cold start just
        // brought up instead of publishing it as running. A late start that claims the camera
        // anyway holds the process-wide capability with nothing consuming its frames.
        guard startGeneration.finish(token) == .commit else {
            await backend.stopStreaming()
            return false
        }
        return true
    }

    /// Stop continuous video streaming. Session is kept alive for reuse.
    ///
    /// Always forwarded, and always safe to repeat: the backend, not this method, decides whether
    /// there is anything left to stop.
    func stopStreaming() async {
        startGeneration.recordStop()   // also ends this camera session, for readiness identity
        userWantsStream = false
        // Plan FD P1: the in-flight start is *not* cancelled here, and that is deliberate. It is
        // inside the backend's cold start, which has device work to unwind; the generation above
        // is what makes it release rather than publish, and it clears its own record on the way
        // out. Cancelling it would abandon that unwinding mid-flight.
        // Readiness does not survive the camera it described: the next start is a different
        // session, and a snapshot taken before this line must not be mistaken for one taken after.
        clearFrameEvidence()
        waitReason = nil
        refreshReadiness()
        await backend.stopStreaming()
    }

    /// Tear down everything — called on mode switch or app termination.
    func tearDown() async {
        startGeneration.recordStop()   // nothing may survive a teardown, a cold start included
        userWantsStream = false
        await backend.tearDown()
        clearFrameEvidence()
        waitReason = nil
        refreshReadiness()   // no readiness describes a camera that no longer exists, either
        streamClaims.reset()   // no claim describes a camera that no longer exists
    }

    // MARK: - Stream claims (Plan CV)

    /// Who is holding the stream open. See `CameraStreamClaims` for why a bare start/stop pair is
    /// not enough once more than one feature can start the camera.
    private var streamClaims = CameraStreamClaims()

    /// The consumers that never claim — recording, broadcast, WebRTC, a live realtime session.
    /// Wired by `AppState`; the neutral default keeps the service constructible in tests.
    var otherStreamConsumersActive: () -> Bool = { false }

    /// True while any feature holds a claim. The unmigrated ad-hoc owners consult this before
    /// their own `stopStreaming()`, so a claim is honoured even by code that doesn't make one.
    var hasStreamClaims: Bool { !streamClaims.isEmpty }

    func holdsStreamClaim(_ owner: CameraStreamClaims.Owner) -> Bool { streamClaims.holds(owner) }

    /// Take a claim on the video stream, starting it if nothing else has.
    ///
    /// Throws whatever `startStreaming()` throws, and drops the claim on the way out — a claim on a
    /// stream that never came up would make every later release think it had something to give
    /// back.
    func claimStream(for owner: CameraStreamClaims.Owner) async throws {
        switch streamClaims.claim(owner, streamRunning: isStreaming) {
        case .alreadyRunning, .alreadyClaimed:
            return
        case .startStream:
            do {
                // A stop that overtook the cold start leaves nothing to hold a claim on, and a
                // claim on a stream that never came up would make every later release think it
                // had something to give back.
                if try await startStreaming() == false { streamClaims.abandon(owner) }
            } catch {
                streamClaims.abandon(owner)
                throw error
            }
        }
    }

    /// Give a claim back, stopping the stream only if this claim started it and nothing else — a
    /// claim or an unclaimed consumer — still wants it.
    func releaseStream(for owner: CameraStreamClaims.Owner) async {
        let outcome = streamClaims.release(owner,
                                           streamRunning: isStreaming,
                                           otherConsumersActive: otherStreamConsumersActive())
        guard outcome == .stopStream else { return }
        await stopStreaming()
    }

    // MARK: - Photo Library

    /// Save a photo to the "Glasses" album in the photo library, as the file the camera made: not
    /// decoded and encoded again, which cost quality and dropped what the file says about itself.
    ///
    /// The album work, and the one authorization prompt behind it, live in `GlassesPhotoAlbum` —
    /// this used to be one of two private copies.
    func saveToPhotoLibrary(_ data: Data) {
        saveToPhotoLibrary(ShapedPhoto(original: data))
    }

    /// The same, with the landscape version shown and the uncut photo under it.
    func saveToPhotoLibrary(_ photo: ShapedPhoto) {
        lastFiling = Task { await writeToPhotoLibrary(photo) }
    }

    /// The save of the last photo filed, nil when it was not filed at all.
    private var lastFiling: Task<PhotoLibrarySaveResult, Never>?

    /// Whether Photos has the last photo taken, for a line that says so. False, at once, while the
    /// system's first question about Photos is still open.
    func lastPhotoIsSaved() async -> Bool {
        guard let lastFiling, photoLibraryStatus() != .notDetermined else { return false }
        return await lastFiling.value.didSave
    }

    /// The library's answer about access, and the write itself. Replaceable for tests only, for the
    /// reason `captureLibrarySink` is.
    lazy var photoLibraryStatus: () -> PHAuthorizationStatus = {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }
    lazy var photoLibraryWriter: (ShapedPhoto) async -> PhotoLibrarySaveResult = { photo in
        guard let image = UIImage(data: photo.original) else { return .failed }
        return await GlassesPhotoAlbum.savePhoto(photo, decoded: image)
    }

    private func writeToPhotoLibrary(_ photo: ShapedPhoto) async -> PhotoLibrarySaveResult {
        let result = await photoLibraryWriter(photo)
        if case .notPermitted(let status) = result {
            // Not an error to swallow: on a fresh install this is the whole reason a capture
            // is nowhere to be found afterwards.
            PrivacyLog.camera(.glasses, .photoNotSaved,
                              state: GlassesPhotoAlbumPolicy.statusToken(status))
        }
        return result
    }

    // MARK: - Filtered stills (W04.1)

    /// The single way to obtain a camera still for a purpose.
    ///
    /// Replaces the `latestFrame ?? capturePhoto()` fallback that used to be copied into every
    /// reader, and folds the privacy decision into it so the two cannot drift apart. The scope is
    /// required, not defaulted: a reader that has not decided what its still is *for* has not
    /// decided whether a bystander's face may travel with it.
    ///
    /// Fails closed at every step. No frame is `.unavailable(.noStill)`; a filtered scope with no
    /// filter wired is `.unavailable(.filterNotWired)`; a filtered scope the filter cannot serve
    /// right now — backgrounded, device locked, Vision failed — is `.unavailable(.filterUnavailable)`.
    /// None of them return the source pixels.
    func filteredStill(for scope: PrivacyFilterScope,
                       source: FilteredStillSource = .cachedFrameOnly) async -> FilteredStillResult {
        var image: UIImage?
        /// The bytes a capture arrived as, kept so an unfiltered path can hand them straight on
        /// instead of paying a decode and a re-encode for pixels nothing changed.
        var capturedData: Data?

        // Plan FD P0. The cached picture is only evidence while it is current. A reader asking this
        // accessor is about to answer a question about what is in front of the wearer *now* —
        // "what does this label say", "is there a barcode", "describe the scene" — and a held or
        // aged picture answers it with the previous room. `CameraReadiness.evidenceMaxAge` sits
        // just above the backend's stall threshold on purpose, so the existing stall detector is
        // still the first thing to notice a stopped picture flow and this is the backstop.
        let cached = readinessNow.hasFreshVisualEvidence ? latestFrame : nil
        var source = source
        if source == .cachedFrameOnly, cached == nil, streamFrameRequestBecomesPhoto {
            source = .photoOnly
        }

        switch source {
        case .cachedFrameOnly:
            image = cached
        case .cachedFrameThenPhoto:
            if let cached {
                image = cached
            } else if let captured = try? await capturePhoto() {
                capturedData = captured
                image = UIImage(data: captured)
            }
        case .photoOnly:
            if let captured = try? await capturePhoto() {
                capturedData = captured
                image = UIImage(data: captured)
            }
        }

        guard let image else {
            // Say which of the two it is. A reader that held a picture and was refused it because
            // it had gone stale is in a different situation from one the camera never fed at all,
            // and the second answer is the one a wearer can act on.
            return .unavailable(hasLatestStill && source != .photoOnly ? .noFreshView : .noStill)
        }
        // The size the camera produced, recorded before the filter can rewrite it (Plan FF P1/PR4).
        let sourcePixelSize = image.pixelSize
        guard scope.isFiltered else {
            return .still(FilteredStill(image: image, scope: scope, sourceData: capturedData,
                                        sourcePixelSize: sourcePixelSize))
        }
        guard let privacyFilter else { return .unavailable(.filterNotWired) }
        guard let filtered = privacyFilter.filteredOrUnavailable(image, for: scope) else {
            return .unavailable(.filterUnavailable)
        }
        // Identity, not equality: the filter hands back the very same image when it was a no-op
        // (filter off, or Vision verified no faces), and only then may the original bytes stand in.
        return .still(FilteredStill(image: filtered, scope: scope,
                                    sourceData: filtered === image ? capturedData : nil,
                                    sourcePixelSize: sourcePixelSize))
    }

    // MARK: - Audio Session Helpers

    /// Restore audio session configuration for wake word detection after camera streaming.
    func restoreAudioForWakeWord() {
        // No-op: audio session management is handled by WakeWordService
    }

    // Error mapping now lives in the pure, typed `CameraErrorPolicy` (DAT unified `DatError` model).
}

extension CameraService: GlassesCameraPermissionSource {}

enum CameraError: LocalizedError {
    case permissionDenied
    /// The glasses' camera permission is not granted and this start did not ask for it, because
    /// the app began it by itself and asking leaves for Meta AI (`CameraPermissionRequestPolicy`).
    case permissionNotRequested
    case captureFailed
    case timeout
    case notConnected
    case sdkNotRegistered
    case streamNotReady
    case sessionBusy
    case sessionUnavailable(DeviceSessionFailureReason)
    /// The session was refused for a compatibility reason (e.g. the glasses-side DAT app is
    /// too old for this SDK). Carries the actionable `DATCompatibilityMessage` copy.
    case incompatible(String)
    /// Plan CQ P1: the connected glasses simply cannot do this. Carries the gate's reason,
    /// which is written to be shown to a user as-is.
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied: return String(localized: "Camera permission denied")
        case .permissionNotRequested: return CameraPermissionRequestPolicy.notice
        case .captureFailed: return String(localized: "Failed to capture photo")
        case .timeout: return String(localized: "Photo capture timed out")
        case .notConnected: return String(localized: "Glasses not connected")
        #if AVENKIN_PHONE_ONLY
        case .sdkNotRegistered: return GlassesSupportPolicy.unavailableReason()
        #else
        case .sdkNotRegistered: return String(localized: "Meta SDK not registered — open Meta app first")
        #endif
        case .streamNotReady: return String(localized: "Camera stream not ready — try again")
        case .sessionBusy: return String(localized: "The glasses are still releasing a previous camera session — try again in about a minute")
        case .sessionUnavailable(let reason): return reason.notice
        case .incompatible(let message): return message
        case .unsupported(let message): return message
        }
    }
}

/// Plan LU decision 3: the capture in flight is the wearer's own "take a photo", which is filed in
/// Photos even in a private conversation. Every other capture — a photo taken to answer a question,
/// a tool's still — is a photo turn's, and a private conversation keeps it out of Photos.
enum CaptureLibraryScope {
    @TaskLocal static var explicitPhoto = false
}

/// Plan OX: the wearer asked for a photo ("take a picture", the Photo button), and Avenkin also
/// describes it. Only the photo's size reads this. Whether it goes to Photos is still the photo
/// turn's rule, not `CaptureLibraryScope`'s.
enum WearersPhotoScope {
    @TaskLocal static var isActive = false
}
