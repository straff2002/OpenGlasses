import Foundation

/// Starting a live mode by its id (Plan OR §7): the one thing a picker, a spoken command or a
/// control on the glasses has to call. A watch mode starts only where the session can keep its
/// promise, and a refusal comes with a reason to say.
enum LiveModeStart {

    /// What the session a mode would start in can do.
    struct Session: Equatable {
        /// The chosen live model takes pictures at all.
        var modelSees: Bool
        /// A camera is there to start: the glasses are connected, or the phone's camera is the one in use.
        var cameraAvailable: Bool
        var drive: WatchDrive

        var seesFrames: Bool { modelSees && cameraAvailable }
    }

    enum Refusal: Equatable {
        case unknownMode
        case modelCantSee(String)
        case noCamera(String)
        case cantSpeakUnasked(String)

        /// Said to the wearer, so it names the mode and what is missing.
        var spoken: String {
            switch self {
            case .unknownMode:
                return String(localized: "I don't have that mode.")
            case .modelCantSee(let name):
                return String(localized: "\(name) needs a live model that can see. The one in use can't.")
            case .noCamera(let name):
                return String(localized: "\(name) needs the camera, and there isn't one to start.")
            case .cantSpeakUnasked(let name):
                return String(localized: "\(name) isn't available with the live model in use.")
            }
        }
    }

    enum Outcome: Equatable {
        case start(LiveAIMode)
        case refused(Refusal)
    }

    /// Every live mode there is, listed or not.
    static var allModes: [LiveAIMode] { LiveAIMode.builtIn + LiveAIMode.watchModes }

    static func decide(modeID: String, session: Session) -> Outcome {
        guard let mode = allModes.first(where: { $0.id == modeID }) else { return .refused(.unknownMode) }
        guard let watch = WatchMode(liveModeID: modeID) else { return .start(mode) }
        guard session.modelSees else { return .refused(.modelCantSee(mode.name)) }
        guard session.cameraAvailable else { return .refused(.noCamera(mode.name)) }
        guard WatchDrive.offered(watch, drive: session.drive, seesFrames: session.seesFrames) else {
            return .refused(.cantSpeakUnasked(mode.name))
        }
        return .start(mode)
    }

    /// What is heard when a mode starts: its name.
    static func announcement(for mode: LiveAIMode) -> String { mode.name }

    /// The mode a stored choice becomes when a session starts, and what the wearer is told when
    /// it is not the one they chose. Standard is always offered.
    static func resolved(storedID: String, session: Session) -> (mode: LiveAIMode, notice: String?) {
        switch decide(modeID: storedID, session: session) {
        case .start(let mode):
            return (mode, nil)
        case .refused(.unknownMode):
            // An id from a build that had a mode this one doesn't. Nothing to explain.
            return (LiveAIMode.builtIn[0], nil)
        case .refused(let refusal):
            return (LiveAIMode.builtIn[0], refusal.spoken)
        }
    }

    /// Start a mode, or say why not. The caller supplies what it would do anyway: keep the choice,
    /// bring the session up in it, and speak.
    ///
    /// - Returns: whether the mode was started.
    @MainActor
    @discardableResult
    static func perform(modeID: String, session: Session,
                        store: (String) -> Void,
                        restart: () async -> Void,
                        say: (String) -> Void) async -> Bool {
        switch decide(modeID: modeID, session: session) {
        case .refused(let refusal):
            say(refusal.spoken)
            return false
        case .start(let mode):
            store(mode.id)
            await restart()
            say(announcement(for: mode))
            return true
        }
    }
}

/// How long a watch session may sit without the wearer doing anything (Plan OR §8).
///
/// A watch mode is quiet by design, so the ordinary limit would end it for doing its job. It runs
/// an hour, or longer when the wearer's own limit is longer, and not at all when they turned the
/// limit off. The daily allowance still applies.
enum WatchIdleRule {
    static let limit: TimeInterval = 60 * 60

    static func policy(configured: LiveIdlePolicy?) -> LiveIdlePolicy? {
        guard var policy = configured else { return nil }
        policy.idleLimit = max(policy.idleLimit, limit)
        return policy
    }
}

extension WatchMode {
    /// The mode id the reply check should read a live turn under. The watch modes carry the
    /// blind-assistance rules, so their answers get the same check as Blind Assistant's.
    static func replyCheckModeID(for liveModeID: String) -> String {
        WatchMode(liveModeID: liveModeID) == nil ? liveModeID : BlindAssistanceContract.presetID
    }
}

extension WatchDrive {
    /// The drive a session really has. `drive(for:)` says what an engine's protocol allows.
    /// Asking also needs a way to put a question without the wearer hearing the answer `NOTHING`,
    /// which each engine gains separately.
    static func session(capabilities: RealtimeCapabilities, canAskSilently: Bool,
                        speaksByItself: Bool = false) -> WatchDrive {
        let allowed = drive(for: capabilities, speaksByItself: speaksByItself)
        if allowed == .asked, !canAskSilently { return .none }
        return allowed
    }
}
