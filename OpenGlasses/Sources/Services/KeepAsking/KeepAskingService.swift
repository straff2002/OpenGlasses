import Combine
import Foundation
import UIKit
import UserNotifications

/// Keeps asking (Plan LG): holds the window of notifications the planner wants, says an ask aloud
/// when the app is running and the wearer can hear, and takes the wearer's answer.
///
/// It needs only the store and the notification centre, so a Done pressed on the lock screen works
/// when that press is what started the app. `AppState` adds the speaking (`start(canSay:say:)`).
@MainActor
final class KeepAskingService {

    static let shared = KeepAskingService(store: .shared, center: SystemKeepAskingCenter())

    /// The participant id in the shared background wake. A literal: it is logged.
    static let backgroundID = "keep-asking"
    static let backgroundInterval: TimeInterval = 12 * 60 * 60
    /// An ask found later than this is left to its notification.
    static let sayWithin: TimeInterval = 15

    let store: KeepAskingStore
    var now: @MainActor () -> Date = Date.init
    var calendar: @MainActor () -> Calendar = { .autoupdatingCurrent }
    /// Whether a missing permission may be asked for now: the app is in front.
    var mayAskPermission: @MainActor () -> Bool = { UIApplication.shared.applicationState == .active }

    private let center: any KeepAskingNotificationCentering
    /// Whether an ask may be said now. Nil until `AppState` is there: then every ask is a notification.
    private var canSay: (@MainActor () -> Bool)?
    /// Say the line, or post the request when it can't be heard.
    private var say: (@MainActor (_ line: String, _ otherwise: UNNotificationRequest) async -> Void)?
    /// Asks said aloud since launch, whose notifications must not come back.
    private(set) var said: Set<String> = []
    private(set) var lastReconciledAt: Date?
    private var timer: Task<Void, Never>?
    private var refreshing: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []

    init(store: KeepAskingStore, center: any KeepAskingNotificationCentering) {
        self.store = store
        self.center = center
        // Any change to the list, whoever makes it, refills the window: a reminder deleted by the
        // privacy screen must not go on asking.
        store.$reminders.dropFirst()
            .sink { [weak self] _ in Task { @MainActor in self?.refresh() } }
            .store(in: &subscriptions)
    }

    // MARK: Launch

    /// Take the Done and Stop for today buttons. Called before launch finishes.
    func registerActions(on hub: NotificationActionHub) {
        hub.register(categoryID: NotificationActionCatalog.askUntilDone.id) { [weak self] press in self?.handle(press) }
    }

    /// The app is up: refill the window now and on every foreground, and say the asks that can be said.
    func start(canSay: @escaping @MainActor () -> Bool,
               say: @escaping @MainActor (_ line: String, _ otherwise: UNNotificationRequest) async -> Void) {
        let first = self.canSay == nil
        self.canSay = canSay
        self.say = say
        if first {
            // The second also comes at midnight and when the time zone changes.
            for name in [UIApplication.willEnterForegroundNotification, UIApplication.significantTimeChangeNotification] {
                NotificationCenter.default.publisher(for: name)
                    .sink { [weak self] _ in Task { @MainActor in self?.refresh() } }
                    .store(in: &subscriptions)
            }
        }
        refresh()
    }

    // MARK: The wearer's answer

    /// A press on a notification's button. All that matters is done before this returns.
    func handle(_ press: NotificationActionPress) {
        guard let target = KeepAskingIdentity.parse(subject: press.subject),
              let kind = Self.outcome(forAction: press.actionID) else { return }
        settle(target.id, day: target.day, as: kind)
    }

    static func outcome(forAction id: String) -> KeepAskingOutcome.Kind? {
        switch id {
        case NotificationActionCatalog.askUntilDone.actions[0].id: return .done
        case NotificationActionCatalog.askUntilDone.actions[1].id: return .stopped
        default: return nil
        }
    }

    /// End one day's asking. Its notifications go even when the change cannot be written. False when
    /// it could not be.
    @discardableResult
    func settle(_ id: UUID, day: String, as kind: KeepAskingOutcome.Kind) -> Bool {
        if store.isUnreadable { store.reload() }
        let identifiers = KeepAskingIdentity.identifiers(id, day: day)
        center.remove(pending: identifiers, delivered: identifiers)
        let kept = store.replace(with: KeepAskingBook.settling(id, day: day, as: kind, at: now(), in: store.reminders))
        refreshWhileAwake()
        return kept
    }

    // MARK: Changing the list

    enum AddResult: Equatable {
        /// `mayNotify` is false when the phone will not show the app's notifications.
        case added(KeepAskingReminder, replaced: Bool, mayNotify: Bool)
        case full
        case noRoom
        case notSaved
    }

    /// Keep asking about `new`. One with the same words and times already there takes its days
    /// instead of being asked twice.
    func add(_ new: KeepAskingReminder) async -> AddResult {
        if store.isUnreadable { store.reload() }
        guard !store.isUnreadable else { return .notSaved }
        closeMissed()
        let clock = now(), days = calendar()
        var reminder = new
        var others = store.reminders
        let existing = others.firstIndex { $0.hasSameSchedule(as: new) }
        if let existing {
            let was = others.remove(at: existing)
            if case .weekly = new.days {
                reminder = KeepAskingReminder(id: was.id, title: new.title, firstAsk: new.firstAsk, interval: new.interval,
                                              deadline: new.deadline, days: new.days, createdAt: new.createdAt,
                                              outcomes: was.outcomes)
            }
        }
        guard others.count < KeepAskingPlanner.mostReminders else { return .full }
        // Judged as if nothing were settled yet, so that adding it again on a finished day still fits.
        guard KeepAskingPlanner.fits(new, beside: others, now: clock, calendar: days) else { return .noRoom }
        guard store.replace(with: others + [reminder]) else { return .notSaved }
        let mayNotify = await center.mayNotify(askIfNeeded: mayAskPermission())
        await reconcile()
        return .added(reminder, replaced: existing != nil, mayNotify: mayNotify)
    }

    /// Stop asking about these for good.
    @discardableResult
    func remove(_ ids: Set<UUID>) async -> Bool {
        if store.isUnreadable { store.reload() }
        guard store.replace(with: store.reminders.filter { !ids.contains($0.id) }) else { return false }
        await reconcile()
        return true
    }

    /// Record the days that ended with no answer. Each is recorded once, however late it is noticed.
    func closeMissed() {
        guard !store.isUnreadable else { return }
        store.replace(with: KeepAskingBook.closing(store.reminders, now: now(), calendar: calendar()))
    }

    // MARK: The window of notifications

    /// Make the pending notifications exactly what the planner wants. True when anything changed.
    @discardableResult
    func reconcile() async -> Bool {
        if store.isUnreadable { store.reload() }
        // A file that cannot be read says nothing about what is wanted: leave what is pending.
        guard !store.isUnreadable else { return false }
        let pending = Set(await center.pendingIdentifiers().filter(KeepAskingNotification.isKeepAsking(identifier:)))
        let delivered = await center.deliveredIdentifiers().filter(KeepAskingNotification.isKeepAsking(identifier:))
        let mayNotify = await center.mayNotify(askIfNeeded: false)
        // Everything from here is decided on the list as it is now: the wearer may have answered
        // while the notification centre was being asked.
        guard !store.isUnreadable else { return false }
        closeMissed()
        let clock = now(), days = calendar()
        lastReconciledAt = clock
        let reminders = Dictionary(store.reminders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let wanted = KeepAskingPlanner.plan(store.reminders, now: clock, calendar: days)
            .filter { !said.contains($0.identifier) }
        let stale = pending.subtracting(wanted.map(\.identifier))
        let today = KeepAskingDay.key(for: clock, calendar: days)
        let over = delivered.filter { identifier in
            guard let target = KeepAskingIdentity.parse(identifier: identifier),
                  let reminder = reminders[target.id] else { return true }
            return target.day < today || reminder.isSettled(on: target.day)
        }
        center.remove(pending: stale.sorted(), delivered: over)
        let words = KeepAskingWords(now: clock, calendar: days)
        let missing = mayNotify ? wanted.filter { !pending.contains($0.identifier) } : []
        for ask in missing {
            guard let reminder = reminders[ask.reminderID] else { continue }
            center.add(KeepAskingNotification.request(for: ask, of: reminder, words: words))
        }
        arm()
        return !missing.isEmpty || !stale.isEmpty || !over.isEmpty
    }

    private func refresh() {
        refreshing?.cancel()
        refreshing = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            await self?.reconcile()
        }
    }

    /// The same, holding the app awake for it: a press may have started the app with only a moment
    /// to run, and the refill is what schedules the days to come.
    private func refreshWhileAwake() {
        let task = UIApplication.shared.beginBackgroundTask(withName: "KeepAsking")
        Task { @MainActor [weak self] in
            await self?.reconcile()
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }

    // MARK: Saying it

    /// Wake for the next ask, while there is someone to say it to.
    private func arm() {
        timer?.cancel()
        timer = nil
        guard canSay != nil else { return }
        let clock = now()
        guard let next = nextAsk(now: clock)?.ask.at else { return }
        let wait = max(0.5, next.timeIntervalSince(clock) + 0.2)
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(min(wait, 24 * 60 * 60) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            // On its own: arming again must not cut off what is being said.
            Task { @MainActor in await self.askAloud() }
            self.arm()
        }
    }

    /// Say what is due now, if it can be said. What cannot is left to its notification, which comes
    /// a few seconds later; what is said has its notification taken away first.
    func askAloud() async {
        guard !store.isUnreadable else { return }
        for reminder in store.reminders {
            let clock = now(), days = calendar()
            guard let ask = KeepAskingPlanner.asks(reminder, on: clock, calendar: days)
                    .last(where: { $0.at <= clock && clock.timeIntervalSince($0.at) < Self.sayWithin }),
                  !said.contains(ask.identifier),
                  store.reminders.first(where: { $0.id == reminder.id })?.isSettled(on: ask.day) == false,
                  let say, canSay?() == true else { continue }
            said.insert(ask.identifier)
            center.remove(pending: [ask.identifier], delivered: [])
            await say(KeepAskingNotification.spoken(reminder),
                      KeepAskingNotification.request(for: ask, of: reminder, atOnce: true,
                                                     words: KeepAskingWords(now: clock, calendar: days)))
        }
    }

    // MARK: Reading

    /// Whether the phone will show an ask. Never asks the wearer.
    func mayNotify() async -> Bool { await center.mayNotify(askIfNeeded: false) }

    /// The next ask of any reminder.
    func nextAsk(now: Date) -> (reminder: KeepAskingReminder, ask: KeepAskingAsk)? {
        let days = calendar()
        return store.reminders
            .compactMap { reminder in
                KeepAskingPlanner.nextAsk(reminder, now: now, calendar: days).map { (reminder: reminder, ask: $0) }
            }
            .min { $0.ask.at < $1.ask.at }
    }

    /// The shared background wake's participant: refills the window, so a week without opening the
    /// app still asks every day. Nothing is said in it.
    func backgroundParticipant() -> BackgroundWorkParticipant {
        BackgroundWorkParticipant(
            id: Self.backgroundID,
            minimumSeconds: 2,
            nextWake: { [weak self] now in self?.nextBackgroundWake(now: now) },
            run: { [weak self] _ in
                guard let self else { return .nothingToDo }
                return await self.reconcile() ? .didWork : .nothingToDo
            })
    }

    func nextBackgroundWake(now: Date) -> Date? {
        guard nextAsk(now: now) != nil else { return nil }
        return lastReconciledAt?.addingTimeInterval(Self.backgroundInterval) ?? now
    }
}
