import Foundation

/// Whether the assistant is asleep, and what a wake phrase does then (Plan ON). Pure.
///
/// Asleep is not off. The microphone and the wake-phrase listener run as they do when awake;
/// what changes is that a wake phrase alone is ignored until "wake up" follows it. Turning off
/// Listen for Wake Phrase is what closes the microphone. This is also not `GlassesSleepPolicy`,
/// which stands the listener down while the glasses are off the wearer's face.
enum AssistantSleepPolicy {

    enum State: Equatable, Sendable {
        case awake
        case asleep(since: Date)

        var isAsleep: Bool { self != .awake }
    }

    /// What a heard transcript does.
    enum Decision: Equatable {
        /// Awake, and a wake phrase was heard.
        case startConversation(WakePhraseMatcher.Match)
        /// Asleep, and a wake phrase was heard with "wake up" straight after it. The match says
        /// whose phrase, so any mode's phrase wakes the app in that mode.
        case wake(WakePhraseMatcher.Match)
        case ignore
    }

    /// Sleep is about the wake phrase, so there is none where nothing is listening for one: with
    /// Listen for Wake Phrase off, or in Push-to-Talk, "go to sleep" only ends the conversation.
    static func canSleep(listeningEnabled: Bool, pushToTalk: Bool) -> Bool {
        listeningEnabled && !pushToTalk
    }

    /// The state a relaunch starts in, from what was saved and the settings as they are now.
    static func restored(since: Date?, listeningEnabled: Bool, pushToTalk: Bool) -> State {
        guard let since, canSleep(listeningEnabled: listeningEnabled, pushToTalk: pushToTalk) else {
            return .awake
        }
        return .asleep(since: since)
    }

    // MARK: - Telling the wearer how to wake it

    /// How many sleeps say how to wake the assistant; after these the sound is enough.
    static let sleepsExplained = 3

    /// `always` is VoiceOver running or the Blind Assistant in use: a wearer who cannot see the
    /// status line hears how to wake it every time.
    static func explainsWaking(sleepsBefore: Int, always: Bool) -> Bool {
        always || sleepsBefore < sleepsExplained
    }

    // MARK: - Hearing "wake up"

    /// How long after the wake phrase "wake up" may still arrive in a transcript of its own. A
    /// recogniser that ends a result at a pause starts the next one without the wake phrase in it.
    static let wakePhraseCarry: TimeInterval = 4

    /// Longest ending a wake phrase may carry in a spaced script, as in Korean "아벤킨아".
    static let longestPhraseEnding = 2

    /// Whether `phrases` come straight after `match`.
    static func isFollowed(_ match: WakePhraseMatcher.LocatedMatch, by phrases: [String],
                           in tokens: [String]) -> Bool {
        let rest = tokens[match.range.upperBound...].map(AssistantSleepPhrases.folded)
        let tail = AssistantSleepPhrases.folded(match.tail)
        if starts(with: phrases, tokens: (tail.isEmpty ? [] : [tail]) + rest) { return true }
        return !tail.isEmpty && tail.count <= longestPhraseEnding && starts(with: phrases, tokens: rest)
    }

    /// Whether `tokens` (folded) open with one of `phrases`: as whole words, or by character where
    /// the script joins them.
    static func starts(with phrases: [String], tokens: [String]) -> Bool {
        phrases.contains { phrase in
            let words = AssistantSleepPhrases.foldedTokens(phrase)
            guard !words.isEmpty else { return false }
            if tokens.starts(with: words) { return true }
            let joined = words.joined()
            return isUnspaced(joined) && tokens.joined().hasPrefix(joined)
        }
    }

    /// Han, kana, Hangul and Thai: scripts whose recognisers write words together, always or often.
    private static func isUnspaced(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { (0x1100...0x11FF).contains($0.value)
            || (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value)
            || (0xAC00...0xD7AF).contains($0.value) || (0x0E00...0x0E7F).contains($0.value) }
    }

    /// Splits a token where Latin letters meet another script, so a Chinese recogniser's
    /// "avenkin醒醒" is a wake phrase and the words after it. The allowed starts move with it.
    static func splittingScripts(_ tokens: [String],
                                 allowedStarts: Set<Int>) -> (tokens: [String], starts: Set<Int>) {
        var split: [String] = []
        var starts: Set<Int> = []
        for (index, token) in tokens.enumerated() {
            if allowedStarts.contains(index) { starts.insert(split.count) }
            var piece = ""
            var pieceIsLatin: Bool?
            for character in token {
                let latin: Bool? = character.isLetter
                    ? WakePhraseScript.hasLatinLetters(String(character)) : nil
                if let latin, let pieceIsLatin, latin != pieceIsLatin {
                    split.append(piece)
                    piece = ""
                }
                piece.append(character)
                pieceIsLatin = latin ?? pieceIsLatin
            }
            split.append(piece)
        }
        if allowedStarts.contains(tokens.count) { starts.insert(split.count) }
        return (split, starts)
    }
}

/// Reads each transcript as it grows and says what it does (Plan ON). Holds only when a wake
/// phrase was last heard with nothing after it, so "wake up" said after a short pause still counts.
struct AssistantSleepListener {

    private var phraseEnded: (match: WakePhraseMatcher.Match, at: Date)?

    /// - Parameters:
    ///   - allowedStarts: where a start-only candidate may begin (`WakeAlternativePosition`).
    ///   - language: the recogniser's language.
    mutating func hear(tokens: [String], candidates: [WakePhraseMatcher.Candidate],
                       allowedStarts: Set<Int>, asleep: Bool, language: String,
                       now: Date) -> AssistantSleepPolicy.Decision {
        guard asleep else {
            phraseEnded = nil
            return WakePhraseMatcher.detailedMatch(tokens: tokens, candidates: candidates,
                                                   allowedStarts: allowedStarts)
                .map(AssistantSleepPolicy.Decision.startConversation) ?? .ignore
        }
        guard !tokens.isEmpty else { return .ignore }
        guard let wakeUp = AssistantSleepPhrases.wakePhrases(forLanguage: language) else {
            return WakePhraseMatcher.detailedMatch(tokens: tokens, candidates: candidates,
                                                   allowedStarts: allowedStarts)
                .map(AssistantSleepPolicy.Decision.wake) ?? .ignore
        }

        let heard = AssistantSleepPolicy.splittingScripts(tokens, allowedStarts: allowedStarts)
        let matches = WakePhraseMatcher.allMatches(tokens: heard.tokens, candidates: candidates,
                                                   allowedStarts: heard.starts)
        if let match = matches.first(where: {
            AssistantSleepPolicy.isFollowed($0, by: wakeUp, in: heard.tokens)
        }) {
            phraseEnded = nil
            return .wake(match.match)
        }
        if !matches.isEmpty {
            phraseEnded = matches.first {
                $0.range.upperBound == heard.tokens.count
                    && $0.tail.count <= AssistantSleepPolicy.longestPhraseEnding
            }.map { ($0.match, now) }
            return .ignore
        }
        guard let ended = phraseEnded else { return .ignore }
        let folded = heard.tokens.map(AssistantSleepPhrases.folded)
        if now.timeIntervalSince(ended.at) <= AssistantSleepPolicy.wakePhraseCarry {
            if AssistantSleepPolicy.starts(with: wakeUp, tokens: folded) {
                phraseEnded = nil
                return .wake(ended.match)
            }
            // "wake" may still become "wake up"; any other words mean it won't.
            let soFar = folded.joined()
            if wakeUp.contains(where: {
                AssistantSleepPhrases.foldedTokens($0).joined().hasPrefix(soFar)
            }) { return .ignore }
        }
        phraseEnded = nil
        return .ignore
    }
}
