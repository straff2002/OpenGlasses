import Combine
import UIKit

/// Plan CQ P1 — the camera seam.
///
/// Companion to Plan AH's `GlassesDisplayBackend`, and created for the same reason: the app had
/// exactly one implementation of a hardware capability, wired directly into the service that
/// every feature consumes. On the display side that was fixed before a second device arrived.
/// On the camera side it wasn't, so `CameraService` imported `MWDATCamera` and roughly fifty
/// files imported `CameraService`.
///
/// The split is: a backend owns the *device* (sessions, streams, permissions, recovery), and
/// `CameraService` owns everything backend-neutral (the published state features observe, the
/// iPhone-camera fallback, saving to the photo library, the frame cache). Consumers keep talking
/// to `CameraService` and never learn a backend exists.
@MainActor
protocol GlassesCameraBackend: AnyObject {

    /// What this backend can do. Static per backend; `CameraService` republishes it so features
    /// and Settings can ask without reaching for the backend itself.
    var capabilities: CameraCapabilities { get }

    /// Everything the backend wants the coordinator to know. One stream rather than a delegate
    /// so `CameraService` can mirror it into `@Published` state in a single place.
    var events: PassthroughSubject<CameraBackendEvent, Never> { get }

    /// Whether the backend could serve a capture *right now* — registered, connected, permitted.
    ///
    /// This drives the iPhone-camera fallback decision, and it is deliberately a live check
    /// rather than a cached flag: the failure it exists to prevent is a capture that silently
    /// photographs a phone lying on a desk while the user is pointing their glasses elsewhere.
    ///
    /// - Parameter configuringIfNeeded: whether the backend may do one-time setup in order to
    ///   answer. The Meta backend configures the SDK on demand here, and **that prompts for
    ///   Bluetooth** — which is correct at a capture, and wrong from a view body that merely
    ///   wants to describe the connected device. UI passes `false` and accepts a pessimistic
    ///   answer; anything about to actually use the camera passes `true`.
    func isReady(configuringIfNeeded: Bool) -> Bool

    /// Cached permission state. Settable because the app's early-permission path grants it out
    /// of band and tells the camera about it afterwards.
    var permissionGranted: Bool { get set }

    func ensurePermission() async throws

    /// The glasses-side camera permission as it stands (Plan HX P3). With `asking`, and only
    /// then, a permission that is not granted is asked for — once, where `ensurePermission()`
    /// retries. Never throws: how it ended is the answer, and the backend is the only place the
    /// device layer's own error is still there to be summarised.
    ///
    /// Defaulted to the cached flag, because a backend with no permission of its own to read —
    /// every test fake that is not about this — should not have to say so.
    func cameraPermission(asking: Bool) async -> GlassesCameraPermission

    /// Capture a single still. Implementations return encoded image data (JPEG).
    func capturePhoto() async throws -> Data

    /// Plan OX: whether a photo larger than `capturePhoto()`'s can be asked for right now. Read at
    /// each photo, because the wearer's switch is part of the answer.
    ///
    /// Defaulted to false, because most cameras have one kind of still.
    var takesFullSizePhotos: Bool { get }

    /// Capture a single still at the camera's full size (JPEG or HEIC, as the glasses made it).
    /// Slower than `capturePhoto()`, and live video stops for as long as it takes. Falls back to an
    /// ordinary photo rather than failing where it still can.
    func captureFullSizePhoto() async throws -> Data

    /// Plan OD P4: start bringing the camera up for a photo that is about to be asked for, and
    /// return at once. The next capture uses what this brought up, or waits for it. Never asks for a
    /// permission, never reports a failure (the capture does), and puts the camera away by itself
    /// when no photo follows.
    ///
    /// Defaulted to nothing, because most cameras answer a capture without a slow start.
    func prepareForCapture()

    /// The photo `prepareForCapture()` was for is not coming.
    func endCapturePreparation()

    func startStreaming() async throws
    func stopStreaming() async

    /// Release everything. Called on mode switch and app termination.
    func tearDown() async

    /// Plan FD P1 — how much automatic work the backend currently has armed: retry rungs, stall
    /// and idle timers, a start still climbing, a device transition in flight.
    ///
    /// Exists so that "no automatic loop remains after a stop" can be *asserted* rather than
    /// hoped for. Defaulted to zero, because a backend with no automatic work of its own — every
    /// test fake, and any future backend that simply has none — should not have to say so.
    var scheduledWorkCount: Int { get }

    /// Plan HJ P1 — where the app is: in front, in the background, or behind a locked screen.
    /// Feeds the stream-end table (`StreamEndRecoveryPolicy`) and, on the way back to the front,
    /// resumes a ladder that parked while nobody could see it. Presence alone changes nothing
    /// about a running stream.
    ///
    /// Defaulted to nothing, because a backend with no recovery ladder has nothing to feed.
    func notePresence(_ presence: StreamEndRecoveryPolicy.Presence)

    /// Where to read the listed device whose link is connected, from the app's connection owner
    /// (`GlassesConnectionSnapshot.connectedDeviceId`). A backend that binds its session to one of
    /// several listed devices asks this at bind time (`CameraDeviceBinding`).
    ///
    /// Defaulted to nothing, because a backend with no device choice to make has nothing to read.
    func readConnectedDevice(from read: @escaping () -> String?)

    /// Plan IG P4 — whether this backend's own readiness already says the link is up.
    ///
    /// `CameraService` asks the app's connection owner (`GlassesConnectionService`, Meta's link)
    /// before trusting a backend. A backend with a link of its own (HeyCyan's BLE session) is not
    /// on that owner's books at all, so asking it would always say "away". Such a backend answers
    /// true here and `isReady(configuringIfNeeded:)` alone decides. Defaulted to false: every
    /// backend that rides Meta's link keeps the existing rule.
    var judgesItsOwnLink: Bool { get }

    /// Plan NC §3: a photo has been asked for and has not landed, so the lens waits. Defaulted to
    /// false: only Meta's camera shares its link with a lens.
    var isPhotoOwed: Bool { get }
}

extension GlassesCameraBackend {
    var scheduledWorkCount: Int { 0 }

    var takesFullSizePhotos: Bool { false }

    func captureFullSizePhoto() async throws -> Data { try await capturePhoto() }

    var judgesItsOwnLink: Bool { false }

    func prepareForCapture() {}

    func endCapturePreparation() {}

    var isPhotoOwed: Bool { false }

    func notePresence(_ presence: StreamEndRecoveryPolicy.Presence) {}

    func readConnectedDevice(from read: @escaping () -> String?) {}

    func cameraPermission(asking: Bool) async -> GlassesCameraPermission {
        permissionGranted ? .granted : .notChecked
    }
}

/// Status of a backend's video stream, as the UI understands it.
enum CameraStreamingStatus: String, Sendable, Equatable {
    case streaming, waiting, stopped
}

/// Why the backend currently is not delivering pictures.
///
/// Plan FD P0. `CameraStreamingStatus` collapses every one of these into `.waiting`, which is the
/// right amount of detail for the two call sites that grew up with it and far too little for a
/// wearer: "connecting", "paused", "nothing is arriving" and "nothing is decoding" are four
/// different situations, and only one of them is the one they can fix by putting the glasses back
/// on. Carried alongside the coarse status rather than replacing it.
///
/// Every case is something the backend **observed** — a state the SDK reported, or a verdict from
/// the decoder's own liveness clocks. Nothing here is inferred from a quiet moment, and nothing
/// here names a cause the app cannot see.
enum CameraWaitReason: String, Sendable, Equatable {
    /// A start, a warm-up or a reconnect is under way.
    case connecting
    /// The SDK paused the stream. Since DAT 0.9 a doff lands here, as do closed hinges.
    case paused
    /// The liveness clocks say nothing is arriving from the glasses at all.
    case framesUnavailable
    /// The liveness clocks say samples are arriving and none of them is becoming a picture.
    case decodingStalled
    /// A stop is in flight.
    case stopping
}

/// Backend → coordinator notifications.
enum CameraBackendEvent {
    /// A new frame, or nil to invalidate the cached frame.
    ///
    /// The nil case matters: a torn-down session's last frame must not survive to stand in for
    /// the next capture. That rule is enforced twice on purpose — here, and by the freshness
    /// check inside the backend that refuses a stale frame as a photo fallback.
    ///
    /// `fresh` says whether this picture was newly produced from this frame, or is the previous
    /// one handed over again while the decoder waits for a keyframe. The app should keep seeing a
    /// held picture — that is why one is held — but it is not a new view of the world, so it must
    /// not move the freshness clock. The distinction was already made inside the backend; carrying
    /// it across the seam is what lets the coordinator answer "how old is what I can see".
    case frame(UIImage?, fresh: Bool)
    case status(CameraStreamingStatus)
    /// Why pictures are not flowing, or nil when the backend has no such observation. Emitted on
    /// change rather than per frame.
    case waitReason(CameraWaitReason?)
    case streamingChanged(Bool)
    case debug(String)
    /// Actionable compatibility copy ("update the Meta AI app…"), or nil when compatible.
    case compatibilityNotice(String?)
    /// The glasses refused this build of the app. Unlike a notice this is never taken back: the
    /// coordinator latches it for the process (`SDKRefusalLatch`).
    case sdkRefused
    /// Transient, actionable condition the wearer can clear right now — a stream paused because
    /// the glasses were taken off, say. Deliberately not `compatibilityNotice`: telling someone to
    /// update their firmware when they simply doffed the glasses sends them somewhere useless.
    case transientNotice(String)
    case registrationProgress(Int)
    /// How a permission check or request made on the way to the camera ended (Plan HX P3).
    /// `ensurePermission()` only returns or throws, and what it throws has lost the device
    /// layer's reason; this carries the status out for the connection's diagnosis.
    case cameraPermission(GlassesCameraPermission)
}

extension CameraBackendEvent {
    /// Invalidate the cached frame. A cleared cache has nothing to be fresh about, so spelling the
    /// label out at every teardown would be noise.
    static var frameCleared: CameraBackendEvent { .frame(nil, fresh: false) }
}
