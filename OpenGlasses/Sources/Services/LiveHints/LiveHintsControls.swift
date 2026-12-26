import Foundation

// The controls a session answers without the phone (Plan MO §6, P2): temple taps and media buttons,
// the Live Activity's buttons, and the fixed spoken phrases. Pure, so what each one means while a
// session runs, and that nothing changes when none does, is tested headlessly.

/// What a temple tap or a Bluetooth media button does while a session runs (§6, decision 10).
///
/// The tap count is the one `MediaTriggerService` decoded through `TempleCalibration` (which media
/// command each count arrives as); this decides what the count means to a session. While one
/// runs, every tap is the session's and none reaches the wake word or the temple-tap assignments.
/// With no session it is not this policy's, and the wearer's own mapping applies unchanged.
enum LiveHintsTapPolicy {

    enum Outcome: Equatable, Sendable {
        /// No session: the tap goes to the wearer's own temple-tap mapping.
        case notOurs
        case repeatHint
        case skipHint
        /// The session took the tap and has nothing to do with it (the refused tone).
        case ignored
    }

    /// - Parameters:
    ///   - hintPlaying: a hint is being spoken, or is waiting for quiet to be spoken.
    static func resolve(_ gesture: TempleGesture, sessionRunning: Bool, hintPlaying: Bool) -> Outcome {
        guard sessionRunning else { return .notOurs }
        switch gesture {
        // One tap: skip the hint playing, else say (or show) the last one again.
        case .one: return hintPlaying ? .skipHint : .repeatHint
        // Two taps: skip, whatever is playing.
        case .two: return hintPlaying ? .skipHint : .ignored
        // Three taps are not assigned during a session: a stray tap must never stop it.
        case .three: return .ignored
        }
    }

    /// The tone that confirms the tap, so a wearer with the phone away hears it was taken.
    static func earcon(for outcome: Outcome) -> TempleEarcon? {
        switch outcome {
        case .notOurs: return nil
        case .repeatHint, .skipHint: return .accepted
        case .ignored: return .refused
        }
    }
}

/// The spoken phrases a session answers (§1, §6, P2; `CommandPhrases`), in the recogniser's language
/// or in English. Whole utterances only, bar the words the language allows around a command, the same
/// strict matching as the lens's words (`HUDReopenCommand`), so "how do I start live hints" is a
/// question for the assistant, not a command.
///
/// Spoken words only: typed text never reaches these.
enum LiveHintsVoiceCommand: Equatable, Sendable {
    case start
    case stop
    /// Bring a hint the wearer dismissed back to the lens.
    case show
    /// "hint me about the warranty": add a keyword for the session.
    case addKeyword(String)

    /// A keyword longer than this is a sentence, not a name or a term.
    static let maximumKeywordWords = 5
    /// The same in a script without spaces, where a borrowed term alone can take ten.
    static let maximumKeywordCharacters = 15

    static func parse(_ text: String, language: String = SpeechLocaleResolver.current.identifier,
                      table: CommandPhrases = .shipped) -> LiveHintsVoiceCommand? {
        func isSaid(_ group: CommandPhrases.Group) -> Bool {
            table.heard(group, language: language).contains { $0.isOnly(text) }
        }
        if isSaid(.hintsStart) { return .start }
        if isSaid(.hintsStop) { return .stop }
        if isSaid(.hintsShow) { return .show }
        for heard in table.heard(.hintsAbout, language: language) {
            guard let keyword = heard.named(in: text) else { continue }
            let isShort = heard.isUnspaced
                ? keyword.count <= maximumKeywordCharacters
                : keyword.split(separator: " ").count <= maximumKeywordWords
            return isShort ? .addKeyword(keyword) : nil
        }
        return nil
    }
}
