import Foundation

/// What one build of a support report was for. `attempt` sets apart two builds of the same choices.
struct SupportReportBuildKey: Equatable {
    let scope: JobTranscriptExport.Scope
    let options: JobTranscriptExporter.Options
    var attempt = 0
}

/// The report sheet's current result, and the rule for which build may set it. Pure.
///
/// Changing a choice cancels the build under way, but a cancelled build can still finish, and after
/// the newer one. Its result was made for choices that are no longer on screen, so it's dropped:
/// *This reply* can't sit above a whole conversation.
struct CurrentReportBuild<Key: Equatable, Value> {
    private var finished: (key: Key, value: Value)?

    /// A new build is starting, so there's nothing to show or send until it ends.
    mutating func start() { finished = nil }

    /// Keeps `value`, unless its build was cancelled or wasn't for what's chosen now. Returns
    /// whether it was kept.
    @discardableResult
    mutating func finish(_ value: Value, for key: Key, current: Key, cancelled: Bool) -> Bool {
        guard !cancelled, key == current else { return false }
        finished = (key, value)
        return true
    }

    /// The result, only while it's for what's chosen now.
    func value(for current: Key) -> Value? {
        guard let finished, finished.key == current else { return nil }
        return finished.value
    }
}
