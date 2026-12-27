import Foundation

/// When iOS may ask for Home data: on setup's own Home Data row, or the first time something in the
/// home is asked for. Never at launch, and never because setup was skipped.
///
/// Creating the HomeKit manager is what makes iOS ask, and iOS has no way to read the answer without
/// creating it. So the app remembers whether it has ever created one.
enum HomeDataAsk {
    static let key = "homeDataAsked"

    /// Records where this install stands, once. One that is already past setup when this first runs
    /// comes from a build that asked at launch, so it has been asked. One still in setup has not.
    static func noteLaunch(setupShowing: Bool, in store: UserDefaults = .standard) {
        guard store.object(forKey: key) == nil else { return }
        store.set(!setupShowing, forKey: key)
    }

    static func hasAsked(in store: UserDefaults = .standard) -> Bool { store.bool(forKey: key) }

    static func markAsked(in store: UserDefaults = .standard) { store.set(true, forKey: key) }

    /// What a smart home request may do about the permission.
    enum Step: Equatable {
        /// Asked before: go on, and iOS's answer decides.
        case proceed
        /// Not asked yet, and the app is in front: iOS asks now, over the request it is for.
        case ask
        /// Not asked yet, and the question would come up on a phone nobody is looking at.
        case needsPhone
    }

    static func step(asked: Bool, appInFront: Bool) -> Step {
        if asked { return .proceed }
        return appInFront ? .ask : .needsPhone
    }

    /// How long a request waits for the question to be answered.
    static let answerLimit: TimeInterval = 25

    static let needsPhoneLine = "Avenkin needs permission to use Home data first. Tell the user to open Avenkin on their iPhone and ask again; iOS will ask them there."
    static let unansweredLine = "Nothing was changed. iOS is asking for Home data on the iPhone. Tell the user to answer it, then ask again."
}
