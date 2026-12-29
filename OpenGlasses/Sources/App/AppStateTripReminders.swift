import Foundation

/// The wiring of a tour's booking reminders (Plan OK P2): notifications on the phone, the same words
/// spoken through the glasses, and the flights My Day's leave-by works from.
extension AppState {

    func wireTripReminders() {
        let reminders = bookingReminders
        proactiveAlerts.bookingReminders = { now in reminders.due(now: now) }
        proactiveAlerts.tripTravel = { now, end in reminders.travel(now: now, until: end) }
        myDayService.tripTravel = { now, end in reminders.travel(now: now, until: end) }
        proactiveAlerts.onBookingReminder = { [weak self] reminder in self?.deliverTripReminder(reminder) }
        reminders.start()
    }

    /// Says a reminder through glasses being worn or a headset. With neither, the phone's own
    /// notification is the reminder, and nothing is said aloud from the phone's speaker.
    private func deliverTripReminder(_ reminder: BookingReminder) {
        notificationDigest.ingest(id: reminder.identifier, source: .proactive, title: reminder.text,
                                  priority: reminder.kind == .airport ? .high : .medium,
                                  threadKey: reminder.identifier, eventDate: reminder.eventAt)
        guard (isConnected && glassesService.isWorn != false) || liveHintsHeadsetConnected else { return }
        glassesDisplay.showNotification(title: String(localized: "Reminder"), body: reminder.text, icon: .calendar)
        // Worn glasses don't mean the sound is on them.
        guard AgentSpeechRoute.maySpeakNow else { return }
        Task { await speechService.speak(reminder.text, source: .alert, urgency: .medium, mirrorToHUD: false) }
    }
}
