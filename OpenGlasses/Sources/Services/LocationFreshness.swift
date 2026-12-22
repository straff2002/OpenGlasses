import CoreLocation
import Foundation

/// How old a location may be, and what to say when it is older.
///
/// The app has no background location mode, so iOS stops sending locations once the phone is
/// locked or in a pocket: the last one can be hours and a town out of date while the wearer keeps
/// asking questions through the glasses. An answer built on an old location says so, and nothing
/// records one as "here".
enum LocationFreshness {
    /// Old enough that "here" may no longer be here: saving a spot, stamping a record.
    static let here: TimeInterval = 120
    /// Old enough that the town may have changed: weather, search, the prompt's location line.
    static let area: TimeInterval = 900

    /// Never negative: a location stamped slightly ahead of the clock is a new one.
    static func age(of fix: CLLocation, now: Date = Date()) -> TimeInterval {
        max(0, now.timeIntervalSince(fix.timestamp))
    }

    static func isFresh(_ fix: CLLocation, within limit: TimeInterval, now: Date = Date()) -> Bool {
        age(of: fix, now: now) <= limit
    }

    /// Coarse on purpose: nobody needs the minute, and a phrase that changed every minute would
    /// change the prompt it sits in every minute too.
    static func agePhrase(_ age: TimeInterval) -> String {
        let minutes = Int(age / 60)
        switch minutes {
        case ..<10: return "a few minutes ago"
        case ..<55: return "about \(minutes / 10 * 10) minutes ago"
        case ..<90: return "about an hour ago"
        case ..<(24 * 60): return "about \(Int((Double(minutes) / 60).rounded())) hours ago"
        default: return "more than a day ago"
        }
    }

    /// The sentence an answer about "here" opens with when its location is old, else nil.
    static func note(for fix: CLLocation, within limit: TimeInterval = area, now: Date = Date()) -> String? {
        guard !isFresh(fix, within: limit, now: now) else { return nil }
        return "This is for your last known location, from \(agePhrase(age(of: fix, now: now))). You may have moved since."
    }

    /// `answer`, opened by `note` when the location behind it is old.
    static func labelled(_ answer: String, for fix: CLLocation, within limit: TimeInterval = area,
                         now: Date = Date()) -> String {
        guard let note = note(for: fix, within: limit, now: now) else { return answer }
        return "\(note) \(answer)"
    }

    /// Why an old location can't be used as "this spot", or nil when it can.
    static func refusalForHere(_ fix: CLLocation, now: Date = Date()) -> String? {
        guard !isFresh(fix, within: here, now: now) else { return nil }
        return "The last location I have for you is from \(agePhrase(age(of: fix, now: now))), so I can't tell exactly where you are now. Open Avenkin on your phone, then ask again."
    }
}
