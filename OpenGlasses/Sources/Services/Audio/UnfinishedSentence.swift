import Foundation

/// Plan CU P2: whether the words heard so far clearly stop in the middle of a sentence: "send this
/// to Max and", "what's the", "remind me to um", or a trailing comma.
///
/// `EndOfTurnPolicy` uses it to wait longer after the wearer goes quiet, and for nothing else. It is
/// not a test of whether a sentence is complete, which can't be answered from a prefix ("what's the
/// weather" may or may not go on) and which the plan rejects as a reason to end a turn. So a false
/// here means "nothing to say", never "finished".
///
/// The lists hold only words that rarely end what somebody says. Left out on purpose:
/// - words that end ordinary commands and questions: "turn it on", "I think so", "the one I'm
///   looking at"; German "mach das Licht aus"; "oder?" as a German tag question; Spanish and
///   Portuguese "para", which is also "stop";
/// - languages with no list, where nothing changes. Japanese, Korean, Turkish and Hindi put the
///   joining word or the verb last, so a last-word list would not carry over to them.
///
/// Pure.
enum UnfinishedSentence {

    /// - Parameter language: the recogniser's language or locale ("en", "fr-CA", "pt_BR"); nil when
    ///   it isn't known, which answers false.
    static func endsMidThought(_ transcript: String, language: String?) -> Bool {
        guard let words = language.flatMap(wordList(for:)) else { return false }
        let heard = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = heard.last else { return false }
        if last == "," { return true }
        // The recogniser heard a question or an exclamation, which is a finished one.
        if last == "?" || last == "!" { return false }

        // A full stop says less: recognisers put one after any pause ("Send this to Max and.").
        let sentence = heard.trimmingCharacters(in: CharacterSet(charactersIn: ".… "))
            .components(separatedBy: CharacterSet(charactersIn: ".?!")).last ?? ""
        let spoken = sentence.replacingOccurrences(of: "\u{2019}", with: "'").split(whereSeparator: \.isWhitespace)
        guard let word = spoken.last else { return false }
        // A capital on its own is a letter's name ("vitamin A", "opción Y"), not the word.
        if word.count == 1, word.first?.isUppercase == true { return false }

        let ending = word.lowercased()
        if words.joining.contains(ending) { return true }
        guard words.joiningOutsideQuestions.contains(ending) else { return false }
        // "What's this made of", "tell me who I'm talking to": the question word came first, so the
        // preposition may well be the end.
        return !spoken.contains { heardWord in
            heardWord.lowercased().split(separator: "'").first.map { words.questions.contains(String($0)) } ?? false
        }
    }

    // MARK: - Words

    struct Words: Sendable {
        /// Conjunctions, articles, prepositions and fillers that something has to follow.
        let joining: Set<String>
        /// Prepositions that end a question in this language but hardly anything else.
        var joiningOutsideQuestions: Set<String> = []
        var questions: Set<String> = []
    }

    static func wordList(for language: String) -> Words? {
        let code = language.prefix { $0 != "-" && $0 != "_" }.lowercased()
        return lists[code]
    }

    /// Accents count: Italian "e" joins and "è" is a verb, French "ou" joins and "où" asks.
    static let lists: [String: Words] = [
        "en": Words(
            joining: ["and", "or", "but", "because", "if", "than",
                      "the", "a", "an", "my", "your", "our", "their", "its",
                      "um", "umm", "uh", "uhm", "er", "erm"],
            joiningOutsideQuestions: ["to", "of", "with", "from", "for", "into"],
            questions: ["what", "who", "whom", "whose", "where", "which", "how"]),
        "fr": Words(joining: ["et", "ou", "mais", "que", "parce",
                              "le", "la", "les", "de", "du", "des", "au", "aux", "à", "dans", "sur", "chez",
                              "ma", "mes", "ta", "tes", "sa", "ses", "notre", "votre", "euh", "heu"]),
        "es": Words(joining: ["y", "o", "pero", "porque", "que",
                              "el", "la", "los", "las", "un", "de", "del", "al", "en", "con", "por", "sin",
                              "su", "sus", "tus", "mis", "em", "ehm"]),
        "de": Words(joining: ["und", "aber", "weil", "dass", "wenn", "sondern",
                              "im", "am", "zum", "zur", "vom", "beim", "für", "von", "äh", "ähm"]),
        "it": Words(joining: ["e", "o", "ma", "che", "se",
                              "il", "lo", "la", "gli", "le", "un", "di", "del", "dello", "della", "dei", "degli",
                              "delle", "in", "con", "per", "da", "dal", "dalla", "al", "allo", "alla", "agli",
                              "alle", "nel", "nella", "sul", "sulla", "ehm"]),
        "pt": Words(joining: ["e", "ou", "mas",
                              "o", "a", "os", "as", "de", "do", "da", "dos", "das", "em", "no", "na", "nas",
                              "ao", "aos", "com", "por", "pra", "ahn"]),
        "nl": Words(joining: ["en", "of", "omdat", "want", "als",
                              "de", "te", "met", "mijn", "eh", "ehm", "uh", "uhm"]),
    ]
}
