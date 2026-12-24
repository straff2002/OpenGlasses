import Foundation

/// The last GPT-Live conversation in numbers, for the Developer panel. Kept in memory only, and
/// holds nothing that was said, seen or used to connect.
@MainActor
final class GPTLiveSessionFigures: ObservableObject {
    static let shared = GPTLiveSessionFigures()

    struct Session: Equatable {
        var usage: GPTLiveUsage?
        var isUsageConfirmed = false
        var videoAccepted: Bool?
        var framesSent = 0
        var closeReason = ""

        var rows: [GPTLiveCheckResult.Row] {
            let unknown = String(localized: "Not confirmed")
            let seconds = usage.map { String(localized: "\(Int($0.seconds.rounded())) s") }
            let video = usage?.videoSeconds.map { String(localized: "\(Int($0.rounded())) s") }
            let cost = usage.map { String(format: "$%.3f", GPTLiveCost.estimate($0)) }
            var rows = [
                GPTLiveCheckResult.Row(label: String(localized: "Last session"), value: seconds ?? unknown),
                GPTLiveCheckResult.Row(label: String(localized: "Video time"), value: video ?? unknown),
                GPTLiveCheckResult.Row(label: String(localized: "Estimated cost"), value: cost ?? unknown),
            ]
            if let videoAccepted {
                let value = videoAccepted ? String(localized: "Accepted") : String(localized: "Not accepted")
                rows.append(GPTLiveCheckResult.Row(label: String(localized: "Camera video"), value: value))
            }
            rows.append(GPTLiveCheckResult.Row(label: String(localized: "Frames sent"), value: String(framesSent)))
            rows.append(GPTLiveCheckResult.Row(label: String(localized: "Close reason"), value: closeReason))
            rows.append(GPTLiveCheckResult.Row(label: String(localized: "Final usage"),
                                               value: isUsageConfirmed ? String(localized: "Confirmed") : unknown))
            return rows
        }
    }

    @Published var last: Session?

    /// Collects one session's figures while it runs.
    @MainActor
    final class Recorder {
        /// Frames are counted by the camera, which is gone before OpenAI's goodbye arrives.
        var framesAtStop = 0
        private var session = Session()
        private var hasStarted = false

        func note(_ event: GPTLiveEvent) {
            switch event {
            case .started: hasStarted = true
            case .usage(let usage): session.usage = usage
            case .closed(let reason, let usage):
                session.closeReason = reason.rawValue
                if let usage { session.usage = usage }
            default: break
            }
        }

        func finish(reason: GPTLiveSessionMachine.EndReason, videoAccepted: Bool?, confirmed: Bool, framesSent: Int) {
            guard hasStarted else { return }
            if session.closeReason.isEmpty { session.closeReason = GPTLiveSessionService.logName(reason) }
            session.videoAccepted = videoAccepted
            session.isUsageConfirmed = confirmed
            session.framesSent = framesSent
            GPTLiveSessionFigures.shared.last = session
            let seconds = Int((session.usage?.seconds ?? 0).rounded())
            let video = Int((session.usage?.videoSeconds ?? 0).rounded())
            PrivacyLog.realtimeSession(.openai, .sessionStopped, detail: PrivacyToken("gptLiveUsage"),
                                       count: seconds, total: video, success: confirmed)
        }
    }
}
