import Foundation
import UserNotifications

/// The quiet notification that starts the relay Shortcut. The wearer's own automation waits for one
/// from Avenkin whose title contains `title`.
///
/// It says nothing about the run, since the Lock Screen shows it: not the Shortcut's name, nor what
/// it was given.
enum ShortcutRelayNotification {
    /// Fixed, and **never translated or changed**: it is written into the Shortcut the wearer added.
    /// No other notification of ours may contain it, or that one would start the relay too.
    static let title = "Avenkin Relay"

    static let identifierPrefix = "shortcut-relay."

    static func identifier(for requestID: String) -> String { identifierPrefix + requestID }

    static func content() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(localized: "Running a Shortcut for you.",
                              comment: "Notification body: the assistant is running one of the wearer's Shortcuts in the background.")
        content.sound = nil
        content.interruptionLevel = .passive
        return content
    }

    /// Whether it could be posted. Never asks for permission: a run is no moment for that question,
    /// and the setup screen asks it.
    @MainActor
    static func post(requestID: String) async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: break
        case .notDetermined, .denied: return false
        @unknown default: return false
        }
        do {
            try await center.add(UNNotificationRequest(identifier: identifier(for: requestID), content: content(), trigger: nil))
            return true
        } catch {
            return false
        }
    }

    /// Takes the notification back once its run is over, so runs do not pile up in the list.
    @MainActor
    static func clear(requestID: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier(for: requestID)])
        center.removeDeliveredNotifications(withIdentifiers: [identifier(for: requestID)])
    }
}
