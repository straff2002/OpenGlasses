import Foundation
import UserNotifications
import UIKit

/// Background service that proactively checks calendar events and delivers
/// spoken alerts through the glasses. Runs on a repeating timer while the app is active.
///
/// Alerts the user:
/// - 10 minutes before a calendar event starts
/// - When an event is about to start (1 minute)
/// - Daily morning briefing reminder (configurable)
/// - When a tour's booking has a reminder due (Plan OK P2), and when to leave for its flight
@MainActor
final class ProactiveAlertService: ObservableObject {
    @Published var isRunning = false
    @Published var lastAlert: String?

    private var checkTimer: Timer?
    private var alertedEventIds: Set<String> = []
    private let eventStore: EventKitDayStore
    private let travelSource: (any TravelTimeDaySource)?
    private var checkInFlight = false

    init(
        eventStore: EventKitDayStore? = nil,
        travelSource: (any TravelTimeDaySource)? = nil
    ) {
        self.eventStore = eventStore ?? EventKitDayStore()
        self.travelSource = travelSource
    }

    /// Presence-aware throttle (Plan W). Injected by AppState; nil ⇒ full cadence (unchanged).
    weak var presence: PresenceMonitor?
    private var throttle = LoopThrottle()

    /// What an alert's notification identifier starts with.
    nonisolated static let notificationPrefix = "proactive-"

    /// Callback to speak an alert through TTS, with an urgency for rate/prefix.
    var onAlert: ((String, TextToSpeechService.SpeechUrgency) -> Void)?

    /// One structured ingest path for the first-party digest. Stable IDs make an alert an upsert
    /// across foreground checks and process restarts instead of a second notification source.
    var onDigestItem: ((String, String, Date?, TextToSpeechService.SpeechUrgency) -> Void)?

    /// An event just started with a list-formatted agenda and agenda offers are on. Only ever
    /// offers it: starting the agenda is the wearer's choice.
    var onMeetingAgenda: ((MeetingAgendaOffer) -> Void)?

    /// A tour's reminders due now (Plan OK P2), and what to do with each the first time it is seen. The
    /// notification for it is already waiting on the phone (`BookingReminderScheduler`), so none is
    /// posted here.
    var bookingReminders: ((Date) -> [BookingReminder])?
    var onBookingReminder: ((BookingReminder) -> Void)?
    /// The tours' flights between two times, for the leave-by alert.
    var tripTravel: ((_ now: Date, _ end: Date) -> TripTravel)?

    /// Runs at the top of every check, so an offer can lapse when its meeting ends.
    var onCheck: ((Date) -> Void)?

    // MARK: - Configuration

    /// Minutes before event to send first alert
    private let earlyAlertMinutes: Int = 10
    /// Minutes before event to send "starting now" alert
    private let imminentAlertMinutes: Int = 1
    /// How often to check (seconds)
    private let checkInterval: TimeInterval = 30

    // MARK: - Lifecycle

    func start() {
        guard !isRunning else { return }
        isRunning = true

        // Check immediately, then on interval
        throttle.reset()   // the immediate check below always runs
        scheduleAlertCheck()

        checkTimer = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.scheduleAlertCheck() }
        }

        PrivacyLog.proactiveAlert(.started, seconds: checkInterval)
    }

    func stop() {
        checkTimer?.invalidate()
        checkTimer = nil
        isRunning = false
        alertedEventIds.removeAll()
        PrivacyLog.proactiveAlert(.stopped)
    }

    /// Pause alert checking (background optimization for streaming).
    func pauseAlerts() {
        guard isRunning else { return }
        checkTimer?.invalidate()
        checkTimer = nil
        PrivacyLog.proactiveAlert(.paused)
    }

    /// Resume alert checking after returning to foreground.
    func resumeAlerts() {
        guard isRunning, checkTimer == nil else { return }
        checkTimer = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.scheduleAlertCheck() }
        }
        PrivacyLog.proactiveAlert(.resumed)
    }

    // MARK: - Alert Checking

    private func scheduleAlertCheck() {
        guard !checkInFlight else { return }
        checkInFlight = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.checkForAlerts()
            self.checkInFlight = false
        }
    }

    func checkForAlerts() async {
        guard isRunning else { return }

        onCheck?(Date())

        // Presence throttle (Plan W): calendar alerts are time-sensitive, so they floor at `.present`
        // — never slower than 2× base and never paused merely because the user is idle (the existing
        // background path still pauses them when truly away). This trims redundant calendar queries
        // while you're engaged-but-idle without risking a missed "starting now" alert.
        if let presence,
           !throttle.shouldRun(now: Date(), base: checkInterval, decision: presence.decision(minMode: .present)) {
            return
        }

        let now = Date()
        for reminder in bookingReminders?(now) ?? [] where !alertedEventIds.contains(reminder.identifier) {
            alertedEventIds.insert(reminder.identifier)
            onBookingReminder?(reminder)
        }

        let travelEnd = Calendar.current.date(byAdding: .hour, value: 6, to: now) ?? now
        let trips = Config.myDayEnabled ? tripTravel?(now, travelEnd) ?? TripTravel() : TripTravel()

        // Check calendar access. A flight on a tour needs none.
        let readsCalendar = eventStore.hasCalendarReadAccess
        guard readsCalendar || !trips.events.isEmpty else { return }

        let lookAhead = Calendar.current.date(byAdding: .minute, value: earlyAlertMinutes + 1, to: now)!

        let events = (readsCalendar ? eventStore.calendarEvents(from: now, to: lookAhead) : [])
            .filter { !$0.isAllDay }
            .sorted { $0.startDate < $1.startDate }

        var travelEstimate: MyDayTravelEstimate?
        var leaveByAlert: MyDayLeaveByAlert?
        if Config.myDayEnabled, let travelSource {
            let calendarEvents = (readsCalendar ? eventStore.calendarEvents(from: now, to: travelEnd) : []).map {
                MyDayCalendarEvent(
                    id: $0.id,
                    title: $0.title,
                    startDate: $0.startDate,
                    endDate: $0.endDate,
                    isAllDay: $0.isAllDay,
                    location: $0.location
                )
            }
            let load = await travelSource.loadTravel(for: trips.candidates(with: calendarEvents), now: now)
            guard isRunning else { return }
            travelEstimate = load.value
            if let estimate = load.value {
                leaveByAlert = MyDayLeaveByAlertPolicy.alert(for: estimate, now: now)
            }
        }

        var imminentEventIDs = Set<String>()

        for event in events {
            let minutesUntil = Int(event.startDate.timeIntervalSince(now) / 60)
            let occurrence = Int(event.startDate.timeIntervalSince1970)
            let eventKey = "calendar:\(event.id):\(occurrence)"

            // Imminent alert (0-1 minutes)
            let imminentKey = "\(eventKey)-imminent"
            if minutesUntil <= imminentAlertMinutes && minutesUntil >= 0 && !alertedEventIds.contains(imminentKey) {
                alertedEventIds.insert(imminentKey)
                imminentEventIDs.insert(event.id)
                let title = event.title
                deliverAlert(
                    Self.startingLine(title: title, minutes: nil, location: event.location),
                    urgency: .high,
                    stableID: imminentKey,
                    eventDate: event.startDate
                )

                if let offer = MeetingAgenda.offer(
                    title: title,
                    notes: event.notes,
                    endsAt: event.endDate,
                    enabled: Config.meetingAgendaOffersEnabled
                ) {
                    onMeetingAgenda?(offer)
                    PrivacyLog.proactiveAlert(.agendaOffered, count: offer.items.count)
                }
            }
            // Early alert (around 10 minutes)
            else {
                let earlyKey = "\(eventKey)-early"
                let hasLeaveBy = travelEstimate?.eventID == event.id
                if !hasLeaveBy,
                   minutesUntil <= earlyAlertMinutes,
                   minutesUntil > imminentAlertMinutes,
                   !alertedEventIds.contains(earlyKey) {
                    alertedEventIds.insert(earlyKey)
                    let title = event.title
                    deliverAlert(
                        Self.startingLine(title: title, minutes: minutesUntil, location: event.location),
                        urgency: .medium,
                        stableID: earlyKey,
                        eventDate: event.startDate
                    )
                }
            }
        }

        if let leaveByAlert,
           !imminentEventIDs.contains(leaveByAlert.eventID),
           Config.myDayLastDeliveredLeaveByID != leaveByAlert.id,
           !alertedEventIds.contains(leaveByAlert.id) {
            alertedEventIds.insert(leaveByAlert.id)
            Config.myDayLastDeliveredLeaveByID = leaveByAlert.id
            deliverAlert(
                leaveByAlert.message,
                urgency: .high,
                stableID: leaveByAlert.id,
                eventDate: leaveByAlert.eventStart
            )
        }

        // Clean up old event IDs (keep last 100 max)
        if alertedEventIds.count > 100 {
            alertedEventIds = Set(Array(alertedEventIds).suffix(50))
        }
    }

    /// The alert for an event about to start: now when `minutes` is nil. Whole sentences, because
    /// a language may put the place or the time elsewhere.
    static func startingLine(title: String, minutes: Int?, location: String?) -> String {
        let place = location.flatMap { $0.isEmpty ? nil : $0 }
        guard let minutes else {
            guard let place else {
                return String(localized: "\(title) is starting now.", comment: "Spoken and as a notification. The value is a calendar event.")
            }
            return String(localized: "\(title) is starting now at \(place).", comment: "Spoken and as a notification. A calendar event, then where it is.")
        }
        guard let place else {
            return minutes == 1
                ? String(localized: "Heads up: \(title) starts in 1 minute.", comment: "Spoken and as a notification. The value is a calendar event.")
                : String(localized: "Heads up: \(title) starts in \(minutes) minutes.", comment: "Spoken and as a notification. A calendar event, then a number.")
        }
        return minutes == 1
            ? String(localized: "Heads up: \(title) starts in 1 minute at \(place).", comment: "Spoken and as a notification. A calendar event, then where it is.")
            : String(localized: "Heads up: \(title) starts in \(minutes) minutes at \(place).", comment: "Spoken and as a notification. A calendar event, a number, then where it is.")
    }

    private func deliverAlert(
        _ message: String,
        urgency: TextToSpeechService.SpeechUrgency = .medium,
        stableID: String,
        eventDate: Date?
    ) {
        lastAlert = message
        PrivacyLog.proactiveAlert(.delivered, characters: message.count)

        // Speak through TTS if callback is set
        onAlert?(message, urgency)
        onDigestItem?(stableID, message, eventDate, urgency)

        // Also send a local notification in case the app is backgrounded
        let content = UNMutableNotificationContent()
        content.title = "Avenkin"
        content.body = message
        content.sound = .default
        content.interruptionLevel = .timeSensitive

        let request = UNNotificationRequest(
            identifier: Self.notificationPrefix + stableID,
            content: content,
            trigger: nil // Deliver immediately
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Cleanup

    deinit {
        checkTimer?.invalidate()
    }
}
