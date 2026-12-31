import Foundation
import UserNotifications

/// A reminder's ask as a notification: its words, when to ask, and the two buttons.
enum KeepAskingNotification {

    /// `atOnce`: posted now, in place of the scheduled one, when it could not be said.
    static func request(for ask: KeepAskingAsk, of reminder: KeepAskingReminder, atOnce: Bool = false,
                        words: KeepAskingWords) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = ask.isLast
            ? String(localized: "Done yet? This is the last time I'll ask today.",
                     comment: "Notification under a reminder that keeps asking: the day's last one.")
            : String(localized: "Done yet? I'll keep asking until \(words.time(minutes: reminder.askMinutes.last ?? reminder.deadline)).",
                     comment: "Notification under a reminder that keeps asking; the value is a time, such as 8:15 AM.")
        content.sound = .default
        content.categoryIdentifier = NotificationActionCatalog.askUntilDone.id
        content.threadIdentifier = KeepAskingIdentity.prefix + reminder.id.uuidString.lowercased()
        // Ids and a day only: the words stay in the notification the wearer sees.
        content.userInfo = [NotificationActionCatalog.subjectKey: KeepAskingIdentity.subject(reminder.id, day: ask.day)]
        let trigger = atOnce ? nil : UNCalendarNotificationTrigger(
            dateMatching: KeepAskingDay.gregorian(words.calendar)
                .dateComponents([.year, .month, .day, .hour, .minute, .second], from: ask.notifiesAt),
            repeats: false)
        return UNNotificationRequest(identifier: ask.identifier, content: content, trigger: trigger)
    }

    /// The ask said aloud.
    static func spoken(_ reminder: KeepAskingReminder) -> String {
        String(localized: "\(reminder.title). Done yet?",
               comment: "Spoken: a reminder that keeps asking until it is done, e.g. Take your tablets. Done yet?")
    }

    static func isKeepAsking(identifier: String) -> Bool { identifier.hasPrefix(KeepAskingIdentity.prefix) }
}

/// What the reminders need from the notification centre. The app's is `SystemKeepAskingCenter`; the
/// tests use a fake.
@MainActor
protocol KeepAskingNotificationCentering: AnyObject {
    func pendingIdentifiers() async -> [String]
    func deliveredIdentifiers() async -> [String]
    func add(_ request: UNNotificationRequest)
    func remove(pending: [String], delivered: [String])
    /// Whether the phone lets the app notify, asking the wearer only when `askIfNeeded`.
    func mayNotify(askIfNeeded: Bool) async -> Bool
}

@MainActor
final class SystemKeepAskingCenter: KeepAskingNotificationCentering {
    private var center: UNUserNotificationCenter { .current() }

    func pendingIdentifiers() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    func deliveredIdentifiers() async -> [String] {
        await center.deliveredNotifications().map(\.request.identifier)
    }

    func add(_ request: UNNotificationRequest) { AgentMessageNotification.postToCenter(request) }

    func remove(pending: [String], delivered: [String]) {
        if !pending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pending) }
        if !delivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: delivered) }
    }

    func mayNotify(askIfNeeded: Bool) async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined:
            guard askIfNeeded else { return false }
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .denied: return false
        @unknown default: return false
        }
    }
}
