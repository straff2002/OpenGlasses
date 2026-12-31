import Foundation
import UserNotifications

/// Answers for the notification centre from the moment the app launches until `AppState` sets the
/// real router (Plan LG).
///
/// A button pressed on the lock screen can be what starts the app, with no screen and nothing built
/// yet; iOS hands the press only to a delegate set before launch finishes. A press whose handler is
/// already registered is taken here and now. Everything else, a tap or a press for something
/// `AppState` handles, is kept and given to the router when there is one.
@MainActor
final class LaunchNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {

    static let shared = LaunchNotificationDelegate()

    private struct Held {
        let response: NotificationActionResponse
        let userInfo: [AnyHashable: Any]
        let identifier: String
    }

    private var held: [Held] = []
    private var router: JobSendNotificationRouter?
    private let hub: NotificationActionHub

    init(hub: NotificationActionHub? = nil) {
        self.hub = hub ?? .shared
        super.init()
    }

    /// Take the place only if nobody has it yet.
    func install(in center: UNUserNotificationCenter = .current()) {
        if center.delegate == nil { center.delegate = self }
    }

    func receive(_ response: NotificationActionResponse, userInfo: [AnyHashable: Any], identifier: String) {
        if let router { return router.handle(response, userInfo: userInfo, identifier: identifier) }
        if case .press(let press) = response, hub.isHandled(categoryID: press.categoryID) {
            hub.route(press)
            return
        }
        held.append(Held(response: response, userInfo: userInfo, identifier: identifier))
    }

    /// The real router is in place: give it what arrived before it.
    func handOver(to router: JobSendNotificationRouter) {
        self.router = router
        let waiting = held
        held = []
        for item in waiting { router.handle(item.response, userInfo: item.userInfo, identifier: item.identifier) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(JobSendNotificationRouter.presentation(identifier: notification.request.identifier,
                                                                 remindersAreSaid: AgentSpeechRoute.maySpeakNow))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        let identifier = response.notification.request.identifier
        let userInfo = content.userInfo
        let parsed = NotificationActionResponse.parse(actionIdentifier: response.actionIdentifier,
                                                      categoryIdentifier: content.categoryIdentifier,
                                                      userInfo: userInfo)
        Task { @MainActor in
            self.receive(parsed, userInfo: userInfo, identifier: identifier)
            completionHandler()
        }
    }
}
