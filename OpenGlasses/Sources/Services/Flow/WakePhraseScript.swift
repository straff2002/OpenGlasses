import Foundation

/// The spellings a non-Latin recogniser can give a Latin wake phrase.
///
/// The wake-word listener runs in the wearer's language so that "stop", the wake phrase and a
/// sentence spoken over a reply are all heard in the one recogniser. A Korean phone therefore
/// listens with a Korean recogniser, and a Korean recogniser never writes "avenkin": it writes the
/// sound it heard in Hangul, "아벤킨". The matcher compares whole tokens, so until a tester typed
/// that spelling into the alternatives list by hand, the shipped wake phrase could not wake the app
/// on a Korean phone at all — the first thing a tester in Seoul reported (2026-10-09).
///
/// This generates those spellings with the system's own transliteration tables, per word, in every
/// mix of Latin and transliterated words: a recogniser writes an acronym it knows in Latin inside
/// an otherwise-Hangul sentence ("헤이 GPT"). The results are added as alternatives of the phrase
/// they came from, and as contextual strings so the recogniser is nudged towards writing them.
///
/// Hebrew has its own letter table (`hebrewSpellings`): the system's writes vowel points and leaves
/// out the opening alef, which no recogniser does.
///
/// Japanese is spelled too, and matched inside the unspaced run its recogniser writes
/// (`WakePhraseMatcher.embeddedMatch`). Chinese has no Latin-to-Han table; a wearer types the Han
/// spelling as an alternative and the same embedded matching finds it.
enum WakePhraseScript {

    /// How many words of a phrase take part in the Latin/transliterated mix. Beyond this the
    /// combinations grow past what a wake phrase needs.
    static let mixedWordLimit = 3

    /// The transliteration for a script code (`SpeechLocaleResolver.scriptCode(of:)`), or `nil`
    /// for Latin and for scripts the system has no Latin-to-script table for (Han).
    static func transform(forScriptCode code: String?) -> StringTransform? {
        switch code {
        case "Hang", "Kore": return .latinToHangul
        case "Jpan", "Kana", "Hira": return .latinToKatakana
        case "Cyrl": return .latinToCyrillic
        case "Grek": return .latinToGreek
        case "Arab": return .latinToArabic
        case "Hebr": return .latinToHebrew
        case "Thai": return .latinToThai
        default: return nil
        }
    }

    /// Every spelling of `phrase` a recogniser writing `scriptCode` might produce, other than the
    /// phrase itself. Empty for Latin, for an unknown script, and for a phrase with no Latin
    /// letters (the wearer already typed it in the recogniser's script).
    static func transliterations(of phrase: String, scriptCode: String?) -> [String] {
        guard let transform = transform(forScriptCode: scriptCode) else { return [] }
        let words = PhraseMatcher.tokenize(phrase)
        guard !words.isEmpty, words.contains(where: hasLatinLetters) else { return [] }

        // Each word's spellings: the Latin one, and the transliterated ones when they differ.
        let spellings: [[String]] = words.enumerated().map { index, word in
            guard index < mixedWordLimit, hasLatinLetters(word) else { return [word] }
            if transform == .latinToHebrew { return hebrewSpellings(word) + [word] }
            guard let other = word.applyingTransform(transform, reverse: false)?.lowercased(),
                  !other.isEmpty, other != word else { return [word] }
            // Transliterated spellings first, the Latin word last, so the fully transliterated
            // phrase leads the list.
            return kanaSpellings(other) + [word]
        }

        var out: [String] = []
        var seen: Set<String> = [words.joined(separator: " ")]
        for combination in cartesian(spellings) {
            let candidate = combination.joined(separator: " ")
            if seen.insert(candidate).inserted { out.append(candidate) }
        }
        return out
    }

    /// `transliterations(of:scriptCode:)` over a list, in order, without duplicates.
    static func transliterations(of phrases: [String], scriptCode: String?) -> [String] {
        var seen = Set<String>()
        return phrases.flatMap { transliterations(of: $0, scriptCode: scriptCode) }
            .filter { seen.insert($0).inserted }
    }

    /// The system's Latin-to-Katakana table spells a "v" with the obsolete ヷヸヹヺ, which no
    /// recogniser writes. A recogniser writes the plain voiced kana (アベンジャーズ for Avengers)
    /// or the ヴ form (ヴェ); both are offered, the plain one first.
    static let obsoleteKana: [Character: (plain: String, voiced: String)] = [
        "ヷ": ("バ", "ヴァ"), "ヸ": ("ビ", "ヴィ"), "ヹ": ("ベ", "ヴェ"), "ヺ": ("ボ", "ヴォ"),
    ]

    static func kanaSpellings(_ text: String) -> [String] {
        guard text.contains(where: { obsoleteKana[$0] != nil }) else { return [text] }
        let plain = String(text.flatMap { obsoleteKana[$0]?.plain ?? String($0) })
        let voiced = String(text.flatMap { obsoleteKana[$0]?.voiced ?? String($0) })
        return [plain, voiced]
    }

    // MARK: - Hebrew

    /// Greetings said before a name, as Hebrew writes them.
    private static let hebrewGreetings: [String: [String]] = [
        "hey": ["היי", "הי"], "hi": ["היי", "הי"], "ok": ["אוקיי", "אוקי"], "okay": ["אוקיי", "אוקי"],
    ]

    /// Two letters written as one sound. A word that opens with a vowel takes an alef first.
    private static let hebrewPairs: [String: (text: String, isVowel: Bool)] = [
        "sh": ("ש", false), "ch": ("צ'", false), "th": ("ת", false), "ph": ("פ", false), "ck": ("ק", false),
        "oo": ("ו", true), "ou": ("ו", true), "au": ("ו", true), "ee": ("י", true),
        "ai": ("יי", true), "ay": ("יי", true), "ey": ("יי", true),
    ]

    /// One letter at a time. "v" is left as it is here: Hebrew writes it two ways.
    private static let hebrewConsonants: [Character: String] = [
        "b": "ב", "c": "ק", "d": "ד", "f": "פ", "g": "ג", "h": "ה", "j": "ג'", "k": "ק", "l": "ל",
        "m": "מ", "n": "נ", "p": "פ", "q": "ק", "r": "ר", "s": "ס", "t": "ט", "v": "v", "w": "וו",
        "x": "קס", "z": "ז",
    ]

    private static let hebrewFinals: [Character: Character] = ["מ": "ם", "נ": "ן", "צ": "ץ"]

    /// A Latin word as Hebrew spells a foreign name: no vowel points, "a" and "e" unwritten inside
    /// the word, "i" as yod, "o" and "u" as vav. "avenkin" gives אבנקין and אוונקין. Written from
    /// the spelling rules, not from what a recogniser was seen to write.
    static func hebrewSpellings(_ word: String) -> [String] {
        if let known = hebrewGreetings[word] { return known }
        let letters = Array(word.folding(options: .diacriticInsensitive, locale: nil))
        var spelled = ""
        var index = 0
        while index < letters.count {
            let atStart = index == 0
            if index + 1 < letters.count, let pair = hebrewPairs[String(letters[index...(index + 1)])] {
                spelled += (atStart && pair.isVowel ? "א" : "") + pair.text
                index += 2
                continue
            }
            let letter = letters[index]
            let atEnd = index == letters.count - 1
            let isRepeat = !atStart && letters[index - 1] == letter
            index += 1
            if let consonant = hebrewConsonants[letter] {
                // A doubled consonant is written once.
                if !isRepeat { spelled += consonant }
                continue
            }
            switch letter {
            case "a": spelled += atStart ? "א" : (atEnd ? "ה" : "")
            case "e": spelled += atStart ? "א" : ""
            case "i": spelled += atStart ? "אי" : "י"
            case "y": spelled += "י"
            case "o", "u": spelled += atStart ? "או" : "ו"
            default: spelled.append(letter)
            }
        }
        if spelled.count > 1, let last = spelled.last, let closing = hebrewFinals[last] {
            spelled = String(spelled.dropLast()) + String(closing)
        }
        guard spelled.contains("v") else { return [spelled] }
        return ["ב", "וו"].map { spelled.replacingOccurrences(of: "v", with: $0) }
    }

    static func hasLatinLetters(_ word: String) -> Bool {
        word.unicodeScalars.contains { scalar in
            scalar.properties.isAlphabetic && (scalar.value < 0x250 || (0x1E00...0x1EFF).contains(scalar.value))
        }
    }

    /// Every combination, in the order of the options: the first option of every word leads.
    private static func cartesian(_ lists: [[String]]) -> [[String]] {
        lists.reduce([[]]) { acc, options in
            options.flatMap { option in acc.map { $0 + [option] } }
        }
    }
}
