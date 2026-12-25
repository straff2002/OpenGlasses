import Combine
import Foundation
import UIKit

/// The app side of GPT-Live's camera: which relay its video comes from, and what decides whether a
/// frame may go.
extension AppState {

    /// Hands every new GPT-Live session **`outboundFrames.publisher`, never
    /// `cameraService.framePublisher`**: the relay is where the bystander blur runs.
    /// `OutboundFrameConsumer.gptLiveVideoTrack` is the roster entry.
    ///
    /// The camera is read, never started: the live session has already claimed it, or not.
    func connectGPTLive() {
        for session in [openAIRealtimeSession, geminiLiveSession] as [RealtimeSessionManager] {
            session.onGPTLiveBackend = { [weak self, weak session] backend in
                guard let self else { return }
                backend.cameraSource = GPTLiveCameraSource(frames: self.outboundFrames.publisher) { [weak self, weak session] in
                    self?.gptLiveCameraState(for: session) ?? GPTLiveCameraState()
                }
            }
        }
    }

    private func gptLiveCameraState(for session: RealtimeSessionManager?) -> GPTLiveCameraState {
        var state = GPTLiveCameraState()
        guard let session else { return state }
        state.isOn = session.isActive && session.startsCamera && cameraService.isStreaming
        state.pinned = framePin.pinnedFrame
        state.isBlurOn = privacyFilter.isEnabled
        state.isPhoneActive = !privacyFilter.isSuspendedForBackground
        state.powerMultiplier = PowerPolicyService.shared.posture.frameIntervalMultiplier
        return state
    }
}
