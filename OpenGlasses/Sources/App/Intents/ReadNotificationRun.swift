import Foundation

/// One run of `ReadNotificationIntent`: say the notification where the app may already speak
/// unprompted, and do nothing at all everywhere else.
///
/// It never posts, sounds or fails: the phone already shows the notification itself, and a failure
/// would have Shortcuts post one of its own each time. That rule is also what keeps the words out of
/// the phone's own speaker (`AppState.maySpeakUnprompted`).
@MainActor
enum ReadNotificationRun {
    private static var repeats = NotificationReadout.RepeatFilter()
    /// Set before the voice reports that it is speaking, so two that arrive together don't cut each other off.
    private static var isSaying = false

    /// Whether it began to be said.
    static func run(_ text: String, from name: String?) async -> Bool {
        guard let line = NotificationReadout.spoken(text: text, app: name) else {
            return skipped(PrivacyToken("readNotificationEmptyOrCode"))
        }
        guard let app = try? await IntentSupport.awaitConnectedAppState() else {
            return skipped(PrivacyToken("readNotificationAppNotRunning"))
        }
        guard app.maySpeakUnprompted, !isSaying else {
            return skipped(PrivacyToken("readNotificationMayNotSpeak"))
        }
        guard repeats.accept(line, at: Date()) else {
            return skipped(PrivacyToken("readNotificationRepeat"))
        }
        PrivacyLog.agent(.notifications, .deliveryStarted, reason: PrivacyToken("readNotification"),
                         characters: line.count)
        isSaying = true
        // The action doesn't wait for the voice, which can outlast the time iOS gives it. A voice on the
        // phone, so another app's words never go to a voice service.
        Task {
            await app.speechService.speakReporting(line, source: .alert, mirrorToHUD: false, onDeviceOnly: true)
            isSaying = false
        }
        return true
    }

    private static func skipped(_ reason: PrivacyToken) -> Bool {
        PrivacyLog.agent(.notifications, .deliverySkipped, reason: reason)
        return false
    }
}
