import Foundation

/// Whether a frame may go to the Meta Display now, wait, or not go at all (Plan NC §3). Pure: every
/// input is a value, so the rules are tested without the SDK.
///
/// The rules are about **opening** the lens. While it is open, frames go as they always have, except
/// during a photo.
struct LensOpenPolicy: Equatable {

    enum Frame: Equatable {
        /// A held screen: a task card, an answer card, a menu, an approval.
        case held
        /// A line that clears itself after this many seconds.
        case transient(TimeInterval)
        /// A caption or a guidance line: live, and worth nothing later.
        case ambient
        /// Blank the lens. With no session open there is nothing to blank, and nothing opens.
        case clear
        /// A clip the wearer started from the lens.
        case clip
    }

    enum Verdict: Equatable {
        case send
        /// Ask again after this many seconds; a newer frame replaces this one meanwhile.
        case wait(TimeInterval)
        /// Not sent; the held screen is drawn once when the glasses go back on.
        case holdUntilWorn
        case drop
    }

    struct Reading: Equatable {
        /// Nil is unknown, which is not "taken off".
        var worn: Bool?
        var sessionOpen: Bool
        var photoOwed: Bool
        /// How long this frame has already waited for the photo.
        var photoWaited: TimeInterval = 0
    }

    /// A line this short never opens a session: it was spoken, or a sound played.
    static let shortLine: TimeInterval = 2
    /// The waits after 1, 2, 3, 4 and then every further failed open in a row.
    static let backOff: [TimeInterval] = [1, 2, 4, 8, 15]
    /// How often an owed photo is asked after.
    static let photoPoll: TimeInterval = 0.25
    /// The SDK gives a photo up after 10 s, so the lens never waits longer for one.
    static let photoHoldLimit: TimeInterval = 10

    private(set) var failedOpens = 0
    private(set) var lastFailure: Date?

    mutating func openFailed(at now: Date) {
        failedOpens += 1
        lastFailure = now
    }

    /// The lens was drawn, or the link came back: the next failure starts the ladder again.
    mutating func reset() {
        failedOpens = 0
        lastFailure = nil
    }

    func verdict(for frame: Frame, reading: Reading, at now: Date) -> Verdict {
        if !reading.sessionOpen {
            switch frame {
            case .clear: return .send
            case .held where reading.worn == false: return .holdUntilWorn
            case .transient where reading.worn == false, .ambient where reading.worn == false: return .drop
            case .transient(let duration) where duration <= Self.shortLine: return .drop
            default: break
            }
        }
        if reading.photoOwed, reading.photoWaited < Self.photoHoldLimit { return .wait(Self.photoPoll) }
        guard !reading.sessionOpen, let lastFailure, failedOpens > 0 else { return .send }
        let step = Self.backOff[min(failedOpens, Self.backOff.count) - 1]
        // A clock set back must not hold the lens for longer than the step.
        let left = min(step, step - now.timeIntervalSince(lastFailure))
        return left > 0 ? .wait(left) : .send
    }
}
