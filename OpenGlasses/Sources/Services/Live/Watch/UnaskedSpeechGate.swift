import Foundation

/// Tunables for `UnaskedSpeechGate`, per watch mode (Plan OR §2).
///
/// Reasoned, not measured: the plan's P3 sets them on a walked route with a blind participant,
/// because how much chatter is bearable is a wearer's judgement.
struct UnaskedSpeechRules: Equatable {
    /// How far (Hamming distance of 64) the view must be from the view last spoken about.
    var changeThreshold: Int
    /// The view must hold still this long before a line is worth asking for.
    var dwell: TimeInterval
    /// Past this the moving view is described anyway. Someone walking never holds still.
    var dwellCeiling: TimeInterval
    /// The least time between two asks.
    var minGap: TimeInterval
    /// Quiet after the wearer stops talking: their own question is being answered.
    var afterWearer: TimeInterval = 3
    /// Quiet after the assistant stops talking.
    var afterAssistant: TimeInterval = 2
    /// The most asks in any hour. Each one is a billed question to the model.
    var asksPerHour: Int
    /// Find Something asks this often while looking even when the view has not changed, because
    /// the thing can come into view without the picture changing much.
    var searchInterval: TimeInterval?

    static func rules(for mode: WatchMode) -> UnaskedSpeechRules {
        switch mode {
        case .observation:
            return UnaskedSpeechRules(changeThreshold: 10, dwell: 1, dwellCeiling: 4, minGap: 8, asksPerHour: 120)
        case .audioDescription:
            return UnaskedSpeechRules(changeThreshold: 6, dwell: 0.5, dwellCeiling: 3, minGap: 5, asksPerHour: 240)
        case .findSomething:
            return UnaskedSpeechRules(changeThreshold: 4, dwell: 0, dwellCeiling: 0, minGap: 3, asksPerHour: 300,
                                      searchInterval: 4)
        case .silent:
            return UnaskedSpeechRules(changeThreshold: 64, dwell: 0, dwellCeiling: 0, minGap: 0, asksPerHour: 0)
        }
    }

    /// The same rules under battery or heat pressure: gaps stretched and the hourly limit cut by
    /// the power posture's frame multiplier. A multiplier of 1 or less changes nothing.
    func stretched(by multiplier: Double) -> UnaskedSpeechRules {
        guard multiplier > 1 else { return self }
        var stretched = self
        stretched.minGap = minGap * multiplier
        if let searchInterval { stretched.searchInterval = searchInterval * multiplier }
        let cut = Int((Double(asksPerHour) / multiplier).rounded(.down))
        stretched.asksPerHour = asksPerHour > 0 ? max(1, cut) : 0
        return stretched
    }
}

/// Whether the assistant may say a line nobody asked for, now (Plan OR §2).
///
/// A live model speaks when it is spoken to. A watch mode has the phone ask it for a line, or lets
/// an engine that speaks by itself do so, and either way something has to decide when that is
/// welcome. `LiveInjectionAdmission` is the wrong rule: it carries answers the wearer asked for, so
/// after a bounded wait it delivers over the top. Nothing here is ever delivered over the top, and
/// nothing is queued: a line that cannot be said now is decided afresh on the next look, so the
/// wearer never hears about a place they have left.
///
/// Pure value type, time passed in, in the shape of `FrameGate` and `NarrationGate`.
struct UnaskedSpeechGate {

    /// What the session is doing at the moment of asking.
    struct Session: Equatable {
        var cameraOn = true
        var wearerSpeaking = false
        var assistantSpeaking = false
        var toolRunning = false
        /// Find Something has a target it is looking for.
        var searching = false
    }

    enum Reason: Equatable {
        /// The first view of the session, or the first since the camera came back.
        case firstView
        case viewChanged
        /// The view never settled, and the ceiling ran out.
        case stillMoving
        /// Find Something's regular look while the view is unchanged.
        case searching
    }

    /// Why not, in the order the reasons are checked.
    enum Hold: Equatable {
        case silentMode
        case quietAsked
        case cameraOff
        case wearerSpeaking
        case assistantSpeaking
        case toolRunning
        case afterWearer(remaining: TimeInterval)
        case afterAssistant(remaining: TimeInterval)
        case nothingToFind
        case tooSoon(remaining: TimeInterval)
        case hourSpent
        case noView
        case noChange
        case settling(remaining: TimeInterval)
    }

    enum Decision: Equatable {
        case ask(Reason)
        case hold(Hold)

        var isAsk: Bool {
            if case .ask = self { return true }
            return false
        }
    }

    static let hour: TimeInterval = 3600

    let mode: WatchMode
    var rules: UnaskedSpeechRules

    /// Latched by "stop" or "quiet" until the wearer resumes or the mode starts again.
    private(set) var isQuiet = false

    /// The view the last ask was about. Nil until the first ask.
    private var spokenAboutHash: UInt64?
    private var latestHash: UInt64?
    /// When the view first differed from the one last spoken about. Nil while it matches.
    private var changedSince: TimeInterval?
    /// When two frames in a row last differed: stillness is measured from here.
    private var lastMotionAt: TimeInterval?
    private var lastAskAt: TimeInterval?
    private var wearerSpokeAt: TimeInterval?
    private var assistantSpokeAt: TimeInterval?
    /// When each ask in the last hour was made, oldest first.
    private var asks: [TimeInterval] = []

    init(mode: WatchMode, rules: UnaskedSpeechRules? = nil) {
        self.mode = mode
        self.rules = rules ?? UnaskedSpeechRules.rules(for: mode)
    }

    /// Movement between two frames in a row smaller than this counts as holding still.
    private var motionThreshold: Int { max(2, rules.changeThreshold / 2) }

    private static func distance(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }

    // MARK: - What it is told

    /// A frame the session is sending, as its perceptual hash. The frame has been through the
    /// privacy filter already; the gate keeps the hash and no image.
    mutating func noteFrame(hash: UInt64, at now: TimeInterval) {
        if let previous = latestHash {
            if Self.distance(previous, hash) >= motionThreshold { lastMotionAt = now }
        } else {
            lastMotionAt = now
        }
        latestHash = hash

        guard let spokenAbout = spokenAboutHash else {
            if changedSince == nil { changedSince = now }
            return
        }
        if Self.distance(spokenAbout, hash) >= rules.changeThreshold {
            if changedSince == nil { changedSince = now }
        } else {
            // Back to the view already spoken about: a glance away is not a change.
            changedSince = nil
        }
    }

    /// The wearer is speaking, or has just stopped. Call for both.
    mutating func noteWearerSpoke(at now: TimeInterval) { wearerSpokeAt = now }

    /// The assistant is speaking, or has just stopped. Call for both, asked for or not.
    mutating func noteAssistantSpoke(at now: TimeInterval) { assistantSpokeAt = now }

    mutating func quiet() { isQuiet = true }

    mutating func resume() { isQuiet = false }

    /// The camera went away. What comes back is a new view, whatever it shows.
    mutating func noteCameraLost() {
        spokenAboutHash = nil
        latestHash = nil
        changedSince = nil
        lastMotionAt = nil
    }

    /// An ask went out at `now` about the view as it is. Starts the gap and spends one of the hour's asks.
    mutating func noteAsked(at now: TimeInterval) {
        spokenAboutHash = latestHash
        changedSince = nil
        lastAskAt = now
        asks = asks.filter { now - $0 < Self.hour }
        asks.append(now)
    }

    // MARK: - The decision

    func decide(at now: TimeInterval, session: Session) -> Decision {
        guard mode.speaksUnasked else { return .hold(.silentMode) }
        if isQuiet { return .hold(.quietAsked) }
        guard session.cameraOn else { return .hold(.cameraOff) }
        if session.wearerSpeaking { return .hold(.wearerSpeaking) }
        if session.assistantSpeaking { return .hold(.assistantSpeaking) }
        if session.toolRunning { return .hold(.toolRunning) }

        if let wearerSpokeAt {
            let remaining = rules.afterWearer - (now - wearerSpokeAt)
            if remaining > 0 { return .hold(.afterWearer(remaining: remaining)) }
        }
        if let assistantSpokeAt {
            let remaining = rules.afterAssistant - (now - assistantSpokeAt)
            if remaining > 0 { return .hold(.afterAssistant(remaining: remaining)) }
        }

        let searching = mode == .findSomething && session.searching
        if mode == .findSomething, !searching { return .hold(.nothingToFind) }

        if let lastAskAt {
            let remaining = rules.minGap - (now - lastAskAt)
            if remaining > 0 { return .hold(.tooSoon(remaining: remaining)) }
        }
        let asksThisHour = asks.filter { now - $0 < Self.hour }.count
        guard asksThisHour < rules.asksPerHour else { return .hold(.hourSpent) }

        guard latestHash != nil else { return .hold(.noView) }
        return searching ? searchDecision(at: now) : changeDecision(at: now)
    }

    /// Observation and Audio Description: a changed view that has settled, or run out of patience.
    private func changeDecision(at now: TimeInterval) -> Decision {
        guard let changedSince else { return .hold(.noChange) }
        let stillFor = now - (lastMotionAt ?? changedSince)
        if stillFor >= rules.dwell {
            return .ask(spokenAboutHash == nil ? .firstView : .viewChanged)
        }
        let moving = now - changedSince
        if moving >= rules.dwellCeiling { return .ask(.stillMoving) }
        let remaining = min(rules.dwell - stillFor, rules.dwellCeiling - moving)
        return .hold(.settling(remaining: remaining))
    }

    /// Find Something: any change, with no wait for stillness, or the regular look.
    private func searchDecision(at now: TimeInterval) -> Decision {
        if spokenAboutHash == nil { return .ask(.firstView) }
        if changedSince != nil { return .ask(.viewChanged) }
        if let interval = rules.searchInterval, let lastAskAt, now - lastAskAt >= interval {
            return .ask(.searching)
        }
        return .hold(.noChange)
    }
}
