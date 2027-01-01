import Foundation
import NaturalLanguage

/// Whether a text is te reo Māori.
///
/// Apple's language recogniser doesn't know Māori, and it doesn't say so: it names the nearest
/// language it does know, often with confidence ("Kei te pēhea koe?" is Dutch at 0.96, a Māori
/// weather reply Indonesian at 0.96). Anything acting on that answer picks the wrong voice, or tells
/// a model to reply in the wrong language. So whoever asks the recogniser asks here first.
///
/// Two things are read, and both must hold:
/// - **Spelling.** Māori has ten consonants (h k m n p r t w ng wh) and ends every syllable in a
///   vowel, so most words of any other language don't fit. Some may not: names are often English.
/// - **Small words.** "I hope we are here" fits the spelling, so some of the words must also be the
///   particles Māori sentences are built on, with or without their macrons.
///
/// Pure. Its close relatives (Cook Islands Māori, some Hawaiian) can pass too; the recogniser
/// doesn't know them either, so the answer "not Dutch" is right for them as well.
enum MaoriText {

    /// The ISO 639-1 code, as the recogniser would name the language if it knew it.
    static let languageCode = "mi"

    /// The fewest words worth reading. One word ("Kia", "ora") is a word of several languages.
    static let minimumWords = 2
    /// The share of words that must fit Māori spelling.
    static let minimumSpellingShare = 0.7
    /// The share of words that must be Māori particles.
    static let minimumParticleShare = 0.15

    static func isMaori(_ text: String) -> Bool {
        // Precomposed, so "ā" typed as "a" and a combining macron is one letter.
        let words = text.precomposedStringWithCanonicalMapping.lowercased()
            .split { !$0.isLetter }
        guard words.count >= minimumWords else { return false }
        let total = Double(words.count)
        guard Double(words.filter(fitsSpelling).count) / total >= minimumSpellingShare else { return false }
        let found = words.filter(isParticle)
        guard Double(found.count) / total >= minimumParticleShare else { return false }
        // "Te" is also Spanish, Italian and Dutch ("Te amo, mi amor"), so alone it needs a macron
        // or one of Māori's two-letter sounds beside it.
        return found.contains { $0 != "te" } || words.contains(where: hasMaoriLetters)
    }

    /// The language of `text` for anything that would ask the recogniser for its best guess:
    /// Māori when it is, else the recogniser's answer, with Malay told from Indonesian.
    static func dominantLanguageCode(of text: String) -> String? {
        if isMaori(text) { return languageCode }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage.map { RecognisedLanguage.settled($0.rawValue) }
    }

    // MARK: - Spelling

    private static let vowels: Set<Character> = ["a", "e", "i", "o", "u", "ā", "ē", "ī", "ō", "ū"]
    private static let consonants: Set<Character> = ["h", "k", "m", "n", "p", "r", "t", "w"]

    /// Whether `word` (lower case) is made of Māori syllables: an optional consonant, then a vowel.
    static func fitsSpelling(_ word: Substring) -> Bool {
        var needsVowel = false
        var previous: Character?
        for letter in word {
            if vowels.contains(letter) {
                needsVowel = false
            } else if needsVowel {
                // Only "ng" and "wh" are two letters for one sound.
                guard (previous == "n" && letter == "g") || (previous == "w" && letter == "h") else { return false }
            } else {
                guard consonants.contains(letter) else { return false }
                needsVowel = true
            }
            previous = letter
        }
        return !needsVowel
    }

    /// Whether `word` fits the spelling and has a macron, "ng" or "wh".
    private static func hasMaoriLetters(_ word: Substring) -> Bool {
        fitsSpelling(word)
            && (word.contains { "āēīōū".contains($0) } || word.contains("ng") || word.contains("wh"))
    }

    // MARK: - Small words

    /// Left out on purpose: "i", "a", "o", "e", "he", "me", "no", "to", "ana" and "ora", which are
    /// words of other languages too ("Ora nota" is Italian).
    private static let particles: Set<Substring> = [
        "te", "ngā", "nga", "ka", "ko", "ki", "kei", "kua", "kia", "koe", "au", "ahau", "tō", "mō", "nō", "nā",
        "tēnei", "tenei", "tēnā", "tena", "tērā", "ēnei", "enei", "rā", "aha", "āe", "kāore", "kaore", "kāo",
        "engari", "hoki", "atu", "mai", "anō", "tōna", "tōku", "tāku", "taku", "tāu", "koutou", "tātou", "mātou",
        "rātou", "rānei", "ranei", "hea", "pēhea", "pehea", "wai",
    ]

    private static func isParticle(_ word: Substring) -> Bool {
        particles.contains(word) || (word.hasPrefix("whaka") && fitsSpelling(word))
    }
}
