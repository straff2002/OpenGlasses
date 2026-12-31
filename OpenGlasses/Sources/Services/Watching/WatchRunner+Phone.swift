import Combine
import Foundation
import UIKit
import UserNotifications

/// The runner on the phone: its news search, calendar, Reminders and notifications.
extension WatchRunner {

    static let shared: WatchRunner = {
        let news = NewsWatchSource()
        let center = SystemKeepAskingCenter()
        let runner = WatchRunner(store: .shared, seams: Seams(
            conditions: {
                let posture = PowerPolicyService.shared.posture
                return WatchPlanner.Conditions(enabled: Config.isToolEnabled("watch"), medical: Config.hipaaMode,
                                               online: !Config.offlineModeEnabled, conservePower: posture == .conserve,
                                               reservePower: posture == .reserve)
            },
            news: { try await news.headlines(on: $0) },
            entries: { await WatchRunner.entries() },
            askAccess: { await WatchRunner.askAccess() },
            mayNotify: { await center.mayNotify(askIfNeeded: WatchRunner.isInFront) },
            post: AgentMessageNotification.postToCenter,
            isQuiet: { MyDayDeliveryPolicy.isQuiet(at: Date(), calendar: .current, settings: .current) },
            record: { said, at in
                ActivityRecorder(store: .shared).record(ActivityFeed.watchFinding(said: said, at: at))
            }))
        runner.checksOnForeground()
        return runner
    }()

    private static var isInFront: Bool { UIApplication.shared.applicationState == .active }

    /// Runs what is due each time the app comes to the front.
    private func checksOnForeground() {
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.checkSoon() } }
            .store(in: &subscriptions)
    }

    /// How far ahead the calendar is looked in. Something awaited is rarely in it for longer.
    private static let lookAhead: TimeInterval = 365 * 24 * 60 * 60

    /// Read through a store made for the reading. One made before access was given can go on finding
    /// nothing, and an empty calendar would then be taken for where the watching starts from.
    private static func entries() async -> [WatchSource: [WatchEntry]] {
        let days = EventKitDayStore()
        var entries: [WatchSource: [WatchEntry]] = [:]
        if days.hasCalendarReadAccess {
            let start = Calendar.current.startOfDay(for: Date())
            entries[.calendar] = days.calendarEvents(from: start, to: start.addingTimeInterval(lookAhead)).map {
                WatchEntry(title: $0.title, place: $0.location, date: $0.startDate, hasTime: !$0.isAllDay)
            }
        }
        if days.hasRemindersAccess {
            entries[.reminders] = await days.incompleteReminders().map {
                WatchEntry(title: $0.title, place: $0.listName, date: $0.dueDate, hasTime: $0.hasTime)
            }
        }
        return entries
    }

    private static func askAccess() async -> Set<WatchSource> {
        let days = EventKitDayStore()
        // iOS shows its question only over an app in front.
        if isInFront {
            _ = try? await days.requestCalendarAccess()
            _ = try? await days.requestRemindersAccess()
        }
        var readable: Set<WatchSource> = []
        if days.hasCalendarReadAccess { readable.insert(.calendar) }
        if days.hasRemindersAccess { readable.insert(.reminders) }
        return readable
    }

    /// Whether the phone will show a finding. Never asks the wearer.
    static func mayNotify() async -> Bool { await SystemKeepAskingCenter().mayNotify(askIfNeeded: false) }
}
