import Foundation
import UserNotifications

/// Watching (Plan JO), once the app is up: saying a finding aloud and putting it in the digest. The
/// checks and the notifications need none of this; `OpenGlassesAppDelegate` puts those in the
/// background wake.
extension AppState {

    func wireWatching() {
        WatchRunner.shared.start(host: .init(
            canBeHeard: { [weak self] in self?.canBeHeardUnprompted ?? false },
            isEngaged: { [weak self] in self?.isEngagedWithOthers ?? false },
            say: { [weak self] line, otherwise in
                guard let self else {
                    AgentMessageNotification.postToCenter(otherwise)
                    return false
                }
                return await self.sayUnprompted(line, orPost: otherwise)
            },
            file: { [weak self] finding, line, _ in
                // The headline or the entry is somebody else's text, so the line is shown as it is
                // and no model rewrites a digest that holds it.
                self?.notificationDigest.ingest(id: WatchRunner.identifier(finding), source: .watcher, title: line,
                                                priority: finding.isUrgent ? .high : .medium,
                                                isOutsideText: true)
            }))
        notificationDigest.watcherItemsSeen = { WatchRunner.shared.markSeen($0) }
    }

    /// A live session, captions of other people's speech, or a meeting in the calendar right now.
    private var isEngagedWithOthers: Bool {
        if geminiLiveSession.isActive || openAIRealtimeSession.isActive || ambientCaptions.isActive { return true }
        let days = EventKitDayStore()
        guard days.hasCalendarReadAccess else { return false }
        let now = Date()
        return days.calendarEvents(from: now, to: now.addingTimeInterval(1)).contains { !$0.isAllDay && !$0.attendees.isEmpty }
    }
}
