import Foundation
import SwiftUI
import UserNotifications
#if canImport(AlarmKit)
import AlarmKit
#endif

/// Plan JH — a real alarm.
///
/// `set_alarm` used to schedule a local notification and call it an alarm. A tester asked for
/// seven o'clock, was told it was set, asked whether he would see it in the Clock app, was told
/// yes, found nothing, and asked the assistant to stop claiming alarms it had not set. Apple has
/// no API for an alarm in the Clock app; what it has, from iOS 26, is AlarmKit: an alarm the app
/// owns that the system rings like a Clock alarm — full-screen on the lock screen, through silent
/// mode and Focus, with a Stop button the system draws. That is now the first choice. The
/// notification is the fallback for a wearer who refuses the alarm permission, and every string
/// the model sees says which of the two it got.

/// An alarm the tool wants: a label and the moment it rings. With `repeats`, `date` is the first
/// ring and its time of day is when it rings on each of those days.
struct AlarmPlan: Equatable {
    let label: String
    let date: Date
    var repeats: AlarmRepeat? = nil
}

/// An alarm that is set, as a backend reports it back.
struct ScheduledAlarm: Equatable {
    let id: String
    let label: String
    /// When it rings next.
    let date: Date
    var repeats: AlarmRepeat? = nil

    /// Whether this is `plan` as asked for: the same days, at the same time.
    func isAsPlanned(_ plan: AlarmPlan, calendar: Calendar = .current) -> Bool {
        guard repeats == plan.repeats else { return false }
        guard repeats != nil else { return abs(date.timeIntervalSince(plan.date)) < 60 }
        return calendar.dateComponents([.hour, .minute], from: date)
            == calendar.dateComponents([.hour, .minute], from: plan.date)
    }
}

/// Whether a backend may ring at all.
enum AlarmAuthorization: Equatable {
    case authorized
    case denied
    /// No such backend on this device (below iOS 26.1, where the alert-only alarm appears, or a build without AlarmKit).
    case unavailable
}

/// Which backend a set goes to, from what the first choice answered. Pure.
enum AlarmBackendChoice: Equatable {
    /// AlarmKit: rings like a Clock alarm.
    case alarmKit
    /// A local notification from the app, with the reason the alarm was not AlarmKit's.
    case notification(reason: FallbackReason)

    enum FallbackReason: String, Equatable {
        /// The wearer refused the alarm permission (or has not been asked and refused now).
        case permissionDenied
        /// This device cannot ring a real alarm.
        case unavailable
        /// AlarmKit accepted the permission but refused the alarm (its limit, or an error).
        case schedulingFailed
    }

    static func decide(authorization: AlarmAuthorization) -> AlarmBackendChoice {
        switch authorization {
        case .authorized: return .alarmKit
        case .denied: return .notification(reason: .permissionDenied)
        case .unavailable: return .notification(reason: .unavailable)
        }
    }
}

/// One way of ringing at a time. Two implementations, one seam, so the tool is tested against
/// a fake and the AlarmKit calls are kept where a test never reaches them.
protocol AlarmScheduler: Sendable {
    func authorize() async -> AlarmAuthorization
    /// Schedules the alarm and returns its id.
    func schedule(_ plan: AlarmPlan) async throws -> String
    /// The alarms that are set. Throws when they cannot be read, which is not the same as none.
    func pending() async throws -> [ScheduledAlarm]
    /// Cancels one alarm; false when the system refused.
    func cancel(id: String) async -> Bool
}

// MARK: - AlarmKit

#if canImport(AlarmKit)
/// AlarmKit carries no title of its own on the `Alarm` it hands back, so the labels are kept here,
/// keyed by alarm id, for `list`.
enum AlarmLabelStore {
    static let key = "alarmKitLabels"

    static func labels(_ defaults: UserDefaults = .standard) -> [String: String] {
        defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static func remember(_ label: String, for id: String, in defaults: UserDefaults = .standard) {
        var labels = labels(defaults)
        labels[id] = label
        defaults.set(labels, forKey: key)
    }

    static func forget(_ id: String, in defaults: UserDefaults = .standard) {
        var labels = labels(defaults)
        labels[id] = nil
        defaults.set(labels, forKey: key)
    }

    /// Drops every label whose alarm is no longer scheduled.
    static func prune(keeping ids: Set<String>, in defaults: UserDefaults = .standard) {
        let kept = labels(defaults).filter { ids.contains($0.key) }
        defaults.set(kept, forKey: key)
    }
}

/// The alarm's metadata: nothing yet. AlarmKit requires a type.
struct AvenkinAlarmMetadata: AlarmMetadata {}

@available(iOS 26.1, *)
struct AlarmKitScheduler: AlarmScheduler {
    func authorize() async -> AlarmAuthorization {
        let manager = AlarmManager.shared
        switch manager.authorizationState {
        case .authorized: return .authorized
        case .denied: return .denied
        case .notDetermined:
            let state = (try? await manager.requestAuthorization()) ?? .denied
            return state == .authorized ? .authorized : .denied
        @unknown default:
            return .denied
        }
    }

    func schedule(_ plan: AlarmPlan) async throws -> String {
        let title = LocalizedStringResource(String.LocalizationValue(plan.label))
        let alert = AlarmPresentation.Alert(title: title)
        let attributes = AlarmAttributes<AvenkinAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert), tintColor: AccentColors.aiCoral)
        let configuration = AlarmManager.AlarmConfiguration<AvenkinAlarmMetadata>.alarm(
            schedule: Self.schedule(for: plan), attributes: attributes)
        let id = UUID()
        // Labels of alarms that have rung go here and not on reading: the system's list can trail a
        // new alarm, which would lose its label.
        if let current = try? AlarmManager.shared.alarms {
            AlarmLabelStore.prune(keeping: Set(current.map(\.id.uuidString)))
        }
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
        AlarmLabelStore.remember(plan.label, for: id.uuidString)
        return id.uuidString
    }

    /// A repeating alarm is iOS's own weekly one, so it keeps ringing without the app and follows
    /// the phone's time zone.
    static func schedule(for plan: AlarmPlan, calendar: Calendar = .current) -> Alarm.Schedule {
        guard let repeats = plan.repeats else { return .fixed(plan.date) }
        let time = calendar.dateComponents([.hour, .minute], from: plan.date)
        return .relative(.init(time: .init(hour: time.hour ?? 0, minute: time.minute ?? 0),
                               repeats: .weekly(repeats.localeWeekdays)))
    }

    /// When `schedule` rings next, and on which days.
    static func reading(of schedule: Alarm.Schedule, now: Date,
                        calendar: Calendar = .current) -> (date: Date, repeats: AlarmRepeat?)? {
        switch schedule {
        case .fixed(let date):
            return (date, nil)
        case .relative(let relative):
            var days: AlarmRepeat?
            if case .weekly(let weekdays) = relative.repeats { days = AlarmRepeat(localeWeekdays: weekdays) }
            guard let next = (days ?? .everyDay).nextRing(hour: relative.time.hour, minute: relative.time.minute,
                                                          after: now, calendar: calendar) else { return nil }
            return (next, days)
        @unknown default:
            return nil
        }
    }

    func pending() async throws -> [ScheduledAlarm] {
        // Without the permission nothing of ours can ring, and there is nothing to read.
        guard AlarmManager.shared.authorizationState == .authorized else { return [] }
        let labels = AlarmLabelStore.labels()
        let current = try AlarmManager.shared.alarms
        let now = Date()
        return current.compactMap { alarm in
            guard let schedule = alarm.schedule, let ring = Self.reading(of: schedule, now: now) else { return nil }
            return ScheduledAlarm(id: alarm.id.uuidString, label: labels[alarm.id.uuidString] ?? "Alarm",
                                  date: ring.date, repeats: ring.repeats)
        }.sorted { $0.date < $1.date }
    }

    func cancel(id: String) async -> Bool {
        guard let uuid = UUID(uuidString: id), (try? AlarmManager.shared.cancel(id: uuid)) != nil else { return false }
        AlarmLabelStore.forget(id)
        return true
    }
}
#endif

// MARK: - Local notification (the fallback)

/// The alarm the tool always had: a time-sensitive local notification. It does not ring through
/// silent mode and no Apple app lists it, which is why it is the fallback now.
struct NotificationAlarmScheduler: AlarmScheduler {
    static let idPrefix = "alarm-"

    func authorize() async -> AlarmAuthorization {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return .authorized
        case .denied: return .denied
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            return granted ? .authorized : .denied
        @unknown default: return .denied
        }
    }

    func schedule(_ plan: AlarmPlan) async throws -> String {
        let content = UNMutableNotificationContent()
        content.title = plan.label
        content.body = String(localized: "Alarm: \(plan.label)")
        content.sound = .defaultCritical
        content.interruptionLevel = .timeSensitive
        let id = "\(Self.idPrefix)\(UUID().uuidString)"
        let center = UNUserNotificationCenter.current()
        for (requestID, components) in Self.requests(for: plan, id: id) {
            do {
                try await center.add(UNNotificationRequest(
                    identifier: requestID, content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: plan.repeats != nil)))
            } catch {
                // Some of the days without the rest is not the alarm that was asked for.
                _ = await cancel(id: id)
                throw error
            }
        }
        return id
    }

    /// Separates an alarm's id from the day one of its notifications is for.
    static let daySeparator = "#"

    /// The notifications that make up `plan`: one, or one a week for each day it repeats on (one a
    /// day when that is every day, because iOS keeps only 64 waiting for an app).
    static func requests(for plan: AlarmPlan, id: String,
                         calendar: Calendar = .current) -> [(id: String, components: DateComponents)] {
        guard let repeats = plan.repeats else {
            return [(id, calendar.dateComponents([.year, .month, .day, .hour, .minute], from: plan.date))]
        }
        let time = calendar.dateComponents([.hour, .minute], from: plan.date)
        guard repeats != .everyDay else { return [("\(id)\(daySeparator)0", time)] }
        return repeats.weekdays.sorted().map { weekday in
            var components = time
            components.weekday = weekday
            return ("\(id)\(daySeparator)\(weekday)", components)
        }
    }

    /// The alarm a request belongs to, and the days it covers: nil for one that rings once.
    static func alarm(ofRequest requestID: String) -> (id: String, days: Set<Int>?) {
        let parts = requestID.components(separatedBy: daySeparator)
        guard parts.count == 2, let day = Int(parts[1]) else { return (requestID, nil) }
        return (parts[0], day == 0 ? AlarmRepeat.everyDay.weekdays : [day])
    }

    /// The waiting notifications put back together as the alarms they were set as.
    static func alarms(from requests: [(id: String, label: String, next: Date)]) -> [ScheduledAlarm] {
        Dictionary(grouping: requests) { alarm(ofRequest: $0.id).id }.compactMap { id, group in
            guard let first = group.min(by: { $0.next < $1.next }) else { return nil }
            let days = group.compactMap { alarm(ofRequest: $0.id).days }.reduce(into: Set<Int>()) { $0.formUnion($1) }
            return ScheduledAlarm(id: id, label: first.label, date: first.next, repeats: AlarmRepeat(weekdays: days))
        }.sorted { $0.date < $1.date }
    }

    func pending() async throws -> [ScheduledAlarm] {
        let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return Self.alarms(from: requests.compactMap { request in
            guard request.identifier.hasPrefix(Self.idPrefix),
                  let trigger = request.trigger as? UNCalendarNotificationTrigger,
                  let date = trigger.nextTriggerDate() else { return nil }
            return (request.identifier, request.content.title, date)
        })
    }

    func cancel(id: String) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests()
            .map(\.identifier).filter { $0.hasPrefix(Self.idPrefix) && Self.alarm(ofRequest: $0).id == id }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        return !ids.isEmpty
    }
}

/// The backends this device offers, first choice first.
enum AlarmSchedulers {
    /// AlarmKit where it exists, else nil: the tool then goes straight to the notification.
    static var realAlarm: (any AlarmScheduler)? {
        #if canImport(AlarmKit)
        if #available(iOS 26.1, *) { return AlarmKitScheduler() }
        #endif
        return nil
    }

    static var notification: any AlarmScheduler { NotificationAlarmScheduler() }
}
