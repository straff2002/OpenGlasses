import Foundation

// Plan LE §5 (P2) — the Evening Check-in's notification, for when the app isn't running at the time.
//
// **Content-free, always.** Title "My Day", body "Your evening check-in is ready." It is scheduled in
// advance, so anything in it would be stale, and the list can name other people (§5, §9). Nothing
// about the list — no count, no title, no name — ever goes into a notification, and the `userInfo`
// carries only the evening's day key.
//
// **One per evening, not one repeating request.** §5 sketched a single repeating notification, but a
// repeating request cannot lose one evening: removing it removes every evening, and a calendar
// trigger cannot be told to start tomorrow. So the scheduler keeps a rolling window of single
// requests, one per evening for the next `daysAhead` days, each named by its day key and time
// (`my-day.check-in.2026-11-15.1260`). Removing tonight's is then removing one identifier, and a
// changed time or switch is a different set of identifiers. The window is topped up whenever the
// app comes to the front, the settings change, the check-in runs, and in the shared background wake
// (`BackgroundRefreshCoordinator`), so it lapses only after a week with none of those. The window, the
// scheduler and the seam are shared with the morning briefing (Plan PS P0): `MyDayNotifications.swift`.
//
// **Who owns which notification.** This file owns every notification the check-in puts on the phone:
// the scheduled ones and the one left after a check-in that ran with the app alive but was not
// spoken. `MyDayScheduledDeliveryService`'s delivery notification (`onDelivery`) keeps the evening
// briefing and no longer posts for the check-in, so there is never a second banner for the same
// evening.

enum CheckInNotificationPolicy: MyDayNotificationRules {

    static let slot = MyDayDeliverySlot.checkIn
    static let identifierPrefix = "my-day.check-in."
    static let dayKeyInfoKey = "og_check_in_day"
    static let backgroundID = "check-in-notifications"

    /// The one body the check-in's notification ever has (decision 3). It names nothing.
    static var body: String {
        String(localized: "Your evening check-in is ready.",
               comment: "Notification: the evening check-in was delivered; names nothing in it.")
    }

    static func isOn(_ settings: MyDayDeliverySettings) -> Bool {
        settings.myDayEnabled && settings.checkInEnabled
    }

    /// Its own time, and never one that would fire inside quiet hours (the check-in itself would
    /// only defer there).
    static func dueMinute(_ settings: MyDayDeliverySettings) -> Int? {
        settings.resolvedCheckInMinutes
    }
}
