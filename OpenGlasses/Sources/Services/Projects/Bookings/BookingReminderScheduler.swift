import Foundation
import UIKit
import UserNotifications

// Plan OK P2 — the phone's notifications for a tour's bookings.
//
// Local notifications only, made on the phone from the tour's own bookings. Each says the flight or the
// stay and its time, never a booking reference or a seat. The next `waitingLimit` are kept waiting, and
// the set is made again whenever a tour or a setting changes, the phone changes time zone, or the app
// comes to the front: the notification centre is the record, and nothing else is stored.

/// What the scheduler needs from the notification centre; the tests use a fake.
@MainActor
protocol BookingReminderCentering: AnyObject {
    func pendingIdentifiers() async -> [String]
    func add(_ reminder: BookingReminder) async
    func remove(_ identifiers: [String])
    /// Whether the phone lets the app notify, asking once when `askIfNeeded`.
    func mayNotify(askIfNeeded: Bool) async -> Bool
}

@MainActor
final class SystemBookingReminderCenter: BookingReminderCentering {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func pendingIdentifiers() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    func add(_ reminder: BookingReminder) async {
        let content = UNMutableNotificationContent()
        content.title = reminder.tourName
        content.body = reminder.text
        content.sound = .default
        content.userInfo = [BookingReminderScheduler.tourInfoKey: reminder.tourId]
        if reminder.kind == .airport { content.interruptionLevel = .timeSensitive }
        let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.trigger, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger))
    }

    func remove(_ identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func mayNotify(askIfNeeded: Bool) async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            guard askIfNeeded else { return false }
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .denied:
            return false
        @unknown default:
            return false
        }
    }
}

/// Keeps the phone holding exactly the reminders the tours' bookings want, and answers what is due now
/// and which flights My Day's leave-by should work from.
@MainActor
final class BookingReminderScheduler: ObservableObject {

    /// The `userInfo` key a tap reads: the tour's id, nothing else.
    nonisolated static let tourInfoKey = "og_trip_booking_tour"

    /// The tour a tapped reminder belongs to, while its screen is shown.
    @Published var openedTour: Persona?

    var tours: @MainActor () -> [BookingReminderTour] = { BookingReminderTour.all(in: Config.savedPersonas) }
    var settings: @MainActor () -> BookingReminderSettings = { .current }
    var phoneZone: @MainActor () -> TimeZone = { .autoupdatingCurrent }
    /// Whether a missing permission may be asked for now: the app is in front, and not under a UI test,
    /// where the system's question would cover the screen being tested.
    var mayAsk: @MainActor () -> Bool = {
        UIApplication.shared.applicationState == .active && !ProcessInfo.processInfo.arguments.contains("-OGUITest")
    }

    private let center: BookingReminderCentering
    private let airports: AirportTable
    /// Whether anything was waiting at the last look in this process. The permission is asked for only
    /// when the first booking is kept or the reminders are switched on, never at launch.
    private var hadAny: Bool?
    private var observers: [NSObjectProtocol] = []
    private var soon: Task<Void, Never>?

    init(center: BookingReminderCentering, airports: AirportTable = .bundled) {
        self.center = center
        self.airports = airports
    }

    /// Reconcile now, on every foreground, and after a tour, a setting or the time zone changes.
    func start() {
        guard observers.isEmpty else { return }
        for name in [UIApplication.willEnterForegroundNotification, UserDefaults.didChangeNotification,
                     .NSSystemTimeZoneDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reconcileSoon() }
            })
        }
        reconcileSoon()
    }

    /// The settings write many keys at once; reconcile once they settle.
    private func reconcileSoon() {
        soon?.cancel()
        soon = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.reconcile()
        }
    }

    func reconcile(now: Date = Date()) async {
        let wanted = BookingReminderSchedule.waiting(reminders(), now: now)
        let ask = hadAny == false && !wanted.isEmpty && mayAsk()
        hadAny = !wanted.isEmpty
        let pending = Set(await center.pendingIdentifiers().filter { $0.hasPrefix(BookingReminderSchedule.identifierPrefix) })
        center.remove(pending.subtracting(wanted.map(\.identifier)).sorted())
        let missing = wanted.filter { !pending.contains($0.identifier) }
        guard !missing.isEmpty, await center.mayNotify(askIfNeeded: ask) else { return }
        for reminder in missing { await center.add(reminder) }
    }

    /// The reminders whose time has just come, for speaking through the glasses.
    func due(now: Date) -> [BookingReminder] {
        BookingReminderSchedule.due(reminders(), now: now)
    }

    /// The flights to leave for between `now` and `end`.
    func travel(now: Date, until end: Date) -> TripTravel {
        BookingReminderSchedule.travel(for: tours(), settings: settings(), now: now, until: end,
                                       phone: phoneZone(), airports: airports)
    }

    /// Opens the tour a tapped reminder names. Nothing happens when it is no longer on the phone.
    func openTour(id: String, in personas: [Persona] = Config.savedPersonas) {
        guard let persona = personas.first(where: { $0.id == id }), persona.tour != nil else { return }
        openedTour = persona
    }

    nonisolated static func tourId(from userInfo: [AnyHashable: Any]) -> String? {
        userInfo[tourInfoKey] as? String
    }

    private func reminders() -> [BookingReminder] {
        BookingReminderSchedule.reminders(for: tours(), settings: settings(), phone: phoneZone(), airports: airports)
    }
}
