import Foundation

/// The support report's one line about goals and the trail (Plan IW P2): counts only — never a
/// goal's title, a step, or an entry's words. "Goals: 2 active; activity entries (14 d): 37".
enum GoalActivityReportLine {
    struct Counts: Equatable {
        var activeGoals = 0
        var recentEntries = 0
    }

    static func counts(goals: [Goal], entries: [ActivityEntry], now: Date) -> Counts {
        let cutoff = now.addingTimeInterval(-TimeInterval(ActivityRetention.horizonDays) * 86_400)
        return Counts(activeGoals: goals.filter { $0.state == .active }.count,
                      recentEntries: entries.filter { $0.at >= cutoff }.count)
    }

    static func line(_ counts: Counts) -> String {
        "Goals: \(counts.activeGoals) active; activity entries (\(ActivityRetention.horizonDays) d): \(counts.recentEntries)"
    }

    static func line(goals: [Goal], entries: [ActivityEntry], now: Date) -> String {
        line(counts(goals: goals, entries: entries, now: now))
    }
}
