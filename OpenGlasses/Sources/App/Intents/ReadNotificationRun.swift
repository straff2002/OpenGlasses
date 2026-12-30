import AVFoundation
import Foundation

/// One run of `ReadNotificationIntent`: say the notification, with Avenkin in front or in the
/// background, or do nothing at all (`NotificationReadout.refusal`).
///
/// It never posts, sounds or fails: the phone already shows the notification itself, and a failure
/// would have Shortcuts post one of its own each time. How it went is kept for the app's row in
/// Read Notifications Aloud (`NotificationReadoutApps`), without the words.
@MainActor
enum ReadNotificationRun {
    private static var repeats = NotificationReadout.RepeatFilter()
    /// Set before the voice reports that it is speaking, so two that arrive together don't cut each other off.
    private static var isSaying = false

    /// Whether it began to be said.
    static func run(_ text: String, from name: String?) async -> Bool {
        let apps = NotificationReadoutApps()
        guard apps.isOn(name) else {
            return skipped(PrivacyToken("readNotificationAppOff"))
        }
        guard let line = NotificationReadout.spoken(text: text, app: name) else {
            apps.record(.noWordsOrCode, for: name)
            return skipped(PrivacyToken("readNotificationEmptyOrCode"))
        }
        guard let app = try? await IntentSupport.awaitConnectedAppState() else {
            apps.record(.appNotRunning, for: name)
            return skipped(PrivacyToken("readNotificationAppNotRunning"))
        }
        if let refusal = app.notificationRefusal(sayingAnother: isSaying) {
            apps.record(refusal.result, for: name)
            return skipped(token(for: refusal))
        }
        // Not recorded: it would replace how the line just said went.
        guard repeats.accept(line, at: Date()) else {
            return skipped(PrivacyToken("readNotificationRepeat"))
        }
        PrivacyLog.agent(.notifications, .deliveryStarted, reason: PrivacyToken("readNotification"),
                         characters: line.count)
        isSaying = true
        // The action doesn't wait for the voice, which can outlast the time iOS gives it. In the
        // background, iOS is asked not to suspend the app between the action's end and the voice.
        let time = SystemBackgroundTasks()
        let running = time.begin(name: "read-notification")
        Task {
            let result = await say(line, app: app)
            isSaying = false
            apps.record(result, for: name)
            time.end(running)
        }
        return true
    }

    /// A voice on the phone in both cases, so another app's words never go to a voice service.
    private static func say(_ line: String, app: AppState) async -> NotificationReadoutResult {
        guard !app.isInFrontOrListening else {
            return NotificationReadoutResult(await app.speechService.speakReporting(
                line, source: .alert, mirrorToHUD: false, onDeviceOnly: true))
        }
        // In the background with the listener off, usually nothing of the app's holds an audio session,
        // and the category it was left with may not play there. So one is taken for the length of the
        // line: playback only, with no microphone, and mixable, since iOS refuses any other kind from
        // the background. If something of the app's does hold it, the line is said over that as it stands.
        let coordinator = AudioSessionCoordinator.shared
        let activity = coordinator.audioActivity
        var lease: AudioSessionLease?
        if activity.owner == nil, activity.coexisting.isEmpty {
            do {
                lease = try await coordinator.acquireOffMain(
                    .textToSpeech, category: .playback, mode: .voicePrompt,
                    options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            } catch {
                PrivacyLog.agent(.notifications, .deliverySkipped,
                                 reason: PrivacyToken("readNotificationNoAudioSession"), error: SafeErrorSummary(error))
                return .voiceFailed
            }
        }
        // Gives other apps their volume back. Does nothing if a newer owner has the session by then.
        defer { if let lease { coordinator.release(lease) } }
        // Asked again: taking the session can move the sound to the phone's speaker, and the wearer may
        // have started talking meanwhile.
        if let refusal = app.notificationRefusal(sayingAnother: false) {
            _ = skipped(token(for: refusal))
            return refusal.result
        }
        return NotificationReadoutResult(await app.speechService.speakReporting(
            line, source: .alert, mirrorToHUD: false, onDeviceOnly: true, takesConversationRoute: false))
    }

    private static func token(for refusal: NotificationReadout.Refusal) -> PrivacyToken {
        switch refusal {
        case .asleep: return PrivacyToken("readNotificationAsleep")
        case .phoneSpeaker: return PrivacyToken("readNotificationPhoneSpeaker")
        case .sayingAnother: return PrivacyToken("readNotificationSayingAnother")
        case .busy: return PrivacyToken("readNotificationBusy")
        case .settling: return PrivacyToken("readNotificationSettling")
        }
    }

    private static func skipped(_ reason: PrivacyToken) -> Bool {
        PrivacyLog.agent(.notifications, .deliverySkipped, reason: reason)
        return false
    }
}
