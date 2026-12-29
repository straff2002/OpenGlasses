import AppIntents
import UIKit

#if !AVENKIN_PHONE_ONLY
/// "Listen for Wake Word" (Plan PE): starts the wake word in the background, for an automation the
/// wearer makes in Shortcuts, "when my glasses connect".
///
/// iOS stops an app nobody has looked at for a while, and its microphone with it. The app cannot
/// bring itself back: only something the wearer set going may start a microphone in the background,
/// and only as an `AudioRecordingIntent` with a Live Activity on screen.
///
/// It never opens the app, never starts a conversation and never undoes a choice (listening
/// switched off, asleep, muted). What it did goes to `ListenAgainLog`. A failure is thrown, which
/// Shortcuts shows the wearer, at most once in 15 minutes.
struct ListenAgainIntent: AppIntent, AudioRecordingIntent {
    static var title: LocalizedStringResource = "Listen for Wake Word"
    static var description = IntentDescription(
        "Start waiting for the wake word in the background, for example when your glasses connect. Listening stays off if you switched it off, muted Avenkin or put it to sleep."
    )

    static var isDiscoverable: Bool { true }
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let outcome: ListenAgainOutcome
        if let appState = try? await IntentSupport.awaitConnectedAppState() {
            outcome = await appState.listenAgain()
        } else {
            outcome = .appNotReady
        }
        let log = ListenAgainLog()
        log.record(outcome)
        PrivacyLog.wakeWord(.listenAgain, reason: PrivacyToken(outcome.rawValue))
        if log.shouldAlert(outcome) { throw Failure(outcome: outcome) }
        return .result(value: outcome.text)
    }

    struct Failure: Error, CustomLocalizedStringResourceConvertible {
        let outcome: ListenAgainOutcome
        var localizedStringResource: LocalizedStringResource { "\(outcome.text)" }
    }
}

extension AppState {
    /// Open the wake-word listener if the wearer's own settings have it on, and say how it went.
    func listenAgain() async -> ListenAgainOutcome {
        syncAssistantSleep()
        let holdsAudio = AudioSessionCoordinator.shared.currentOwner != nil
        let step = ListenAgainPolicy.decide(.init(
            busy: inConversation || isListening || isProcessing || speechService.isSpeaking
                || geminiLiveSession.isActive || openAIRealtimeSession.isActive
                || AssistiveModeService.shared.isActive || audioRecorder.isRecording || videoRecorder.isRecording,
            listeningEnabled: listeningEnabled,
            asleep: assistantAsleep,
            pushToTalk: Config.silentMode,
            micMuted: micMuted,
            voiceInputAvailable: voiceInputAvailable(),
            activitiesEnabled: LiveActivityManager.activitiesEnabled,
            holdsAudio: holdsAudio))

        switch step {
        case .finish(let outcome):
            // Holding audio with no activity on screen, this action may not return (see
            // `AudioRecordingIntentGate`): iOS would end the app, and the recording with it.
            if holdsAudio { liveActivityManager.start(glassesName: glassesService.deviceName ?? "Avenkin") }
            return outcome
        case .start:
            break
        }

        guard liveActivityManager.start(glassesName: glassesService.deviceName ?? "Avenkin") else {
            return .liveActivitiesOff
        }
        let outcome: ListenAgainOutcome
        do {
            // Satisfied by a listener that is working, and rebuilds one that only claims to be.
            try await wakeWordService.startListening()
            outcome = wakeWordService.isListening ? .listening : .microphoneUnavailable
        } catch WakeWordError.microphonePermissionDenied {
            outcome = .noPermission
        } catch {
            outcome = .microphoneUnavailable
        }
        updateLiveActivity()
        if case .refuse = AudioRecordingIntentGate.beforeReturn(activityRunning: liveActivityManager.isRunning) {
            wakeWordService.stopListening()
            return .liveActivitiesOff
        }
        return outcome
    }
}
#endif
