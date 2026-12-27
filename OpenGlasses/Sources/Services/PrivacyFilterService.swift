import Foundation
import Vision
import UIKit
import CoreImage
import Combine

/// Which frame consumers the bystander blur is applied to (Plan CO Item 0).
///
/// The blur was written and then never called — `processFrame` had no call sites anywhere in the
/// app, so the Settings toggle was inert and the promise it made was false. Wiring it back raises
/// the question the original never answered: *which* consumers? Two constraints decide it.
///
/// 1. **An on-device reader that needs the people in the picture must see raw pixels.** The blur
///    is indiscriminate (the known-contact exemption list was removed in BK P6 as dead code), so
///    filtering ahead of such a reader destroys the signal it exists to read. Face recognition was
///    the first consumer this constraint was written for; it was removed on 2026-11-13, and with it
///    the only exemption that existed for the sake of identifying someone. What remains exempt is
///    exempt because its pixels never leave the device (the cases below say which).
/// 2. **Blurring costs a Vision pass plus a Core Image composite per frame.** The model-facing
///    paths are already throttled; camera-rate consumers share the off-main `OutboundFrameRelay`.
///
/// Every egress scope is covered. When the filter is enabled, a processing failure never returns
/// the source image: camera-rate consumers drop it in `OutboundFrameRelay`, while this service's
/// nonoptional still-image API returns an opaque replacement.
///
/// A third constraint arrived with Plan CV: **not every model-facing consumer is an egress.** A
/// frame handed to an on-device VLM never leaves the device, so there is nothing to filter, and
/// constraint 1 applies to it unchanged — the blur would degrade exactly the descriptions the
/// feature exists to produce. That decision is stated as a case below rather than left implicit,
/// because CO exists in the first place because an unstated scope decision became a toggle that
/// did nothing.
enum PrivacyFilterScope: String, CaseIterable {
    /// Frames pushed or polled into a live realtime session (Gemini Live, OpenAI Realtime).
    case liveSession
    /// The camera sent to a live session as a video track (GPT-Live, Plan OQ). The same egress as
    /// `liveSession`, at a rate that has to share the relay's one blur pass, where the stills are
    /// each filtered at their own chokepoint.
    case liveSessionVideo
    /// Stills attached to a Direct-mode LLM turn.
    case directModelTurn
    /// The frozen frame taken by Plan CE — filtered once at pin time, not per resend.
    case pinnedFrame
    /// A still attached to a delegated remote-agent task (Plan CN).
    case agentAttachment
    /// Continuous scene narration on the **on-device** VLM (Plan CV). Never filtered, and the
    /// reason is the same as constraint 1 rather than an oversight: frames never leave the device,
    /// so there is no egress to filter, and the blur is indiscriminate — it would degrade exactly
    /// the descriptions a blind wearer depends on ("someone is standing near the door" is the
    /// *point*). Narration pointed at a **cloud** model is an egress like any other and belongs on
    /// `directModelTurn`, filtered; it is not covered by this case.
    case sceneNarration
    /// Video recording to disk. Covered as of Plan CP, via `OutboundFrameRelay`.
    case recording
    /// RTMP broadcast and WebRTC browser streaming. Covered as of Plan CP.
    case broadcast
    /// Expert streaming (peer-to-peer and meeting-link transports). Covered as of Plan CP.
    case expertStream
    /// A still assessed by a vision vertical — structured vision and the HECA safety assessment.
    /// The frame is sent to a cloud model with a schema attached; an egress like any other, and
    /// one that runs on a job site full of people who did not choose to be in it.
    case visionAssessment
    /// A still from one of the continuous guidance loops — assistive mode, navigation assist, the
    /// live coach. Each sends a frame to a cloud model every few seconds for as long as it runs,
    /// which makes it the highest-volume still egress in the app.
    case assistiveGuidance
    /// A still a native tool captured on the wearer's instruction and then sent to the model,
    /// attached to a session log, or both — `capture_photo`, `photo_log`, the money identifier.
    case toolPhotoCapture
    /// A still written to the Photos library. The library is shared with every other app the
    /// wearer has granted it to and syncs off the device, so a bystander in a saved capture has
    /// left this app entirely.
    case photoLibrary
    /// A still served to an external client that asked for one — the local MCP server's
    /// `see_glasses`. The client is another process, often another machine.
    case remoteFrameRequest
    /// The live camera preview drawn on the phone's own screen. Never filtered: the pixels reach a
    /// display the wearer is already holding and go nowhere else, and blurring the preview would
    /// misrepresent what the glasses are actually sending to the consumers that *are* filtered.
    ///
    /// Plan LT §1: while the screen itself is leaving the device — recorded, shared or mirrored —
    /// with the blur on, the preview draws the blur relay's frames or nothing
    /// (`PreviewCapturePolicy`), so "goes nowhere else" stays true.
    case onDevicePreview
    /// On-device Vision/CoreML taps that consume pixels and emit only text or geometry — sign
    /// language decoding, reading-companion page detection, dwell saliency, navigation cues. Never
    /// filtered, for both halves of constraint 1: no egress exists to filter, and an indiscriminate
    /// blur over the frame destroys exactly the signal these models are reading.
    case onDeviceVision
    /// "Record this job" (Plan HE): the glasses' frames written, unfiltered, into the job's own
    /// folder on this phone, and from there to the organisation's own office and nowhere else.
    ///
    /// **Unfiltered at capture, and the one exemption that is an egress.** Every other exempt
    /// scope is exempt because its pixels never leave the device. This one is argued differently,
    /// and the argument is written here rather than left to be inferred:
    ///
    /// - The app-wide blur switch does not govern it, in either direction. With the switch on, a
    ///   relay-fed recording has holes — the relay drops every frame while the blur cannot run,
    ///   and a phone in a pocket is a locked phone — and an office that receives a recording with
    ///   holes cannot tell what happened in them. So capture is raw, and whether the recording is
    ///   blurred is decided once, by the organisation, before it is sent.
    /// - Private, protected storage on the phone is not egress. The only ways the pixels leave the
    ///   job's folder are on the roster: `jobRecordingCapture` writes them there and
    ///   `jobRecordingOfficeSync` sends the sealed bundle to the one office the phone is paired
    ///   with. There is no share sheet, no Photos save and no report attachment.
    /// - The person recording is told all of this first (`RecordingConsent`), and where the
    ///   organisation requires blur every part is put through `officeRecordingBlur` on the phone
    ///   before the bundle is sealed — or, in an app with no way to do that, nothing is recorded
    ///   at all (`JobRecordingAvailability`).
    case officeRecording
    /// The pictures of a recorded job being blurred on the phone before its bundle is sealed,
    /// because the organisation requires it (Plan HE, `BundleBlurPass`).
    ///
    /// **Filtered, and filtered whatever the app-wide switch says** (`isMandatory`). Every other
    /// filtered scope is a true passthrough while the wearer's blur setting is off, and for those
    /// that is right: the setting is theirs. This one is the organisation's rule about footage of
    /// other people going to its office, so the wearer's setting has no say in it: with the
    /// setting off the blur still runs, and a frame it cannot process is still refused.
    case officeRecordingBlur
    /// A job photo going to an expert in a handover (Plan KM P1): read from the job's own folder,
    /// blurred, downscaled and packed into the `.ogcase`, the PDF and nothing else.
    ///
    /// **Filtered whatever the app-wide switch says** (`isMandatory`), like the recorded job's
    /// blur pass and for a sharper reason: a handover goes to a person outside the job, often
    /// outside the organisation, by a channel the app cannot see past, and the plan's promise is
    /// that every photo in it is blurred. A stored photo kept while the switch was off is blurred
    /// here; one the blur cannot process is left out and counted, never sent as it was.
    case expertHandover
    /// A picture the wearer sends to an agent of their own (Plan OB, `send_picture`), or to their own
    /// computer for an agent there to look at (Plan IC).
    ///
    /// **Filtered whatever the app-wide switch says** (`isMandatory`): it goes to a service the app
    /// never sees, to be read by a model there, and the wearer is told faces in it are blurred.
    case agentPicture

    /// Whether the bystander blur is applied to this consumer when the setting is on.
    var isFiltered: Bool {
        switch self {
        case .liveSession, .liveSessionVideo, .directModelTurn, .pinnedFrame, .agentAttachment,
             .recording, .broadcast, .expertStream, .visionAssessment, .assistiveGuidance,
             .toolPhotoCapture, .photoLibrary, .remoteFrameRequest, .officeRecordingBlur, .expertHandover,
             .agentPicture:
            return true
        case .sceneNarration, .onDevicePreview, .onDeviceVision, .officeRecording:
            return false
        }
    }

    /// Whether the blur runs for this consumer even while the wearer's blur setting is off.
    ///
    /// The recorded job's blur pass: there the blur is an organisation's requirement, not a
    /// preference, and "the setting was off" must never be how an unblurred frame got into a
    /// bundle that says it is blurred. And a handover to an expert (Plan KM P1), whose every
    /// photo the plan promises is blurred. And a picture sent to the wearer's own agent.
    var isMandatory: Bool { self == .officeRecordingBlur || self == .expertHandover || self == .agentPicture }

    /// Whether pixels under this scope leave the device at all. Every filtered scope is an egress
    /// — that is why it is filtered. Of the unfiltered ones, only `officeRecording` is: its one
    /// destination is the organisation's own office, and the roster names its exits.
    var leavesTheDevice: Bool {
        switch self {
        case .sceneNarration, .onDevicePreview, .onDeviceVision:
            return false
        case .liveSession, .liveSessionVideo, .directModelTurn, .pinnedFrame, .agentAttachment, .recording,
             .broadcast, .expertStream, .visionAssessment, .assistiveGuidance, .toolPhotoCapture, .photoLibrary,
             .remoteFrameRequest, .officeRecording, .officeRecordingBlur, .expertHandover, .agentPicture:
            return true
        }
    }

    /// Consumers fed by the shared `OutboundFrameRelay` (Plan CP) rather than filtered at their own
    /// chokepoint. They run at camera rate, so they share one blur pass instead of each paying for
    /// their own — which also means adding a consumer here is a wiring change, not a new call site.
    var usesOutboundRelay: Bool {
        switch self {
        case .recording, .broadcast, .expertStream, .liveSessionVideo: return true
        case .liveSession, .directModelTurn, .pinnedFrame, .agentAttachment,
             .sceneNarration, .onDevicePreview, .onDeviceVision, .visionAssessment,
             .assistiveGuidance, .toolPhotoCapture, .photoLibrary, .remoteFrameRequest,
             .officeRecording, .officeRecordingBlur, .expertHandover, .agentPicture: return false
        }
    }
}

/// Vision must distinguish a verified empty result from an execution failure. Treating both as
/// `[]` makes an unavailable detector indistinguishable from “safe to send the original pixels.”
enum PrivacyFaceDetectionResult: Equatable {
    case success([CGRect])
    case failure
}

/// Automatically detects and blurs bystander faces in video frames.
///
/// Applied at the model-facing chokepoints listed in `PrivacyFilterScope` — the same
/// gate-at-the-chokepoint shape `FramePin` uses, and for the same reason: filtering inside
/// `CameraService` would catch consumers that must not be filtered.
@MainActor
class PrivacyFilterService: ObservableObject, StillImageFiltering {
    @Published var isEnabled = false
    @Published var facesBlurredCount: Int = 0

    /// Blur radius for face anonymization
    var blurRadius: Double = 20.0

    // BK P6: `exemptFaceprints` (a "don't blur known contacts" list) was declared but never
    // populated or read — the blur path blurs every detected face. Removed the dead field rather
    // than ship a config surface that does nothing; wiring real known-contact exemption would need
    // face-matching in the blur path (a Plan-level feature, not a mechanical honesty fix).

    /// Shared render context — `nonisolated` so the off-main `blurFaces` reuses this one Metal
    /// pipeline instead of building a fresh CIContext per frame (a classic per-frame GPU cost).
    ///
    /// Built on first use, not at init: this service is made in `AppState.init`, and an eager
    /// context runs Metal during a background launch (see `PhoneVideoSource.ciContext`). A
    /// `static let` is initialised once, lazily and thread-safely, from whichever thread asks.
    private nonisolated static let sharedCIContext = CIContext()
    private nonisolated var ciContext: CIContext { Self.sharedCIContext }

    /// Whether processing is currently possible, and why not when it isn't. Suspension used to be
    /// a lone Bool set by the background-resource path; W04.1 widened it to the full lifecycle
    /// (scene phase and device lock) so the relay drops frames in every window where the blur
    /// cannot be relied on, not only the one window someone remembered to call `suspend()` from.
    private var availability = PrivacyFilterAvailability()

    /// Read-only view of the suspend state for `OutboundFrameRelay` (Plan CP), which has to make
    /// the same passthrough decision per frame. Named for the original background-only cause; it
    /// now answers "is protected filtering unavailable for *any* reason".
    var isSuspendedForBackground: Bool { !availability.isAvailable }

    /// Why filtering is unavailable, for drop-reason logging. `nil` while it is available.
    var unavailableReason: PrivacyFilterAvailability.Unavailable? { availability.unavailableReason }

    /// Increments each time availability returns. `OutboundFrameRelay` watches this to throw away
    /// face rectangles detected before the app went away — see `PrivacyFilterAvailability`.
    var resumeGeneration: Int { availability.resumeGeneration }

    // MARK: - Public API

    /// Suspend face blurring (background optimization — no UI visible, save CPU).
    func suspend() {
        availability.suspend()
        PrivacyLog.camera(.privacyFilter, .suspended)
    }

    /// Resume face blurring after returning to foreground.
    func resume() {
        availability.resume()
        PrivacyLog.camera(.privacyFilter, .resumed)
    }

    /// Feed the app's scene phase in. `.inactive` counts as unavailable on purpose: it is the
    /// lock-screen/app-switcher transition window, and a frame in flight through it must not be
    /// published on the assumption that the blur pass still completed.
    func noteScenePhase(_ phase: PrivacyFilterAvailability.Phase) {
        let before = availability.isAvailable
        availability.note(phase: phase)
        logAvailabilityChange(from: before)
    }

    /// Feed device-lock state in (`UIApplication.protectedData*` notifications).
    func noteProtectedDataAvailable(_ available: Bool) {
        let before = availability.isAvailable
        availability.noteProtectedData(available: available)
        logAvailabilityChange(from: before)
    }

    private func logAvailabilityChange(from wasAvailable: Bool) {
        guard wasAvailable != availability.isAvailable else { return }
        if availability.isAvailable {
            PrivacyLog.camera(.privacyFilter, .resumed)
        } else {
            PrivacyLog.camera(.privacyFilter, .suspended)
        }
    }

    /// Process a protected still-image path. With the filter off this is a true passthrough; with
    /// it on, the source image is returned only after Vision successfully reports no faces.
    /// Suspension or any conversion/detection/composite failure returns an opaque replacement.
    func processFrame(_ image: UIImage, mandatory: Bool = false) -> UIImage {
        switch attemptProcess(image, mandatory: mandatory) {
        case .success(let processed): return processed
        case .failure(let failure): return failClosedFrame(like: image, reason: failure.reason)
        }
    }

    /// The same decision as `processFrame`, reporting failure as `nil` instead of substituting an
    /// opaque frame.
    ///
    /// Both answers are fail-closed — neither ever returns unfiltered pixels — but they suit
    /// different callers. A live session and a pin take `nil` and send nothing, because a model shown
    /// an opaque image answers about it (Plan OT). A still reader is about to spend a model call, a
    /// file write or a Photos entry on this one image, and would rather be told it cannot have it.
    func processFrameOrUnavailable(_ image: UIImage, mandatory: Bool = false) -> UIImage? {
        switch attemptProcess(image, mandatory: mandatory) {
        case .success(let processed):
            return processed
        case .failure(let failure):
            PrivacyLog.camera(.privacyFilter, .frameRejected, detail: PrivacyToken(failure.reason))
            return nil
        }
    }

    /// Why a frame could not be filtered. Carried rather than logged in place so the two public
    /// entry points above can each log it in their own shape exactly once.
    private struct FilterFailure: Error { let reason: String }

    /// - Parameter mandatory: the blur is somebody else's requirement, not the wearer's setting
    ///   (`PrivacyFilterScope.isMandatory`), so the setting being off is not a passthrough.
    private func attemptProcess(_ image: UIImage, mandatory: Bool) -> Result<UIImage, FilterFailure> {
        guard isEnabled || mandatory else { return .success(image) }
        guard availability.isAvailable else {
            return .failure(FilterFailure(
                reason: availability.unavailableReason?.rawValue ?? "suspended"))
        }
        guard let cgImage = image.cgImage else {
            return .failure(FilterFailure(reason: "conversionFailed"))
        }

        let faceRects: [CGRect]
        switch Self.detectFaces(in: cgImage) {
        case .success(let detected):
            faceRects = detected
        case .failure:
            return .failure(FilterFailure(reason: "detectionFailed"))
        }
        guard !faceRects.isEmpty else { return .success(image) }  // verified no-face result

        guard let blurred = blurFaces(in: image, faceRects: faceRects) else {
            return .failure(FilterFailure(reason: "compositeFailed"))
        }
        facesBlurredCount += faceRects.count
        return .success(blurred)
    }

    /// The single entry point for call sites: blur for `scope`, or hand the frame back untouched
    /// when that consumer is exempt (`PrivacyFilterScope.isFiltered`) or the filter is off.
    ///
    /// Callers pass their scope rather than deciding for themselves, so "is this consumer
    /// exempt?" is answered in one tested place instead of at each chokepoint.
    func filtered(_ image: UIImage, for scope: PrivacyFilterScope) -> UIImage {
        guard scope.isFiltered else { return image }
        return processFrame(image, mandatory: scope.isMandatory)
    }

    /// `filtered(_:for:)` for still readers: `nil` means "this scope must be filtered and it could
    /// not be", which a caller turns into `.unavailable` rather than into raw pixels. See
    /// `FilteredStill` for why the still paths need the difference and the camera-rate ones do not.
    func filteredOrUnavailable(_ image: UIImage, for scope: PrivacyFilterScope) -> UIImage? {
        guard scope.isFiltered else { return image }
        return processFrameOrUnavailable(image, mandatory: scope.isMandatory)
    }

    // MARK: - Face Detection

    nonisolated static func detectFaces(in cgImage: CGImage) -> PrivacyFaceDetectionResult {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])

        do {
            try handler.perform([request])
            guard let results = request.results else { return .failure }

            // Convert normalized rects to image coordinates
            let imageWidth = CGFloat(cgImage.width)
            let imageHeight = CGFloat(cgImage.height)

            return .success(results.map { face in
                let box = face.boundingBox
                // Vision uses bottom-left origin, flip to top-left
                return CGRect(
                    x: box.origin.x * imageWidth,
                    y: (1 - box.origin.y - box.height) * imageHeight,
                    width: box.width * imageWidth,
                    height: box.height * imageHeight
                )
            })
        } catch {
            return .failure
        }
    }

    /// A failure marker that contains none of the source pixels. The lower-rate filtering API is
    /// intentionally nonoptional because its remaining call sites expect an image. An opaque
    /// frame preserves that contract while making encoder success safe; zero-size/non-renderable
    /// inputs become an empty `UIImage`, which downstream encoders reject rather than expose.
    private func failClosedFrame(like image: UIImage, reason: String) -> UIImage {
        PrivacyLog.camera(.privacyFilter, .frameRejected, detail: PrivacyToken(reason))
        let size = image.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return UIImage()
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(image.scale, 1)
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    // MARK: - Face Blurring

    private nonisolated func blurFaces(in image: UIImage, faceRects: [CGRect]) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }

        let ciImage = CIImage(cgImage: cgImage)
        let imageSize = ciImage.extent.size

        // Create a blurred version of the entire image
        guard let blurFilter = CIFilter(name: "CIGaussianBlur") else { return nil }
        blurFilter.setValue(ciImage, forKey: kCIInputImageKey)
        blurFilter.setValue(20.0, forKey: kCIInputRadiusKey)

        guard let blurredImage = blurFilter.outputImage else { return nil }

        // Crop blurred image to original bounds (blur expands edges)
        let croppedBlurred = blurredImage.cropped(to: ciImage.extent)

        // Create a composite: original image with blurred face regions
        var result = ciImage

        for faceRect in faceRects {
            // Expand face rect slightly for better coverage
            let expanded = faceRect.insetBy(dx: -faceRect.width * 0.15, dy: -faceRect.height * 0.15)

            // Convert to CIImage coordinates (flip Y)
            let ciRect = CGRect(
                x: expanded.origin.x,
                y: imageSize.height - expanded.origin.y - expanded.height,
                width: expanded.width,
                height: expanded.height
            )

            // Create an oval mask for natural face shape
            _ = CIVector(x: ciRect.origin.x, y: ciRect.origin.y,
                         z: ciRect.width, w: ciRect.height)

            // Use a radial gradient as an elliptical mask
            guard let radialGradient = CIFilter(name: "CIRadialGradient") else { return nil }
            let center = CIVector(x: ciRect.midX, y: ciRect.midY)
            radialGradient.setValue(center, forKey: "inputCenter")
            radialGradient.setValue(min(ciRect.width, ciRect.height) * 0.4, forKey: "inputRadius0")
            radialGradient.setValue(max(ciRect.width, ciRect.height) * 0.55, forKey: "inputRadius1")
            radialGradient.setValue(CIColor.white, forKey: "inputColor0")
            radialGradient.setValue(CIColor.clear, forKey: "inputColor1")

            guard let maskImage = radialGradient.outputImage else { return nil }

            // Blend blurred face region with original using mask
            guard let blendFilter = CIFilter(name: "CIBlendWithMask") else { return nil }
            blendFilter.setValue(croppedBlurred, forKey: kCIInputImageKey)
            blendFilter.setValue(result, forKey: kCIInputBackgroundImageKey)
            blendFilter.setValue(maskImage, forKey: kCIInputMaskImageKey)

            guard let blended = blendFilter.outputImage else { return nil }
            result = blended.cropped(to: ciImage.extent)
        }

        // Render final image
        guard let outputCGImage = ciContext.createCGImage(result, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: outputCGImage, scale: image.scale, orientation: image.imageOrientation)
    }
}
