import Foundation

/// The search families in order, worst first, as the cases are declared.
extension ManualSearchModel: Comparable {
    static func < (a: ManualSearchModel, b: ManualSearchModel) -> Bool { a.rank < b.rank }
    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    /// The family's name in a log line, a closed set.
    var logLabel: String {
        switch self {
        case .standard: return "standard"
        case .smarter: return "contextual"
        case .searchTrained: return "search_trained"
        }
    }

    /// What the wearer's (or the organisation's) choice comes to on this phone: Search-trained is
    /// Smarter until its download is here, as Settings says, and again once it is removed. So a
    /// model that nothing will bring back is never waited for.
    static func effective(_ choice: ManualSearchModel, searchModelInstalled: Bool) -> ManualSearchModel {
        choice == .searchTrained && !searchModelInstalled ? .smarter : choice
    }
}

/// When a vault keeps a better index although the chosen model can't be used now (Plan IV P4).
///
/// A tester's manuals were re-indexed to the standard model at two launches and back to the
/// contextual one at the third, 20,000 passages each way, because the contextual model wasn't
/// ready when the app looked. A model that is only missing for the moment is not a reason to
/// replace the index it built. Pure.
enum ManualModelHold {

    /// How long the chosen model must have been missing before a held vault is moved to the next
    /// model down. **A judgement, not a measurement**: longer than a relaunch or a slow asset
    /// download, short enough that a phone whose model is really gone has similarity search back
    /// the same hour. Until then a held vault's passages are judged by their words.
    static let fallbackGrace: TimeInterval = 30 * 60

    /// The index answering is better than the one it would become, and no better than what was
    /// chosen. A lower choice (the wearer's own, or an organisation's pin) is never held, nor is
    /// an upgrade, nor a vault with no index (`serving` nil).
    static func keeps(serving: ManualSearchModel?, target: ManualSearchModel?, choice: ManualSearchModel) -> Bool {
        guard let serving, let target else { return false }
        return target < serving && serving <= choice
    }

    /// Which chosen model is missing, and since when. Kept across launches, so short ones add up.
    struct Missing: Equatable {
        let model: ManualSearchModel
        let since: Date
    }

    /// The record after finding `model` missing at `now`: the one there was, unless it is about
    /// another model or from a clock that has since been set back.
    static func recording(_ earlier: Missing?, missing model: ManualSearchModel, at now: Date) -> Missing {
        guard let earlier, earlier.model == model, earlier.since <= now else { return Missing(model: model, since: now) }
        return earlier
    }

    /// How long to wait before looking for the chosen model again: 65 s, past the minute a failed
    /// load is held for, then twice as long each time up to 10 minutes. `untilFallback` is what is
    /// left of the grace while a vault is held, so the wait ends when the grace does.
    static func retryDelay(attempt: Int, untilFallback: TimeInterval?) -> TimeInterval {
        let backoff = min(longestRetry, firstRetry * pow(2, Double(min(max(attempt, 0), 8))))
        guard let untilFallback, untilFallback > 0 else { return backoff }
        return max(firstRetry, min(backoff, untilFallback))
    }

    static let firstRetry: TimeInterval = NLContextualBackend.loadRetryInterval + 5
    static let longestRetry: TimeInterval = 10 * 60
}

/// How long a re-index rests between passages (Plan IV P4). Apple's models embed on the main
/// thread, 17–34 ms a passage on a tester's phone, and one after another they leave touches and
/// drawing no room. So on screen a re-index rests about as long as the passage took, and takes
/// about twice as long. In the background there is nothing to draw and little time, and a model
/// that embeds off the main thread isn't in the way. Pure.
enum ReindexRest {
    /// One frame at 60 Hz: the least that lets anything else in.
    static let floor: TimeInterval = 1.0 / 60
    static let cap: TimeInterval = 0.25
    /// A rest is taken this much at a time, so it ends soon after a turn starts.
    static let slice: TimeInterval = 0.05

    static func seconds(afterPassage passage: TimeInterval, onScreen: Bool, embedsOffMainThread: Bool) -> TimeInterval {
        guard onScreen, !embedsOffMainThread else { return 0 }
        return min(max(passage, floor), cap)
    }

    /// The rest as equal parts no longer than `slice`; none for no rest.
    static func slices(of rest: TimeInterval) -> [TimeInterval] {
        guard rest > 0 else { return [] }
        let count = max(1, Int((rest / slice).rounded(.up)))
        return Array(repeating: rest / Double(count), count: count)
    }
}

/// A wait something else can end early. `wake()` ends the wait that is running and no other, and
/// so does cancelling the task that is waiting.
@MainActor
final class WakeableWait {
    private var sleeping: Task<Void, Never>?
    private var woken: Task<Void, Never>?

    /// Sleeps with `sleeper`. True when `wake()` ended it.
    func sleep(_ seconds: TimeInterval, using sleeper: @escaping (TimeInterval) async -> Void) async -> Bool {
        let task = Task { await sleeper(seconds) }
        sleeping = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        if sleeping == task { sleeping = nil }
        return woken == task
    }

    func wake() {
        guard let sleeping else { return }
        woken = sleeping
        sleeping.cancel()
    }
}
