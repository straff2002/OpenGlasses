import Foundation

/// Checks the price watches twice a day (Plan IZ P2).
///
/// It is a timer, not an agent: no model turn is made. Each pass asks `PriceCheckPlanner` whether
/// anything is due, makes one web search per due watch over `web_search`'s own route, lets
/// `PriceWatchChecker` decide what each search shows, and hands the wearer a notice when a price
/// has dropped. Between the app's own times it joins the shared background wake (Plan LM P5), which
/// has seconds to give: a pass stops before a search it has no time for, and the slot stays open, so
/// the watches it didn't reach are checked next time and the ones it did are not.
///
/// Everything it reaches is a seam, so a test drives a whole day with a fake clock and no network.
@MainActor
final class PriceCheckService {

    struct Seams {
        var watches: @MainActor () -> [PriceWatch]
        var saveWatches: @MainActor ([PriceWatch]) -> Void
        var ledger: @MainActor () -> PriceCheckLedger
        var saveLedger: @MainActor (PriceCheckLedger) -> Void
        /// The wearer's switch, Local Only, the network and the power posture, read on every pass.
        var conditions: @MainActor () -> PriceCheckPlanner.Conditions
        /// One web search. Handed in from where a search tool may be made.
        var search: @MainActor (String) async -> WebSearchTool.StructuredOutcome
        /// Tell the wearer. Called once per notice.
        var deliver: @MainActor (PriceWatchPhraser.Notice, PriceWatch) -> Void
        var homeCurrency: () -> String = { Locale.current.currency?.identifier ?? "USD" }
        var now: () -> Date = Date.init
        var calendar: () -> Calendar = { .current }
    }

    /// What one pass did.
    enum Pass: Equatable {
        case held(PriceCheckPlanner.Hold)
        /// A pass was already in flight.
        case busy
        /// The search was refused (cloud processing not allowed). The slot is spent, so the
        /// refusal is met once, not once a minute.
        case refused(searches: Int)
        case checked(slot: PriceCheckSlot, searches: Int, notices: Int)
        /// The time ran out with watches still to check. The slot stays open for them.
        case cutShort(slot: PriceCheckSlot, searches: Int, notices: Int)
    }

    /// The participant id in the shared background wake. A literal: it is logged.
    static let backgroundID = "price-checks"
    /// The time one search is given. With less than this left, it is not started.
    static let searchTime: TimeInterval = 6

    /// How often the planner is asked. It answers "not due" in microseconds; a minute keeps a
    /// slot that opens at five from waiting long.
    static let tickInterval: TimeInterval = 60

    private let seams: Seams
    private var timer: Timer?
    private var isChecking = false

    init(seams: Seams) {
        self.seams = seams
    }

    // MARK: - The timer

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - One pass

    /// `deadline` is when a background wake must be finished with. The app's own timer has none.
    @discardableResult
    func tick(deadline: Date? = nil) async -> Pass {
        guard !isChecking else { return .busy }
        isChecking = true
        defer { isChecking = false }

        let now = seams.now()
        let home = seams.homeCurrency()

        // Ending a watch needs no search, so it happens whatever the conditions.
        let ended = PriceWatchBook.expiring(seams.watches(), now: now)
        if !ended.expired.isEmpty {
            seams.saveWatches(ended.watches)
            for watch in ended.expired {
                if let notice = PriceWatchPhraser.notice(for: .init(watch: watch, outcome: .expired), homeCurrency: home) {
                    seams.deliver(notice, watch)
                }
            }
        }

        let plan = PriceCheckPlanner.plan(now: now, calendar: seams.calendar(), ledger: seams.ledger(),
                                          watches: ended.watches, conditions: seams.conditions())
        guard case .run(let slot, let due, let ledger) = plan else {
            if case .hold(let hold) = plan { return .held(hold) }
            return .held(.notDue)
        }

        var searches = 0
        var notices = 0
        for watch in due {
            guard let phrase = watch.query.priceSearchPhrase else { continue }
            guard hasTime(before: deadline) else { return .cutShort(slot: slot, searches: searches, notices: notices) }
            let observations: [PriceObservation]
            let outcome = await seams.search(phrase)
            // A search the wake ended comes back empty or refused, which says nothing about the price.
            if Task.isCancelled, !Self.found(outcome) {
                seams.saveLedger(PriceCheckPlanner.recording(searches: searches + 1, in: ledger))
                return .cutShort(slot: slot, searches: searches + 1, notices: notices)
            }
            switch outcome {
            case .refused:
                seams.saveLedger(PriceCheckPlanner.recording(slot: slot, searches: searches, in: ledger))
                return .refused(searches: searches)
            case .nothing:
                observations = []
            case .results(let results):
                observations = PriceExtractor.observations(in: results, homeCurrency: home, now: now)
            }
            searches += 1
            // Counted as it is made: the app may be ended before the pass is.
            seams.saveLedger(PriceCheckPlanner.recording(searches: searches, in: ledger))

            // The list is read again: the wearer may have stopped this watch while the search ran.
            let current = seams.watches()
            guard current.contains(where: { $0.id == watch.id && $0.state == .watching }) else { continue }
            let check = PriceWatchChecker.check(watch, observations: observations, now: now)
            seams.saveWatches(PriceWatchBook.replacing(check.watch, in: current))
            if let notice = PriceWatchPhraser.notice(for: check, homeCurrency: home) {
                seams.deliver(notice, check.watch)
                notices += 1
            }
        }
        seams.saveLedger(PriceCheckPlanner.recording(slot: slot, searches: searches, in: ledger))
        return .checked(slot: slot, searches: searches, notices: notices)
    }

    private static func found(_ outcome: WebSearchTool.StructuredOutcome) -> Bool {
        if case .results = outcome { return true }
        return false
    }

    private func hasTime(before deadline: Date?) -> Bool {
        guard !Task.isCancelled else { return false }
        guard let deadline else { return true }
        return deadline.timeIntervalSince(seams.now()) >= Self.searchTime
    }

    // MARK: - The shared background wake

    func nextBackgroundWake(now: Date) -> Date? {
        PriceCheckPlanner.nextDue(now: now, calendar: seams.calendar(), ledger: seams.ledger(),
                                  watches: seams.watches(), conditions: seams.conditions())
    }

    func backgroundParticipant() -> BackgroundWorkParticipant {
        BackgroundWorkParticipant(
            id: Self.backgroundID,
            minimumSeconds: Self.searchTime,
            nextWake: { [weak self] now in self?.nextBackgroundWake(now: now) },
            run: { [weak self] deadline in
                guard let self else { return .nothingToDo }
                let pass = await self.tick(deadline: deadline)
                // The timer got there first. The wake is held for it, or the phone would sleep in the
                // middle of its search.
                if pass == .busy { await self.waitWhileChecking(until: deadline) }
                return Self.outcome(of: pass)
            })
    }

    private func waitWhileChecking(until deadline: Date) async {
        while isChecking, !Task.isCancelled, Date() < deadline {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    static func outcome(of pass: Pass) -> BackgroundWorkOutcome {
        switch pass {
        case .held(.offline), .held(.reservePower), .busy: return .deferred
        case .held: return .nothingToDo
        case .refused: return .failed
        case .checked(_, let searches, _): return searches > 0 ? .didWork : .nothingToDo
        case .cutShort(_, let searches, _): return searches > 0 ? .didWork : .deferred
        }
    }
}
