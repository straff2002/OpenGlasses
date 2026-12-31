import Foundation

// Plan PS P0 — the morning briefing's notification, for when the app isn't running at the time.
//
// Content-free, always: it is scheduled in advance, so a briefing in it would be stale, and a lock
// screen is no place for the day's events. Tapping it opens My Day and says the briefing
// (`MyDayScheduledDeliveryService.openTapped`).

enum MorningBriefingNotificationPolicy: MyDayNotificationRules {

    static let slot = MyDayDeliverySlot.morning
    static let identifierPrefix = "my-day.morning."
    static let dayKeyInfoKey = "og_morning_briefing_day"
    static let backgroundID = "morning-briefing-notifications"

    static var body: String {
        String(localized: "Your morning briefing is ready.")
    }

    static func isOn(_ settings: MyDayDeliverySettings) -> Bool {
        settings.myDayEnabled && settings.morningEnabled
    }

    /// The briefing's time, or the end of quiet hours when they cover it and end soon enough: the
    /// running app waits for that too, for as long as its delivery window lasts.
    static func dueMinute(_ settings: MyDayDeliverySettings) -> Int? {
        let minutes = MyDayDeliveryPolicy.bounded(settings.morningMinutes)
        guard MyDayDeliveryPolicy.isQuiet(minute: minutes, settings: settings) else { return minutes }
        let quietEnd = MyDayDeliveryPolicy.bounded(settings.quietEndMinutes)
        guard quietEnd > minutes, quietEnd - minutes <= MyDayDeliveryPolicy.deliveryWindowMinutes else { return nil }
        return quietEnd
    }
}
