import Foundation
import UserNotifications

extension AppState {

    /// The app has left the screen. If a stream is on air and its picture will stop, tell the
    /// wearer with a notification (`LiveStreamAwayNotice`). Nothing is asked for here: it shows
    /// only where notifications are already allowed.
    func postLiveStreamAwayNoticeIfNeeded(center: UNUserNotificationCenter = .current()) {
        guard let reason = LiveStreamAwayNotice.reason(
            isBroadcasting: broadcastService.isBroadcasting,
            sourceIsPhone: broadcastService.activeSource.isPhone,
            faceBlurOn: privacyFilter.isEnabled) else { return }
        let content = UNMutableNotificationContent()
        content.title = LiveStreamAwayNotice.title
        content.body = LiveStreamAwayNotice.body(for: reason)
        center.add(UNNotificationRequest(identifier: LiveStreamAwayNotice.identifier,
                                         content: content, trigger: nil))
    }

    /// Back in front: the picture is moving again, so the notice has nothing left to say.
    static func clearLiveStreamAwayNotice(center: UNUserNotificationCenter = .current()) {
        center.removeDeliveredNotifications(withIdentifiers: [LiveStreamAwayNotice.identifier])
    }
}
