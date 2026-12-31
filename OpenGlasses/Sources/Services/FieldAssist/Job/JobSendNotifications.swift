import Foundation
import UserNotifications

/// The one notification the staged-send queue posts (Plan FO §6, P3b).
///
/// A report staged in the car is useless if the technician does not know it is waiting when they
/// stop. So the phone says so — once, replacing itself as the count changes, never a badge per
/// report.
///
/// **Permission is asked for only when it is first needed**, and a refusal costs nothing: the card
/// at the top of the Job tab carries the same fact, so a technician who has said no to
/// notifications has a complete flow and simply does not get a tap on the lock screen.
enum JobSendNotifications {

    /// One identifier, so the notification replaces itself rather than stacking.
    static let identifier = "field-assist.staged-sends"
    /// The key that says "open the Job tab" to whatever handles a tap.
    static let openTabKey = "og_open_tab"

    /// What the notification says for a given number of staged reports.
    static func body(stagedCount: Int) -> String {
        stagedCount == 1
            ? String(localized: "One report is ready to send. One tap when you stop.")
            : String(localized: "\(stagedCount) reports are ready to send. One tap each when you stop.")
    }

    static let title = String(localized: "Ready to send")

    /// Post it, asking for permission the first time and giving up quietly if refused.
    ///
    /// Nothing here waits on the result: a staged send is already queued and already on the Job
    /// tab, and a notification that did not appear must not hold up the sentence the app is about
    /// to speak.
    @MainActor
    static func post(stagedCount: Int, center: UNUserNotificationCenter = .current()) {
        guard stagedCount > 0 else {
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            center.removeDeliveredNotifications(withIdentifiers: [identifier])
            return
        }
        Task { @MainActor in
            let settings = await center.notificationSettings()
            do {
                switch settings.authorizationStatus {
                case .authorized, .provisional, .ephemeral:
                    break
                case .notDetermined:
                    // Asked at the moment it is first useful, which is the only moment a technician
                    // can judge the request.
                    guard try await center.requestAuthorization(options: [.alert, .sound]) else { return }
                case .denied:
                    return
                @unknown default:
                    return
                }
                try await deliver(stagedCount: stagedCount, center: center)
            } catch {
                // The Job tab still shows the staged reports if notifications are unavailable.
            }
        }
    }

    @MainActor
    private static func deliver(stagedCount: Int, center: UNUserNotificationCenter) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body(stagedCount: stagedCount)
        content.sound = .default
        content.userInfo = [openTabKey: MainTab.job.rawValue]
        try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
}

/// Routes a tap on the staged-send notification to the Job tab.
///
/// Deliberately minimal. A tap is routed by `didReceive`. With the app open, `willPresent` shows
/// seven kinds of notification and no other: an update from the office, which only ever arrives
/// while the app is open, because that is when the phone talks to the office; a trip reminder
/// (`BookingReminderScheduler`); an agent's message (`AgentMessageNotification`), and a calendar or place reminder that
/// isn't said (`AgentSpeechRoute`); a described screenshot (`PictureDescription`); a reminder that keeps asking (`KeepAskingNotification`); and, silently, the
/// actions held while the wearer was away (`HeldRecommendationNotification`). For everything
/// else — timers, alarms, the digest, the staged-send line — it answers what the
/// system does when a delegate does not answer at all, so their behaviour is what it was.
@MainActor
final class JobSendNotificationRouter: NSObject, UNUserNotificationCenterDelegate {

    /// Where a tap lands. Injected so the routing is provable without an app.
    private let openTab: (MainTab) -> Void
    /// Where a tap on a My Day card's notification lands (Plan KT §5.3).
    var openPreparedCard: ((PreparedCardID) -> Void)?
    /// Where a tap on a card staged from the Display lands: its composer (Plan KT §6.4).
    var openStagedCard: ((PreparedCardID) -> Void)?
    /// Where a tap on the evening check-in's notification lands (Plan LE §5): My Day, and the
    /// check-in run if it is still owed tonight. The day key is the evening it was scheduled for.
    var openCheckIn: ((_ dayKey: String) -> Void)?
    /// Where a tap on the morning briefing's notification lands (Plan PS P0): My Day, and the briefing
    /// said. The day key is the morning it was scheduled for.
    var openMorningBriefing: ((_ dayKey: String) -> Void)?
    /// Where a tap on the daily allowance's notification lands (Plan NH): the subscription sheet.
    var openSubscription: (() -> Void)?
    /// Where a tap on a notification that names a place in the Jobs tab lands: the weekly stock
    /// count reminder (Plan MY §6), which opens the stock screen's count sheet.
    var openJobList: ((JobListRequest) -> Void)?
    /// Where a tap on a trip reminder lands (Plan OK P2): the tour's screen.
    var openTour: ((_ tourId: String) -> Void)?
    /// Where a button press goes (Plan LM P2) — the hub by default; injected for tests.
    private let routeAction: @MainActor (NotificationActionPress) -> Void

    init(openTab: @escaping (MainTab) -> Void,
         routeAction: @escaping @MainActor (NotificationActionPress) -> Void = { _ = NotificationActionHub.shared.route($0) }) {
        self.openTab = openTab
        self.routeAction = routeAction
        super.init()
    }

    /// Handle one response: a button press goes to its handler, a tap opens its card or tab as before,
    /// a dismissal does nothing. What `didReceive` does, callable without a `UNNotificationResponse`.
    /// `identifier` is the request's: the stock count reminder is known by it alone.
    func handle(_ response: NotificationActionResponse, userInfo: [AnyHashable: Any], identifier: String = "") {
        switch response {
        case .press(let press):
            routeAction(press)
        case .tap:
            if let request = StockCountReminderPolicy.jobListRequest(forTapped: identifier), let openJobList {
                openJobList(request)
            } else if AllowanceNotification.opensSubscription(userInfo), let openSubscription {
                openSubscription()
            } else if let tourId = BookingReminderScheduler.tourId(from: userInfo), let openTour {
                openTour(tourId)
            } else if let dayKey = CheckInNotificationPolicy.dayKey(from: userInfo), let openCheckIn {
                openCheckIn(dayKey)
            } else if let dayKey = MorningBriefingNotificationPolicy.dayKey(from: userInfo), let openMorningBriefing {
                openMorningBriefing(dayKey)
            } else if let card = PreparedCardNotificationPolicy.cardID(from: userInfo),
               PreparedCardStagingPolicy.isStaged(userInfo), let openStagedCard {
                openStagedCard(card)
            } else if let card = PreparedCardNotificationPolicy.cardID(from: userInfo) {
                openPreparedCard?(card)
            } else if let tab = Self.requestedTab(from: userInfo) {
                openTab(tab)
            }
        case .dismiss:
            break
        }
    }

    /// Whether this notification asks for a tab, and which. Pure, so the test is a value test.
    static func requestedTab(from userInfo: [AnyHashable: Any]) -> MainTab? {
        guard let raw = userInfo[JobSendNotifications.openTabKey] as? String else { return nil }
        return MainTab(rawValue: raw)
    }

    /// How a notification is presented while the app is open. Pure, so the test is a value test.
    nonisolated static func presentation(identifier: String, remindersAreSaid: Bool = true) -> UNNotificationPresentationOptions {
        if JobUpdateNotifications.isUpdate(identifier: identifier) { return [.banner, .list, .sound] }
        // A trip reminder is said only through glasses or a headset, so the open app shows it too.
        if identifier.hasPrefix(BookingReminderSchedule.identifierPrefix) { return [.banner, .list, .sound] }
        // Kept off the phone's speaker, so the open app shows it: the phone may be in a pocket.
        if identifier.hasPrefix(AgentMessageNotification.identifierPrefix) { return [.banner, .list, .sound] }
        // An ask that was said aloud has had its notification taken away, so one that comes was not said.
        if KeepAskingNotification.isKeepAsking(identifier: identifier) { return [.banner, .list, .sound] }
        // A calendar or place reminder kept off the phone's speaker has only its notification.
        if !remindersAreSaid, identifier.hasPrefix(ProactiveAlertService.notificationPrefix)
            || identifier.hasPrefix(GeofenceTool.notificationPrefix) { return [.banner, .list, .sound] }
        // So has a My Day briefing or check-in.
        if !remindersAreSaid, identifier.hasPrefix(MyDayScheduledDeliveryService.notificationPrefix)
            || CheckInNotificationPolicy.owns(identifier: identifier)
            || MorningBriefingNotificationPolicy.owns(identifier: identifier) { return [.banner, .list, .sound] }
        // So has a car reminder. A saved parking spot is only a confirmation, so it makes no sound.
        if !remindersAreSaid, identifier.hasPrefix(CarReminderService.notificationPrefix) { return [.banner, .list, .sound] }
        if !remindersAreSaid, identifier == ParkingCaptureService.notificationIdentifier { return [.banner, .list] }
        // A stream's latest chat line: there to read, with nothing over the open app.
        if identifier == StreamChatNotification.identifier { return [.list] }
        // What a screenshot shows, when it can't be said: the notification is all the wearer gets.
        if identifier == PictureDescription.notificationIdentifier { return [.banner, .list, .sound] }
        // Held while away: the wearer may be looking at the app when "back" fires. Silent.
        if identifier == HeldRecommendationNotification.identifier { return [.banner, .list] }
        // Delivered, so that the wearer's automation sees it, but with nothing over the open app.
        if identifier.hasPrefix(ShortcutRelayNotification.identifierPrefix) { return [.list] }
        return []
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(Self.presentation(identifier: notification.request.identifier,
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
            self.handle(parsed, userInfo: userInfo, identifier: identifier)
            completionHandler()
        }
    }
}
