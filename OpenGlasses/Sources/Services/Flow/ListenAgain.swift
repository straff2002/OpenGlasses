import Foundation

/// Plan PE: what the "Listen for Wake Word" action came to. The wearer runs it from their own
/// Shortcuts automation, "when my glasses connect", while the phone is in a pocket, so each run has
/// to be able to say afterwards what it did and why it did nothing.
///
/// The raw values are kept in the history and printed in reports: never rename one.
enum ListenAgainOutcome: String, CaseIterable, Sendable {
    case listening

    // Left alone, because the wearer had already said so or something else is going on.
    case busy, switchedOff, asleep, pushToTalk, muted, disconnected

    // Wanted to listen and could not.
    case liveActivitiesOff, noPermission, microphoneUnavailable, appNotReady

    /// Something the wearer has to put right, or at least should hear about.
    var isFailure: Bool {
        switch self {
        case .liveActivitiesOff, .noPermission, .microphoneUnavailable, .appNotReady: return true
        case .listening, .busy, .switchedOff, .asleep, .pushToTalk, .muted, .disconnected: return false
        }
    }

    /// One sentence for the history, the action's result and its error.
    var text: String {
        switch self {
        case .listening:
            return String(localized: "Listening for the wake word.")
        case .busy:
            return String(localized: "Avenkin was already in use, so nothing changed.")
        case .switchedOff:
            return String(localized: "Listening is switched off in Avenkin, so it stayed off.")
        case .asleep:
            return String(localized: "Avenkin is asleep, so it stayed asleep.")
        case .pushToTalk:
            return String(localized: "Push-to-Talk Mode is on, so Avenkin doesn't wait for the wake word.")
        case .muted:
            return String(localized: "The microphone is muted in Avenkin, so it stayed muted.")
        case .disconnected:
            return String(localized: "You disconnected Avenkin from your glasses, so it stayed off.")
        case .liveActivitiesOff:
            return String(localized: "Allow Live Activities for Avenkin in iPhone Settings. Without them, iOS doesn't let it start listening in the background.")
        case .noPermission:
            return String(localized: "Avenkin needs the microphone and speech recognition. Allow both in iPhone Settings.")
        case .microphoneUnavailable:
            return String(localized: "iOS didn't let Avenkin use the microphone, perhaps because another app had it. Open Avenkin to start listening.")
        case .appNotReady:
            return String(localized: "iOS had closed Avenkin. Open it once, and it can listen again.")
        }
    }
}

/// Whether to open the microphone (pure).
enum ListenAgainPolicy {
    struct Inputs {
        /// A conversation, a live session, a reply or a recording is under way.
        var busy = false
        var listeningEnabled = true
        var asleep = false
        var pushToTalk = false
        var micMuted = false
        /// False during setup and while the wearer has disconnected the app from their glasses.
        var voiceInputAvailable = true
        /// Whether iOS lets this app show Live Activities.
        var activitiesEnabled = true
        /// Whether the app holds the audio session now, for whatever reason.
        var holdsAudio = false
    }

    enum Step: Equatable {
        case start
        case finish(ListenAgainOutcome)
    }

    /// The wearer's own choices come before anything the app could do. None of them is changed:
    /// putting glasses on is not the same as saying "wake up" or switching listening on.
    static func decide(_ inputs: Inputs) -> Step {
        // First, because of iOS and not the wearer: an action allowed to record in the background
        // may not return while the app holds audio with no Live Activity on screen
        // (`AudioRecordingIntentGate`), so with those switched off it ends here.
        if inputs.holdsAudio, !inputs.activitiesEnabled { return .finish(.liveActivitiesOff) }
        if inputs.busy { return .finish(.busy) }
        if !inputs.listeningEnabled { return .finish(.switchedOff) }
        if inputs.asleep { return .finish(.asleep) }
        if inputs.pushToTalk { return .finish(.pushToTalk) }
        if inputs.micMuted { return .finish(.muted) }
        if !inputs.voiceInputAvailable { return .finish(.disconnected) }
        if !inputs.activitiesEnabled { return .finish(.liveActivitiesOff) }
        return .start
    }
}

/// The last few runs, and when the wearer was last told about a failure.
///
/// Times and case names only: no glasses are named, and nothing is kept about where or what.
struct ListenAgainLog {
    struct Entry: Equatable, Identifiable {
        let at: Date
        let outcome: ListenAgainOutcome
        var id: Date { at }
    }

    static let limit = 20
    /// Glasses going in and out of range must not become a row of notifications.
    static let alertInterval: TimeInterval = 15 * 60

    private static let entriesKey = "listenAgainRuns"
    private static let alertKey = "listenAgainLastAlert"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Newest first. A line this version can't read is left out.
    var entries: [Entry] {
        (defaults.stringArray(forKey: Self.entriesKey) ?? []).compactMap { line in
            let parts = line.split(separator: " ")
            guard parts.count == 2, let seconds = TimeInterval(parts[0]),
                  let outcome = ListenAgainOutcome(rawValue: String(parts[1])) else { return nil }
            return Entry(at: Date(timeIntervalSince1970: seconds), outcome: outcome)
        }
    }

    func record(_ outcome: ListenAgainOutcome, at date: Date = Date()) {
        let line = "\(date.timeIntervalSince1970) \(outcome.rawValue)"
        let kept = defaults.stringArray(forKey: Self.entriesKey) ?? []
        defaults.set(Array(([line] + kept).prefix(Self.limit)), forKey: Self.entriesKey)
    }

    /// Whether this failure is shown to the wearer now. Asking counts as having shown it.
    func shouldAlert(_ outcome: ListenAgainOutcome, at date: Date = Date()) -> Bool {
        guard outcome.isFailure else { return false }
        if let last = defaults.object(forKey: Self.alertKey) as? Date,
           date.timeIntervalSince(last) >= 0, date.timeIntervalSince(last) < Self.alertInterval { return false }
        defaults.set(date, forKey: Self.alertKey)
        return true
    }

    /// For a report; nothing when the action has never run.
    var reportLines: [String] {
        let runs = entries.prefix(5)
        guard !runs.isEmpty else { return [] }
        let times = runs.map { "\($0.at.formatted(.iso8601)) \($0.outcome.rawValue)" }
        return ["Listen for Wake Word action: " + times.joined(separator: ", ")]
    }
}
