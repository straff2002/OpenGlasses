import Foundation

/// Which sound a moment plays, given the wearer's choices and where the sound will come out. Pure.
enum ConversationSoundResolver {

    enum Pick: Equatable, Sendable {
        case silent
        case builtIn(SoundSet)
        case own(OwnSound)
    }

    /// - Parameters:
    ///   - thinkingSoundOn: the Thinking Sound switch, which silences `working` whatever is chosen.
    ///   - callLink: the route is Bluetooth hands-free, which carries only 300–3400 Hz. The app
    ///     reads it in one place, `ThinkingSoundVoicing.current`.
    ///   - readable: whether the wearer's sound can still be opened.
    static func pick(for moment: ConversationSound, profile: SoundProfile, thinkingSoundOn: Bool,
                     callLink: Bool, readable: (OwnSound) -> Bool = { _ in true }) -> Pick {
        if moment == .working, !thinkingSoundOn { return .silent }
        guard let choice = profile.choice(for: moment) else {
            return moment.soundsByDefault ? .builtIn(profile.soundSet) : .silent
        }
        if choice == .off { return .silent }
        if let set = choice.set { return .builtIn(set) }
        // The wearer's own. A cue is never lost: when theirs can't be heard or opened, the set's
        // sound for the moment plays instead.
        guard let own = profile.ownSound(for: moment), !callLink || own.carriesOverCallLink, readable(own)
        else { return .builtIn(profile.soundSet) }
        return .own(own)
    }
}

/// Whether the answer sound is owed: once for each request, before the first words of its reply, and
/// never before anything else the app says. Pure.
struct AnswerSoundGate: Equatable {
    private(set) var isOwed = false

    /// The wearer's words were taken, or work on their request began.
    mutating func requestBegan() { isOwed = true }

    /// The done tone took the reply's place. The end of a conversation doesn't close it: a
    /// push-to-talk conversation ends before its reply arrives.
    mutating func close() { isOwed = false }

    /// A line is about to be heard. True for the first reply of a request, and only then.
    mutating func take(before source: SpeechSource) -> Bool {
        guard isOwed, source == .reply || source == .phoneAnswer else { return false }
        isOwed = false
        return true
    }
}

/// How the conversation makes room for a sound longer than the ones it was timed around. With the
/// standard sounds every value here is the one the app already used.
enum ConversationSoundTiming {
    /// Seconds between the starts of the working sound: every 2 s, or longer for a longer sound.
    static func workingPeriod(seconds: TimeInterval) -> TimeInterval { max(2, seconds + 0.8) }

    /// How long the hand-back waits after the ended sound starts, when nothing is said after it.
    static func endedSettle(seconds: TimeInterval, standard: TimeInterval) -> TimeInterval {
        max(standard, seconds + 0.06)
    }

    /// How long a line said after the ended sound waits for it. The standard pair is short enough
    /// to be over before the voice begins.
    static func endedHold(seconds: TimeInterval) -> TimeInterval { seconds <= 0.3 ? 0 : seconds + 0.05 }

    /// How long the working sound waits for the heard sound to finish. The standard pair is over
    /// before the pad has swelled, so it waits for nothing.
    static func workingDelay(heardSeconds: TimeInterval, sinceHeard: TimeInterval) -> TimeInterval {
        guard heardSeconds > 0.3, sinceHeard >= 0 else { return 0 }
        return max(0, min(heardSeconds, ConversationSound.heard.longest) - sinceHeard)
    }
}
