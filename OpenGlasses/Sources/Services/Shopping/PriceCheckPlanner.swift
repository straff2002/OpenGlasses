import Foundation

/// The two times a day the watches are checked.
enum PriceCheckSlot: Int, CaseIterable, Sendable {
    case morning, evening

    /// The local hour the slot opens. It stays open until the next one does, so a phone first
    /// opened at two in the afternoon still makes the morning's check.
    var startHour: Int {
        switch self {
        case .morning: return 7
        case .evening: return 17
        }
    }
}

/// What has been spent today (Plan IZ P2). Plain values, so the service keeps it without a file.
struct PriceCheckLedger: Equatable, Sendable {
    /// The local day the counts are for: "2026-12-25". Empty before the first check.
    var day: String
    /// Searches made for watches that day.
    var searches: Int
    var slotsRun: Set<PriceCheckSlot>

    static let empty = PriceCheckLedger(day: "", searches: 0, slotsRun: [])
}

/// Decides whether the watches are checked now, and which (Plan IZ P2). Pure.
///
/// A check is one web search per watch, made without the wearer asking. So it is rationed: two
/// slots a day, a daily budget of searches, and nothing at all while the phone is saving power,
/// offline or in Local Only.
enum PriceCheckPlanner {

    /// Searches a day, across both slots.
    static let dailyBudget = 10
    /// A watch checked this recently is left for the next slot. A watch is checked when it is set,
    /// so one set at five to five is not searched for again at five.
    static let minimumGap: TimeInterval = 4 * 60 * 60

    struct Conditions: Equatable, Sendable {
        /// The wearer's switch for checks.
        var enabled = true
        var localOnly = false
        var online = true
        var reservePower = false
    }

    enum Hold: String, Equatable, Sendable {
        case off, localOnly, nothingToCheck, notDue, offline, reservePower, budgetSpent
    }

    enum Plan: Equatable, Sendable {
        case hold(Hold)
        /// Check these now. `ledger` is today's, before this run is recorded in it.
        case run(slot: PriceCheckSlot, watches: [PriceWatch], ledger: PriceCheckLedger)
    }

    static func plan(now: Date, calendar: Calendar, ledger: PriceCheckLedger, watches: [PriceWatch],
                     conditions: Conditions, budget: Int = dailyBudget) -> Plan {
        guard conditions.enabled else { return .hold(.off) }
        guard !conditions.localOnly else { return .hold(.localOnly) }

        let rested = PriceWatchBook.active(watches).filter { watch in
            guard let last = watch.lastChecked else { return true }
            return now.timeIntervalSince(last) >= minimumGap
        }
        guard !rested.isEmpty else { return .hold(.nothingToCheck) }

        let today = rolled(ledger, now: now, calendar: calendar)
        let hour = calendar.component(.hour, from: now)
        guard let slot = PriceCheckSlot.allCases.last(where: { $0.startHour <= hour }),
              !today.slotsRun.contains(slot) else { return .hold(.notDue) }

        // The slot stays due through these two: the check is made when the phone is back.
        guard conditions.online else { return .hold(.offline) }
        guard !conditions.reservePower else { return .hold(.reservePower) }

        let remaining = budget - today.searches
        guard remaining > 0 else { return .hold(.budgetSpent) }
        // Half the day's budget to each slot, so the evening is never left with nothing. A morning cut
        // short and taken up again has the rest of its half, not another one.
        let half = max(1, (budget + 1) / PriceCheckSlot.allCases.count)
        let allowance = min(remaining, slot == .morning ? half - today.searches : half)
        guard allowance > 0 else { return .hold(.budgetSpent) }
        let due = rested.sorted { a, b in
            switch (a.lastChecked, b.lastChecked) {
            case (nil, nil): return a.createdAt < b.createdAt
            case (nil, _): return true
            case (_, nil): return false
            case (let x?, let y?): return x < y
            }
        }
        return .run(slot: slot, watches: Array(due.prefix(allowance)), ledger: today)
    }

    /// When there is next something to do: a check, or a watch whose thirty days are up. `now` when it
    /// is due already, nil when it never is (switched off, Local Only, no watch running). Being offline
    /// or saving power passes, so neither is counted here; the check itself waits for them.
    static func nextDue(now: Date, calendar: Calendar, ledger: PriceCheckLedger, watches: [PriceWatch],
                        conditions: Conditions, budget: Int = dailyBudget) -> Date? {
        guard conditions.enabled, !conditions.localOnly else { return nil }
        let running = PriceWatchBook.active(watches)
        guard let ending = running.map(\.expiresAt).min() else { return nil }
        guard ending > now else { return now }

        var moments = [now] + running.compactMap { $0.lastChecked?.addingTimeInterval(minimumGap) }
        for days in 0...2 {
            guard let day = calendar.date(byAdding: .day, value: days, to: now) else { continue }
            moments += PriceCheckSlot.allCases.compactMap {
                calendar.date(bySettingHour: $0.startHour, minute: 0, second: 0, of: day)
            }
        }
        let check = moments.filter { $0 >= now }.sorted().first { moment in
            if case .run = plan(now: moment, calendar: calendar, ledger: ledger, watches: watches,
                                conditions: Conditions(), budget: budget) { return true }
            return false
        }
        return min(check ?? ending, ending)
    }

    /// The ledger part way through a run. The slot stays open: a run that ends early is finished later.
    static func recording(searches: Int, in ledger: PriceCheckLedger) -> PriceCheckLedger {
        var updated = ledger
        updated.searches += searches
        return updated
    }

    /// The ledger after a run: the slot and every earlier one are done, and the searches counted.
    static func recording(slot: PriceCheckSlot, searches: Int, in ledger: PriceCheckLedger) -> PriceCheckLedger {
        var updated = ledger
        updated.searches += searches
        updated.slotsRun.formUnion(PriceCheckSlot.allCases.filter { $0.rawValue <= slot.rawValue })
        return updated
    }

    /// Yesterday's ledger is today's empty one.
    static func rolled(_ ledger: PriceCheckLedger, now: Date, calendar: Calendar) -> PriceCheckLedger {
        let today = day(now, calendar: calendar)
        return ledger.day == today ? ledger : PriceCheckLedger(day: today, searches: 0, slotsRun: [])
    }

    static func day(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
