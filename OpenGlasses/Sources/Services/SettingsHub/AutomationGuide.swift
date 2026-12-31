import Foundation

/// What Automation & Agents suggests next (Plan PL). Pure.
///
/// The page is settings, in the order they are used. This is the guide laid over it: one thing to
/// try next for a wearer walking up, and nothing for one who has been through it or said not now.
struct AutomationGuide: Equatable, Sendable {
    /// In the order a wearer walks up. The fourth stage of the whole path, running your own
    /// servers, is never suggested: it is for the few who have one.
    enum Stage: Int, CaseIterable, Sendable {
        /// A daily check of mail and messages. Runs from Shortcuts and needs no switch.
        case hearWhatNeedsYou
        /// The switch.
        case workOnItsOwn
        /// Pairing with the wearer's computer.
        case yourComputer
    }

    /// Where `passed` is kept. A count and nothing else.
    static let passedKey = "automationGuidePassed"

    /// How many stages the wearer has said "not now" to, counted from the first. It only goes down
    /// when the wearer starts the suggestions again.
    let passed: Int
    let switchOn: Bool
    /// An organisation's profile has not hidden the switch. Where it has, the rows that need it are
    /// not drawn, so nothing that needs it is suggested.
    let switchShown: Bool
    /// An organisation's profile pinned the switch, so there is nothing to turn on here.
    let switchLocked: Bool
    let computerPaired: Bool
    /// Not Medical Compliance, where a paired computer is not used.
    let computersPermitted: Bool

    /// The one thing to suggest, or nothing.
    var next: Stage? {
        Stage.allCases.first { $0.rawValue >= passed && isSuggested($0) }
    }

    /// What `passed` becomes when the wearer says "not now" to `stage`.
    func passing(_ stage: Stage) -> Int {
        max(passed, stage.rawValue + 1)
    }

    private func isSuggested(_ stage: Stage) -> Bool {
        switch stage {
        case .hearWhatNeedsYou:
            // The app cannot see whether the Shortcut was added. A wearer with the switch on has
            // walked past the start, so this is for one who has not.
            return !(switchOn && switchShown)
        case .workOnItsOwn:
            return switchShown && !switchLocked && !switchOn
        case .yourComputer:
            return switchShown && switchOn && computersPermitted && !computerPaired
        }
    }
}
