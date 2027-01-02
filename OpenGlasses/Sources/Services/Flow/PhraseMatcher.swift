import Foundation

/// Token-level phrase matching for voice commands — the shared primitive behind
/// `VoiceCommandParser` and `WakeWordService`'s barge-in path.
///
/// # Why this exists
///
/// Command recognition was doing `transcript.contains(phrase)`. That is `String.contains` doing
/// exactly what `String.contains` does, and it fires on words that merely *contain* the phrase:
/// `"it stopped working yesterday"`, `"nonstop"`, `"stops"` and `"unstoppable"` all read as a stop
/// command. There were also two matchers — one careful, one naive — and the naive one was the
/// barge-in path, i.e. the one that matters most.
///
/// Matching happens over **tokens**, not characters, so a phrase must occupy whole words. ASR
/// punctuation (`"stop."`, `"stop,"`) is handled by tokenising on non-alphanumerics rather than by
/// splitting on spaces.
enum PhraseMatcher {

    /// Split into lowercase alphanumeric tokens, discarding punctuation.
    ///
    /// Apostrophes are kept inside words so `"that's"` stays one token and matches the phrase
    /// `"that's all"` as written. At the edge of a word they are quotation marks and come off.
    ///
    /// Letters a recogniser writes two ways come out one way (`folded(_:)`), so phrases and speech
    /// are always compared in the same spelling.
    static func tokenize(_ text: String) -> [String] {
        folded(text.lowercased())
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
            // Trimmed only where there is something to trim: this runs over every phrase of a language.
            .map { $0.first == "'" || $0.last == "'" ? $0.trimmingCharacters(in: apostrophe) : String($0) }
            .filter { !$0.isEmpty }
    }

    private static let apostrophe = CharacterSet(charactersIn: "'")

    /// One spelling for what recognisers write in several: the typographic apostrophes, the Arabic
    /// alef, ta marbuta and final ya forms, Arabic vowel marks, Hebrew vowel points and
    /// geresh, Russian ё, the Hindi dot below a letter (फ़ोटो and फोटो) and its two nasal signs (हाँ and
    /// हां), and the invisible joiners inside Urdu words. Only letters whose two
    /// spellings are the same word to a reader; other accents tell words apart ("para" and "pará")
    /// and stay.
    private static func folded(_ text: String) -> String {
        // Nothing to fold in plain ASCII, which is most of what is heard.
        guard !text.utf8.allSatisfy({ $0 < 0x80 }) else { return text }
        var scalars = String.UnicodeScalarView()
        // Composed first, so a letter written with a separate mark is the one letter below.
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.value {
            case 0x2018, 0x2019, 0x02BC, 0x05F3: scalars.append("'")
            case 0x0622, 0x0623, 0x0625, 0x0671: scalars.append("\u{0627}")  // آ أ إ ٱ → ا
            case 0x0629: scalars.append("\u{0647}")                          // ة → ه
            case 0x0649: scalars.append("\u{064A}")                          // ى → ي
            case 0x0640, 0x064B...0x0652, 0x0670: continue                   // tatweel, vowel marks
            case 0x0591...0x05BD, 0x05BF, 0x05C1, 0x05C2, 0x05C4, 0x05C5, 0x05C7: continue  // Hebrew points
            case 0x0451: scalars.append("\u{0435}")                          // ё → е
            case 0x093C: continue                                            // nukta: ज़ → ज
            case 0x0901: scalars.append("\u{0902}")                          // ँ → ं
            case 0x200C, 0x200D: continue                                    // joiners, in Urdu
            default: scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// What phrases are compared by: words, or characters in a script written without spaces, where
    /// a recogniser's words are not the speaker's. A phrase there can also match inside a longer
    /// word, so such a language's phrases have to be ones that don't.
    static func units(_ text: String, unspaced: Bool) -> [String] {
        let tokens = tokenize(text)
        return unspaced ? tokens.joined().map(String.init) : tokens
    }

    /// Where `phrase` occurs in `tokens` as a whole-token subsequence — every occurrence, in order.
    /// With `unspaced`, `tokens` are the characters `units(_:unspaced:)` gives. With
    /// `lastWordMayGoOn`, a word that only begins with the phrase's last one counts as it.
    ///
    /// Returns token index ranges so callers can reason about *position*, which is what the
    /// demotion rules in `VoiceCommandParser` need (is the match inside a question frame? does it
    /// end the utterance?).
    static func ranges(of phrase: String, in tokens: [String], unspaced: Bool = false,
                       lastWordMayGoOn: Bool = false) -> [Range<Int>] {
        let needle = units(phrase, unspaced: unspaced)
        guard let last = needle.last, tokens.count >= needle.count else { return [] }
        var found: [Range<Int>] = []
        for start in 0...(tokens.count - needle.count) {
            let end = start + needle.count
            guard tokens[start..<(end - 1)].elementsEqual(needle.dropLast()) else { continue }
            if tokens[end - 1] == last || lastWordMayGoOn && tokens[end - 1].hasPrefix(last) {
                found.append(start..<end)
            }
        }
        return found
    }

    /// Whether `phrase` occurs as a whole-token subsequence.
    static func contains(_ phrase: String, in tokens: [String]) -> Bool {
        !ranges(of: phrase, in: tokens).isEmpty
    }

    /// Whether `tokens` are `words` and nothing else, in any order and number. Nothing at all counts.
    static func consists(_ tokens: [String], of words: [String], unspaced: Bool = false) -> Bool {
        let needles = words.map { units($0, unspaced: unspaced) }.filter { !$0.isEmpty }
        // Every length that can be taken off the front, so a word that starts another loses nothing.
        var reached: Set<Int> = [0]
        for index in tokens.indices where reached.contains(index) {
            for needle in needles where tokens[index...].starts(with: needle) {
                reached.insert(index + needle.count)
            }
        }
        return reached.contains(tokens.count)
    }

    /// Whether `tokens` are some of `words` and then the start of another, with more to come: "hold
    /// on a" before "second".
    static func mayBecome(_ tokens: [String], of words: [String], unspaced: Bool = false) -> Bool {
        tokens.indices.contains { start in
            let rest = tokens[start...]
            return consists(Array(tokens[..<start]), of: words, unspaced: unspaced) && words.contains {
                let needle = units($0, unspaced: unspaced)
                return needle.count > rest.count && needle.starts(with: rest)
            }
        }
    }

    /// Whether `tokens` are one or more of `phrases` and nothing else but `names`: "para", "para
    /// para" and "Juno, para", for a word that is a command only when it is all that was said.
    static func isWhole(_ tokens: [String], of phrases: [String], names: [String] = [],
                        unspaced: Bool = false) -> Bool {
        phrases.contains { !ranges(of: $0, in: tokens, unspaced: unspaced).isEmpty }
            && consists(tokens, of: phrases + names, unspaced: unspaced)
    }

    // MARK: - Stop-phrase recall

    /// Words ASR has been seen to run onto the end of "stop" with no space.
    ///
    /// This exists because tightening the stop predicate moves risk from false-positive to
    /// **false-negative**, and that is the dangerous direction: a missed "stop" means the user
    /// cannot interrupt the assistant. A bare word-boundary test would lose `"stopit"`.
    ///
    /// It is a closed list of words people actually say after "stop", and it must **never** admit
    /// an inflection — `"stopped"`, `"stopping"` and `"stops"` are the original bug. Pinned by
    /// `testStopJoinSuffixesAdmitNoInflections`.
    static let stopJoinSuffixes: Set<String> = [
        "it", "now", "please", "talking", "speaking", "there", "stop",
    ]

    /// How much of the utterance a stop phrase has to occupy.
    ///
    /// The two callers want genuinely different answers, so this is explicit rather than two
    /// predicates drifting apart:
    ///
    /// - ``anywhere`` — the barge-in path, where the phrase list is just "stop" and its persona
    ///   variants. `"okay stop that's wrong"` is a real mid-utterance stop, and the cost of a false
    ///   positive is only that speech halts (the voice-activity barge-in beside it already
    ///   interrupts on any two-word utterance).
    /// - ``utteranceEdge`` — classifying a completed turn, where a match *consumes* the utterance
    ///   instead of answering it. That list includes ordinary words like "quiet" and "cancel", so a
    ///   match anywhere would swallow `"I need peace and quiet to concentrate"` rather than
    ///   replying to it.
    enum StopPosition {
        case anywhere
        case utteranceEdge
    }

    /// Whether any of `phrases` is present as a stop command.
    ///
    /// Whole-token matching, plus the join allowance for single-word phrases: `joinSuffixes` are the
    /// words the phrases' own language runs onto them. With `unspaced` everything is joined already.
    ///
    /// `questionOpenings` are openings that make a phrase inside or after them part of a question.
    /// A phrase that begins in the opening and runs past it is more than the opening says, and
    /// still counts. English has none: see `CommandPhrases.PhraseSet.questionOpenings`.
    static func containsStopPhrase(
        _ text: String,
        phrases: [String],
        position: StopPosition = .anywhere,
        joinSuffixes: Set<String> = PhraseMatcher.stopJoinSuffixes,
        questionOpenings: [String] = [],
        unspaced: Bool = false
    ) -> Bool {
        let tokens = units(text, unspaced: unspaced)
        guard !tokens.isEmpty else { return false }
        let opening = questionOpenings.map { units($0, unspaced: unspaced) }
            .filter { tokens.starts(with: $0) }.map(\.count).max() ?? 0
        func isAsked(_ range: Range<Int>) -> Bool {
            opening > 0 && (range.lowerBound >= opening || range.upperBound <= opening)
        }
        for phrase in phrases {
            for range in ranges(of: phrase, in: tokens, unspaced: unspaced) where !isAsked(range) {
                switch position {
                case .anywhere:
                    return true
                case .utteranceEdge:
                    if range.lowerBound == 0 || range.upperBound == tokens.count { return true }
                }
            }
            // Join allowance: single-word phrase run together with a following word. Always at the
            // edge by construction for a one-word utterance, and the recall this protects ("stopit")
            // matters in both modes.
            let needle = tokenize(phrase)
            guard !unspaced, needle.count == 1, let word = needle.first else { continue }
            for (index, token) in tokens.enumerated()
            where token.hasPrefix(word) && token != word && !isAsked(index..<(index + 1)) {
                let suffix = String(token.dropFirst(word.count))
                guard joinSuffixes.contains(suffix) else { continue }
                switch position {
                case .anywhere: return true
                case .utteranceEdge:
                    if index == 0 || index == tokens.count - 1 { return true }
                }
            }
        }
        return false
    }
}
