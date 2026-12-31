import Combine
import Foundation
import UserNotifications

/// Checks what the wearer asked to be told about, and tells them (Plan JO).
///
/// It has its own timer, runs what is due on coming to the front, and joins the shared background
/// wake (Plan LM), so nothing here needs Agent Mode. No model is asked anything: the matcher decides
/// and fixed sentences say it.
///
/// It needs only the store, the news feed, the calendar and the notification centre, so a wake with
/// no `AppState` finds things and sends notifications. `AppState` adds the speaking and the digest
/// (`start(host:)`).
@MainActor
final class WatchRunner {

    struct Seams {
        var conditions: @MainActor () -> WatchPlanner.Conditions
        /// Search the news. Throws when it can't be reached.
        var news: (String) async throws -> [WatchHeadline]
        /// The calendar and Reminders, each left out when it can't be read.
        var entries: @MainActor () async -> [WatchSource: [WatchEntry]]
        /// Ask for the calendar and Reminders if the wearer was never asked. What can be read after.
        var askAccess: @MainActor () async -> Set<WatchSource>
        /// Whether the phone lets the app notify, asking the wearer if they were never asked.
        var mayNotify: @MainActor () async -> Bool
        var post: @MainActor (UNNotificationRequest) -> Void
        var isQuiet: @MainActor () -> Bool
        /// Put a finding on the activity trail.
        var record: @MainActor (_ said: Bool, _ at: Date) -> Void = { _, _ in }
        var now: @MainActor () -> Date = Date.init
        var calendar: @MainActor () -> Calendar = { .autoupdatingCurrent }
    }

    /// What the running app adds.
    struct Host {
        var canBeHeard: @MainActor () -> Bool
        /// In a meeting or a live session.
        var isEngaged: @MainActor () -> Bool
        /// Say the line, or post the request when it wasn't heard. True when it was heard.
        var say: @MainActor (_ line: String, _ otherwise: UNNotificationRequest) async -> Bool
        /// Put the finding in the digest.
        var file: @MainActor (_ finding: WatchFinding, _ line: String, _ watcher: Watcher) -> Void
    }

    enum Pass: Equatable {
        /// A pass was already in flight.
        case busy
        /// The list can't be read or written on this phone right now.
        case unreadable
        case nothingDue
        /// `unreachable` counts the checks that could not be made and will be tried again.
        case checked(watchers: Int, found: Int, unreachable: Int)
        /// The time ran out with watchers still to check. They stay due.
        case cutShort(watchers: Int, found: Int)
    }

    /// The participant id in the shared background wake. A literal: it is logged.
    static let backgroundID = "watching"
    /// The time one check is given. With less than this left, it is not started.
    static let checkTime: TimeInterval = 5
    static let tickInterval: TimeInterval = 60

    let store: WatcherStore
    private let seams: Seams
    private var host: Host?
    var subscriptions: Set<AnyCancellable> = []
    private var timer: Timer?
    private var isRunning = false
    /// Nothing is checked before this: the list could not be written, so a finding would be told
    /// again every minute.
    private var heldUntil: Date?

    init(store: WatcherStore, seams: Seams) {
        self.store = store
        self.seams = seams
    }

    var conditions: WatchPlanner.Conditions { seams.conditions() }
    func now() -> Date { seams.now() }
    func calendar() -> Calendar { seams.calendar() }

    // MARK: - Running

    /// The app is up: check on a timer, and say what can be heard. What was found while it wasn't is
    /// put in the digest now.
    func start(host: Host) {
        self.host = host
        fileWaiting()
        checkSoon()
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.runDue() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func checkSoon() {
        Task { @MainActor [weak self] in await self?.runDue() }
    }

    /// Check whatever is due. `deadline` is when a background wake must be finished with; the app's
    /// own timer has none.
    @discardableResult
    func runDue(deadline: Date? = nil) async -> Pass {
        guard !isRunning else { return .busy }
        isRunning = true
        defer { isRunning = false }
        if store.isUnreadable { store.reload() }
        guard !store.isUnreadable else { return .unreadable }
        if let heldUntil {
            guard seams.now() >= heldUntil else { return .unreadable }
            self.heldUntil = nil
        }

        let due = WatchPlanner.due(store.watchers, now: seams.now(), conditions: seams.conditions())
        guard !due.isEmpty else { return .nothingDue }
        var checked = 0, found = 0, unreachable = 0
        var entries: [WatchSource: [WatchEntry]]?
        for watcher in due {
            guard hasTime(before: deadline) else { return .cutShort(watchers: checked, found: found) }
            var headlines: [WatchHeadline]?
            switch watcher.kind {
            case .topic: headlines = try? await seams.news(watcher.words)
            case .expectation where entries == nil: entries = await seams.entries()
            case .expectation: break
            }
            let isReached = watcher.kind == .topic ? headlines != nil : entries?.isEmpty == false
            // A check the wake ended says nothing about the news: it is still due.
            if !isReached, Task.isCancelled { return .cutShort(watchers: checked, found: found) }

            // Read again: the wearer may have stopped this one while it was being checked.
            guard let current = store.watchers.first(where: { $0.id == watcher.id }), !current.isPaused else { continue }
            let now = seams.now(), calendar = seams.calendar()
            var result: (watcher: Watcher, finding: WatchFinding?) = (current, nil)
            if let headlines {
                result = WatchMatcher.check(current, headlines: headlines, now: now, calendar: calendar)
            } else if watcher.kind == .expectation {
                result = WatchMatcher.check(current, entries: entries ?? [:], now: now)
                if result.finding == nil, let asked = WatchMatcher.stillWaiting(result.watcher, now: now) {
                    result = (asked.watcher, asked.finding)
                }
            }
            if isReached {
                checked += 1
                result.watcher.lastChecked = now
                result.watcher.nextCheck = WatchPlanner.nextCheck(after: result.watcher, now: now, calendar: calendar,
                                                                  conditions: seams.conditions())
            } else {
                unreachable += 1
                result.watcher.nextCheck = now.addingTimeInterval(WatchPlanner.retryInterval)
            }
            // Kept before it is told: a finding that can't be written down would be told again.
            guard store.update(watcher.id, { $0 = result.watcher }) else {
                heldUntil = now.addingTimeInterval(WatchPlanner.retryInterval)
                return .unreadable
            }
            if let finding = result.finding {
                found += 1
                await tell(finding, of: result.watcher)
            }
        }
        return .checked(watchers: checked, found: found, unreachable: unreachable)
    }

    private func hasTime(before deadline: Date?) -> Bool {
        guard !Task.isCancelled else { return false }
        guard let deadline else { return true }
        return deadline.timeIntervalSince(seams.now()) >= Self.checkTime
    }

    // MARK: - What a Shortcut hands over

    /// Look for what is awaited in emails or a notification, on the phone. What is found is one
    /// notification, which is the only place its words go, and a line without them in the digest.
    /// Never said: another app's words don't go to a voice service, and a notification may be being
    /// read out right now.
    func look(in messages: [WatchMessage], from source: WatchSource) {
        guard !messages.isEmpty, seams.conditions().enabled else { return }
        if store.isUnreadable { store.reload() }
        let now = seams.now(), calendar = seams.calendar()
        for watcher in store.watchers {
            guard let found = WatchMatcher.look(for: watcher, in: messages, from: source, now: now, calendar: calendar) else { continue }
            guard store.update(watcher.id, { $0 = found.watcher }) else { return }
            seams.post(AgentMessageNotification.request(
                id: Self.identifier(found.finding), from: WatchPhraser.heading(watcher),
                message: WatchPhraser.message(found.finding, shown: found.shown), sound: !seams.isQuiet()))
            file(found.finding, of: found.watcher)
            seams.record(false, now)
        }
    }

    /// The email the daily check hands over.
    func look(inEmails text: String) {
        look(in: WatchMessage.emails(in: text, now: seams.now(), timeZone: seams.calendar().timeZone), from: .email)
    }

    // MARK: - Telling

    private func tell(_ finding: WatchFinding, of watcher: Watcher) async {
        let now = seams.now(), calendar = seams.calendar()
        let line = WatchPhraser.line(finding, of: watcher, now: now, calendar: calendar)
        func request(sound: Bool) -> UNNotificationRequest {
            AgentMessageNotification.request(id: Self.identifier(finding), from: WatchPhraser.heading(watcher),
                                             message: WatchPhraser.body(finding, now: now, calendar: calendar), sound: sound)
        }
        var wasHeard = false
        switch WatchPlanner.delivery(canBeHeard: host?.canBeHeard() ?? false, quiet: seams.isQuiet(),
                                     engaged: host?.isEngaged() ?? false, watchers: store.watchers, now: now,
                                     calendar: calendar) {
        case .say:
            wasHeard = await host?.say(line, request(sound: true)) ?? false
        case .notify(let sound):
            seams.post(request(sound: sound))
        }
        if wasHeard {
            mark(finding, of: watcher.id) { $0.wasHeard = true }
        } else {
            file(finding, of: watcher)
        }
        seams.record(wasHeard, now)
    }

    /// The id a finding goes by in the notification centre and the digest.
    nonisolated static func identifier(_ finding: WatchFinding) -> String { "watch-\(finding.id.uuidString.lowercased())" }

    private func mark(_ finding: WatchFinding, of id: UUID, _ change: (inout WatchFinding) -> Void) {
        store.update(id) { watcher in
            guard let index = watcher.findings.firstIndex(where: { $0.id == finding.id }) else { return }
            change(&watcher.findings[index])
        }
    }

    /// The digest showed these, or the wearer cleared them. Ids that aren't a finding's are ignored.
    func markSeen(_ identifiers: Set<String>) {
        store.replace(with: store.watchers.map { watcher in
            var watcher = watcher
            for index in watcher.findings.indices where identifiers.contains(Self.identifier(watcher.findings[index])) {
                watcher.findings[index].wasSeen = true
            }
            return watcher
        })
    }

    private func file(_ finding: WatchFinding, of watcher: Watcher) {
        guard let host else { return }
        host.file(finding, WatchPhraser.line(finding, of: watcher, now: seams.now(), calendar: seams.calendar()), watcher)
        mark(finding, of: watcher.id) { $0.isFiled = true }
    }

    /// Findings from today that a wake made with no digest to put them in.
    private func fileWaiting() {
        for watcher in store.watchers {
            for finding in watcher.findings
            where !finding.wasHeard && !finding.isFiled && seams.now().timeIntervalSince(finding.at) < 24 * 60 * 60 {
                file(finding, of: watcher)
            }
        }
    }

    // MARK: - Changing the list

    enum AddResult: Equatable {
        /// `readable` is what an expectation can look in. `mayNotify` is false when the phone will
        /// not show the app's notifications.
        case added(Watcher, readable: Set<WatchSource>, mayNotify: Bool)
        case alreadyThere(Watcher)
        case full
        /// An expectation, and neither the calendar nor Reminders may be read.
        case noAccess
        case notSaved
    }

    /// Start watching. An expectation is checked before this returns, so that what is already in the
    /// calendar is known not to be it; a topic is checked right after.
    func add(_ kind: Watcher.Kind, _ words: String) async -> AddResult {
        if store.isUnreadable { store.reload() }
        guard !store.isUnreadable else { return .notSaved }
        var watcher = Watcher(kind: kind, words: words, createdAt: seams.now())
        if let same = store.watchers.first(where: { $0.isSame(as: watcher) }) {
            guard same.isPaused else { return .alreadyThere(same) }
            return setPaused(false, same.id) ? .alreadyThere(same) : .notSaved
        }
        guard store.watchers.count < Watcher.limit else { return .full }
        var readable: Set<WatchSource> = []
        if kind == .expectation {
            readable = await seams.askAccess()
            guard !readable.isEmpty else { return .noAccess }
            watcher = WatchMatcher.check(watcher, entries: await seams.entries(), now: seams.now()).watcher
            guard store.watchers.count < Watcher.limit else { return .full }
        }
        guard store.replace(with: store.watchers + [watcher]) else { return .notSaved }
        if kind == .topic { checkSoon() }
        return .added(watcher, readable: readable, mayNotify: await seams.mayNotify())
    }

    /// A topic picked up again starts from now: what came out while it was paused is not news.
    @discardableResult
    func setPaused(_ paused: Bool, _ id: UUID) -> Bool {
        let now = seams.now()
        return store.update(id) { watcher in
            guard watcher.isPaused != paused else { return }
            watcher.isPaused = paused
            watcher.nextCheck = nil
            if !paused { watcher.toldThrough = max(watcher.toldThrough, now) }
        }
    }

    @discardableResult
    func remove(_ id: UUID) -> Bool { store.replace(with: store.watchers.filter { $0.id != id }) }

    // MARK: - The shared background wake

    func nextBackgroundWake(now: Date) -> Date? {
        // Before the phone's first unlock the list can't be read. The wake is where that is found out.
        if store.isUnreadable { store.reload() }
        return WatchPlanner.nextDue(store.watchers, now: now, conditions: seams.conditions())
    }

    func backgroundParticipant() -> BackgroundWorkParticipant {
        BackgroundWorkParticipant(
            id: Self.backgroundID,
            minimumSeconds: Self.checkTime,
            nextWake: { [weak self] now in self?.nextBackgroundWake(now: now) },
            run: { [weak self] deadline in
                guard let self else { return .nothingToDo }
                let pass = await self.runDue(deadline: deadline)
                // The timer got there first. The wake is held for it, or the phone would sleep in the
                // middle of its search.
                if pass == .busy { await self.waitWhileRunning(until: deadline) }
                return Self.outcome(of: pass)
            })
    }

    private func waitWhileRunning(until deadline: Date) async {
        while isRunning, !Task.isCancelled, Date() < deadline {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    static func outcome(of pass: Pass) -> BackgroundWorkOutcome {
        switch pass {
        case .busy, .unreadable: return .deferred
        case .nothingDue: return .nothingToDo
        case .checked(let checked, _, _): return checked > 0 ? .didWork : .deferred
        case .cutShort(let checked, _): return checked > 0 ? .didWork : .deferred
        }
    }
}
