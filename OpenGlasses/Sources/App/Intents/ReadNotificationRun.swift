import AVFoundation
import Foundation

/// One run of `ReadNotificationIntent`: say the notification, with Avenkin in front, in the background
/// or not running, or do nothing at all (`NotificationReadout.refusal`).
///
/// Not running means iOS launched the app in the background for this action alone. There is no window,
/// so there is no `AppState`, and none is made: that would start the whole app.
///
/// It never posts the notification again, sounds or fails: the phone already shows it, and a failure
/// would have Shortcuts post one of its own each time. How it went is kept for the app's row in
/// Read Notifications Aloud (`NotificationReadoutApps`), without the words. If the wearer switched on
/// Answer Questions About Them, what was said is also held in memory for five minutes
/// (`SpokenNotifications`).
@MainActor
enum ReadNotificationRun {
    private static var repeats = NotificationReadout.RepeatFilter()
    /// Set before the voice reports that it is speaking, so two that arrive together don't cut each other off.
    private static var isSaying = false
    /// The voice for when there is no `AppState`. Never used beside the app's own.
    private static var voiceWithoutApp: TextToSpeechService?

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
        // Whether or not it can be said: something the wearer is waiting on may be in it (Plan JO).
        if let message = WatchMessage.notification(line, app: name) {
            WatchRunner.shared.look(in: [message], from: .notification)
        }
        // Not long: every notification waits this out when Avenkin isn't running.
        let app = try? await IntentSupport.awaitConnectedAppState(timeout: .seconds(1))
        if let refusal = refusal(sayingAnother: isSaying) {
            apps.record(refusal.result, for: name)
            return skipped(token(for: refusal))
        }
        // Only the app knows whether the glasses are connected, and the wearer wants sound nowhere else.
        if app == nil, Config.glassesOnlyAudio, GlassesSupportPolicy.isSupported {
            apps.record(.appNotRunning, for: name)
            return skipped(PrivacyToken("readNotificationAppNotRunning"))
        }
        // Not recorded: it would replace how the line just said went.
        guard repeats.accept(line, at: Date()) else {
            return skipped(PrivacyToken("readNotificationRepeat"))
        }
        PrivacyLog.agent(.notifications, .deliveryStarted,
                         reason: app == nil ? PrivacyToken("readNotificationWithoutApp") : PrivacyToken("readNotification"),
                         characters: line.count)
        isSaying = true
        // Before it is said, so the wearer can cut in and ask about it. Kept only if they chose that.
        let kept = SpokenNotifications.shared.add(line, app: name)
        // The action doesn't wait for the voice, which can outlast the time iOS gives it. In the
        // background, iOS is asked not to suspend the app between the action's end and the voice.
        let time = SystemBackgroundTasks()
        let running = time.begin(name: "read-notification")
        Task {
            let result = await say(line, app: app, with: voice(of: app))
            isSaying = false
            // Nobody heard it, so nobody can be asking about it.
            if let kept, result != .said, result != .cutShort { SpokenNotifications.shared.remove(kept) }
            apps.record(result, for: name)
            time.end(running)
        }
        return true
    }

    /// The app's own voice, or one that stands alone. The second is let go once there is an app, since
    /// a downloaded voice it loaded takes memory.
    private static func voice(of app: AppState?) -> TextToSpeechService {
        if let app {
            voiceWithoutApp = nil
            return app.speechService
        }
        let voice = voiceWithoutApp ?? TextToSpeechService()
        voiceWithoutApp = voice
        return voice
    }

    /// Asked of the app when there is one, which may have come up since the last time. Without it,
    /// nothing of the app's is running to be busy or connecting.
    private static func refusal(sayingAnother: Bool) -> NotificationReadout.Refusal? {
        if let app = AppStateProvider.shared { return app.notificationRefusal(sayingAnother: sayingAnother) }
        return NotificationReadout.refusal(asleep: AppState.savedAssistantAsleep(),
                                           routeAllowsSpeech: AgentSpeechRoute.maySpeakNow,
                                           sayingAnother: sayingAnother, busy: false, settling: false)
    }

    /// A voice on the phone in every case, so another app's words never go to a voice service.
    private static func say(_ line: String, app: AppState?,
                            with voice: TextToSpeechService) async -> NotificationReadoutResult {
        if let app, app.isInFrontOrListening {
            return NotificationReadoutResult(await voice.speakReporting(
                line, source: .alert, mirrorToHUD: false, onDeviceOnly: true))
        }
        // In the background with the listener off, or with no app, usually nothing of ours holds an audio session,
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
        if let refusal = refusal(sayingAnother: false) {
            _ = skipped(token(for: refusal))
            return refusal.result
        }
        return NotificationReadoutResult(await voice.speakReporting(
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
