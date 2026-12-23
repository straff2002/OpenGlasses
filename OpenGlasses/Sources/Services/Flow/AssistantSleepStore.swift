import Foundation

/// Where the assistant's sleep is kept (Plan ON): in the App Group beside `listeningEnabled`, so
/// switching listening off from the widget clears it even while the app is not running.
struct AssistantSleepStore {

    private static let timesExplainedKey = "assistantSleepsExplained"

    var defaults: UserDefaults = SharedAppState.defaults

    var since: Date? {
        get {
            (defaults.object(forKey: SharedAppState.assistantAsleepSinceKey) as? Double)
                .map(Date.init(timeIntervalSince1970:))
        }
        nonmutating set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: SharedAppState.assistantAsleepSinceKey)
            } else {
                defaults.removeObject(forKey: SharedAppState.assistantAsleepSinceKey)
            }
        }
    }

    /// How many times the wearer has been told how to wake it.
    var timesExplained: Int {
        get { defaults.integer(forKey: Self.timesExplainedKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.timesExplainedKey) }
    }
}
