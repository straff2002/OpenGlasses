import Foundation

/// The morning briefing's notification (Plan PS P0): a week of them waiting on the phone, so the
/// briefing reaches the wearer with the app closed.
extension AppState {

    func wireMorningBriefing() {
        let notifications = morningNotifications
        // The day's notification is settled whenever the briefing runs with the app alive.
        myDayDelivery.onMorningRan = { dayKey, spoke in
            Task { @MainActor in await notifications.ran(dayKey: dayKey, delivered: true, spoke: spoke) }
        }
        notifications.start()
        BackgroundRefreshCoordinator.shared.add(notifications.backgroundParticipant())
    }

    /// The wearer tapped the briefing's notification: My Day opens, and the briefing is said if
    /// scheduled briefings are spoken and it is still the morning's time for it.
    func openMorningBriefingFromNotification(dayKey: String) {
        requestedTab = .voice
        myDayPageRequested = true
        Task { @MainActor [weak self] in await self?.myDayDelivery.openTapped(.morning, dayKey: dayKey) }
    }
}
