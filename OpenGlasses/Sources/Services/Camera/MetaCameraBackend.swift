#if !AVENKIN_PHONE_ONLY
import AVFoundation
import Combine
import Foundation
#if !AVENKIN_PHONE_ONLY
import MWDATCamera
#endif
#if !AVENKIN_PHONE_ONLY
import MWDATCore
#endif
import UIKit

/// Plan CQ P1 — the Meta/DAT camera, extracted out of `CameraService` behind
/// `GlassesCameraBackend`.
///
/// This is a **pure extraction**: the DAT session and stream lifecycle, the permission flow, the
/// stall detection and tiered recovery, the idle teardown and the retry loops are the same code
/// that shipped, comments and all. The only changes are structural — state that `CameraService`
/// published is now emitted on `events` for the coordinator to publish, and callbacks became
/// cases of `CameraBackendEvent`.
///
/// Uses a persistent `DeviceSession` + `Stream` pair for both photo capture and video streaming,
/// following Meta's official sample app pattern (DAT SDK 0.7+).
@MainActor
final class MetaCameraBackend: GlassesCameraBackend {

    let capabilities = CameraCapabilities.meta
    let events = PassthroughSubject<CameraBackendEvent, Never>()

    private var deviceSession: DeviceSession?
    /// DAT 0.9.0: the `Camera` owns the camera hardware resource; the `Stream` hangs off it.
    /// Detaching the capability is `camera.stop()` (cascades to the stream) — `stream.stop()`
    /// alone only pauses streaming and keeps the capability attached for cheap restarts.
    private var cameraCapability: MWDATCamera.Camera?
    private var streamSession: MWDATCamera.Stream?
    /// DAT 0.9.0 `ListenerTokenBag`: the four per-stream listeners (state, video frame,
    /// photo, error) live and die together, so they're cancelled as one in teardown.
    private let streamListenerBag = ListenerTokenBag()
    /// The capture waiting for its photo. It belongs to `photoLedger.pending`, and every path that
    /// resumes it takes it from there first (`takePhotoContinuation(for:)`), so it is resumed once.
    private var photoContinuation: CheckedContinuation<Data, Error>?
    /// Which photo request is whose: see `PhotoCaptureLedger`.
    private var photoLedger = PhotoCaptureLedger()
    var isPhotoOwed: Bool { photoLedger.mustHold(at: Date()) }

    /// Whether camera permission has been granted (cached to avoid re-checking).
    var permissionGranted = false

    /// Mirrors of the state the coordinator publishes. Held here too because the recovery,
    /// teardown and fallback logic below branches on them.
    private var isStreaming = false
    private var isCaptureInProgress = false
    private var latestFrame: UIImage?

    // MARK: - HEVC Decoder Stall Detection
    /// Timestamp of the last successfully decoded video frame.
    private var lastFrameTime: Date = .distantPast
    /// When the newest fresh picture really arrived (Plan PF). Not `lastFrameTime`, which the stall
    /// detector also moves forward for a pause or a restart that delivered nothing.
    private var latestFrameArrivedAt: Date = .distantPast
    /// When the photo now being waited for was asked for: no older frame may stand in for it.
    private var photoAskedAt: Date = .distantPast
    /// EO P1: the decoder and the two liveness clocks, off the main actor. One instance for the
    /// life of the backend — a stream teardown resets it rather than replacing it, so the
    /// listener closure can capture it once.
    private let framePipeline = GlassesFramePipeline()
    /// Stall detection timer — fires if no frame arrives for 1.5 seconds.
    private var stallDetectionTask: Task<Void, Never>?
    /// Whether we're currently recovering from a stall (prevents re-entrant recovery).
    private var isRecoveringFromStall = false
    /// Number of consecutive stall recoveries (for diagnostics).
    private var stallRecoveryCount = 0
    /// BR P2: consecutive FAILED recoveries — drives the rebuild-stream-vs-reset-session
    /// tiering in `StreamRecoveryPolicy`. Reset on any successful recovery.
    private var consecutiveRecoveryFailures = 0
    /// Fresh pictures delivered since the backend was created. `waitForStreaming` compares it
    /// against its own starting value to see a *new* first frame, because `latestFrame` is kept
    /// across teardowns (see `pauseStreamAfterCapture`) and would otherwise count an old picture
    /// as the rebuilt stream's first one.
    private var freshPictureCount = 0
    /// Stall recoveries since the last fresh picture. Drives `StallRecoveryBackoff`, and any fresh
    /// picture sets it back to 0.
    private var framelessStallRecoveries = 0
    /// The lower tier `StallRecoveryBackoff` switched to after the requested one kept failing. Held
    /// for the rest of this streaming session only; the wearer's setting is never rewritten.
    private var stallTierOverride: String?
    /// Plan HW P1 — the link stall being recovered from, for one log line when it is over. Set
    /// by the stall detector and by nothing else: `recoverFromStall()` is shared with the
    /// reconnect ladder, and while this is nil every note it makes goes nowhere. It only
    /// watches; nothing reads it to decide anything.
    private var stallEpisode: StallEpisodeRecord?

    // MARK: - Which link the video is on (Plan HW P1)
    /// Reads the SDK's own log for the link level. Shared, so the support report can ask it
    /// without coming through the camera.
    private let transportProbe = GlassesTransportProbe.shared
    /// The size and rate of the pictures the current stream delivered in its first thirty
    /// seconds. Facts to put beside the level, never a way of working one out.
    private var deliveryMeter = StreamDeliveryMeter()
    /// The one read of the probe, thirty seconds into a stream.
    private var transportReadTask: Task<Void, Never>?

    /// Plan FD P0 — why pictures are not flowing, as last reported to the coordinator.
    ///
    /// Held so `report(waitReason:)` can emit on *change*: the sources below fire at frame rate and
    /// at the stall detector's half-second tick, and a readiness snapshot rebuilt thirty times a
    /// second would make `@Published` churn out of an answer that did not move.
    private var currentWaitReason: CameraWaitReason?

    /// Tell the coordinator why pictures are not flowing — or that there is no longer a reason.
    ///
    /// Every caller passes something the backend *watched happen*: a state the SDK reported, or a
    /// verdict from the decoder's liveness clocks. Nothing infers a cause from a quiet moment.
    private func report(waitReason: CameraWaitReason?) {
        guard currentWaitReason != waitReason else { return }
        currentWaitReason = waitReason
        events.send(.waitReason(waitReason))
    }
    /// True while `warmUpStream()` owns the stream. A cold start churns through `.stopped` for
    /// 15-18 s on its way up (`StreamRecoveryPolicy.observedColdStart`), and warmup already has
    /// its own nudge-and-rebuild ladder — a reconnect ladder layered on top would fight it for
    /// the camera capability and report a failure warmup is about to report itself.
    private var isWarmingUp = false

    /// Plan OX: a full-size photo has the camera. True from before the video is stopped for it until
    /// the video is back, or known not to be coming back, so the stops and starts in between are
    /// ours and nothing else starts the video under the shot. Never true in a build without the
    /// experimental lane.
    private var isTakingFullSizePhoto = false
    /// Ordinary captures under way. Each one needs the video running, so a full-size photo does not
    /// stop it under them.
    private var ordinaryCaptures = 0

    /// Plan OD P4: the camera being brought up for a photo the wearer is still asking for. Kept
    /// after it ends, until a capture uses it or it is put away, so the capture learns how it went.
    private var capturePreparation: Task<Void, Error>?
    /// Puts a prepared camera away when no photo follows.
    private var preparationExpiry: Task<Void, Never>?

    /// Whether a stream state arriving now is one step of something this backend is doing.
    private var ownsStreamTransition: Bool {
        isWarmingUp || isRecoveringFromStall || isTakingFullSizePhoto
    }

    /// Plan EW — which start the stream is currently obeying. A stop landing inside the cold
    /// start used to be lost to `stopStreaming()`'s `isStreaming` guard, and the start still
    /// climbing then claimed the stream anyway. See `StreamStartGeneration`.
    private var startGeneration = StreamStartGeneration()

    /// Plan FD P1 — which set of stream listeners is current. `ListenerTokenBag.cancelAll()` is
    /// async, so a callback from the stream we just tore down can still land on the one that
    /// replaced it. See `StreamListenerGeneration`.
    private var listenerGeneration = StreamListenerGeneration()

    /// Plan FD P1 — serialises the transitions that create or destroy the process-wide camera
    /// capability. Taken by `ensureSession()`, `teardownStreamOnly()` and `resetSession()` and by
    /// nothing else; never by a stop. See `CameraTransitionLock`.
    private let transitionLock = CameraTransitionLock()

    /// When the SDK most recently put the stream into `.paused`, or nil when it is not paused.
    ///
    /// Plan FD P1: a pause is waited out rather than started out of, so a *start* that runs into
    /// one needs to know how long it has stood — see `StreamPausePolicy.pauseHoldGrace`.
    private var pausedSince: Date?

    /// The pending reconnect after a wanted stream dropped to `.stopped`, and how many rungs of
    /// `StreamRecoveryPolicy.reconnectDelay` we have climbed. Both reset the moment frames flow.
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    /// True from the drop until the stream is back or the budget is spent — so the notice is
    /// said once rather than once per rung, and so a `.streaming` that ends a *reconnect* can be
    /// told from the one that ends a normal start.
    private var isReconnecting = false

    // MARK: Stream ends (Plan HJ P1)
    /// How many times a wanted stream has ended lately. A successful reconnect does not clear it —
    /// a stream that comes back and dies again seconds later is one fault, not a series of new
    /// ones. A wearer's Start or Stop does, and a parked ladder resuming does.
    private var endHistory = StreamEndHistory()
    /// Where the app is, as `CameraService` last said. Feeds the stream-end table only.
    private var presence: StreamEndRecoveryPolicy.Presence = .foreground
    /// The ladder stopped climbing outside the foreground and kept the intent: nothing climbs,
    /// and the next time the app is in front `StreamEndRecoveryPolicy.onForeground` decides.
    private var isParked = false
    /// What the park says once the app is in front. Not posted at park time: nobody can see it.
    private var pendingParkedNotice: String?
    /// HJ P1, log-only: the device session's own state stream (see `watchSessionState`).
    private var sessionStateTask: Task<Void, Never>?
    /// The codec the last stream was built with, for the stream-end log lines. Kept across a
    /// teardown, because the line is written after the stream it describes has gone.
    private var lastCodec: PrivacyToken?

    /// BR P2: listener on the DeviceSession's error stream (update-required and terminal
    /// device errors surface here, not on the camera Stream's errorPublisher).
    private var sessionErrorTask: Task<Void, Never>?
    /// The most recent error the DeviceSession's error stream delivered, kept only for the
    /// duration of one `ensureSession()` attempt.
    ///
    /// The watcher used to log each session error and then drop it unless
    /// `DATCompatibilityMessage` recognised it, so a session that died 120 ms into startup was
    /// still waited on for the full grace window and then reported as the generic
    /// `streamNotReady` — four attempts, ~21 s, and a user-facing reason that named nothing.
    /// Holding the error lets the start wait fail fast *with the SDK's own reason*.
    private var lastSessionError: Error?
    /// The most recent stream error seen while waiting for `.streaming`. Cleared at the top of
    /// each warmup wait, so it only ever describes the attempt in progress.
    private var lastStreamError: StreamError?

    /// BR P2: actionable compatibility copy ("update the Meta AI app…") when the DAT layer
    /// reports an update requirement. Nil when compatible. Read by the retry loop to stop
    /// churning on a refusal that can never succeed, and emitted for AppState to announce once.
    private var compatibilityNotice: String? {
        didSet { events.send(.compatibilityNotice(compatibilityNotice)) }
    }

    /// Glasses are usable for the camera only once fully registered (state 3). An unconfigured
    /// SDK is indistinguishable from unregistered glasses as far as this decision goes, and
    /// falls the same way — reporting not-ready rather than trapping on `Wearables.shared`.
    ///
    /// The short-circuit is load-bearing in both modes: reading `registrationState` on an
    /// unconfigured SDK is a `fatalError`, not a throw.
    func isReady(configuringIfNeeded: Bool) -> Bool {
        let configured = configuringIfNeeded
            ? WearablesBootstrap.ensureConfigured()
            : WearablesBootstrap.isConfigured
        return configured && Wearables.shared.registrationState.rawValue >= 3
    }

    private func debug(_ message: String) { events.send(.debug(message)) }

    /// Plan FD P1 — how much automatic work this backend currently has armed.
    ///
    /// "No automatic loop remains after a stop" is an assertion, and this is what makes it one
    /// rather than a hope. Counts the reconnect rung, the stall detector, the idle-teardown timer,
    /// a start still climbing, and a device transition in flight.
    ///
    /// Deliberately **not** counted: the device session's error watcher. It is a subscription to a
    /// session the app keeps warm on purpose after a capture or a stop, not work that will fire on
    /// its own; `tearDown()` is what ends it, and the audit row that covers it says so.
    var scheduledWorkCount: Int {
        var count = 0
        if reconnectTask != nil { count += 1 }
        if stallDetectionTask != nil { count += 1 }
        if idleTeardownTask != nil { count += 1 }
        if startGeneration.isStartPending { count += 1 }
        if transitionLock.isBusy { count += 1 }
        if isTakingFullSizePhoto { count += 1 }
        if preparationExpiry != nil { count += 1 }
        return count
    }

    // MARK: - Permission

    private func waitForRegistration(minState: Int, timeoutSeconds: Double) async -> Int {
        guard WearablesBootstrap.ensureConfigured() else { return 0 }
        let waitStart = ContinuousClock.now
        while true {
            let state = Wearables.shared.registrationState.rawValue
            events.send(.registrationProgress(state))
            if state >= minState { return state }
            if ContinuousClock.now - waitStart > .seconds(timeoutSeconds) { return state }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    func ensurePermission() async throws {
        // No SDK, no glasses permission to grant. Throwing here (rather than touching
        // `Wearables.shared`, which traps when unconfigured) surfaces as the existing
        // "Meta SDK not registered" state.
        guard WearablesBootstrap.ensureConfigured() else { throw CameraError.sdkNotRegistered }
        // The cached flag is only a fast path PAST the iOS prompt + registration wait — the
        // Meta permission itself is re-verified live every time. Live-traced: the user revoked
        // the app in the Meta AI app mid-session, and the stale flag sailed straight past the
        // permission step instead of re-asking.
        if permissionGranted {
            if let status = try? await Wearables.shared.checkPermissionStatus(.camera),
               status == .granted {
                return
            }
            PrivacyLog.camera(.glasses, .permissionRevalidating)
            permissionGranted = false
        }

        let regState = Wearables.shared.registrationState
        PrivacyLog.camera(.glasses, .registrationState, count: regState.rawValue)
        events.send(.registrationProgress(regState.rawValue))

        // iOS Camera Permission
        guard await phoneCameraAllowed() else {
            events.send(.cameraPermission(.phoneCameraDenied))
            throw CameraError.permissionDenied
        }

        // Wait for full SDK registration
        let settledState = await waitForRegistration(minState: 3, timeoutSeconds: 15)
        if settledState < 3 {
            PrivacyLog.camera(.glasses, .notRegistered, count: settledState)
            throw CameraError.sdkNotRegistered
        }

        // Check/request Meta camera permission with retries
        let maxAttempts = 3
        for attempt in 0..<maxAttempts {
            if attempt > 0 {
                PrivacyLog.camera(.glasses, .permissionRetry,
                                  attempt: attempt + 1, ofAttempts: maxAttempts)
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }

            do {
                let readyState = await waitForRegistration(minState: 3, timeoutSeconds: 10)
                if readyState < 3 { throw CameraError.sdkNotRegistered }

                let status = try await Wearables.shared.checkPermissionStatus(.camera)
                PrivacyLog.camera(.glasses, .permissionChecked,
                                  state: PrivacyToken(String(describing: status)))
                // Asking deep-links out of the app to Meta AI, so only a start the wearer asked
                // for asks (Plan HX follow-up). One the app began by itself stops here.
                switch CameraPermissionRequestPolicy.step(
                    granted: status == .granted,
                    initiator: CameraPermissionRequestPolicy.initiator) {
                case .proceed:
                    permissionGranted = true
                    events.send(.cameraPermission(.granted))
                    return
                case .failWithoutAsking:
                    throw CameraError.permissionNotRequested
                case .request:
                    break
                }

                let requestStatus = try await Wearables.shared.requestPermission(.camera)
                guard requestStatus == .granted else { throw CameraError.permissionDenied }
                permissionGranted = true
                events.send(.cameraPermission(.granted))
                return
            } catch CameraError.permissionNotRequested {
                // Not a failure, and nothing a retry changes: the read answered and the app chose
                // not to ask. The status is what the diagnosis reads, and the notice names the
                // row that asks.
                PrivacyLog.camera(.glasses, .permissionNotRequested)
                events.send(.cameraPermission(.notGranted))
                events.send(.transientNotice(CameraPermissionRequestPolicy.notice))
                throw CameraError.permissionNotRequested
            } catch {
                // Summarised here, where the SDK's own error still exists: what is thrown from
                // this function is one of two `CameraError`s whatever went wrong (Plan HX P3).
                let summary = Self.permissionSummary(of: error)
                PrivacyLog.camera(.glasses, .permissionFailed,
                                  attempt: attempt + 1, ofAttempts: maxAttempts,
                                  error: summary)

                if let nsError = error as NSError?, nsError.domain == "MWDATCore.PermissionError" {
                    let currentState = Wearables.shared.registrationState.rawValue
                    if currentState < 3 { throw CameraError.sdkNotRegistered }
                }
                if case .permissionDenied? = error as? CameraError {
                    events.send(.cameraPermission(.declined))
                    throw error
                }
                if attempt == maxAttempts - 1 {
                    events.send(.cameraPermission(.failed(summary)))
                    throw CameraError.sdkNotRegistered
                }
            }
        }
    }

    /// iOS's own camera permission, which the glasses' is asked behind: prompted for when the
    /// wearer has never answered, and false when they or a restriction said no.
    private func phoneCameraAllowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted: return false
        default: return true
        }
    }

    // MARK: - Permission status (Plan HX P3)

    /// The Meta camera permission as it stands and, only when `asking`, one request for it.
    ///
    /// The check never leaves the app, so it is what launch and a registration change use. The
    /// request deep-links to Meta AI and belongs to the wearer's own action. It is a single
    /// attempt, where `ensurePermission()` above makes three: there, a request that *fails*
    /// rather than being refused is retried four seconds later, and each retry opens Meta AI
    /// again. Someone who pressed a button once is taken there once.
    ///
    /// A check that fails does not stand in the way of asking. With nothing listed the SDK may
    /// have no device to read the permission from, and the request is the thing that changes that.
    func cameraPermission(asking: Bool) async -> GlassesCameraPermission {
        guard WearablesBootstrap.ensureConfigured(),
              Wearables.shared.registrationState.rawValue >= 3 else {
            // Nothing to read it from. Asked for, that is a failure the wearer should see.
            PrivacyLog.camera(.glasses, .notRegistered)
            return asking ? .failed(SafeErrorSummary(CameraError.sdkNotRegistered)) : .notChecked
        }
        if asking, !(await phoneCameraAllowed()) { return .phoneCameraDenied }

        var checkFailure: SafeErrorSummary?
        do {
            let status = try await Wearables.shared.checkPermissionStatus(.camera)
            PrivacyLog.camera(.glasses, .permissionChecked,
                              state: PrivacyToken(String(describing: status)))
            if status == .granted {
                notePermissionGranted()
                return .granted
            }
        } catch {
            checkFailure = Self.permissionSummary(of: error)
            PrivacyLog.camera(.glasses, .permissionFailed, attempt: 1, ofAttempts: 1,
                              error: checkFailure)
        }
        permissionGranted = false
        guard asking else { return checkFailure.map { .failed($0) } ?? .notGranted }

        do {
            let answer = try await Wearables.shared.requestPermission(.camera)
            PrivacyLog.camera(.glasses, .permissionRequested,
                              state: PrivacyToken(String(describing: answer)))
            guard answer == .granted else { return .declined }
            notePermissionGranted()
            return .granted
        } catch {
            let summary = Self.permissionSummary(of: error)
            PrivacyLog.camera(.glasses, .permissionFailed, attempt: 1, ofAttempts: 1, error: summary)
            return .failed(summary)
        }
    }

    /// The cached flag is `ensurePermission()`'s fast path past iOS's prompt, so it is only set
    /// once iOS has said yes: a check alone does not ask iOS anything.
    private func notePermissionGranted() {
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized { permissionGranted = true }
    }

    /// An error from the permission calls as a summary that names its case.
    ///
    /// The generic ladder cannot do that for the SDK's errors: they describe themselves, so it
    /// keeps the type's name and the case's ordinal, and every failure reads "PermissionError".
    /// The case names are the SDK's own vocabulary and say nothing about the wearer.
    nonisolated static func permissionSummary(of error: Error) -> SafeErrorSummary {
        guard let permissionError = error as? PermissionError else { return SafeErrorSummary(error) }
        let name: String
        var category = SafeErrorSummary.Category.unknown
        switch permissionError {
        case .noDevice: name = "noDevice"
        case .noDeviceWithConnection: name = "noDeviceWithConnection"
        case .connectionError: name = "connectionError"; category = .cannotConnect
        case .metaAINotInstalled: name = "metaAINotInstalled"
        case .requestInProgress: name = "requestInProgress"
        case .requestTimeout: name = "requestTimeout"; category = .timedOut
        case .internalError: name = "internalError"
        @unknown default: return SafeErrorSummary(error)
        }
        return SafeErrorSummary(category: category, detail: PrivacyToken(name))
    }

    // MARK: - Persistent Session

    /// Last device list seen on the SDK's devices stream — lets the session bind to a known
    /// device (`SpecificDeviceSelector`) instead of asking `AutoDeviceSelector` for any
    /// "eligible" device, which throws `noEligibleDevice` during the discovery/wake window.
    private var knownDeviceIds: [String] = []
    private var devicesListenerToken: Any?
    /// The listed device whose link is connected, from the app's connection owner. Which of the
    /// known devices to bind is `CameraDeviceBinding`'s call: the list's order is not the link's.
    private var connectedDeviceId: () -> String? = { nil }

    func readConnectedDevice(from read: @escaping () -> String?) {
        connectedDeviceId = read
    }

    /// True while `startStreaming()`'s continuous mode owns the stream (live voice modes
    /// put the mic on the glasses concurrently) — drives the low-res contention floor in
    /// `ensureSession`. Discrete photo sessions leave it false.
    private var continuousStreamingIntent = false
    /// Resolution tier the current stream was actually built at (post-policy), so
    /// `startStreaming` can rebuild a photo-era low-res stream that would starve voice.
    private var activeStreamResolution: String?

    /// Ensure the persistent stream session exists. Creates it on first call.
    ///
    /// Plan FD P1: serialised. Four callers create or destroy the process-wide camera capability —
    /// a start's warm-up, a capture's session acquisition, the stall ladder and the reconnect
    /// ladder — and they used to be kept apart by booleans, which can only refuse, never wait. A
    /// second caller therefore either raced for the capability (`capabilityAlreadyActive`) or gave
    /// its work away. Now it queues, and finds the session already built when its turn comes.
    private func ensureSession() async throws {
        try await transitionLock.withLock { try await self.ensureSessionLocked() }
    }

    private func ensureSessionLocked() async throws {
        if streamSession != nil {
            // A stream is only as alive as the session it hangs off. A session that has stopped
            // under a parked stream (device-reported 2026-10-05: an `unexpectedError` half a
            // minute after a capture, then nothing for sixteen minutes) leaves a stream whose
            // `start()` fails at once, and the next capture spent its first attempt finding that
            // out. Anything short of stopped is left alone — a hold lifts on its own.
            guard let session = deviceSession,
                  session.state == .stopped || session.state == .stopping else { return }
            PrivacyLog.camera(.glasses, .staleSessionDropped,
                              state: PrivacyToken(String(describing: session.state)))
            await resetSessionLocked()
        }

        // Fresh attempt, fresh verdict: an error from a previous attempt must not abort this one.
        lastSessionError = nil

        // First call: start tracking the devices list, and give the listener a beat to
        // deliver the current snapshot before we pick a selector.
        if devicesListenerToken == nil {
            devicesListenerToken = Wearables.shared.addDevicesListener { [weak self] deviceIds in
                Task { @MainActor in self?.knownDeviceIds = deviceIds }
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        // DAT 0.7: DeviceSession owns the connection; Streams hang off it.
        //
        // Plan FD P1: a session that is still `.stopping` is awaited before it is dropped. This
        // used to look only for `.stopped`, so a session caught mid-teardown was *reused* — and a
        // new session created against a device whose previous one has not finished is exactly what
        // `sessionAlreadyExists` reports, the phantom the capture path already spends four
        // attempts waiting out.
        if let existing = deviceSession, existing.state == .stopped || existing.state == .stopping {
            await awaitSessionStopped(existing)
            deviceSession = nil
        }

        if deviceSession == nil {
            // Plan NC §7: leave the glasses a moment between one session and the next.
            await DeviceSessionCoordinator.shared.waitForGap()
            // Bind to the specific discovered device when we know it — field-proven more
            // reliable than AutoDeviceSelector for a device whose link is mid-wake — and, of
            // several, to the one whose link is connected.
            let binding = CameraDeviceBinding.choose(listed: knownDeviceIds,
                                                     connected: connectedDeviceId())
            if let id = binding.deviceId {
                PrivacyLog.camera(.glasses, .sessionBound, device: PrivateIdentifier(id),
                                  detail: PrivacyToken.caseName(of: binding),
                                  count: knownDeviceIds.count)
            }
            // One session per pair, lent by the coordinator and shared with the lens. A session of
            // the camera's own was refused (`sessionAlreadyExists`) while the lens held the glasses,
            // and refused the lens while the camera held them (build 705).
            guard let shared = try DeviceSessionCoordinator.shared.acquire(
                .camera, deviceId: binding.deviceId) as? DeviceSession else {
                throw CameraError.captureFailed
            }
            deviceSession = shared
        }

        guard let deviceSession else { throw CameraError.captureFailed }

        // Watch the session's error stream BEFORE starting it — the reason a session dies
        // during startup (update-required refusal, device drop) arrives there, and attaching
        // after the state check meant every early stop was an unexplained "stream not ready".
        watchSessionErrors(on: deviceSession)
        watchSessionState(on: deviceSession)

        if deviceSession.state != .started {
            do {
                // The lens may have started the shared session a moment ago; it is waited for
                // below, never started twice.
                if deviceSession.state != .starting { try deviceSession.start() }
            } catch {
                // BR P2: an update-required refusal must read as "go update", not a
                // generic failure.
                if let notice = DATCompatibilityMessage.message(for: error) {
                    compatibilityNotice = notice
                    debug("Camera: session refused (\(SafeErrorSummary(error)))")
                }
                if DATCompatibilityMessage.isSDKRefusal(error) { events.send(.sdkRefused) }
                throw error
            }
            let deadline = ContinuousClock.now + .seconds(20)
            let stoppedGraceEnd = ContinuousClock.now + .seconds(2)
            while ContinuousClock.now < deadline {
                if deviceSession.state == .started { break }
                // The SDK has already said why this session will not start. Waiting out the rest
                // of the window cannot change that, and the generic timeout that follows throws
                // away the only useful diagnostic — so stop here and carry the real error.
                if let sessionError = lastSessionError, deviceSession.state != .started {
                    PrivacyLog.camera(.glasses, .sessionStartAborted,
                                      state: PrivacyToken(String(describing: deviceSession.state)),
                                      error: SafeErrorSummary(sessionError))
                    throw sessionError
                }
                // .stopped inside the first moments can be the pre-transition resting state;
                // only treat it as terminal once the state machine has had time to move.
                if deviceSession.state == .stopped && ContinuousClock.now > stoppedGraceEnd { break }
                try await Task.sleep(nanoseconds: 300_000_000)
            }
        }

        guard deviceSession.state == .started else {
            PrivacyLog.camera(.glasses, .sessionNotStarted,
                              state: PrivacyToken(String(describing: deviceSession.state)))
            // Prefer the SDK's reason over "stream not ready" whenever there is one: the retry
            // loop's `sessionAttemptFailed` line and the error the caller finally sees should
            // both name what actually happened.
            if let sessionError = lastSessionError { throw sessionError }
            throw CameraError.streamNotReady
        }

        // Continuous streaming in the live voice modes runs alongside glasses-mic audio;
        // the policy floors "low" to "medium" there so video can't starve the voice link
        // off the shared Bluetooth radio (see `StreamConfigPolicy`).
        let requestedResolution = stallTierOverride ?? Config.cameraResolution
        let effectiveResolution = StreamConfigPolicy.effectiveResolution(
            requested: requestedResolution,
            // A camera being prepared runs while the wearer talks, so it gets the same floor.
            concurrentGlassesVoice: continuousStreamingIntent || capturePreparation != nil
        )
        if effectiveResolution != requestedResolution {
            PrivacyLog.camera(.glasses, .resolutionFloored,
                              resolution: PrivacyToken(effectiveResolution))
            debug("Camera: low-res floored to medium while voice is on the glasses")
        }
        let resolution: StreamingResolution = {
            switch effectiveResolution {
            case "low": return .low
            case "medium": return .medium
            default: return .high
            }
        }()
        let fps = UInt(Config.cameraFrameRate)
        // EO P1: the tier the SDK resolves is the only number that matters, and until now no log
        // has ever carried it — `capabilityCreated` reports the *label*. Record what all three
        // tiers actually are on this SDK and device, and which one was asked for.
        for tier in StreamingResolution.allCases {
            let size = tier.videoFrameSize
            PrivacyLog.camera(.glasses, .tierResolved,
                              detail: PrivacyToken(tier == resolution ? "requested" : "available"),
                              resolution: PrivacyToken(String(describing: tier)),
                              width: Int(size.width), height: Int(size.height))
        }
        // EO P1: hvc1 by default. Raw pixels do not fit the link, so the ladder steps the source
        // down and the delivered rate sags no matter what was asked for; compressed frames are
        // decoded in-process by `GlassesFramePipeline`.
        let codec = StreamCodecPolicy.videoCodec(for: Config.cameraCodec)
        guard let camera = try deviceSession.addCamera(
            config: MWDATCamera.StreamConfiguration(
                videoCodec: codec,
                resolution: resolution,
                frameRate: fps
            )
        ) else {
            throw CameraError.streamNotReady
        }
        cameraCapability = camera
        streamSession = camera.stream
        activeStreamResolution = effectiveResolution
        lastCodec = PrivacyToken.caseName(of: codec)
        attachListeners(to: camera.stream)
        // (session error watcher already attached above, before start)
        PrivacyLog.camera(.glasses, .capabilityCreated,
                          detail: PrivacyToken.caseName(of: codec),
                          resolution: PrivacyToken(effectiveResolution), frameRate: Int(fps))
    }

    /// BR P2: device-level errors (incl. `.datAppOnTheGlassesUpdateRequired`) arrive on the
    /// DeviceSession's error stream — the camera Stream's errorPublisher never carries them.
    private func watchSessionErrors(on session: DeviceSession) {
        sessionErrorTask?.cancel()
        sessionErrorTask = Task { [weak self] in
            for await error in session.errorStream() {
                guard let self, !Task.isCancelled else { return }
                PrivacyLog.camera(.glasses, .sessionError, error: SafeErrorSummary(error))
                // DAT 1.0: an advisory (`.dwaOutOfStuRange`) arrives here too, but the session
                // carries on. Recording it as `lastSessionError` would make the start wait throw
                // it as the reason a perfectly healthy start "failed".
                if DATCompatibilityMessage.advisory(for: error) != nil {
                    self.debug("Camera: compatibility advisory (\(SafeErrorSummary(error)))")
                    continue
                }
                self.lastSessionError = error
                if let notice = DATCompatibilityMessage.message(for: error) {
                    self.compatibilityNotice = notice
                    self.debug("Camera: session ended (\(SafeErrorSummary(error)))")
                }
                // HX P1: this one is not a notice for the next cycle to clear. The glasses refuse
                // the build, so the coordinator stops asking them for the rest of the process.
                if DATCompatibilityMessage.isSDKRefusal(error) { self.events.send(.sdkRefused) }
            }
        }
    }

    /// Plan HJ P1 — log the device session's own state, beside the presence and the codec.
    ///
    /// Drives nothing. The ladder hears a stream `.stopped`; whether a session can end *without*
    /// one on DAT 1.0 is unverified, and this line is what a device session reads to find out.
    /// The stream finishes by itself once the session reaches `.stopped`.
    private func watchSessionState(on session: DeviceSession) {
        sessionStateTask?.cancel()
        sessionStateTask = Task { [weak self] in
            for await state in session.stateStream() {
                guard let self, !Task.isCancelled else { return }
                PrivacyLog.camera(.glasses, .sessionStateChanged,
                                  state: PrivacyToken(String(describing: state)),
                                  phase: PrivacyToken(self.presence.rawValue), codec: self.lastCodec)
            }
        }
    }

    /// What the device session last said, classified for the stream-end table. A refusal for
    /// compatibility is its own answer (`DATCompatibilityMessage` words both kinds), because no
    /// unlock fixes it.
    private var sessionFailure: StreamEndRecoveryPolicy.SessionFailure? {
        guard let error = lastSessionError as? DeviceSessionError else { return nil }
        if let notice = DATCompatibilityMessage.message(for: error) {
            return .compatibilityRefusal(notice: notice)
        }
        return .classified(CameraErrorPolicy.retryDisposition(for: error))
    }

    /// The SDK's stream states, mapped onto the pure policy's table. One mapping, used by both the
    /// state listener and the start-side wait, so the two can never read the same state differently.
    private static func mapped(_ state: MWDATCamera.StreamState) -> CameraStreamStatePolicy.StreamState? {
        switch state {
        case .streaming:        return .streaming
        case .paused:           return .paused
        case .stopped:          return .stopped
        case .starting:         return .starting
        case .stopping:         return .stopping
        case .waitingForDevice: return .waitingForDevice
        @unknown default:       return nil
        }
    }

    /// Attach all publishers to the session (state, video frames, photo data, errors).
    private func attachListeners(to session: MWDATCamera.Stream) {
        var frameCount = 0
        // Plan FD P1: everything installed before this line is stale from here on. The bag's
        // cancellation is async, so the generation — not the cancel — is what actually stops a
        // callback from the previous stream acting on this one.
        let generation = listenerGeneration.rotate()
        // EO P1: the size the app actually receives, logged on the first frame and whenever it
        // changes. The SDK's ladder can step the source down mid-stream, and until now the only
        // size in any log was the tier *label* we asked for.
        var lastLoggedFrameSize: CGSize = .zero
        // HW P1: whether this stream was streaming at the last state it reported, so the link
        // probe is marked on the way into `.streaming` and not again on a repeat of it.
        var wasStreaming = false

        session.statePublisher.listen { [weak self] state in
            Task { @MainActor in
                guard let self, self.listenerGeneration.accepts(generation) else { return }
                PrivacyLog.camera(.glasses, .streamState,
                                  state: PrivacyToken(String(describing: state)))
                guard let mapped = Self.mapped(state) else { return }
                // How long a pause has stood, for the start-side wait. Recorded before the
                // decision below because it is a fact about the stream, not about what we want.
                self.pausedSince = mapped == .paused ? (self.pausedSince ?? Date()) : nil
                // HW P1: a fact about the stream too. Nothing below depends on it.
                if (mapped == .streaming) != wasStreaming {
                    wasStreaming = mapped == .streaming
                    if wasStreaming {
                        self.beginTransportObservation(generation: generation)
                    } else {
                        self.endTransportObservation()
                    }
                }

                // Warmup and stall recovery both stop the stream on purpose with these listeners
                // still attached, so their `.stopped`s are ours and map to `.waiting`. That also
                // means `isStreaming` now stays TRUE across a successful stall recovery, which is
                // the point: the old flat `.stopped` cleared it, nothing ever set it back (
                // `recoverFromStall` assumes it is still true), and `startStallDetection`'s
                // `guard self.isStreaming` therefore went permanently false after the first
                // recovery — the detector silently disarmed itself. The failure path in
                // `recoverFromStall` still clears the flag explicitly, so a recovery that really
                // fails is still reported.
                switch CameraStreamStatePolicy.decide(
                    state: mapped,
                    streamingIntended: self.continuousStreamingIntent,
                    transitionIsOurs: self.ownsStreamTransition) {
                case .streaming:
                    self.events.send(.status(.streaming))
                    // A healthy stream clears the verdict the retry gate reads. Without this the
                    // last error of an episode the stream recovered from — a fold that was undone,
                    // a permission that was granted on the second ask — would still be sitting
                    // there hours later, ready to stop the ladder for an unrelated drop.
                    self.lastStreamError = nil
                    // HJ P1: the session's verdict goes with it, now that the ladder reads it too.
                    self.lastSessionError = nil
                    // A stream that reached `.streaming` has no reason left to be waiting. The
                    // first *picture* is what makes it `ready` — until one arrives the coordinator
                    // reports "awaiting first frame", which is the honest gap this used to hide.
                    self.report(waitReason: nil)
                    if self.isReconnecting {
                        self.finishReconnect()
                    } else if StreamPausePolicy.restoresStreamingClaim(
                        streamingIntended: self.continuousStreamingIntent,
                        alreadyStreaming: self.isStreaming,
                        transitionIsOurs: self.ownsStreamTransition) {
                        // Plan FD P1. The SDK resumed the stream itself — a temple tap, the
                        // glasses going back on. With the old `start()` nudge gone this is the
                        // only way back, and nothing used to act on it: `isStreaming` stayed
                        // false for the rest of the session while frames flowed, which also left
                        // the stall detector disarmed (it guards on exactly that flag) and the UI
                        // saying the camera was waiting.
                        PrivacyLog.camera(.glasses, .streamResumedBySDK)
                        self.restoreStreamingClaim()
                    }
                case .waiting:
                    self.events.send(.status(.waiting))
                    // FD P0: `.waiting` is four situations wearing one word. Say which one, from
                    // the state the SDK actually reported.
                    switch mapped {
                    case .stopping: self.report(waitReason: .stopping)
                    case .paused: self.report(waitReason: .paused)
                    default: self.report(waitReason: .connecting)
                    }
                case .stopped:
                    self.events.send(.status(.stopped))
                    self.report(waitReason: nil)
                    self.isStreaming = false
                    self.events.send(.streamingChanged(false))
                case .stoppedWhileWanted(let notice):
                    // The stream died under a session we still want. Reporting `.stopped` here
                    // would be honest about the wire and wrong about the app: a reconnect is
                    // already being scheduled, so the UI must read as connecting, not dead.
                    PrivacyLog.camera(.glasses, .streamStoppedWhileWanted)
                    self.isStreaming = false
                    self.events.send(.streamingChanged(false))
                    // HJ P1: a parked camera waits for the app to come back to the front. A stray
                    // `.stopped` here must not start a second ladder behind the wearer's back.
                    guard !self.isParked else {
                        self.events.send(.status(.stopped))
                        return
                    }
                    self.streamEndedWhileWanted(trigger: .streamStopped, notice: notice)
                case .pausedWhileWanted(let decisionNotice):
                    // A paused stream is not streaming, whatever the button says. Since DAT 0.9 a
                    // doff lands here, so this is the state a wearer can actually fix — say so and
                    // stop claiming to stream.
                    //
                    // Plan FD P1: and then **wait**. This used to call `streamSession?.start()`
                    // immediately. There is no documented same-session resume in the pinned SDK —
                    // `Stream` offers start/stop and nothing else — and every recorded cause of a
                    // pause (temple-tap hold, doff, folded hinges) is cleared by the wearer, not
                    // by an API call. The paused session, its listeners and the camera capability
                    // are all kept exactly as they are; the SDK's own resume is what brings it
                    // back, and the `.streaming` row above is what acts on it.
                    PrivacyLog.camera(.glasses, .streamPausedWhileWanted)
                    self.isStreaming = false
                    self.events.send(.streamingChanged(false))
                    self.events.send(.status(.waiting))
                    self.report(waitReason: .paused)
                    switch StreamPausePolicy.response(streamingIntended: true) {
                    case .awaitSDKResume(let notice):
                        self.events.send(.transientNotice(notice))
                    case .staySilent:
                        // Unreachable under `.pausedWhileWanted`, which is by definition a wanted
                        // stream; spelled out rather than defaulted so the table stays readable.
                        self.events.send(.transientNotice(decisionNotice))
                    }
                }
            }
        }.store(in: streamListenerBag)

        // EO P1: the decoder and the liveness clocks live off the main actor, in the pipeline.
        // Captured by value so the listener never touches `self` before it hops.
        let pipeline = framePipeline
        session.videoFramePublisher.listen { [weak self] frame in
            // Runs on the SDK's delivery thread, and everything expensive stays here.
            // `makeUIImage()` copies the pixel data out of the VideoToolbox buffer pool right
            // away, preventing VT pool exhaustion if the buffer were held across an async
            // boundary; a compressed sample is decoded inline instead, and either way what
            // crosses to the main actor is a finished picture — plus whether that picture is new
            // or the last good one handed over again while the decoder waits for a keyframe.
            let picture = pipeline.picture(for: frame)
            Task { @MainActor in
                // A picture from a stream that has since been replaced is not a view of anything
                // that exists: it would refresh the freshness clock and the cached still for a
                // camera that is gone.
                guard let self, self.listenerGeneration.accepts(generation),
                      let image = picture.image else { return }
                frameCount += 1
                // Only a fresh picture makes the frame clock fresh. The app still sees the held
                // image — that is the point of holding one — but `lastFrameTime` also gates the
                // photo-capture fallback, and stamping it here would let that fallback hand over
                // a picture as old as the encoder's keyframe interval while looking seconds new.
                if picture.isFresh {
                    self.lastFrameTime = Date()
                    self.latestFrameArrivedAt = Date()
                    self.freshPictureCount += 1
                    self.framelessStallRecoveries = 0
                    self.deliveryMeter.pictureDelivered(
                        width: Int(image.size.width * image.scale),
                        height: Int(image.size.height * image.scale),
                        at: self.lastFrameTime)
                    // A picture just came out of the pipeline, so whatever the stall detector or
                    // the state listener last reported as a reason for not delivering has ended.
                    // Only a *fresh* one clears it: a held frame is the decoder still waiting.
                    self.report(waitReason: nil)
                }
                self.latestFrame = image
                if frameCount <= 3 || frameCount % 30 == 0 || image.size != lastLoggedFrameSize {
                    lastLoggedFrameSize = image.size
                    PrivacyLog.camera(.glasses, .frameReceived,
                                      width: Int(image.size.width),
                                      height: Int(image.size.height), count: frameCount)
                }
                self.events.send(.frame(image, fresh: picture.isFresh))
            }
        }.store(in: streamListenerBag)

        session.photoDataPublisher.listen { [weak self] photoData in
            Task { @MainActor in
                guard let self, self.listenerGeneration.accepts(generation) else { return }
                self.handlePhotoData(photoData)
            }
        }.store(in: streamListenerBag)

        session.errorPublisher.listen { [weak self] error in
            Task { @MainActor in
                // An error raced out of a stream we already replaced describes that stream, not
                // this one — and it would otherwise abort this stream's warm-up and stop this
                // stream's reconnect ladder.
                guard let self, self.listenerGeneration.accepts(generation) else { return }
                let message = CameraErrorPolicy.message(for: error)
                PrivacyLog.camera(.glasses, .streamError, error: SafeErrorSummary(error))
                self.debug("Camera error: \(CameraErrorPolicy.token(for: error))")
                self.lastStreamError = error

                // Device-traced 2026-08-23: this copy already said exactly what was wrong
                // ("hinges are closed", "too hot", "battery is too low") and went only to the log
                // unless a photo capture happened to be pending. During streaming the wearer saw
                // the glasses flash amber and the app say nothing. The message is the whole point
                // of mapping the error — surface it.
                self.events.send(.transientNotice(message))

                // Fail a pending capture fast on a terminal error (hinges closed, thermal/battery
                // shutdown, device gone) instead of waiting out its timeout. No queued photo is
                // coming after one of these, so the ledger forgets the late ones too.
                if CameraErrorPolicy.abortsCapture(error),
                   let token = self.photoLedger.aborted(),
                   let cont = self.takePhotoContinuation(for: token) {
                    if let fallback = self.latestFrameAsJPEG(askedAt: self.photoAskedAt) {
                        PrivacyLog.camera(.glasses, .captureFallbackUsed)
                        cont.resume(returning: fallback)
                    } else {
                        cont.resume(throwing: CameraError.captureFailed)
                    }
                }
            }
        }.store(in: streamListenerBag)
    }

    /// Wait for the session to reach `.streaming` state, starting it if necessary.
    ///
    /// Returns whether a first frame arrived before the deadline. With `requireFreshFrame`, only a
    /// picture delivered *during this wait* counts. That is what a start or a stall rebuild needs
    /// to know. Without it, the cached `latestFrame` from an earlier stream satisfies the wait at
    /// once, and a rebuild was reported recovered, with its stall clock restarted, before the new
    /// stream had sent anything (device-traced 2026-09-25). The photo path keeps the old reading:
    /// it only needs the stream up, and its fallback handles a missing frame.
    @discardableResult
    private func waitForStreaming(
        timeout: TimeInterval = StreamRecoveryPolicy.warmupTimeout,
        requireFreshFrame: Bool = false
    ) async throws -> Bool {
        guard let session = streamSession else { throw CameraError.captureFailed }
        // Only errors from THIS attempt may abort it.
        lastStreamError = nil
        let freshPicturesBefore = freshPictureCount

        // Wait for streaming state. During a cold start the stream bounces through `.stopped`
        // (device-traced: ~15-18 s of `.stopped`/`.waitingForDevice` churn before `.streaming`),
        // so a transient `.stopped` is NOT terminal — nudge `start()` again a few times before
        // giving up.
        //
        // Plan FD P1: `.paused` no longer travels with `.stopped`. A paused stream is a hold the
        // system imposed — temple tap, doff, folded hinges — and the pinned SDK offers nothing to
        // lift it, so a nudge into one is a competing restart that cannot work. The comment this
        // replaces claimed `.paused` was where a one-off capture parks the stream; it is not.
        // `pauseStreamAfterCapture()` calls `Stream.stop()`, so a parked stream sits at `.stopped`
        // and still gets its start. `StreamPausePolicy` owns the whole table.
        var nudges = 0
        var pausedAt: Date?
        let deadline = ContinuousClock.now + .seconds(timeout)
        warmup: while ContinuousClock.now < deadline {
            // An unrecognised state is churn, not a verdict: wait it out under the timeout.
            let state = Self.mapped(session.state) ?? .starting
            pausedAt = state == .paused ? (pausedAt ?? pausedSince ?? Date()) : nil
            let action = StreamPausePolicy.warmupAction(
                state: state,
                pausedFor: pausedAt.map { Date().timeIntervalSince($0) },
                nudgesUsed: nudges)
            if action == .ready { break warmup }
            // A start that already failed will not be rescued by more nudges or more waiting —
            // the stream needs rebuilding, and only the caller can do that. Without this, a dead
            // start spends the whole timeout going through the motions.
            if let error = lastStreamError, CameraErrorPolicy.abortsWarmup(error) {
                PrivacyLog.camera(.glasses, .warmupAborted, error: SafeErrorSummary(error))
                throw CameraError.streamNotReady
            }
            switch action {
            case .ready, .wait:
                break
            case .nudgeStart(let attempt):
                nudges = attempt
                PrivacyLog.camera(.glasses, .warmupNudged, attempt: attempt,
                                  ofAttempts: StreamPausePolicy.maxColdStartNudges)
                session.start()  // DAT 0.8.0+: Stream.start() is synchronous
            case .giveUp(.pauseHeld):
                // Nothing this start can do lifts a hold, and sitting out the rest of the
                // twenty-second timeout only delays the honest answer. The wearer already has the
                // notice that names the move that does lift it.
                PrivacyLog.camera(.glasses, .pauseHeldDuringStart,
                                  seconds: pausedAt.map { Date().timeIntervalSince($0) })
                throw CameraError.streamNotReady
            case .giveUp(.nudgesSpent):
                PrivacyLog.camera(.glasses, .warmupSessionStopped)
                throw CameraError.streamNotReady
            }
            try await Task.sleep(nanoseconds: 500_000_000)
        }

        if session.state != .streaming {
            throw CameraError.streamNotReady
        }

        // Wait for the first video frame to actually arrive — the state becomes
        // .streaming before data flows, and capturePhoto won't work until then.
        PrivacyLog.camera(.glasses, .streamingReached)
        while ContinuousClock.now < deadline {
            let frameArrived = requireFreshFrame
                ? freshPictureCount > freshPicturesBefore
                : latestFrame != nil
            if frameArrived { return true }
            try await Task.sleep(nanoseconds: 200_000_000)
        }

        // Even if no frame arrived, let the caller proceed (fallback will handle it)
        PrivacyLog.camera(.glasses, .firstFrameTimedOut)
        return false
    }

    // MARK: - Photo Capture

    /// Bring the session up, waiting out the windows in which a healthy pair cannot be reached.
    ///
    /// Shared by the first start of a capture and the rebuild after a failed warm-up. The rebuild
    /// used to get a single try with no wait, so a session the glasses refused in the first second
    /// back from the background ended the capture there (device-reported 2026-10-05), in exactly
    /// the window the first start is given twelve seconds to sit out.
    private func ensureSessionWithRetry() async throws {
        // The DAT link drops when the glasses idle (battery saving) and discovery lags app
        // launch by seconds — a session created in that window throws noEligibleDevice
        // ("all discovered devices are powered off or disconnected") even though the glasses
        // are registered and on the user's face. Live-traced: discovery failed at +0.3s after
        // launch, link up at +4.7s. Retry with backoff (~12s window) while the link returns.
        var sessionError: Error?
        var firstError: Error?
        // Fresh cycle, fresh verdict — a stale notice from before a glasses update must not
        // abort attempts that could now succeed (the watcher re-sets it if still true). A refusal
        // of this build is the exception and is not kept here: the coordinator latches it
        // (`SDKRefusalLatch`), keeps its notice through this clear, and does not call again.
        compatibilityNotice = nil
        for attempt in 1...4 {
            do {
                try await ensureSession()
                sessionError = nil
                break
            } catch {
                if firstError == nil { firstError = error }
                sessionError = error
                PrivacyLog.camera(.glasses, .sessionAttemptFailed, attempt: attempt,
                                  ofAttempts: 4, error: SafeErrorSummary(error))
                // A compatibility refusal (outdated glasses-side DAT app / firmware) arrives on
                // the session error stream and kills the session before .started. Retrying can
                // never succeed — stop churning and surface the actionable update message.
                if let notice = compatibilityNotice {
                    PrivacyLog.camera(.glasses, .incompatibleDevice)
                    throw CameraError.incompatible(notice)
                }
                if let reason = DeviceSessionFailureReason(error),
                   attempt >= reason.maximumStartAttempts {
                    await resetSession()
                    throw CameraError.sessionUnavailable(reason)
                }
                if Self.isSessionAlreadyExists(error) {
                    // The phantom is a glasses-side session still tearing down — either our
                    // own previous one, or one LEAKED by a killed/reinstalled app instance
                    // (nothing ever stops it; the glasses hold it until their own timeout).
                    // Resetting again re-poisons the window — just wait it out.
                    if attempt < 4 {
                        try? await Task.sleep(nanoseconds: UInt64(attempt) * 3_000_000_000)
                    }
                } else {
                    await resetSession()
                    if attempt < 4 {
                        try? await Task.sleep(nanoseconds: UInt64(attempt) * 2_000_000_000)
                    }
                }
            }
        }
        if let finalError = sessionError {
            // Surface the FIRST error (the root cause), not the Nth "already exists"
            // collision that our own retry teardown caused — unless the first error IS the
            // busy session, which gets the actionable message.
            let rootError = firstError ?? finalError
            if Self.isSessionAlreadyExists(rootError) || Self.isSessionAlreadyExists(finalError) {
                throw CameraError.sessionBusy
            }
            throw DeviceSessionFailureReason.recoveryError(rootError)
        }
    }

    /// Capture a photo from the glasses camera. Returns JPEG data.
    ///
    /// NOTE (device-reported, unverified here): `capturePhoto` also works on a stream that
    /// was added but never `start()`ed, and capturing on a *streaming* stream has been
    /// reported to race the frame flow and trip the glasses-side frame-stall watchdog.
    /// Our start-then-capture path is field-traced and carries the frame fallback, so it
    /// stays; if captures ever start stalling the stream, try the no-start discrete path
    /// before reaching for bigger hammers.
    func capturePhoto() async throws -> Data {
        let askedAt = Date()
        try await waitForFullSizePhoto()
        isCaptureInProgress = true
        ordinaryCaptures += 1
        defer {
            isCaptureInProgress = false
            ordinaryCaptures -= 1
        }
        try await bringStreamUpForCapture()

        // Hold the slot: an earlier capture's photo still owed would answer this one (see
        // `PhotoCaptureLedger`). Wait a bounded time for it; if it is still owed, ask for nothing
        // and use a fresh frame.
        let photoData: Data
        switch await waitForOwedPhotos() {
        case .clear(let held):
            // An earlier capture that finished during the wait may have parked the stream.
            if held { try? await waitForStreaming() }
            do {
                photoData = try await requestPhoto(askedAt: askedAt)
            } catch let error as CameraError {
                // Plan PF: nothing had arrived since the wearer asked. With the camera running, the
                // next frame is a moment away, and it is the view they asked about.
                guard let next = await nextFrameAsJPEG(askedAt: askedAt) else { throw error }
                PrivacyLog.camera(.glasses, .captureFallbackUsed, bytes: next.count)
                photoData = next
            }
        case .stillOwed:
            PrivacyLog.camera(.glasses, .captureHoldFallback,
                              count: photoLedger.latePhotosOwed(at: Date()))
            guard let fallback = await nextFrameAsJPEG(askedAt: askedAt) else { throw CameraError.captureFailed }
            PrivacyLog.camera(.glasses, .captureFallbackUsed, bytes: fallback.count)
            photoData = fallback
        }

        // Keep the session WARM after capture instead of tearing it down immediately
        // (device-traced: the glasses-side teardown lags the app-side stop, so the next
        // capture's createSession collided with the dying session — "A session already
        // exists for this device" — while long-lived preview sessions never hit it).
        // Battery is protected by the idle timer: teardown happens after a quiet minute,
        // and back-to-back photos skip the multi-second session cold-start entirely.
        // The *stream* is paused rather than left running, which is the battery half of that
        // trade without giving up the warm session.
        if !isStreaming && !continuousStreamingIntent {
            pauseStreamAfterCapture()
            scheduleIdleTeardown()
        }

        PrivacyLog.camera(.glasses, .photoCaptured, bytes: photoData.count)
        return photoData
    }

    // MARK: - Getting ready for a photo (Plan OD P4)

    func prepareForCapture() {
        guard capturePreparation == nil, !isTakingFullSizePhoto, ordinaryCaptures == 0 else { return }
        PrivacyLog.camera(.glasses, .capturePreparing)
        let startedAt = ContinuousClock.now
        capturePreparation = Task { [weak self] in
            guard let self else { throw CancellationError() }
            // Read, never asked for: asking leaves for Meta AI in the middle of the question. The
            // capture asks, as it always has.
            guard await self.cameraPermission(asking: false).isGranted, self.permissionGranted else {
                throw CameraError.permissionNotRequested
            }
            try Task.checkCancellation()
            do {
                try await self.bringStreamUp()
            } catch {
                PrivacyLog.camera(.glasses, .capturePreparationFailed, error: SafeErrorSummary(error))
                throw error
            }
            PrivacyLog.camera(.glasses, .capturePrepared,
                              seconds: (ContinuousClock.now - startedAt) / .seconds(1))
        }
        preparationExpiry = Task { [weak self] in
            try? await Task.sleep(for: CapturePreparationPolicy.unusedLimit)
            guard let self, !Task.isCancelled else { return }
            self.endCapturePreparation()
        }
    }

    func endCapturePreparation() {
        preparationExpiry?.cancel()
        preparationExpiry = nil
        guard let preparation = capturePreparation else { return }
        capturePreparation = nil
        preparation.cancel()
        Task { [weak self] in
            // A start that is still climbing lets go first, so what it brings up is put away too.
            _ = await preparation.result
            guard let self, self.capturePreparation == nil else { return }
            self.putAwayUnusedCamera()
        }
    }

    private var photosUnderWay: Int { max(ordinaryCaptures, isCaptureInProgress ? 1 : 0) }

    /// Park a camera that came up for a photo nobody is taking any more, as a finished capture
    /// does: the video stops and the session goes after its idle minute.
    ///
    /// - Parameter abandoning: the captures that are themselves giving up, so not a reason to keep it.
    private func putAwayUnusedCamera(abandoning: Int = 0) {
        guard CapturePreparationPolicy.putsAway(
            streamWanted: isStreaming || continuousStreamingIntent,
            photosUnderWay: photosUnderWay - abandoning) else { return }
        pauseStreamAfterCapture()
        if deviceSession != nil { scheduleIdleTeardown() }
    }

    /// What every capture needs first: the camera a preparation brought up, else one brought up now.
    private func bringStreamUpForCapture() async throws {
        guard let preparation = capturePreparation else { return try await bringStreamUp() }
        preparationExpiry?.cancel()
        preparationExpiry = nil
        // The wearer stopping the turn stops this wait at once, and leaves nothing running.
        let outcome = await withTaskCancellationHandler {
            await preparation.result
        } onCancel: {
            preparation.cancel()
        }
        // Another capture may have waited for the same preparation.
        if capturePreparation == preparation { capturePreparation = nil }
        if Task.isCancelled {
            putAwayUnusedCamera(abandoning: 1)
            throw CancellationError()
        }
        var failure: Error?
        if case .failure(let error) = outcome { failure = error }
        switch CapturePreparationPolicy.next(after: failure) {
        case .fail:
            if let failure { throw failure }
        case .takePhoto, .bringUp:
            // Also after a preparation that worked: it returns at once with the video running, and
            // starts it again if the glasses stopped it while the wearer was talking.
            try await bringStreamUp()
        }
    }

    /// Permission, session and a running stream.
    private func bringStreamUp() async throws {
        // Cleared as well as cancelled: a cancelled task that is still referenced would keep
        // counting towards `scheduledWorkCount`, which is meant to be the truth about what is armed.
        idleTeardownTask?.cancel()   // a capture during the idle grace keeps the session
        idleTeardownTask = nil

        try await ensurePermission()

        try await ensureSessionWithRetry()

        // Wait for stream to be ready (start if needed). Both attempts get the full warmup window
        // — see `StreamRecoveryPolicy.warmupTimeout` for why a shortened first attempt punished
        // healthy cold starts instead of broken ones.
        var lastError: Error?
        for attempt in 1...2 {
            do {
                try await waitForStreaming()
                lastError = nil
                break
            } catch {
                PrivacyLog.camera(.glasses, .waitAttemptFailed, attempt: attempt,
                                  ofAttempts: 2, error: SafeErrorSummary(error))
                lastError = error
                if Task.isCancelled {
                    // Nobody wants this photo any more. Rebuilding for it would leave a camera
                    // running with nothing to put it away.
                    putAwayUnusedCamera(abandoning: min(photosUnderWay, 1))
                    throw CancellationError()
                }
                if attempt < 2 {
                    // Reset session and retry
                    await resetSession()
                    try await ensureSessionWithRetry()
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        }
        if let error = lastError { throw error }
    }

    private enum OwedPhotoWait {
        /// Nothing is owed: ask. `held` says whether the capture had to wait for that.
        case clear(held: Bool)
        /// An earlier photo is still owed after the wait: ask for nothing.
        case stillOwed
    }

    /// Wait up to `PhotoCaptureLedger.holdWait` for every owed photo to land (or be cleared by an
    /// SDK error).
    private func waitForOwedPhotos() async -> OwedPhotoWait {
        guard photoLedger.mustHold(at: Date()) else { return .clear(held: false) }
        PrivacyLog.camera(.glasses, .captureHeld, count: photoLedger.latePhotosOwed(at: Date()))
        let deadline = Date().addingTimeInterval(PhotoCaptureLedger.holdWait)
        while Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if !photoLedger.mustHold(at: Date()) { return .clear(held: true) }
        }
        return photoLedger.mustHold(at: Date()) ? .stillOwed : .clear(held: true)
    }

    /// Ask the glasses for one photo and wait for it, with the video-frame fallback on a refusal
    /// or a timeout. Called once `waitForOwedPhotos()` says nothing is owed; should another
    /// capture have asked in the meantime, `issue` refuses and this falls back to a frame rather
    /// than queue a second request behind it.
    private func requestPhoto(askedAt: Date) async throws -> Data {
        guard let session = streamSession else { throw CameraError.captureFailed }
        photoAskedAt = askedAt
        return try await withCheckedThrowingContinuation { continuation in
            guard let token = self.photoLedger.issue(at: Date()) else {
                if let fallback = self.latestFrameAsJPEG(askedAt: askedAt) {
                    PrivacyLog.camera(.glasses, .captureFallbackUsed, bytes: fallback.count)
                    continuation.resume(returning: fallback)
                } else {
                    continuation.resume(throwing: CameraError.captureFailed)
                }
                return
            }
            self.photoContinuation = continuation

            PrivacyLog.camera(.glasses, .captureRequested)
            let success = session.capturePhoto(format: .jpeg)
            if !success {
                self.photoLedger.rejected(token)
                self.photoContinuation = nil
                // capturePhoto returned false — fall back to latest video frame
                if let fallback = self.latestFrameAsJPEG(askedAt: askedAt) {
                    PrivacyLog.camera(.glasses, .captureRejected, bytes: fallback.count)
                    continuation.resume(returning: fallback)
                } else {
                    continuation.resume(throwing: CameraError.captureFailed)
                }
                return
            }

            // Time out — fall back to the latest video frame. The timer resolves only its own
            // capture: a later capture that is pending when this fires is not this one.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(PhotoCaptureLedger.captureTimeout))
                guard let self, self.photoLedger.timedOut(token),
                      let cont = self.takePhotoContinuation(for: token) else { return }
                if let fallback = self.latestFrameAsJPEG(askedAt: askedAt) {
                    PrivacyLog.camera(.glasses, .captureTimedOut, bytes: fallback.count)
                    cont.resume(returning: fallback)
                } else {
                    PrivacyLog.camera(.glasses, .captureTimedOut)
                    cont.resume(throwing: CameraError.timeout)
                }
            }
        }
    }

    /// The waiting continuation, taken out of its slot, for the capture the ledger just resolved.
    /// The ledger has already cleared `token` as pending, so nothing else can take it.
    private func takePhotoContinuation(for token: PhotoCaptureLedger.Token) -> CheckedContinuation<Data, Error>? {
        let continuation = photoContinuation
        photoContinuation = nil
        return continuation
    }

    /// The SDK's one-session-per-device refusal — matched on the message because the thrown
    /// error type differs between the create and start paths.
    nonisolated private static func isSessionAlreadyExists(_ error: Error) -> Bool {
        String(describing: error).localizedCaseInsensitiveContains("already exists")
            || error.localizedDescription.localizedCaseInsensitiveContains("already exists")
    }

    /// Tear the session down after a minute of camera idleness (cancelled and re-armed by
    /// each capture; cancelled outright when explicit streaming starts).
    private var idleTeardownTask: Task<Void, Never>?
    private static let sessionIdleGrace: Duration = .seconds(60)

    /// Stop the stream but keep the session, after a one-off capture.
    ///
    /// `latestFrame` is deliberately **kept**. It is a cached still, not stream state, and three
    /// things read it after a capture: the photo-capture timeout fallback
    /// (`latestFrameAsJPEG()`), `waitForStreaming`'s first-frame wait, and — the one that bites
    /// silently — the recording/broadcast start paths, which derive the encoder's output size and
    /// therefore its bitrate from `latestFrame?.size`, falling back to a hardcoded 720×1280.
    /// Clearing it here would send "photo, then record" back to that constant, which is precisely
    /// what deriving the bitrate from the picture was meant to stop.
    private func pauseStreamAfterCapture() {
        // Discrete-capture parking only. The caller already checks this, and it is checked again
        // here because the `.stopped` this provokes is indistinguishable on the wire from a real
        // drop: `continuousStreamingIntent` is the ONLY thing that tells them apart, so a stray
        // call would schedule a reconnect for a stream nobody wanted running.
        guard !continuousStreamingIntent else { return }
        guard let session = streamSession else { return }
        switch session.state {
        case .stopped, .stopping:
            return
        default:
            session.stop()
            lastFrameTime = .distantPast
            PrivacyLog.camera(.glasses, .streamPausedAfterCapture)
        }
    }

    private func scheduleIdleTeardown() {
        idleTeardownTask?.cancel()
        idleTeardownTask = Task { [weak self] in
            try? await Task.sleep(for: Self.sessionIdleGrace)
            guard let self, !Task.isCancelled else { return }
            self.idleTeardownTask = nil
            guard !self.isStreaming, !self.isCaptureInProgress else { return }
            PrivacyLog.camera(.glasses, .idleTeardown)
            await self.resetSession()
        }
    }

    private func handlePhotoData(_ photoData: PhotoData) {
        switch photoLedger.photoArrived(at: Date()) {
        case .answers(let token):
            guard let continuation = takePhotoContinuation(for: token) else {
                PrivacyLog.camera(.glasses, .photoUnexpected)
                return
            }
            PrivacyLog.camera(.glasses, .photoReceived, bytes: photoData.data.count)
            continuation.resume(returning: photoData.data)
        case .drainedLate:
            // Its capture already used a frame. Handing it to a later capture would describe the
            // scene from seconds ago, so it is dropped here.
            PrivacyLog.camera(.glasses, .photoDrainedLate, bytes: photoData.data.count)
        case .unexpected:
            PrivacyLog.camera(.glasses, .photoUnexpected)
        }
    }

    // MARK: - Full-size photo (Plan OX)

    /// Meta's separate still capture, which takes a larger photo than the running video can give.
    ///
    /// Experimental, so nothing here names it: a flagged TestFlight build puts this in place when it
    /// starts (`DATExperimentalFeatures`), and in every other build it is nil and every photo is the
    /// ordinary one.
    struct FullSizeShutter {
        /// The build, the channel and the wearer's switch, read at each photo.
        let isOn: @MainActor () -> Bool
        /// Opens the capture on the camera this backend holds. Its events are heard from then on.
        let open: @MainActor (MWDATCamera.Camera,
                              @escaping @MainActor @Sendable (FullSizePhotoEvent) -> Void) -> any FullSizePhotoChannel
    }

    static var fullSizeShutter: FullSizeShutter?

    var takesFullSizePhotos: Bool { Self.fullSizeShutter?.isOn() == true }

    /// Take one photo at the camera's full size, or the best stand-in for it.
    ///
    /// The video runs first, whether or not anyone wants it: it is what wakes the camera. It is then
    /// stopped for the shot and, if it was wanted, started again once the photo has landed. The
    /// photo is returned without waiting for that.
    func captureFullSizePhoto() async throws -> Data {
        let wantedAt = Date()
        guard let shutter = Self.fullSizeShutter, shutter.isOn() else { return try await capturePhoto() }
        try await waitForFullSizePhoto()
        isCaptureInProgress = true
        defer { isCaptureInProgress = false }
        try await bringStreamUpForCapture()
        // The ordinary photo, whenever somebody else needs the video this is about to stop: another
        // capture, or a start or a recovery that is still bringing it up.
        guard ordinaryCaptures == 0, !isWarmingUp, !isRecoveringFromStall, reconnectTask == nil,
              !isTakingFullSizePhoto, !photoLedger.mustHold(at: Date()),
              let camera = cameraCapability, let stream = streamSession else {
            return try await capturePhoto()
        }

        isTakingFullSizePhoto = true
        let askedAt = ContinuousClock.now
        let momentFrame = latestFrameAsJPEG(askedAt: wantedAt)
        let exchange = FullSizePhotoExchange()
        PrivacyLog.camera(.glasses, .fullSizeRequested)
        let channel = shutter.open(camera) { [weak exchange] event in exchange?.receive(event) }
        let outcome: Result<Data, Error>
        do {
            outcome = .success(try await exchange.run(on: channel) { await self.setStreamAside(stream) })
        } catch {
            outcome = .failure(error)
        }
        let elapsed = ContinuousClock.now - askedAt
        Task { await self.finishFullSizePhoto(channel, stream: stream) }

        switch outcome {
        case .success(let data):
            let facts = PhotoFileFacts(data)
            PrivacyLog.camera(.glasses, .fullSizeReceived, width: facts?.width, height: facts?.height,
                              bytes: data.count, seconds: elapsed / .seconds(1))
            return data
        case .failure(let error):
            let reason = (error as? FullSizePhotoFailure)?.rawValue ?? "cancelled"
            PrivacyLog.camera(.glasses, .fullSizeFailed, detail: PrivacyToken(reason),
                              seconds: elapsed / .seconds(1))
            guard error is FullSizePhotoFailure else { throw error }
            // The camera was torn down under the shot. Whoever did that does not want it back.
            guard cameraCapability === camera else { throw CameraError.captureFailed }
            switch FullSizePhotoPolicy.fallback(after: elapsed, hasMomentFrame: momentFrame != nil) {
            case .quickPhoto:
                return try await capturePhoto()
            case .momentFrame:
                guard let momentFrame else { throw CameraError.timeout }
                PrivacyLog.camera(.glasses, .captureFallbackUsed, bytes: momentFrame.count)
                return momentFrame
            case .fail:
                throw CameraError.timeout
            }
        }
    }

    /// Wait until a full-size photo has given the camera back. Returns at once when none is being
    /// taken, which is always so in a build without the experimental lane.
    private func waitForFullSizePhoto() async throws {
        while isTakingFullSizePhoto { try await Task.sleep(for: .milliseconds(100)) }
    }

    /// Stop the video and wait for it to let go of the camera: `stop()` returns before it has, and a
    /// shot asked for in between is refused.
    private func setStreamAside(_ stream: MWDATCamera.Stream) async {
        guard stream.state != .stopped else { return }
        stream.stop()
        let deadline = ContinuousClock.now + FullSizePhotoPolicy.setAsideLimit
        while stream.state != .stopped, ContinuousClock.now < deadline {
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return }
        }
    }

    /// Close the still capture, then give the video back to whoever still wants it.
    private func finishFullSizePhoto(_ channel: any FullSizePhotoChannel, stream: MWDATCamera.Stream) async {
        await channel.close()
        let isBack = await restartStreamAfterPhoto(stream)
        isTakingFullSizePhoto = false
        if isBack {
            // The silence was ours, so the stall clocks start again from here.
            lastFrameTime = Date()
            framePipeline.restartClocks()
            restoreStreamingClaim()
        } else if continuousStreamingIntent, streamSession === stream, stream.state != .paused {
            // The video would not come back by itself. From here it is a dropped stream like any
            // other, and the reconnect ladder owns it.
            PrivacyLog.camera(.glasses, .fullSizeVideoLost)
            isStreaming = false
            events.send(.streamingChanged(false))
            streamEndedWhileWanted(trigger: .streamStopped)
        } else if !continuousStreamingIntent, !isCaptureInProgress, streamSession != nil {
            lastFrameTime = .distantPast
            scheduleIdleTeardown()
        }
    }

    /// Ask the video back, while it is still wanted. A pause is the wearer's and is left alone
    /// (`StreamPausePolicy`). Returns whether it is running.
    private func restartStreamAfterPhoto(_ stream: MWDATCamera.Stream) async -> Bool {
        for _ in 1...FullSizePhotoPolicy.videoRestartAttempts {
            // Read each time: a Stop, or a new camera, may land in any of these waits.
            guard continuousStreamingIntent, streamSession === stream else { return false }
            if stream.state == .stopped { stream.start() }
            let deadline = ContinuousClock.now + FullSizePhotoPolicy.videoRestartLimit
            while ContinuousClock.now < deadline, continuousStreamingIntent, streamSession === stream {
                if stream.state == .streaming { return true }
                if stream.state == .paused { return false }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return false
    }

    /// How old a video frame may be and still stand in for a failed photo capture. Beyond
    /// this, the frame shows where the camera pointed SECONDS AGO — live-traced: repeated
    /// capture failures kept donating one stale frame, and the assistant confidently
    /// described the same scene while the user pointed the glasses at different things.
    private static let frameFallbackMaxAge: TimeInterval = 10

    /// Convert the latest video frame to JPEG data for use as a photo fallback — but ONLY if
    /// it's fresh, and only if it shows the view that was asked about (Plan PF): ten seconds is long
    /// enough to have turned round. A stale frame is worse than an honest failure: it hallucinates a
    /// scene.
    private func latestFrameAsJPEG(askedAt: Date, quality: CGFloat = 0.85) -> Data? {
        guard let frame = latestFrame,
              Date().timeIntervalSince(latestFrameArrivedAt) < Self.frameFallbackMaxAge,
              PictureCheck.frameMayStandIn(arrivedAt: latestFrameArrivedAt, askedAt: askedAt) else {
            if latestFrame != nil {
                PrivacyLog.camera(.glasses, .frameStale,
                                  seconds: Date().timeIntervalSince(latestFrameArrivedAt))
            }
            return nil
        }
        return frame.jpegData(compressionQuality: quality)
    }

    /// The same frame, waiting up to `nextFrameWait` for one to arrive while the camera is running.
    private func nextFrameAsJPEG(askedAt: Date) async -> Data? {
        let deadline = ContinuousClock.now + Self.nextFrameWait
        while !PictureCheck.frameMayStandIn(arrivedAt: latestFrameArrivedAt, askedAt: askedAt),
              streamSession?.state == .streaming, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return latestFrameAsJPEG(askedAt: askedAt)
    }

    private static let nextFrameWait: Duration = .milliseconds(1500)

    // MARK: - Continuous Video Streaming (for Gemini Live)

    /// Start continuous video streaming from the glasses camera.
    func startStreaming() async throws {
        guard WearablesBootstrap.ensureConfigured() else { throw CameraError.sdkNotRegistered }
        guard !isStreaming else { return }
        if isTakingFullSizePhoto {
            // Plan OX: the photo has the camera for a few seconds. Video started now would end it.
            try await waitForFullSizePhoto()
            guard !isStreaming else { return }
        }
        idleTeardownTask?.cancel()   // explicit streaming owns the session now
        idleTeardownTask = nil
        continuousStreamingIntent = true
        // A fresh start gets the wearer's tier and a clean backoff, whatever the last one ran into.
        resetStallBackoff()
        // A hand-started stream supersedes any reconnect still climbing from an earlier drop.
        cancelReconnect()
        // HJ P1: and starts a fresh count of ends, and lifts a park — this *is* the start the
        // park was waiting to make.
        endHistory.reset()
        clearPark()
        // Everything from here to the first frame is a cold start — including the rebuild
        // below, which stops the stream on purpose. Marked as warmup so none of the `.stopped`
        // churn it produces is mistaken for the stream dropping out from under us.
        isWarmingUp = true
        defer { isWarmingUp = false }
        let startToken = startGeneration.beginStart()

        // A stream left behind by the discrete photo path may sit at the user's "low"
        // tier; continuous streaming with glasses-mic voice needs the contention floor
        // (see `StreamConfigPolicy`), so rebuild it at the effective tier first.
        if let active = activeStreamResolution,
           StreamConfigPolicy.effectiveResolution(
               requested: Config.cameraResolution,
               concurrentGlassesVoice: true) != active {
            await teardownStreamOnly()
        }

        do {
            try await ensurePermission()
            try await warmUpStream()
        } catch {
            continuousStreamingIntent = false
            _ = startGeneration.finish(startToken)
            // The last `.stopped` of a failed warmup is one of ours, so it reported `.waiting` —
            // correct while the ladder was climbing, wrong now that it has given up. Say stopped
            // explicitly, or the preview sits on "Connecting…" forever instead of showing the
            // error this throw is about to produce.
            events.send(.status(.stopped))
            report(waitReason: nil)   // the ladder has stopped climbing; nothing is pending
            await resetSession()
            throw error
        }

        // Plan EW. The warmup above took seconds; a stop may have landed inside it. If one did,
        // this start has been superseded — release the stream it just brought up rather than
        // publish it as running. A late start that claims the camera anyway holds the
        // process-wide capability with nothing consuming its frames.
        guard startGeneration.finish(startToken) == .commit else {
            releaseSupersededStart()
            return
        }

        isStreaming = true
        events.send(.streamingChanged(true))
        startStallDetection()
        PrivacyLog.camera(.glasses, .started)
    }

    /// Take back a stream whose start a stop overtook. It came up, so there is something real to
    /// release, but it was never published as running — hence no `streamingChanged(false)` for a
    /// `true` nobody ever saw.
    private func releaseSupersededStart() {
        continuousStreamingIntent = false
        cancelReconnect()
        stopStallDetection()
        streamSession?.stop()
        latestFrame = nil
        events.send(.frameCleared)
        events.send(.status(.stopped))
        report(waitReason: nil)
        PrivacyLog.camera(.glasses, .stopped)
    }

    /// Bring the session up and wait for frames, retrying once through the recovery ladder.
    ///
    /// The retry exists because a stream left `.paused` by a one-off capture can fail its next
    /// `start()` outright — the warmup aborts on that error rather than sitting out the timeout,
    /// and what it needs is a rebuilt stream, which is exactly what this does before trying again.
    ///
    /// Which teardown the retry uses comes from `StreamRecoveryPolicy` on the same
    /// `consecutiveRecoveryFailures` counter stall recovery uses. That is what makes the
    /// escalation real: counting only *this call's* attempts, the count could never exceed one and
    /// the session-reset tier would be unreachable, so a camera failing every warmup would rebuild
    /// the cheap half forever. The count resets on the first success.
    private func warmUpStream() async throws {
        var lastError: Error?
        for attempt in 1...2 {
            do {
                try await ensureSession()
                try await waitForStreaming(requireFreshFrame: true)
                consecutiveRecoveryFailures = 0
                return
            } catch {
                PrivacyLog.camera(.glasses, .warmupAttemptFailed, attempt: attempt,
                                  ofAttempts: 2, error: SafeErrorSummary(error))
                // The glasses refused this build. A second attempt asks them the same question,
                // so there is none, and the start fails with the sentence every later one will.
                if let refusal = SDKRefusalLatch.terminalError(for: error) { throw refusal }
                if let reason = DeviceSessionFailureReason(error),
                   attempt >= reason.maximumStartAttempts {
                    throw CameraError.sessionUnavailable(reason)
                }
                lastError = error
                let action = StreamRecoveryPolicy.action(consecutiveFailures: consecutiveRecoveryFailures)
                consecutiveRecoveryFailures += 1
                guard attempt < 2 else { break }
                PrivacyLog.camera(.glasses, .warmupRetry, detail: PrivacyToken.caseName(of: action))
                switch action {
                case .rebuildStream: await teardownStreamOnly()
                case .resetSession: await resetSession()
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        throw DeviceSessionFailureReason.recoveryError(lastError ?? CameraError.streamNotReady)
    }

    /// Stop continuous video streaming. Session is kept alive for reuse.
    func stopStreaming() async {
        // Cleared BEFORE anything stops the stream: the `.stopped` this is about to provoke is
        // one we asked for, and the reconnect row keys off exactly this flag to tell the two
        // apart. Every other deliberate teardown path relies on the same ordering.
        continuousStreamingIntent = false
        cancelReconnect()
        // HJ P1: before the guard too, because a parked camera is exactly one that is not
        // streaming. The wearer's Stop ends the park and the history with it.
        endHistory.reset()
        clearPark()
        // Plan EW: recorded before the `isStreaming` guard, because during a cold start that guard
        // is exactly what swallowed the stop. The warmup now finds its token stale and releases.
        startGeneration.recordStop()
        resetStallBackoff()
        // Before the guard, not after it: while a reconnect is climbing, or after a recovery
        // that failed, the stream is not up and the detector is still armed. A stop that left it
        // there left a loop running for a camera nobody wants.
        stopStallDetection()
        guard isStreaming else { return }
        if let session = streamSession {
            session.stop()
        }
        isStreaming = false
        events.send(.streamingChanged(false))
        latestFrame = nil
        events.send(.frameCleared)
        report(waitReason: nil)
        PrivacyLog.camera(.glasses, .stopped)
    }

    // MARK: - Reconnect After an Unwanted Stop

    /// A wanted stream has ended and is not coming back by itself: say "connecting", say the
    /// notice once per episode, count the end, and ask the table.
    ///
    /// Shared by the state listener's `.stoppedWhileWanted` row and the stall detector's handoff
    /// (Plan HJ P1), so both enter the ladder the same way. One episode is one end: the ladder's
    /// own stops are ours, a late `.stopped` for an end already being climbed finds
    /// `isReconnecting` set, and a session error is read as the *cause* of the end the stream's
    /// `.stopped` reports rather than counted as a second one.
    private func streamEndedWhileWanted(trigger: StreamEndRecoveryPolicy.Trigger,
                                        notice: String = CameraStreamStatePolicy.stoppedNotice) {
        events.send(.status(.waiting))
        // A reconnect is being scheduled below, so "connecting" is what is true — and it is what
        // the reconnect ladder is about to do, not a guess at why the stream went away.
        report(waitReason: .connecting)
        if !isReconnecting {
            isReconnecting = true
            PrivacyLog.camera(.glasses, .streamEnded, state: PrivacyToken.caseName(of: trigger),
                              seconds: endHistory.secondsSinceRecovery,
                              phase: PrivacyToken(presence.rawValue), codec: lastCodec)
            endHistory.recordEnd()
            events.send(.transientNotice(notice))
        }
        scheduleReconnect(trigger: trigger)
    }

    /// Schedule the next rung of the reconnect ladder.
    ///
    /// Deliberately does nothing while warmup or stall recovery is in flight: both already own
    /// the stream, both run the same `StreamRecoveryPolicy` ladder, and both report their own
    /// failure. Two rebuilders racing for one process-wide camera capability is how you turn a
    /// dropped stream into `capabilityAlreadyActive`.
    ///
    /// Plan HJ P1: the one entry point asks `StreamEndRecoveryPolicy`, which reads the session's
    /// verdict as well as the stream's, how often the stream has ended lately, and where the app
    /// is. `StreamReconnectPolicy` stays as the foreground cadence's gate and `mayAct`.
    private func scheduleReconnect(trigger: StreamEndRecoveryPolicy.Trigger = .streamStopped) {
        guard reconnectTask == nil, !isParked else { return }
        // Plan FD P1: the gate is a table, because it answers separate questions and one of them —
        // "can a retry succeed at all, given what the SDK last said went wrong" — was never asked.
        // A revoked permission, a companion app that needs updating, glasses too hot or folded:
        // the ladder used to spend its full ~88 s budget on all of them and then say nothing the
        // wearer could have acted on sooner.
        let cause = StreamEndRecoveryPolicy.cause(
            trigger: trigger,
            streamFailure: lastStreamError.map(CameraErrorPolicy.retryDisposition(for:)),
            sessionFailure: sessionFailure)
        let recentEnds = endHistory.count(within: StreamEndRecoveryPolicy.flapWindow)
        let decision = StreamEndRecoveryPolicy.decide(
            cause: cause,
            presence: presence,
            streamingIntended: continuousStreamingIntent,
            transitionIsOurs: ownsStreamTransition || isCaptureInProgress || capturePreparation != nil,
            attempt: reconnectAttempt,
            recentEnds: recentEnds)
        PrivacyLog.camera(.glasses, .streamEndDecision,
                          state: PrivacyToken.caseName(of: cause),
                          detail: PrivacyToken.caseName(of: decision),
                          attempt: reconnectAttempt, count: recentEnds,
                          phase: PrivacyToken(presence.rawValue), codec: lastCodec)

        switch decision {
        case .standDown:
            isReconnecting = false
            reconnectAttempt = 0

        case .deferToOwner(let delay):
            // A warm-up, a stall recovery or a capture already owns the stream, and two rebuilders
            // racing for one process-wide camera capability is how a dropped stream becomes
            // `capabilityAlreadyActive`. Look again shortly — and do not spend a rung on it: the
            // budget is for the glasses being unreachable, not for waiting out our own work.
            PrivacyLog.camera(.glasses, .reconnectDeferred, seconds: delay)
            scheduleRung(after: delay, attempt: nil)

        case .giveUp(let notice):
            // A compatibility refusal is already on screen as the compatibility notice, worded the
            // same; a second copy of it as a camera notice says nothing new.
            if case .compatibilityRefusal = cause {
                giveUpReconnecting(notice: nil)
            } else {
                giveUpReconnecting(notice: notice)
            }

        case .parkUntilForeground(let notice):
            parkUntilForeground(notice: notice)

        case .retry(let delay, let attempt):
            PrivacyLog.camera(.glasses, .reconnectScheduled, attempt: attempt + 1, seconds: delay)
            reconnectAttempt += 1
            scheduleRung(after: delay, attempt: attempt)
        }
    }

    /// Arm one rung. `attempt` is `nil` for a deferral, which only looks again rather than acting.
    private func scheduleRung(after delay: TimeInterval, attempt: Int?) {
        // Which camera session this rung belongs to. A rung sleeps for up to five seconds, and a
        // stop — or a replacement — inside that window makes it a rung of a ladder that was
        // climbing a camera which no longer exists.
        let scheduledUnder = startGeneration.sessionIdentity
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.reconnectTask = nil
            guard StreamReconnectPolicy.mayAct(
                streamingIntended: self.continuousStreamingIntent,
                alreadyStreaming: self.isStreaming,
                scheduledUnderSession: scheduledUnder,
                currentSession: self.startGeneration.sessionIdentity) else {
                // The wearer stopped the camera, the session was replaced, or the stream came
                // back on its own while we slept.
                PrivacyLog.camera(.glasses, .reconnectStoodDown)
                self.isReconnecting = false
                return
            }
            guard let attempt else {
                // A deferral: re-ask the table now that time has passed.
                self.scheduleReconnect()
                return
            }
            PrivacyLog.camera(.glasses, .reconnectAttempt, attempt: attempt + 1)
            // Reuse the tiered ladder rather than writing a third teardown path: rebuild the
            // cheap half first, escalate to a session reset once that keeps failing.
            self.isRecoveringFromStall = true
            // The rung keeps its own re-climb below; the outcome is the stall detector's to read.
            await self.recoverFromStall()
            self.isRecoveringFromStall = false
            // `.streaming` arriving on the state publisher is what ends a reconnect (see
            // `finishReconnect`); if it hasn't, climb the next rung.
            if self.isReconnecting && !self.isStreaming { self.scheduleReconnect() }
        }
    }

    /// The ladder has stopped climbing — either the budget is spent or the failure is one no retry
    /// can clear. Retract the promise the first notice made, and end the intent that drives it.
    private func giveUpReconnecting(notice: String?) {
        PrivacyLog.camera(.glasses, .reconnectGaveUp, count: reconnectAttempt,
                          seconds: StreamRecoveryPolicy.reconnectBudget)
        isReconnecting = false
        reconnectAttempt = 0
        // Plan FD P1. The intent goes with the ladder. Left set, it meant the next stray `.stopped`
        // from the SDK re-entered the ladder at rung zero — an automatic loop outliving the
        // give-up that was supposed to end it, and a second ~88 s of "reconnecting" for a camera
        // that has already been declared gone. The wearer's next Start is a deliberate, fresh
        // session, which is the only honest thing left to offer.
        continuousStreamingIntent = false
        stopStallDetection()
        if isStreaming {
            isStreaming = false
            events.send(.streamingChanged(false))
        }
        events.send(.status(.stopped))
        report(waitReason: nil)   // the ladder is finished, so nothing is connecting any more
        if let notice { events.send(.transientNotice(notice)) }
    }

    /// Plan HJ P1 — the ladder ran out, or met a fault, while nobody could see the screen.
    ///
    /// Stops climbing and stops the stall detector, as a give-up does, but keeps the intent: in a
    /// pocket, a give-up that cleared it meant the wearer unlocked to a camera that had silently
    /// stopped and needed a manual Start. The notice waits for the app to be in front.
    private func parkUntilForeground(notice: String) {
        PrivacyLog.camera(.glasses, .reconnectParked, count: reconnectAttempt,
                          phase: PrivacyToken(presence.rawValue), codec: lastCodec)
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = 0
        isReconnecting = false
        stopStallDetection()
        isParked = true
        pendingParkedNotice = notice
        if isStreaming {
            isStreaming = false
            events.send(.streamingChanged(false))
        }
        events.send(.status(.stopped))
        report(waitReason: nil)   // nothing is connecting while parked
    }

    /// The park is over: the wearer started or stopped the camera, the stream came back by
    /// itself, or the app is in front again. Its errors go with it — they describe the episode
    /// before the park, and a pair that was too hot then may be fine now.
    private func clearPark() {
        guard isParked else { return }
        isParked = false
        pendingParkedNotice = nil
        lastStreamError = nil
        lastSessionError = nil
    }

    /// Where the app is. Only the way back to the front acts, and only on a park.
    func notePresence(_ newPresence: StreamEndRecoveryPolicy.Presence) {
        guard newPresence != presence else { return }
        presence = newPresence
        PrivacyLog.camera(.glasses, .presenceChanged, phase: PrivacyToken(newPresence.rawValue))
        guard newPresence == .foreground, isParked else { return }

        let action = StreamEndRecoveryPolicy.onForeground(
            parked: isParked,
            streamingIntended: continuousStreamingIntent,
            cameraPhase: streamSession.flatMap { Self.mapped($0.state) })
        PrivacyLog.camera(.glasses, .reconnectUnparked, detail: PrivacyToken.caseName(of: action))
        let notice = pendingParkedNotice
        clearPark()
        switch action {
        case .nothing:
            break
        case .awaitSDKResume:
            // The SDK is holding or moving the stream. With the park lifted, the state listener's
            // rows own it again: a `.streaming` restores the claim, a `.stopped` enters the ladder.
            break
        case .resumeLadder:
            // Once, from rung 0, with a fresh count of ends: the park was the end of the last
            // episode, and the wearer now sees what happens next.
            endHistory.reset()
            reconnectAttempt = 0
            isReconnecting = true
            if let notice { events.send(.transientNotice(notice)) }
            events.send(.status(.waiting))
            report(waitReason: .connecting)
            scheduleReconnect()
        }
    }

    /// Frames are flowing again. Restores the streaming claim the drop cleared — `recoverFromStall`
    /// only ever ran underneath a session that still believed it was streaming, so nothing else
    /// puts `isStreaming` back.
    private func finishReconnect() {
        cancelReconnect()
        // HJ P1: a recovery, not a reset — the count of ends survives it.
        endHistory.recordRecovery()
        PrivacyLog.camera(.glasses, .reconnected)
        restoreStreamingClaim()
    }

    /// Put the streaming claim back after the stream came back **without a start of ours**: the
    /// SDK lifted a pause it had imposed, or a reconnect rung succeeded.
    ///
    /// Plan FD P1. With the pause nudge gone, the SDK's own resume is the only way back from a
    /// pause, so it has to be acted on — and nothing acted on it before. `isStreaming` stayed
    /// false for the rest of the session while frames flowed: the UI said the camera was waiting,
    /// and the stall detector, which guards on exactly that flag, was disarmed for good.
    private func restoreStreamingClaim() {
        guard continuousStreamingIntent, !isStreaming else { return }
        // HJ P1: a stream that came back by itself has nothing left to resume.
        clearPark()
        isStreaming = true
        events.send(.streamingChanged(true))
        lastFrameTime = Date()
        framePipeline.restartClocks()
        startStallDetection()
    }

    private func cancelReconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = 0
        isReconnecting = false
    }

    // MARK: - HEVC Decoder Stall Detection & Auto-Recovery

    /// Start monitoring for decoder stalls: no frames for 1.5 seconds, or no first frame within
    /// `StreamLiveness.firstFrameGrace` of a (re)start.
    /// If a stall is detected, the session is torn down and recreated.
    private func startStallDetection() {
        stopStallDetection()
        lastFrameTime = Date()
        framePipeline.restartClocks()
        stallDetectionTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000) // Check every 0.5s
                guard !Task.isCancelled, let self else { break }
                // Plan OX: no video is expected while a full-size photo has the camera.
                guard self.isStreaming, !self.isRecoveringFromStall,
                      !self.isTakingFullSizePhoto else { continue }

                // Temple-tap pause is a system hold: no frames is expected, there is no
                // app-callable resume, and tearing down collapses the channel the next
                // tap would resume. Sit it out (and keep the clock fresh so recovery
                // doesn't fire the instant the tap resumes the stream).
                if !StreamRecoveryPolicy.shouldRecoverFromStall(state: self.streamSession?.state) {
                    self.lastFrameTime = Date()
                    self.framePipeline.restartClocks()
                    continue
                }

                // EO P1: two clocks, two different faults. Frames stopping because the glasses
                // stopped sending is the stall this detector was written for; frames arriving
                // and never becoming pictures is a decoder problem, and tearing the stream down
                // for it restarts the wait for a keyframe — i.e. makes it worse.
                switch self.framePipeline.verdict() {
                case .healthy:
                    continue
                case .decodeStalled:
                    PrivacyLog.camera(.decoder, .stalled,
                                      seconds: self.framePipeline.secondsSinceLastPicture())
                    // FD P0: this detector is the only thing in the app that can tell the two
                    // stalls apart, so it is the only thing entitled to report either. The next
                    // fresh picture clears it.
                    self.report(waitReason: .decodingStalled)
                    self.framePipeline.rebuildDecoder()
                case .linkStalled:
                    let elapsed = Date().timeIntervalSince(self.lastFrameTime)
                    PrivacyLog.camera(.glasses, .stallDetected, seconds: elapsed)
                    self.report(waitReason: .framesUnavailable)
                    self.isRecoveringFromStall = true
                    self.stallRecoveryCount += 1
                    // HW P1: open the record of this episode. From here to the line it writes
                    // below it is told what happens and decides none of it.
                    self.stallEpisode = StallEpisodeRecord(
                        silenceAtVerdict: self.framePipeline.secondsSinceLastSample(),
                        samplesSeen: self.framePipeline.lifetimeSampleCount)
                    let outcome = await self.recoverFromLinkStall()
                    self.stallEpisode?.close()?.log()
                    self.stallEpisode = nil
                    self.isRecoveringFromStall = false
                    // HJ P1: a rebuild that threw left the stream unclaimed and this detector
                    // disarmed, with the intent still set — the camera was wanted, gone, and
                    // nothing would try again. Hand the end to the ladder, after the flag above is
                    // cleared, as the state listener's `.stoppedWhileWanted` row does. The ladder
                    // and this loop stay apart the way they always have: the detector does nothing
                    // until `restoreStreamingClaim` re-arms it.
                    if StreamEndRecoveryPolicy.handsOffToLadder(
                        after: outcome, streamingIntended: self.continuousStreamingIntent) {
                        self.streamEndedWhileWanted(trigger: .stallRecoveryFailed)
                    }
                }
            }
        }
    }

    /// Stop stall detection monitoring.
    private func stopStallDetection() {
        stallDetectionTask?.cancel()
        stallDetectionTask = nil
    }

    /// Recover from a decoder stall. BR P2: tiered — rebuild only the Stream on the
    /// retained DeviceSession first (the session is the expensive half: BT connection +
    /// permission state); escalate to a full session reset only after repeated failures.
    ///
    /// Shared by the stall detector (through `recoverFromLinkStall()`) and the reconnect ladder,
    /// which paces itself. Returns how the rebuild ended (Plan HJ P1); only the stall detector
    /// reads it, because the ladder re-climbs on its own.
    @discardableResult
    private func recoverFromStall() async -> StreamEndRecoveryPolicy.RebuildOutcome {
        let action = StreamRecoveryPolicy.action(consecutiveFailures: consecutiveRecoveryFailures)
        PrivacyLog.camera(.glasses, .stallRecovery, detail: PrivacyToken.caseName(of: action),
                          count: stallRecoveryCount)
        debug("Camera stall recovery #\(stallRecoveryCount) (\(action))")

        switch action {
        case .rebuildStream:
            await teardownStreamOnly()
        case .resetSession:
            await resetSession()
        }
        // HW P1: the old stream is gone and its replacement does not exist yet, so anything the
        // pipeline counted since the verdict came from the stream that was called stalled.
        stallEpisode?.teardownFinished(tier: action,
                                       samplesSeen: framePipeline.lifetimeSampleCount, at: Date())

        do {
            try await ensureSession()
            let frameArrived = try await waitForStreaming(requireFreshFrame: true)
            stallEpisode?.rebuildFinished(freshPicture: frameArrived, at: Date())
            lastFrameTime = Date()
            framePipeline.restartClocks()
            if frameArrived {
                consecutiveRecoveryFailures = 0
                PrivacyLog.camera(.glasses, .stallRecovered)
                return .recovered
            } else {
                // Reaching `.streaming` without sending anything is not a recovery. Count it as a
                // failure so the next attempt escalates up the BR P2 ladder instead of repeating
                // the cheap rebuild.
                consecutiveRecoveryFailures += 1
                PrivacyLog.camera(.glasses, .stallRecoveryNoFrame, count: consecutiveRecoveryFailures)
                return .noFrame
            }
        } catch {
            stallEpisode?.rebuildFailed()
            consecutiveRecoveryFailures += 1
            PrivacyLog.camera(.glasses, .stallRecoveryFailed,
                              count: consecutiveRecoveryFailures,
                              error: SafeErrorSummary(error))
            if case .rebuildStream = action {
                // Stream-only rebuild failed — make the next attempt (or the next stall
                // tick) escalate rather than looping at the cheap tier.
                await resetSession()
            }
            isStreaming = false
            events.send(.streamingChanged(false))
            return .failed
        }
    }

    /// The stall detector's way into recovery. Adds `StallRecoveryBackoff` in front of the shared
    /// rebuild.
    ///
    /// A rebuilt stream that never sent a frame is not rebuilt again straight away. Each rebuild
    /// restarts a multi-second warmup, so doing that on every stall kept the camera in a loop it
    /// had caused itself (device-traced 2026-09-25). Wait, then lower the tier, then stop.
    ///
    /// Returns the rebuild's outcome, or nil when there was no rebuild: the backoff gave up, a stop
    /// cancelled the wait, or frames came back during it.
    private func recoverFromLinkStall() async -> StreamEndRecoveryPolicy.RebuildOutcome? {
        guard case let .rebuild(delay, stepDownTier) =
                StallRecoveryBackoff.decision(framelessRecoveries: framelessStallRecoveries) else {
            stallEpisode?.endedWithoutRebuild(.gaveUp,
                                              samplesSeen: framePipeline.lifetimeSampleCount)
            await giveUpStallRecovery()
            return nil
        }
        if delay > 0 {
            PrivacyLog.camera(.glasses, .stallRecoveryBackoff, count: framelessStallRecoveries,
                              seconds: delay)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            // A stop cancels this task. Don't rebuild a stream nobody wants any more.
            guard !Task.isCancelled, isStreaming else {
                stallEpisode?.endedWithoutRebuild(.cancelled,
                                                  samplesSeen: framePipeline.lifetimeSampleCount)
                return nil
            }
            // Frames may have started arriving from this stream during the wait. If so, keep it.
            if framePipeline.verdict() == .healthy {
                framelessStallRecoveries = 0
                PrivacyLog.camera(.glasses, .stallSelfRecovered)
                stallEpisode?.endedWithoutRebuild(.selfRecovered,
                                                  samplesSeen: framePipeline.lifetimeSampleCount)
                return nil
            }
        }
        if stepDownTier {
            let requested = stallTierOverride ?? Config.cameraResolution
            let lowered = StallRecoveryBackoff.steppedDown(resolution: requested)
            if lowered != requested {
                stallTierOverride = lowered
                PrivacyLog.camera(.glasses, .stallTierSteppedDown,
                                  resolution: PrivacyToken(lowered), count: framelessStallRecoveries)
                debug("Camera: no frames after \(framelessStallRecoveries) rebuilds — asking for \(lowered)")
            }
        }
        // This recovery counts as frameless until a fresh picture shows otherwise. The frame
        // listener clears the count when one arrives.
        framelessStallRecoveries += 1
        return await recoverFromStall()
    }

    /// `StallRecoveryBackoff` has run out: rebuilt streams keep reaching `.streaming` and sending
    /// nothing. Stop the same way the wearer's Stop does, then say why, so the preview does not sit
    /// on "Connecting…" for a camera that has stopped trying.
    private func giveUpStallRecovery() async {
        PrivacyLog.camera(.glasses, .stallRecoveryGaveUp, count: framelessStallRecoveries)
        await stopStreaming()
        events.send(.status(.stopped))
        events.send(.transientNotice(StallRecoveryBackoff.gaveUpNotice))
    }

    /// A new streaming session starts from the wearer's tier with no frameless history.
    private func resetStallBackoff() {
        framelessStallRecoveries = 0
        stallTierOverride = nil
    }

    /// BR P2: drop the Camera capability and its listeners but keep the DeviceSession alive —
    /// a failed stream must not strand a half-open session (`ensureSession` re-adds the camera
    /// on the retained session).
    private func teardownStreamOnly() async {
        await transitionLock.withLock { await self.teardownStreamOnlyLocked() }
    }

    private func teardownStreamOnlyLocked() async {
        if let camera = cameraCapability {
            camera.stop()  // cascades to the stream
            await awaitCameraStopped(camera)
        }
        await streamListenerBag.cancelAll()
        cameraCapability = nil
        streamSession = nil
        activeStreamResolution = nil
        // The next stream gets a fresh decompression session, and reports its own frame shape.
        framePipeline.reset()
        endTransportObservation()
        PrivacyLog.camera(.glasses, .capabilityTornDown)
    }

    /// Bounded wait for a stopped Camera to actually reach `.stopped`. The camera
    /// capability is process-wide and is freed when the Camera finishes stopping — not
    /// when the session is torn down — so arming a replacement camera before then throws
    /// `capabilityAlreadyActive`. `stop()` is synchronous but the state transition isn't.
    private func awaitCameraStopped(_ camera: MWDATCamera.Camera, timeout: Duration = .seconds(2)) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if camera.state == .stopped { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        PrivacyLog.camera(.glasses, .capabilityStopTimedOut,
                          seconds: Double(timeout.components.seconds))
    }

    /// Bounded wait for a stopped `DeviceSession` to actually reach `.stopped`.
    ///
    /// The camera capability has had `awaitCameraStopped` since Plan BR; the session had nothing.
    /// `DeviceSession.stop()` is synchronous but the transition is not, and creating a session
    /// against a device whose previous session has not finished is what the SDK answers with
    /// `sessionAlreadyExists` — the "phantom" the capture path already spends four attempts and
    /// ~12 s waiting out.
    private func awaitSessionStopped(_ session: DeviceSession, timeout: Duration = .seconds(2)) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if session.state == .stopped { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        PrivacyLog.camera(.glasses, .sessionStopTimedOut,
                          seconds: Double(timeout.components.seconds))
    }

    /// Reset the session completely (for error recovery).
    private func resetSession() async {
        await transitionLock.withLock { await self.resetSessionLocked() }
    }

    private func resetSessionLocked() async {
        // A reset with the intent already cleared is a deliberate teardown (stop, idle grace,
        // mode switch) — nothing should be trying to bring the stream back afterwards. A reset
        // *with* the intent still set is recovery, and the ladder is what called it.
        if !continuousStreamingIntent { cancelReconnect() }
        sessionErrorTask?.cancel()
        sessionErrorTask = nil
        sessionStateTask?.cancel()
        sessionStateTask = nil
        if let camera = cameraCapability {
            camera.stop()
            // Wait for the capability to actually free (see `awaitCameraStopped`) so the
            // retry loop's next `ensureSession` doesn't collide with the dying camera.
            await awaitCameraStopped(camera)
        }
        // Handed back, not stopped: the lens may still be using the shared session, which stops
        // only when no one holds it. Released even when this backend has already let go of a
        // session that died, so a hold is never left behind to keep the next one alive.
        let stoppedShared = DeviceSessionCoordinator.shared.release(.camera)
        if let session = deviceSession, stoppedShared {
            // The replacement boundary, at the session level: a new session may not be created
            // until this one is observably finished.
            await awaitSessionStopped(session)
            DeviceSessionCoordinator.shared.noteSessionStopped()
        }
        await streamListenerBag.cancelAll()
        cameraCapability = nil
        streamSession = nil
        activeStreamResolution = nil
        deviceSession = nil
        // A torn-down session's frames must not survive to serve as "photos" for the next
        // capture — the staleness gate is belt, this is braces.
        latestFrame = nil
        events.send(.frameCleared)
        report(waitReason: nil)
        lastFrameTime = .distantPast
        framePipeline.reset()
        endTransportObservation()
        PrivacyLog.camera(.glasses, .sessionReset)
    }

    // MARK: - Which link the video is on (Plan HW P1)

    /// A stream has just reached `.streaming`. Mark the SDK's log where it stands, start
    /// measuring what is delivered, and thirty seconds from now read the link level once and
    /// write it down beside those measurements.
    ///
    /// Observation only: nothing here is read back by the camera. The read happens off the main
    /// actor inside the probe, and a stream that has been replaced by then (`generation`), or
    /// stopped (the task is cancelled), writes nothing.
    private func beginTransportObservation(generation: Int) {
        transportReadTask?.cancel()
        let startedAt = Date()
        deliveryMeter.restart(at: startedAt)
        transportProbe.streamStarted(at: startedAt)
        transportReadTask = Task { [weak self] in
            // A second past the window, so the meter's thirty seconds have certainly closed.
            try? await Task.sleep(for: .seconds(StreamDeliveryMeter.window + 1))
            guard let self, !Task.isCancelled,
                  self.listenerGeneration.accepts(generation) else { return }
            let delivery = self.deliveryMeter.facts(now: Date())
            self.transportProbe.record(delivery: delivery)
            let reading = await self.transportProbe.read()
            guard !Task.isCancelled, self.listenerGeneration.accepts(generation) else { return }
            PrivacyLog.camera(.glasses, .transportLevel,
                              state: PrivacyToken(reading.origin.rawValue),
                              detail: PrivacyToken(reading.level.rawValue),
                              frameRate: delivery.map { Int($0.framesPerSecond.rounded()) },
                              width: delivery?.width, height: delivery?.height)
        }
    }

    /// The stream stopped streaming or was torn down. The probe notes where the SDK's log stands
    /// and reads nothing: what the link does once the video has stopped is not about the video,
    /// and a photo, which starts and stops a stream too, should not cost a pass over the log.
    private func endTransportObservation() {
        transportReadTask?.cancel()
        transportReadTask = nil
        transportProbe.streamEnded()
    }

    /// Tear down everything — called on mode switch or app termination.
    func tearDown() async {
        // Nothing may outlive a teardown, a scheduled one included: a pending idle teardown would
        // re-enter `resetSession()` on a backend that has already given everything back.
        idleTeardownTask?.cancel()
        idleTeardownTask = nil
        preparationExpiry?.cancel()
        preparationExpiry = nil
        capturePreparation?.cancel()
        capturePreparation = nil
        await stopStreaming()
        await resetSession()
        permissionGranted = false
        PrivacyLog.camera(.glasses, .tornDown)
    }
}

#endif
