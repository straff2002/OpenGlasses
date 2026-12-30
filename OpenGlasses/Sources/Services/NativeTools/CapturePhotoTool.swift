import Foundation
import UIKit

/// Allows the AI to proactively capture a photo from the glasses camera.
/// Unlike the existing DocumentScanTool (OCR-focused) or BarcodeScannerTool,
/// this tool simply captures and returns image data for the LLM to analyze.
/// Inspired by VisionClaw's capture_photo tool.
struct CapturePhotoTool: NativeTool {
    let name = "capture_photo"
    let description = "Capture a photo from the camera (\(GlassesSupportPolicy.toolCameraSource)) for visual analysis. Use when you need to see what the user is looking at, or when the user says 'look at this', 'what do you see', 'take a photo'. Returns the image for your analysis."

    /// Typed as the privacy chokepoint (W04.1): this tool's whole job is to produce a still that
    /// goes to the model, so the unfiltered accessor must not be within its reach.
    let cameraService: any FilteredStillProviding

    /// The open job, when there is one (Plan FO P2a). A plain capture taken during a visit is
    /// evidence of that visit — the technician said "look at this" while standing in front of the
    /// machine — so it joins the job's photos with its time, its task and the reason it was taken,
    /// and is then offered (not assumed) at the close-job review. Nil when nothing is wired, which
    /// is every build of this tool that is not the app's own.
    var jobEvidence: (any JobEvidenceFiling)?

    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "reason": [
                "type": "string",
                "description": "Brief reason for capturing (shown to user). E.g. 'Let me take a look at that.'"
            ]
        ],
        "required": [] as [String]
    ]

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't take a photo")
        let reason = (args["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Two requests rather than one `.cachedFrameThenPhoto`, so the log still distinguishes a
        // reused stream frame from a fresh shutter — the two have different battery and latency
        // stories and the diagnostics pane reads them apart.
        if let still = await cameraService.filteredStill(for: .toolPhotoCapture).still,
           let raw = still.jpegData(compressionQuality: 0.8) {
            ActivityToolReporting.title("Took a photo for you")
            fileOnTheJob(raw, reason: reason)
            return reply(LLMImagePreparer.prepared(raw), event: .captureFallbackUsed)
        }

        // `source: .photoOnly` and not `CameraService.capturePhoto()`: the shutter image is exempt
        // for its *existing* consumer — the wearer's own framed shot in their Photos library — and
        // this one is neither. It goes to a cloud model and, while a job is open, into a record a
        // customer will read.
        let captured = await cameraService.filteredStill(for: .toolPhotoCapture, source: .photoOnly)
        guard let raw = captured.jpegData(compressionQuality: 0.8) else {
            let refusal = await cameraService.cameraRefusalNotice()
            if refusal == nil, captured.unavailableReason == .filterUnavailable { return Self.blurCouldNotRunReply }
            return Self.unavailableReply(refusal: refusal)
        }
        ActivityToolReporting.title("Took a photo for you")
        fileOnTheJob(raw, reason: reason)
        return reply(LLMImagePreparer.prepared(raw), event: .photoCaptured)
    }

    /// The reply when a photo was taken and its faces could not be blurred, so it goes nowhere. The
    /// usual cause is a locked phone, which trying again cannot fix.
    static let blurCouldNotRunReply = "No photo: Blur Bystander Faces is on and couldn't run, so the picture was not used. "
        + "It can't run while the phone is locked or Avenkin isn't open on screen. Tell the user to open Avenkin and ask again, "
        + "or that they can turn off Blur Bystander Faces in Settings."

    /// The reply when there is no picture. When the glasses are refusing the camera (an update
    /// they ask for), the refusal goes to the model with its fix: a field report had the camera
    /// refused on every start while the model, told only "could not capture", asked the wearer to
    /// look again. The spoken notice is said once per launch, so the model is the only voice left
    /// to repeat it when the wearer asks again.
    static func unavailableReply(refusal: String?) -> String {
        CameraRefusalReply.reply("Could not capture a photo from the camera.", refusal: refusal)
    }

    /// Attach the still to the open job, if one is open. The bytes are the filtered ones the
    /// accessor returned — the same copy the model gets — because filtering is not inherited and
    /// the archive is the copy that survives.
    private func fileOnTheJob(_ data: Data, reason: String?) {
        guard let jobEvidence, jobEvidence.isOpenForEvidence else { return }
        jobEvidence.attachPhoto(data,
                                caption: reason?.isEmpty == false ? reason : nil,
                                origin: .capture,
                                filterWasOn: Config.privacyFilterEnabled)
    }

    /// `data` is already bounded by `LLMImagePreparer` — Anthropic's 5 MB inline cap.
    private func reply(_ data: Data, event: PrivacyLog.CameraEvent) -> String {
        let sizeKB = data.count / 1024
        PrivacyLog.camera(.glasses, event, kilobytes: sizeKB)
        return "[IMAGE_CAPTURED:\(data.base64EncodedString())] Photo captured successfully (\(sizeKB) KB). Analyze the image to respond to the user."
    }
}
