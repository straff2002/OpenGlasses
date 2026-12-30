import Foundation
import UIKit
import UserNotifications

/// Plan PC: keeps the car reminders and says the ones that are due.
///
/// Two things report the car: Avenkin's own CarPlay screen, which is only known to connect when
/// Avenkin is opened on the car's display, and `CarEventIntent`, which a Shortcuts automation runs for
/// CarPlay or the car's Bluetooth even while the app is not open. Both may report one drive.
///
/// Getting out waits a few seconds first: a connection that drops and comes straight back is not the
/// end of a drive.
@MainActor
final class CarReminderService {
    static let shared = CarReminderService()
    static let storageKey = "car_reminders"
    nonisolated static let notificationPrefix = "car-reminder-"
    static let settleTime: Duration = .seconds(8)

    private let defaults: UserDefaults
    private var latestReport = 0

    /// Speaks a due reminder. Wired by AppState.
    var speak: ((String) -> Void)?
    /// Shows a due reminder on the lens, whether or not it is spoken. Wired by AppState.
    var show: ((String) -> Void)?
    /// Whether speech would come out somewhere other than the phone's speaker, or Speaker Mode is on.
    var maySpeak: () -> Bool = { AgentSpeechRoute.maySpeakNow }
    var notify: (CarReminder) -> Void = CarReminderService.postNotification
    var now: () -> Date = Date.init
    /// Waits out a dropped connection; tests replace it.
    var settle: () async -> Void = { try? await Task.sleep(for: CarReminderService.settleTime) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var book: CarReminderBook {
        get {
            guard let data = defaults.data(forKey: Self.storageKey),
                  let book = try? JSONDecoder().decode(CarReminderBook.self, from: data) else { return CarReminderBook() }
            return book
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: Self.storageKey) }
        }
    }

    /// Says what is due for `event` and returns it. A newer report replaces one still waiting.
    @discardableResult
    func report(_ event: CarEvent) async -> [CarReminder] {
        latestReport += 1
        let mine = latestReport
        if event == .gettingOut {
            await settle()
            guard mine == latestReport else { return [] }
        }
        var current = book
        let due = current.due(for: event, at: now())
        book = current
        for reminder in due {
            // The notification always: with the phone in a pocket and the app not open, nothing may
            // be able to speak.
            notify(reminder)
        }
        if !due.isEmpty {
            // Together: a second line would cut off the first, spoken or on the lens.
            let line = Self.oneLine(due.map(\.message))
            show?(line)
            if maySpeak() { speak?(line) }
        }
        return due
    }

    /// Several reminders as one line, a sentence each. One on its own is left as it was said.
    nonisolated static func oneLine(_ messages: [String]) -> String {
        guard messages.count > 1 else { return messages.first ?? "" }
        return messages.map { message in
            message.last.map { ".!?…。！？".contains($0) } == true ? message : message + "."
        }.joined(separator: " ")
    }

    /// Avenkin's CarPlay screen came or went. Asks iOS for the time the settling needs.
    func carPlay(connected: Bool) {
        let task = UIApplication.shared.beginBackgroundTask(withName: "CarReminders")
        Task {
            await report(connected ? .gettingIn : .gettingOut)
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private static func postNotification(_ reminder: CarReminder) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Car Reminder")
        content.body = reminder.message
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: notificationPrefix + "\(reminder.id)", content: content, trigger: nil))
    }
}
