import Foundation

/// Checks the price watches twice a day (Plan IZ P2).
///
/// It is a timer, not an agent: no model turn is made. Each pass asks `PriceCheckPlanner` whether
/// anything is due, makes one web search per due watch over `web_search`'s own route, lets
/// `PriceWatchChecker` decide what each search shows, and hands the wearer a notice when a price
/// has dropped. It runs only while the app is running, so a phone left locked all day makes its
/// morning check when it is next opened.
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
    }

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

    @discardableResult
    func tick() async -> Pass {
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
            let observations: [PriceObservation]
            switch await seams.search(phrase) {
            case .refused:
                seams.saveLedger(PriceCheckPlanner.recording(slot: slot, searches: searches, in: ledger))
                return .refused(searches: searches)
            case .nothing:
                observations = []
            case .results(let results):
                observations = PriceExtractor.observations(in: results, homeCurrency: home, now: now)
            }
            searches += 1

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
}
