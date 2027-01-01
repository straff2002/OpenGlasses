import Foundation
import UIKit
import UserNotifications

// My Day's notifications for when the app isn't running at the time: the evening check-in's (Plan LE
// §5) and the morning briefing's (Plan PS P0). Each keeps a rolling week of single requests, one a day,
// named by its day key and time. What differs between them is in their `MyDayNotificationRules`.

/// One day's notification, as the phone holds it.
struct MyDayNotificationRequest: Equatable, Sendable {
    let identifier: String
    let dayKey: String
    /// Year, month, day, hour and minute in the wearer's calendar — what the trigger fires on.
    let fireAt: DateComponents
}

/// What to do with the day's notification once its delivery has run with the app alive.
enum MyDayNotificationAfterRun: Equatable, Sendable {
    /// Take the day's off the phone, pending or delivered: it was heard, or there was nothing to say.
    case remove(identifiers: [String])
    /// It has already gone off, so the wearer has had their one alert: leave it as they left it.
    case leave
    /// It was shown and not spoken (driving, the glasses off): leave one notification now, under
    /// the day's identifier, so it replaces the scheduled one rather than adding to it.
    case postNow(identifier: String, dayKey: String)
}

/// One My Day delivery's notifications: how they are named, what they say and when they fire.
protocol MyDayNotificationRules {
    static var slot: MyDayDeliverySlot { get }
    static var identifierPrefix: String { get }
    /// The `userInfo` key a tap reads: the day key, nothing else.
    static var dayKeyInfoKey: String { get }
    /// The one body the notification ever has. It is written in advance, so it names nothing.
    static var body: String { get }
    /// The participant id in the shared background wake. A literal: it is logged.
    static var backgroundID: String { get }
    static func isOn(_ settings: MyDayDeliverySettings) -> Bool
    /// The minute of the day the running app would deliver at, or nil when it never would. For a
    /// wearer with no shift pattern; with one, `WakingDays.dueTime` says it for each day.
    static func dueMinute(_ settings: MyDayDeliverySettings) -> Int?
}

extension MyDayNotificationRules {

    /// Days scheduled ahead.
    static var daysAhead: Int { 7 }
    /// The notification fires this long after the delivery's time, so a process that is alive
    /// delivers first (its timer looks once a minute) and takes the day's away before it shows.
    static var delayMinutes: Int { 2 }

    static var title: String {
        String(localized: "My Day", comment: "Notification title for a ready My Day card.")
    }

    static func identifier(dayKey: String, minutes: Int) -> String {
        "\(identifierPrefix)\(dayKey).\(minutes)"
    }

    static func owns(identifier: String) -> Bool {
        identifier.hasPrefix(identifierPrefix)
    }

    /// The day key an identifier was scheduled for.
    static func dayKey(of identifier: String) -> String? {
        guard owns(identifier: identifier) else { return nil }
        let rest = identifier.dropFirst(identifierPrefix.count)
        guard let dot = rest.firstIndex(of: ".") else { return String(rest) }
        return String(rest[..<dot])
    }

    /// Whether a tapped notification is this delivery's, and for which day.
    static func dayKey(from userInfo: [AnyHashable: Any]) -> String? {
        userInfo[dayKeyInfoKey] as? String
    }

    /// The minute of the day the notification fires, or nil when it would fire inside quiet hours.
    static func fireMinute(_ settings: MyDayDeliverySettings) -> Int? {
        guard let due = dueMinute(settings) else { return nil }
        let fire = MyDayDeliveryPolicy.bounded(MyDayDeliveryPolicy.bounded(due) + delayMinutes)
        return MyDayDeliveryPolicy.isQuiet(minute: fire, settings: settings) ? nil : fire
    }

    /// When that day's notification fires for a wearer with a shift pattern, or nil when it would be
    /// inside quiet hours.
    private static func fireTime(_ days: WakingDays, on date: ShiftDate) -> Date? {
        guard let due = days.dueTime(of: slot, on: date) else { return nil }
        let fire = due.addingTimeInterval(Double(delayMinutes) * 60)
        return days.isQuiet(at: fire) ? nil : fire
    }

    /// The minute of the day a day's identifier carries: when its delivery is due.
    static func identifierMinutes(dayKey: String, now: Date, calendar: Calendar,
                                  settings: MyDayDeliverySettings) -> Int {
        guard let days = settings.wakingDays(calendar: calendar) else { return dueMinute(settings) ?? 0 }
        return days.date(key: dayKey, near: now).flatMap { days.dueTime(of: slot, on: $0) }
            .map { MyDayDeliveryPolicy.minuteOfDay(for: $0, calendar: calendar) } ?? 0
    }

    /// The week ahead for a wearer with a shift pattern. It looks from yesterday, whose night shift's
    /// check-in may still be to come, to the day after the week, whose briefing may be the evening before.
    private static func wanted(_ days: WakingDays, now: Date, lastDayKey: String) -> [MyDayNotificationRequest] {
        let today = days.date(of: now)
        let ahead = (-1...daysAhead).compactMap { offset -> (fire: Date, request: MyDayNotificationRequest)? in
            let date = today.adding(offset), dayKey = days.key(date)
            guard dayKey != lastDayKey, let due = days.dueTime(of: slot, on: date),
                  let fire = fireTime(days, on: date), fire > now else { return nil }
            let minutes = MyDayDeliveryPolicy.minuteOfDay(for: due, calendar: days.calendar)
            let parts = days.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            return (fire, MyDayNotificationRequest(identifier: identifier(dayKey: dayKey, minutes: minutes),
                                                   dayKey: dayKey, fireAt: parts))
        }
        return ahead.sorted { $0.fire < $1.fire }.prefix(daysAhead).map(\.request)
    }

    /// The days that should have a notification waiting: none while the delivery is off; otherwise
    /// one for each of the next `daysAhead` days, starting today unless today's notification time
    /// has passed or today's delivery has already run.
    static func wanted(now: Date, calendar: Calendar, settings: MyDayDeliverySettings,
                       lastDayKey: String) -> [MyDayNotificationRequest] {
        guard isOn(settings) else { return [] }
        if let days = settings.wakingDays(calendar: calendar) {
            return wanted(days, now: now, lastDayKey: lastDayKey)
        }
        guard let due = dueMinute(settings), let fireMinute = fireMinute(settings) else { return [] }
        let minutes = MyDayDeliveryPolicy.bounded(due)
        let today = calendar.startOfDay(for: now)
        var requests: [MyDayNotificationRequest] = []
        for offset in 0..<daysAhead {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let fire = calendar.date(bySettingHour: fireMinute / 60, minute: fireMinute % 60,
                                           second: 0, of: day) else { continue }
            let dayKey = MyDayDeliveryPolicy.dayKey(for: day, calendar: calendar)
            if offset == 0, fire <= now || dayKey == lastDayKey { continue }
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            requests.append(MyDayNotificationRequest(identifier: identifier(dayKey: dayKey, minutes: minutes),
                                                     dayKey: dayKey, fireAt: parts))
        }
        return requests
    }

    /// What to change so the phone holds exactly `wanted`: add the missing ones, remove every other
    /// identifier of this delivery's pending. Anyone else's are never touched.
    static func reconcile(wanted: [MyDayNotificationRequest],
                          pending: [String]) -> (add: [MyDayNotificationRequest], remove: [String]) {
        let pendingOurs = Set(pending.filter(owns(identifier:)))
        let wantedIDs = Set(wanted.map(\.identifier))
        let add = wanted.filter { !pendingOurs.contains($0.identifier) }
        let remove = pendingOurs.subtracting(wantedIDs).sorted()
        return (add, remove)
    }

    /// Whether the day's notification has already alerted the wearer: it is on the phone now, or its
    /// time has passed and it is no longer waiting (tapped, or swiped away).
    static func wentOff(dayKey: String, now: Date, calendar: Calendar, settings: MyDayDeliverySettings,
                        pending: [String], shown: [String]) -> Bool {
        if shown.contains(where: { self.dayKey(of: $0) == dayKey }) { return true }
        if pending.contains(where: { self.dayKey(of: $0) == dayKey }) { return false }
        if let days = settings.wakingDays(calendar: calendar) {
            return days.date(key: dayKey, near: now).flatMap { fireTime(days, on: $0) }.map { now >= $0 } ?? false
        }
        guard let fireMinute = fireMinute(settings) else { return false }
        return MyDayDeliveryPolicy.minuteOfDay(for: now, calendar: calendar) >= fireMinute
    }

    /// The delivery has run with the app alive. Spoken, or with nothing to say: the day's notification
    /// goes. Shown and not spoken: the wearer has had one alert, or gets one now.
    static func afterRun(dayKey: String, minutes: Int, delivered: Bool, spoke: Bool, wentOff: Bool = false,
                         known: [String]) -> MyDayNotificationAfterRun {
        let days = known.filter { self.dayKey(of: $0) == dayKey }.sorted()
        guard delivered && !spoke else { return .remove(identifiers: days) }
        if wentOff { return .leave }
        // The scheduled identifier when there is one, so the post replaces it in place.
        return .postNow(identifier: days.first ?? identifier(dayKey: dayKey, minutes: minutes), dayKey: dayKey)
    }
}

// MARK: - The seam over UNUserNotificationCenter

/// What the scheduler needs from the notification centre. The app's is `SystemMyDayNotificationCenter`;
/// the tests use a fake, so nothing here needs the system.
@MainActor
protocol MyDayNotificationCentering: AnyObject {
    func pendingIdentifiers() async -> [String]
    func deliveredIdentifiers() async -> [String]
    /// Add one request: at its time, or now when `immediately`.
    func add(_ request: MyDayNotificationRequest, immediately: Bool) async
    func remove(pending: [String], delivered: [String])
    /// Whether the phone lets the app notify — asking the wearer once, only when `askIfNeeded`.
    func mayNotify(askIfNeeded: Bool) async -> Bool
}

@MainActor
final class SystemMyDayNotificationCenter: MyDayNotificationCentering {
    private let rules: any MyDayNotificationRules.Type
    private let center: UNUserNotificationCenter

    init(rules: any MyDayNotificationRules.Type, center: UNUserNotificationCenter = .current()) {
        self.rules = rules
        self.center = center
    }

    func pendingIdentifiers() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    func deliveredIdentifiers() async -> [String] {
        await center.deliveredNotifications().map(\.request.identifier)
    }

    func add(_ request: MyDayNotificationRequest, immediately: Bool) async {
        let content = UNMutableNotificationContent()
        content.title = rules.title
        content.body = rules.body
        content.sound = .default
        content.userInfo = [rules.dayKeyInfoKey: request.dayKey]
        let trigger = immediately ? nil : UNCalendarNotificationTrigger(dateMatching: request.fireAt, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger))
    }

    func remove(pending: [String], delivered: [String]) {
        if !pending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pending) }
        if !delivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: delivered) }
    }

    func mayNotify(askIfNeeded: Bool) async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            // Asked only in the foreground, right after the wearer turned the delivery on: the
            // one moment they can judge the request.
            guard askIfNeeded else { return false }
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .denied:
            return false
        @unknown default:
            return false
        }
    }
}

// MARK: - The scheduler

/// Keeps the phone holding exactly the notifications one delivery's rules want. Stores nothing of its
/// own: the notification centre is the record.
@MainActor
final class MyDayNotificationScheduler {

    /// How often a background wake tops the window up.
    static let backgroundInterval: TimeInterval = 24 * 60 * 60

    var settings: @MainActor () -> MyDayDeliverySettings = { .current }
    /// The last day this delivery ran.
    var lastDayKey: @MainActor () -> String
    var calendar: @MainActor () -> Calendar = { .autoupdatingCurrent }
    var now: @MainActor () -> Date = Date.init
    /// Whether a missing permission may be asked for now (the app is in front). Asked only on the
    /// reconcile that follows the wearer switching the delivery on.
    var mayAsk: @MainActor () -> Bool = { UIApplication.shared.applicationState == .active }

    private let rules: any MyDayNotificationRules.Type
    private let center: MyDayNotificationCentering
    private(set) var lastReconciledAt: Date?
    /// Whether the delivery was on at the last reconcile in this process: the permission is asked
    /// for only when it has just been switched on, never because some other setting moved.
    private var wasOn: Bool?
    private var observers: [NSObjectProtocol] = []
    private var pendingReconcile: Task<Void, Never>?

    init(rules: any MyDayNotificationRules.Type, center: MyDayNotificationCentering,
         lastDayKey: @escaping @MainActor () -> String) {
        self.rules = rules
        self.center = center
        self.lastDayKey = lastDayKey
    }

    /// Reconcile now, and again on every foreground and settings change (debounced).
    func start() {
        guard observers.isEmpty else { return }
        let notifications = NotificationCenter.default
        observers.append(notifications.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                   object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.reconcile() }
        })
        for change in [UserDefaults.didChangeNotification, ShiftStore.didChange] {
            observers.append(notifications.addObserver(forName: change, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reconcileSoon() }
            })
        }
        Task { @MainActor [weak self] in await self?.reconcile() }
    }

    /// The settings write many keys at once; reconcile once they settle.
    private func reconcileSoon() {
        pendingReconcile?.cancel()
        pendingReconcile = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.reconcile()
        }
    }

    /// Make the pending notifications exactly what the rules want. True when it changed
    /// anything.
    @discardableResult
    func reconcile() async -> Bool {
        let now = self.now()
        let current = settings()
        // Not known yet whether there are shifts: what is waiting stays as it is until they can be read.
        guard !current.shiftsLocked else { return false }
        lastReconciledAt = now
        let isOn = rules.isOn(current)
        let justTurnedOn = wasOn == false && isOn
        wasOn = isOn
        let wanted = rules.wanted(now: now, calendar: calendar(), settings: current, lastDayKey: lastDayKey())
        let pending = await center.pendingIdentifiers()
        let plan = rules.reconcile(wanted: wanted, pending: pending)
        var add = plan.add
        let remove = plan.remove
        if wanted.isEmpty {
            // Off: delivered ones go too, so a switched-off delivery leaves nothing on the phone.
            let delivered = await center.deliveredIdentifiers().filter(rules.owns(identifier:))
            center.remove(pending: remove, delivered: delivered)
            return !remove.isEmpty || !delivered.isEmpty
        }
        if !add.isEmpty, !(await center.mayNotify(askIfNeeded: justTurnedOn && mayAsk())) { add = [] }
        center.remove(pending: remove, delivered: [])
        for request in add { await center.add(request, immediately: false) }
        return !add.isEmpty || !remove.isEmpty
    }

    /// The delivery ran with the app alive: `delivered` is whether it had anything to say, `spoke`
    /// whether it was said aloud.
    func ran(dayKey: String, delivered: Bool, spoke: Bool) async {
        let pending = await center.pendingIdentifiers()
        let shown = await center.deliveredIdentifiers()
        let current = settings()
        let wentOff = rules.wentOff(dayKey: dayKey, now: now(), calendar: calendar(), settings: current,
                                    pending: pending, shown: shown)
        let minutes = rules.identifierMinutes(dayKey: dayKey, now: now(), calendar: calendar(), settings: current)
        switch rules.afterRun(dayKey: dayKey, minutes: minutes, delivered: delivered,
                              spoke: spoke, wentOff: wentOff, known: pending + shown) {
        case .remove(let identifiers):
            center.remove(pending: identifiers.filter(pending.contains), delivered: identifiers.filter(shown.contains))
        case .leave:
            break
        case .postNow(let identifier, let dayKey):
            // Replaces the day's scheduled one in place (same identifier); never asks for permission.
            guard await center.mayNotify(askIfNeeded: false) else { return }
            center.remove(pending: [identifier].filter(pending.contains), delivered: [])
            await center.add(MyDayNotificationRequest(identifier: identifier, dayKey: dayKey,
                                                      fireAt: DateComponents()), immediately: true)
        }
    }

    /// When the window next wants topping up: nil while the delivery is off.
    func nextBackgroundWake(now: Date) -> Date? {
        guard rules.isOn(settings()) else { return nil }
        guard let last = lastReconciledAt else { return now }
        return last.addingTimeInterval(Self.backgroundInterval)
    }

    /// The shared background wake's participant (Plan LM): tops the window up, so a week without
    /// opening the app still leaves the days ahead scheduled. Nothing is said or gathered.
    func backgroundParticipant() -> BackgroundWorkParticipant {
        BackgroundWorkParticipant(
            id: rules.backgroundID,
            minimumSeconds: 2,
            nextWake: { [weak self] now in self?.nextBackgroundWake(now: now) },
            run: { [weak self] _ in
                guard let self else { return .nothingToDo }
                guard self.rules.isOn(self.settings()) else { return .notDue }
                return await self.reconcile() ? .didWork : .nothingToDo
            }
        )
    }
}
