import CoreGraphics
import Foundation

/// Why a tool-started recording could not be wired to the privacy-filtered frame source.
enum VideoRecordingToolError: LocalizedError {
    case outboundFramesUnavailable

    var errorDescription: String? {
        switch self {
        case .outboundFramesUnavailable:
            return "the privacy-filtered camera pipeline is not available"
        }
    }
}

/// Allows the AI agent to start/stop video recording from the glasses camera.
/// Records video + audio from the glasses microphone with optional live transcription.
/// Recordings are saved locally with no time limit — ideal for clinical interviews,
/// meetings, or any long-form capture.
struct VideoRecordingTool: NativeTool {
    let name = "video_recording"
    let description = """
        Start or stop video recording from the smart glasses camera with audio. \
        Recordings include the glasses microphone audio, have no time limit, and are always saved on stop — to the app's Recordings folder, and to the Photos library (Glasses album) unless the user has turned that off. \
        Optionally transcribes speech in real-time alongside the recording. \
        Use when the user says 'start recording', 'record this', 'film this', \
        'watch what I'm doing', 'stop recording', or 'save the video'. \
        For clinical interviews or meetings, enable transcription with transcribe=true.
        """

    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "enum": ["start", "stop", "status"],
                "description": "Action to perform: start recording, stop recording (saves the file), or check status"
            ],
            "transcribe": [
                "type": "boolean",
                "description": "Enable live transcription alongside recording (default: true for interviews/meetings)"
            ]
        ],
        "required": ["action"]
    ]

    weak var cameraService: CameraService?
    weak var videoRecorder: VideoRecordingService?
    weak var medicalExportService: MedicalExportService?

    init(cameraService: CameraService, videoRecorder: VideoRecordingService,
         medicalExportService: MedicalExportService? = nil) {
        self.cameraService = cameraService
        self.videoRecorder = videoRecorder
        self.medicalExportService = medicalExportService
    }

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change a video recording")
        guard let action = args["action"] as? String else {
            return "Please specify an action: start, stop, or status."
        }
        guard let camera = cameraService, let recorder = videoRecorder else {
            return "Recording service not available."
        }

        switch action {
        case "start":
            ActivityToolReporting.title("Didn't start recording video")
            let isRecording = await MainActor.run { recorder.isRecording }
            if isRecording {
                let duration = await MainActor.run { recorder.formattedDuration }
                return "Already recording (\(duration)). Say 'stop recording' when you're done."
            }

            // Ensure camera is streaming
            do {
                try await camera.ensurePermission()
                if await !MainActor.run(body: { camera.isStreaming }) {
                    try await camera.startStreaming()
                }
            } catch {
                return "Could not start camera: \(error.localizedDescription)"
            }

            // Default to transcription enabled
            let transcribe = args["transcribe"] as? Bool ?? true

            // Start recording with optional transcription. Saving is not opt-in any more —
            // every finished recording is filed on stop, whatever started it.
            do {
                try await MainActor.run {
                    recorder.autoTranscribe = transcribe
                    // Encode at the size frames actually arrive in, so the derived bitrate
                    // matches the picture (the 720x1280 fallback is the glasses' native tier).
                    let frameSize = camera.latestStillSize ?? CGSize(width: 720, height: 1280)
                    // W04.1: the shared blur relay, never `camera.framePublisher`. The app-side
                    // record button was moved onto the relay in Plan CP and this path was not, so
                    // a recording started by voice wrote raw pixels to disk while the Settings
                    // toggle said bystanders were blurred. Recording is refused outright rather
                    // than falling back to the raw publisher if the relay cannot be reached: an
                    // unfilterable recording is the failure this whole surface exists to prevent.
                    guard let app = AppStateProvider.shared else {
                        throw VideoRecordingToolError.outboundFramesUnavailable
                    }
                    do {
                        try recorder.startRecording(
                            from: app.twoCameraRecording.frames(from: app.outboundFrames.publisher),
                            bitrate: Config.recordingBitrateOverride,   // nil → derived from frameSize
                            outputSize: frameSize
                        )
                    } catch {
                        app.twoCameraRecording.stop()
                        throw error
                    }
                }
                ActivityToolReporting.title("Started recording video")
                var response = "Recording started with audio from the glasses microphone. The video is saved automatically when you stop."
                if transcribe {
                    response += " Live transcription is running — a text transcript will be saved alongside the video."
                }
                response += " Say 'stop recording' when you're done — there is no time limit."
                // Low (but sufficient) disk: lead with the warning so it's actually heard.
                if let warning = await MainActor.run(body: { recorder.lowStorageWarning }) {
                    response = warning + " " + response
                }
                return response
            } catch {
                return "Could not start recording: \(error.localizedDescription)"
            }

        case "stop":
            ActivityToolReporting.title("Didn't stop a video recording")
            let isRecording = await MainActor.run { recorder.isRecording }
            guard isRecording else {
                return "No recording in progress."
            }

            let duration = await MainActor.run { recorder.formattedDuration }
            let url = await recorder.stopRecording()
            let transcript = await MainActor.run { recorder.recordingTranscript }
            let saveSummary = await MainActor.run { recorder.lastSaveSummary }

            var response: String
            if url != nil {
                ActivityToolReporting.title("Stopped recording video")
                // Name the destinations that actually took, rather than the ones we hoped for.
                // `summary` is a whole sentence either way, including the one that has to admit
                // nothing landed — so it is appended rather than folded into a lead-in that
                // would only make sense for the happy case.
                response = "Recording stopped (\(duration)). "
                         + (saveSummary ?? "The video with audio was saved.")
            } else {
                ActivityToolReporting.title("Stopped recording video, but it wasn't saved")
                response = "Recording stopped (\(duration)) but the file could not be saved."
            }

            if !transcript.isEmpty {
                let wordCount = transcript.split(separator: " ").count
                response += " Transcript saved to Documents/Transcripts (\(wordCount) words)."

                // Auto-export if configured
                if Config.autoExportEnabled, let exportService = medicalExportService {
                    let config = await MainActor.run { exportService.configurationStore.configuration }
                    if config.isConfigured && config.platform.usesFHIR {
                        // The recorder's own transcript: speech-to-text, not model text.
                        let exportResult = await exportService.exportToFHIR(
                            transcript: transcript,
                            duration: duration,
                            date: Date(),
                            origin: .automaticTranscription
                        )
                        if exportResult.success {
                            response += " Auto-exported to FHIR server."
                        } else {
                            response += " Auto-export failed: \(exportResult.message) You can export manually."
                        }
                    } else {
                        // Create a protected share file in the default format. The lease is held
                        // by the export coordinator, so an auto-export nobody shares is cleaned up
                        // on backgrounding rather than left on disk.
                        let created = await MainActor.run {
                            (try? exportService.createExportLease(
                                transcript: transcript,
                                duration: duration,
                                date: Date(),
                                format: Config.defaultExportFormat,
                                origin: .automaticTranscription
                            )) != nil
                        }
                        if created {
                            response += " Export file created in \(Config.defaultExportFormat.rawValue) format."
                        }
                    }
                }

                // Include transcript for agent to summarize or share
                let previewLength = min(transcript.count, 2000)
                let preview = String(transcript.prefix(previewLength))
                let truncated = transcript.count > 2000 ? "\n\n[...transcript truncated, full version saved to file]" : ""
                response += "\n\n--- TRANSCRIPT ---\n\(preview)\(truncated)"
            }

            return response

        case "status":
            ActivityToolReporting.noRow()
            let isRecording = await MainActor.run { recorder.isRecording }
            if isRecording {
                let duration = await MainActor.run { recorder.formattedDuration }
                let transcript = await MainActor.run { recorder.recordingTranscript }
                var response = "Currently recording — \(duration) elapsed."
                if !transcript.isEmpty {
                    let wordCount = transcript.split(separator: " ").count
                    response += " Transcript: \(wordCount) words so far."
                }
                return response
            } else {
                return "Not currently recording."
            }

        default:
            return "Unknown action '\(action)'. Use start, stop, or status."
        }
    }
}
