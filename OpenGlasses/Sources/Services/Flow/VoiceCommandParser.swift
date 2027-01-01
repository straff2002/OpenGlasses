import Foundation

/// Pure recognition of the pre-LLM voice commands the conversation flow handles before falling
/// through to the model (docs/plans/BG-spine-refactor.md, P2 groundwork).
///
/// This lifts the stop / goodbye / photo phrase matching and the persona-wake-prefix stripping out
/// of `AppState.handleTranscription` into a deterministic, headless-testable unit. It holds no state
/// and touches no services — `AppState` keeps owning the side effects; this only decides *what* a
/// transcript is.
struct VoiceCommandParser {

    /// The recogniser's language, whose phrases are listened for alongside the English ones.
    let language: String
    private let table: CommandPhrases
    /// Names that thanks may be addressed to, making them a goodbye.
    private var thankedNames: [String] = []
    /// The recogniser's language, whose "go to sleep" is listened for alongside the English one.
    var sleepLanguage = "en"
    /// What the wearer may call the assistant around "go to sleep": its name and wake phrases.
    var sleepNames: [String] = []

    init(language: String, table: CommandPhrases = .shipped) {
        self.language = language
        self.table = table
    }

    var stopPhrases: [String] { allPhrases(for: .stop) }
    var goodbyePhrases: [String] { allPhrases(for: .goodbye) }
    var photoPhrases: [String] { allPhrases(for: .photo) }

    /// The same parser, also taking "thanks" and "thank you" followed by the assistant's name,
    /// which the wearer can change, and the name as a recogniser of this language would write it.
    func named(_ assistantName: String) -> VoiceCommandParser {
        var parser = self
        parser.thankedNames += Self.spellings(of: [assistantName.lowercased()], language: language)
        parser.sleepNames += Self.spellings(of: [assistantName], language: language)
        return parser
    }

    /// `names`, then how a recogniser that writes another script spells them ("아벤킨" for "Avenkin").
    private static func spellings(of names: [String], language: String) -> [String] {
        names + WakePhraseScript.transliterations(of: names,
                                                  scriptCode: SpeechLocaleResolver.scriptCode(of: language))
    }

    /// The same parser, hearing "go to sleep" in the recogniser's language and with any of the
    /// wearer's wake phrases beside it (Plan ON).
    func hearingSleep(language: String, names: [String]) -> VoiceCommandParser {
        var parser = self
        parser.sleepLanguage = language
        parser.sleepNames += names
        return parser
    }

    // MARK: - The disambiguation rule

    /// The commands this parser recognises.
    enum Command: String {
        case stop, goodbye, photo, sleep

        fileprivate var group: CommandPhrases.Group {
            switch self {
            case .stop: return .stop
            case .goodbye: return .goodbye
            case .photo: return .photo
            case .sleep: return .sleep
            }
        }
    }

    /// Why a phrase match was demoted to ordinary speech.
    ///
    /// A phrase match makes a command a *candidate*, not a decision. Both of the cases below have
    /// the command phrase genuinely present as whole tokens, so tokenisation alone does not help —
    /// the rules are about the **shape of the utterance**.
    enum DemotionRule: String {
        /// The utterance opens with a question lead-in about method or cause, and the phrase begins
        /// at or after the end of it: `"how do i take a photo with these glasses"` is a question
        /// about the camera, not an instruction to fire it.
        case interrogativeFrame = "interrogative-frame"
        /// A sign-off must *end* the utterance. `"that's all i wanted to ask about the weather"`
        /// keeps going after `"that's all"`, so it is speech about a topic, not a farewell.
        case nonFinalClose = "non-final-close"
        /// `"how far do i have to go"` ends on a sign-off and asks a question: the words that say
        /// the wearer is leaving also ask about a journey.
        case questionAboutGoing = "question-about-going"
    }

    /// The outcome of testing one command against a transcript.
    struct CommandMatch: Equatable {
        let command: Command
        /// The rule that demoted it, or `nil` when the command stands.
        let demotedBy: DemotionRule?
        /// Whether the caller should act on this command.
        var authorises: Bool { demotedBy == nil }
    }

    /// Test one command against a transcript. `nil` means no phrase matched at all.
    ///
    /// Each language's phrases are judged by that language's own rules (`CommandPhrases`), so a row
    /// added beside the English one never changes what the English phrases match.
    ///
    /// When several phrases match, the command stands if **any** occurrence survives the rules —
    /// `"that's all i wanted to ask about the weather, goodbye"` really is a farewell.
    func match(_ command: Command, in text: String) -> CommandMatch? {
        guard !PhraseMatcher.tokenize(text).isEmpty else { return nil }

        // `.stop` is matched by the shared stop predicate and never demoted. Tightening it trades a
        // false positive for a false negative, and there the false negative means the user cannot
        // interrupt the assistant mid-sentence — the more dangerous direction. The exception is an
        // opening a language lists for `stop` itself, and English lists none.
        if command == .stop {
            let heard = table.heard(.stop, language: language)
            if heard.contains(where: { isStop(text, heard: $0, asking: $0.set.questionOpenings) }) {
                return CommandMatch(command: .stop, demotedBy: nil)
            }
            return heard.contains { isStop(text, heard: $0, asking: []) }
                ? CommandMatch(command: .stop, demotedBy: .interrogativeFrame) : nil
        }

        // `.sleep` is the whole utterance or nothing: "my son won't go to sleep" is a question
        // about a child, so there is no phrase to find inside a longer sentence (Plan ON).
        if command == .sleep {
            return AssistantSleepPhrases.isSleepCommand(text, language: sleepLanguage, names: sleepNames,
                                                        in: table)
                ? CommandMatch(command: .sleep, demotedBy: nil) : nil
        }

        var occurrences = 0
        var demotion: DemotionRule?

        for heard in table.heard(command.group, language: language) {
            let tokens = PhraseMatcher.units(text, unspaced: heard.isUnspaced)
            if PhraseMatcher.isWhole(tokens, of: heard.set.whole, names: thankedNames,
                                     unspaced: heard.isUnspaced) {
                return CommandMatch(command: command, demotedBy: nil)
            }
            let leadInEnd = Self.leadInEnd(in: tokens, heard: heard)

            for phrase in phrases(in: heard) {
                for range in PhraseMatcher.ranges(of: phrase, in: tokens, unspaced: heard.isUnspaced) {
                    // "I took a photo" opens with the command in some languages, and isn't it.
                    let rest = tokens[range.upperBound...]
                    if heard.set.notBefore.contains(where: {
                        rest.starts(with: PhraseMatcher.units($0, unspaced: heard.isUnspaced))
                    }) { continue }
                    occurrences += 1

                    // Rule A — interrogative frame (.photo and .goodbye).
                    if let leadInEnd, range.lowerBound >= leadInEnd {
                        demotion = demotion ?? .interrogativeFrame
                        continue
                    }

                    // Rule B — non-final close (.goodbye only; .photo takes legitimate objects, as
                    // in "take a picture of the sunset").
                    if command == .goodbye {
                        let trailing = Array(tokens[range.upperBound...])
                        if !PhraseMatcher.consists(trailing, of: heard.set.around, unspaced: heard.isUnspaced) {
                            demotion = demotion ?? .nonFinalClose
                            continue
                        }

                        // Rule C — a question about going somewhere.
                        let before = Array(tokens[..<range.lowerBound])
                        if heard.set.ambiguous.contains(phrase), heard.set.questionWords.contains(where: {
                            !PhraseMatcher.ranges(of: $0, in: before, unspaced: heard.isUnspaced).isEmpty
                        }) {
                            demotion = demotion ?? .questionAboutGoing
                            continue
                        }
                    }

                    // Survived the rules — the command stands regardless of other occurrences.
                    return CommandMatch(command: command, demotedBy: nil)
                }
            }
        }

        guard occurrences > 0 else { return nil }
        return CommandMatch(command: command, demotedBy: demotion)
    }

    /// Whether one language's stop phrases stop here, with `asking` the openings that would make the
    /// turn a question.
    private func isStop(_ text: String, heard: CommandPhrases.Heard, asking: [String]) -> Bool {
        PhraseMatcher.isWhole(PhraseMatcher.units(text, unspaced: heard.isUnspaced), of: heard.set.whole,
                              names: thankedNames, unspaced: heard.isUnspaced)
            || PhraseMatcher.containsStopPhrase(text, phrases: heard.set.phrases, position: .utteranceEdge,
                                                joinSuffixes: heard.set.joinedEndings,
                                                questionOpenings: asking, unspaced: heard.isUnspaced)
    }

    /// Token index just past a question lead-in at the start of the utterance, or `nil`.
    private static func leadInEnd(in tokens: [String], heard: CommandPhrases.Heard) -> Int? {
        for leadIn in heard.questionLeadIns {
            let needle = PhraseMatcher.units(leadIn, unspaced: heard.isUnspaced)
            if !needle.isEmpty, tokens.starts(with: needle) { return needle.count }
        }
        return nil
    }

    /// One language's phrases, with its thanks to the assistant by name.
    private func phrases(in heard: CommandPhrases.Heard) -> [String] {
        var phrases = heard.set.phrases
        for name in thankedNames {
            phrases += heard.set.thanks.map { "\($0) \(name)" }
            if heard.set.thanksMayFollowName { phrases += heard.set.thanks.map { "\(name) \($0)" } }
        }
        return phrases
    }

    private func allPhrases(for command: Command) -> [String] {
        table.heard(command.group, language: language).flatMap { phrases(in: $0) }
    }

    // MARK: - Stop, while the assistant is speaking

    /// Whether a transcript heard over the assistant's own speech tells it to stop: a stop word
    /// anywhere, alone or after one of the wake phrases.
    ///
    /// `.anywhere`, unlike `isStop`'s `.utteranceEdge`: this list is only "stop" and its wake-phrase
    /// forms, and a missed stop means the wearer cannot interrupt.
    static func interrupts(_ transcript: String, language: String, wakePhrases: [String],
                           table: CommandPhrases = .shipped) -> Bool {
        let names = spellings(of: wakePhrases + wakePhrases.map { $0.replacingOccurrences(of: "hey ", with: "") },
                              language: language)
        return table.heard(.interrupt, language: language).contains { heard in
            var phrases = heard.set.phrases
            if let stop = phrases.first { phrases += names.map { "\($0) \(stop)" } }
            return PhraseMatcher.isWhole(PhraseMatcher.units(transcript, unspaced: heard.isUnspaced),
                                         of: heard.set.whole, names: names, unspaced: heard.isUnspaced)
                || PhraseMatcher.containsStopPhrase(transcript, phrases: phrases, position: .anywhere,
                                                    joinSuffixes: heard.set.joinedEndings,
                                                    unspaced: heard.isUnspaced)
        }
    }

    // MARK: - Command recognition

    /// "stop" and friends — whole-token match at an utterance edge, so "stop the timer" and
    /// "please stop" both count, while "nonstop music" does not and "I need peace and quiet to
    /// concentrate" is answered rather than swallowed. Never demoted; see ``match(_:in:)``.
    func isStop(_ text: String) -> Bool {
        match(.stop, in: text)?.authorises == true
    }

    /// "goodbye" and friends — whole-token match, demoted when the sign-off doesn't end the
    /// utterance or sits inside a question.
    func isGoodbye(_ text: String) -> Bool {
        match(.goodbye, in: text)?.authorises == true
    }

    /// "go to sleep", said to the assistant and nothing else.
    func isSleep(_ text: String) -> Bool {
        match(.sleep, in: text)?.authorises == true
    }

    /// "take a picture" and friends — whole-token match, demoted inside a question frame.
    ///
    /// The false positive this closes matters more than the others: `"how do i take a photo with
    /// these glasses"` fired the shutter and wrote a JPEG. The camera is on someone's face and the
    /// person in front of it never agreed to be photographed.
    func isPhoto(_ text: String) -> Bool {
        match(.photo, in: text)?.authorises == true
    }

    /// "take a landscape photo", "take a photo in landscape": a photo command that asks for a
    /// landscape one (Plan PI).
    func isLandscapePhoto(_ text: String) -> Bool {
        isPhoto(text) && table.heard(.photoLandscape, language: language).contains { $0.isSaid(in: text) }
    }

    /// "take a photo and save it": a photo command with nothing in it to answer.
    func isPhotoToSave(_ text: String) -> Bool {
        isPhoto(text) && table.savesPhotoOnly(text, language: language)
    }

    // MARK: - Persona wake-prefix

    /// A persona and the phrases that activate it (its wake phrases + aliases).
    struct PersonaPhrases {
        let id: String
        let phrases: [String]
    }

    /// Result of finding a persona wake-prefix in a transcript.
    struct PersonaMatch: Equatable {
        /// The matched persona's id.
        let personaId: String
        /// The remaining query with the wake phrase stripped, or the original text if stripping
        /// left nothing usable.
        let query: String
    }

    /// Detect a persona wake phrase anywhere in `text` (prefix or contained) and return the matched
    /// persona plus the query with the phrase removed. Mirrors the Action-Button / push-to-talk
    /// path: "Hey Claude, what's the weather" → (claude, "what's the weather").
    func detectPersona(in text: String, personas: [PersonaPhrases]) -> PersonaMatch? {
        for persona in personas {
            for phrase in persona.phrases {
                // Keep the match's indices in the original transcript. Lowercasing can change
                // Unicode length, and trimming shifts offsets; neither string's indices are
                // safe to use when slicing `text`.
                guard let range = text.range(of: phrase, options: .caseInsensitive) else { continue }
                var query = String(text[range.upperBound...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: ","))
                    .trimmingCharacters(in: .whitespaces)
                if query.isEmpty { query = text }
                return PersonaMatch(personaId: persona.id, query: query)
            }
        }
        return nil
    }
}
