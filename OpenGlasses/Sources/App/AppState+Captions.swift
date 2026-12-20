import AVFoundation
import Speech
import UIKit

/// The app side of the Captions button and its spoken phrases. The rules are in
/// `CaptionsControl.swift`; this file reads state and calls what exists.
@MainActor
extension AppState {

    func makeCaptionsController() -> CaptionsController {
        let captions = ambientCaptions
        let wakeWord = wakeWordService
        var awakeBefore: Bool?
        return CaptionsController(.init(
            isRunning: { captions.isActive },
            isTranscribing: { captions.isTranscribing },
            start: { captions.start() },
            stop: { captions.stop() },
            heldBySession: { [weak self] in
                guard let self else { return false }
                return self.liveHintsRunning || self.talkThroughRunning
            },
            featureOn: { Config.ambientCaptionsEnabled },
            micMuted: { [weak self] in self?.micMuted ?? false },
            liveSessionOwnsMic: { wakeWord.liveSessionOwnsMicrophone },
            requestPermissions: {
                guard await AVAudioApplication.requestRecordPermission() else { return (false, true) }
                let speech = await Self.requestSpeechRecognition()
                return (true, speech)
            },
            engineRunning: { wakeWord.audioEngineRunning },
            listenerWanted: { wakeWord.idleListenerWanted },
            ensureEngine: { try await wakeWord.ensureAudioEngineRunningForConsumers() },
            releaseEngineIfUnneeded: { wakeWord.releaseConsumerEngineIfUnneeded() },
            keepScreenAwake: { awake in
                let app = UIApplication.shared
                if awake, awakeBefore == nil {
                    awakeBefore = app.isIdleTimerDisabled
                    app.isIdleTimerDisabled = true
                } else if !awake, let before = awakeBefore {
                    app.isIdleTimerDisabled = before
                    awakeBefore = nil
                }
            },
            notify: { NoticeCenter.shared.post($0, severity: .warning, source: .app) }))
    }

    nonisolated private static func requestSpeechRecognition() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        guard status == .notDetermined else { return status == .authorized }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    /// "Start captions", "captions off" (`CaptionsVoiceCommand`). Returns whether the words were
    /// taken. "Stop captions" with none running goes on to the assistant.
    func handleCaptionsVoiceCommand(_ text: String) async -> Bool {
        guard let command = CaptionsVoiceCommand.parse(text) else { return false }
        let line: String
        switch command {
        case .start:
            if ambientCaptions.isActive {
                line = CaptionsCopy.alreadyRunning
            } else if let refusal = await captionsController.start() {
                line = refusal.message
            } else {
                line = CaptionsCopy.started
            }
        case .stop:
            guard ambientCaptions.isActive else { return false }
            if CaptionsControlPolicy.tap(running: true, heldBySession: liveHintsRunning || talkThroughRunning) == .stop {
                ambientCaptions.stop()
                line = CaptionsCopy.stopped
            } else {
                line = CaptionsCopy.heldBySession
            }
        }
        // Said and shown: the person using captions may not hear it.
        NoticeCenter.shared.post(line, severity: .advisory, source: .app)
        await speechService.speak(line, source: .acknowledgement)
        return true
    }
}
