import Combine
import Foundation

// Plan OD: the glasses' capture button to talk. Compiled and tested in every build; only a flagged
// (TestFlight-only) build has the channel that hears the button (`CaptureButtonTalkService`), so in
// any other build nothing here is ever fed and the report says the feature is not in this build.

/// A capture-button press the app may act on. Holding the button is Meta's (video) and is never
/// mapped (decision 3).
enum CaptureButtonGesture: String, CaseIterable, Identifiable {
    case shortPress
    case doublePress

    var id: String { rawValue }

    /// Picker title in Settings.
    var displayName: String {
        switch self {
        case .shortPress: return String(localized: "Press", comment: "Capture button setting: what a single short press of the glasses' capture button does.")
        case .doublePress: return String(localized: "Double press", comment: "Capture button setting: what two quick presses of the glasses' capture button do.")
        }
    }
}

/// What each press does, from the temple taps' list of actions (decision 3).
struct CaptureButtonMap: Equatable {
    var shortPress: TempleAction
    var doublePress: TempleAction

    /// A press talks; a double press talks about what the wearer sees.
    static let defaults = CaptureButtonMap(shortPress: .startTalking, doublePress: .talkAboutView)

    func action(for gesture: CaptureButtonGesture) -> TempleAction {
        switch gesture {
        case .shortPress: return shortPress
        case .doublePress: return doublePress
        }
    }

    mutating func set(_ action: TempleAction, for gesture: CaptureButtonGesture) {
        switch gesture {
        case .shortPress: shortPress = action
        case .doublePress: doublePress = action
        }
    }
}

/// Reads and writes the map as two raw strings, as the temple taps' store does. A missing key is
/// that press's default; an unreadable one reads as `.nothing`.
struct CaptureButtonMapStore {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func key(for gesture: CaptureButtonGesture) -> String { "captureButton.\(gesture.rawValue)" }

    func load() -> CaptureButtonMap {
        var map = CaptureButtonMap.defaults
        for gesture in CaptureButtonGesture.allCases {
            if let raw = defaults.string(forKey: Self.key(for: gesture)) {
                map.set(TempleAction(rawValue: raw), for: gesture)
            }
        }
        return map
    }

    func save(_ map: CaptureButtonMap) {
        for gesture in CaptureButtonGesture.allCases {
            defaults.set(map.action(for: gesture).rawValue, forKey: Self.key(for: gesture))
        }
    }
}

/// The capture button's rules, without the SDK (Plan OD). Pure.
enum CaptureButtonPolicy {
    /// What the channel asks the glasses for: the capture button alone (decision 1). The SDK-side
    /// configuration is built from the same answers, and `DATExperimentalGuardTests` pins it.
    static let origins: Set<GlassesInputOrigin> = [.captureButton]
    /// Back stays with Meta.
    static let consumesBack = false

    /// The gesture an input stands for: a short or double press of the capture button. A hold
    /// (Meta's video), any other source or kind is nil.
    static func gesture(for input: GlassesInput) -> CaptureButtonGesture? {
        guard input.origin == .captureButton else { return nil }
        switch input.kind {
        case .capture(.shortPress): return .shortPress
        case .capture(.doublePress): return .doublePress
        default: return nil
        }
    }
}

/// A single tap on the glasses' touchpad while the capture button's channel keeps a session open.
///
/// Meta's guide: while a session runs and the lens shows nothing interactive, the glasses keep a
/// one-finger tap for themselves and pause or resume the *session* with it. The tap never reaches
/// the app or the phone's player, so switching the capture button on would take play/pause away
/// from the wearer. The app only sees the session pause, so a pause of a session nobody but the
/// capture button is using is read as that tap: what the tap would have done is done (`action`) and
/// the session is resumed, ready for the next press or tap. Pure; read `settleDelay` after the pause.
enum SessionTapPolicy {
    /// How long after the pause the readings are taken: long enough for "taken off the face" to
    /// arrive when that is what paused it.
    static let settleDelay: Duration = .milliseconds(500)

    struct Context: Equatable {
        /// The camera, the lens or the motion probe is on the session too: a pause is about them.
        var sessionShared = false
        /// The session is still paused.
        var stillPaused = true
        /// Whether the glasses are on the wearer's face; nil when they don't say.
        var worn: Bool?
        /// An app Avenkin has no control over (a podcast app, a video) is playing. Toggling music
        /// then would start a second player over it.
        var otherAppPlaying = false
    }

    enum Decision: Equatable {
        /// The wearer's tap: carry out `action(templeTapsHeld:map:)`.
        case answerTap
        case leave(Reason)

        /// The session is asked to carry on, or the capture button would stay silent until the
        /// next tap.
        var resumesSession: Bool {
            switch self {
            case .answerTap, .leave(.otherAppPlaying): return true
            case .leave(.sessionShared), .leave(.resumedAlready), .leave(.notWorn): return false
            }
        }
    }

    enum Reason: String, Equatable, CaseIterable {
        case sessionShared
        case resumedAlready
        case notWorn
        case otherAppPlaying
    }

    static func decide(_ context: Context) -> Decision {
        if context.sessionShared { return .leave(.sessionShared) }
        guard context.stillPaused else { return .leave(.resumedAlready) }
        if context.worn == false { return .leave(.notWorn) }
        if context.otherAppPlaying { return .leave(.otherAppPlaying) }
        return .answerTap
    }

    /// What one tap would have done with no session in the way: the wearer's one-tap action while
    /// the temple taps hold Now Playing, else the media control it is on any pair of glasses.
    static func action(templeTapsHeld: Bool, map: TempleGestureMap) -> TempleAction {
        templeTapsHeld ? map.one : .musicPlayPause
    }
}

/// What the capture-button channel did, for the support report (decision 8): whether it listens,
/// is held behind another holder of Inputs or failed (with the case), and the last few presses
/// with what each did. Case names only: never a Quick Action's id or anything the wearer said.
@MainActor
final class CaptureButtonLedger: ObservableObject {
    static let shared = CaptureButtonLedger()

    enum ChannelState: Equatable {
        /// Not asked for: switched off, no link, or not in this build.
        case idle
        case opening
        case listening
        /// A probe run or the page view's band channel holds Inputs (decision 6).
        case heldBehind
        /// Inputs could not be added or reported an error; not asked for again on this connection.
        case failed(InputsProbeFailure)
        /// The session or the capability ended under it; not asked for again on this connection.
        case ended(EndReason)

        enum EndReason: String, Equatable {
            /// The shared session stopped.
            case sessionEnded
            /// The capability's event stream finished (taken off, or a terminal error).
            case inputsEnded
        }

        var reportToken: String {
            switch self {
            case .idle: return "idle"
            case .opening: return "opening"
            case .listening: return "listening"
            case .heldBehind: return "heldBehind"
            case .failed(let failure): return "failed (\(failure.rawValue))"
            case .ended(let reason): return "ended (\(reason.rawValue))"
            }
        }
    }

    struct Press: Equatable {
        let gesture: CaptureButtonGesture
        let action: TempleAction
        let outcome: TempleOutcome
        let at: Date
    }

    /// What a pause of the channel's session came to (`SessionTapPolicy`).
    enum Tap: Equatable {
        case resolved(TempleOutcome)
        case left(SessionTapPolicy.Reason)

        var token: String {
            switch self {
            case .resolved(let outcome): return TempleGestureDispatcher.logToken(outcome)
            case .left(let reason): return "left.\(reason.rawValue)"
            }
        }
    }

    struct Record: Equatable {
        /// The feature's verdict when the report was made; filled in by `snapshot`.
        var verdict: DATExperimentalPolicy.Verdict = .notInThisBuild
        var channel: ChannelState = .idle
        /// The newest last.
        var presses: [Press] = []
        var totalPresses = 0
        /// Holds heard and left to Meta.
        var holds = 0
        /// Times the session was paused under the channel, and what the last one came to.
        var sessionPauses = 0
        var lastTap: Tap?
    }

    /// Presses kept; the oldest go first.
    static let pressCapacity = 5

    @Published private(set) var record = Record()
    private let now: () -> Date

    init(now: @escaping () -> Date = { Date() }) {
        self.now = now
    }

    func noteChannel(_ state: ChannelState) {
        record.channel = state
    }

    func notePress(_ gesture: CaptureButtonGesture, action: TempleAction, outcome: TempleOutcome) {
        record.totalPresses += 1
        record.presses.append(Press(gesture: gesture, action: action, outcome: outcome, at: now()))
        if record.presses.count > Self.pressCapacity {
            record.presses.removeFirst(record.presses.count - Self.pressCapacity)
        }
    }

    func noteHold() {
        record.holds += 1
    }

    func noteSessionPause() {
        record.sessionPauses += 1
    }

    func noteTap(_ tap: Tap) {
        record.lastTap = tap
    }

    func reset() {
        record = Record()
    }

    /// The record with the feature's verdict now.
    func snapshot(verdict: DATExperimentalPolicy.Verdict = DATExperimentalPolicy.current(.captureButtonTalk)) -> Record {
        var copy = record
        copy.verdict = verdict
        return copy
    }

    var reportLines: [String] { Self.lines(for: snapshot()) }

    /// "Capture button: runs · channel listening · press startTalking, double talkAboutView ·
    /// 3 presses, 1 hold left to Meta", then the presses kept, oldest first. Always one line, so a
    /// report says when the feature is not in the build.
    nonisolated static func lines(for record: Record, map: CaptureButtonMap = CaptureButtonMapStore().load(),
                                  timeZone: TimeZone? = nil) -> [String] {
        guard record.verdict != .notInThisBuild else { return ["Capture button: not in this build"] }
        var line = "Capture button: \(record.verdict.reportToken) · channel \(record.channel.reportToken)"
        line += " · press \(map.shortPress.reportToken), double \(map.doublePress.reportToken)"
        line += " · \(record.totalPresses) press\(record.totalPresses == 1 ? "" : "es")"
        if record.holds > 0 { line += ", \(record.holds) hold\(record.holds == 1 ? "" : "s") left to Meta" }
        if record.sessionPauses > 0 {
            line += " · session paused \(record.sessionPauses) time\(record.sessionPauses == 1 ? "" : "s")"
            if let tap = record.lastTap { line += ", last \(tap.token)" }
        }
        var lines = [line]
        guard !record.presses.isEmpty else { return lines }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        if let timeZone { clock.timeZone = timeZone }
        clock.dateFormat = "HH:mm:ss"
        lines.append("Capture button presses: " + record.presses.map { press in
            "\(clock.string(from: press.at)) \(press.gesture.rawValue) \(press.action.reportToken)"
                + " → \(TempleGestureDispatcher.logToken(press.outcome))"
        }.joined(separator: ", "))
        return lines
    }
}
