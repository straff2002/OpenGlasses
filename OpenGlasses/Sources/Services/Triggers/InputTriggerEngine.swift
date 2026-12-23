import Foundation

/// The rules one input source is held to before its gesture may act (Plan OF §2).
struct InputTriggerPolicy: Equatable, Sendable {
    /// Why an action that needs a deliberate gesture was turned down when it got an ordinary one.
    var missingDeliberateGesture: InputTriggerEngine.Reason
    /// Seconds after one fire in which the next is dropped. 0 for a source that has already
    /// dropped its own repeats.
    var debounceInterval: TimeInterval
    /// Nothing fires while the assistant is listening, speaking or in a live session.
    var suppressedWhileConversing: Bool
    /// An unassigned gesture stops here, in silence. False: it goes on to `TempleActionResolver`,
    /// which turns it down with the refusal tone.
    var dropsUnassigned: Bool

    /// The ring's clench (Plan MZ §8), as it has always been: an ordinary hand movement can fire
    /// it, so it waits 2 s and stays out of a conversation.
    static let ring = InputTriggerPolicy(missingDeliberateGesture: .awaitingDouble, debounceInterval: 2,
                                         suppressedWhileConversing: true, dropsUnassigned: false)

    /// A controller button. A press is meant, and hanging up, muting or interrupting a reply only
    /// matter during a conversation, so it isn't suppressed there: the resolver decides, as for a
    /// temple tap. `ControllerGestureDecoder` has dropped the repeats. Most keys of a keyboard-mode
    /// pad have no action, and those say nothing.
    static let controller = InputTriggerPolicy(missingDeliberateGesture: .needsHold, debounceInterval: 0,
                                               suppressedWhileConversing: false, dropsUnassigned: true)

    /// An action that takes a picture or starts a recording needs a deliberate gesture, a double
    /// clench on the ring and a hold on a controller, so a stray movement or a pocket never takes
    /// one. A Quick Action is held to what it does (`QuickAction.takesPictureOrRecords`), so
    /// `quickActions`, the wearer's own list, has no default: a caller can't leave it out.
    static func needsDeliberateGesture(_ action: TempleAction,
                                       quickActions: @autoclosure () -> [QuickAction]) -> Bool {
        switch action {
        case .photoDescribe, .photoToCameraRoll, .toggleRecording, .talkAboutView: return true
        case .nothing, .startTalking, .hangUp, .mute, .readDigest, .musicPlayPause, .askAgent,
             .answerNextPage, .answerPreviousPage, .saveReplay, .today: return false
        // One that was removed runs nothing: the resolver turns it down.
        case .quickAction(let id):
            return quickActions().first { $0.id == id }?.takesPictureOrRecords ?? false
        }
    }
}

/// From a gesture's assigned action to that action, or to the reason nothing happens (Plan OF §2).
/// Pure. The ring's engine (`RingTriggerEngine`) is this one behind its clench classifier.
///
/// The order: an unassigned gesture; the deliberate gesture for a photo or recording; suppression
/// during a conversation; then `TriggerGate`'s debounce, which only a fire restarts. What it
/// returns is resolved by `TempleActionResolver` and carried out by the temple taps' performer.
struct InputTriggerEngine: Equatable, Sendable {

    enum Decision: Equatable, Sendable {
        case fire(TempleAction)
        case ignored(Reason)
    }

    /// Raw values are logged and reported. Stable.
    enum Reason: String, Equatable, Sendable {
        /// The source is switched off.
        case off
        /// Nothing is assigned to the gesture.
        case unassigned
        /// A single clench for an action that needs a double. Silent: it may be the first half.
        case awaitingDouble
        /// A press for an action that needs a hold.
        case needsHold
        /// Within the debounce window of the last fire.
        case debounced
        /// The assistant is listening, speaking or in a live session.
        case suppressed
    }

    let policy: InputTriggerPolicy
    private(set) var gate: TriggerGate

    init(policy: InputTriggerPolicy) {
        self.policy = policy
        self.gate = TriggerGate(debounceInterval: policy.debounceInterval, minimumConfidence: 0)
    }

    /// Whether the assistant is in a conversation, for a source that stays out of one.
    static func isConversing(_ activity: TempleContext.Activity) -> Bool {
        switch activity {
        case .listening, .speaking, .liveSession: return true
        case .standby, .thinking, .busy: return false
        }
    }

    /// - Parameters:
    ///   - deliberate: the gesture was the source's deliberate one: a double clench, a hold.
    ///   - now: seconds, on one clock for the life of the engine.
    ///   - quickActions: the wearer's Quick Actions, read only when the action is one of them.
    mutating func handle(_ action: TempleAction, deliberate: Bool, at now: TimeInterval,
                         activity: TempleContext.Activity,
                         quickActions: @autoclosure () -> [QuickAction]) -> Decision {
        if policy.dropsUnassigned, action == .nothing { return .ignored(.unassigned) }
        if !deliberate, InputTriggerPolicy.needsDeliberateGesture(action, quickActions: quickActions()) {
            return .ignored(policy.missingDeliberateGesture)
        }
        if policy.suppressedWhileConversing, Self.isConversing(activity) { return .ignored(.suppressed) }
        guard gate.shouldFire(at: now, suppressed: false) else { return .ignored(.debounced) }
        return .fire(action)
    }

    mutating func reset() {
        gate.reset()
    }
}
