import Foundation

/// Te reo Māori names and words in an English reply, said as Māori rather than as English.
///
/// An English voice reads Whangārei as "wang-gerry" and Taupō as "tor-po". Māori spelling is regular,
/// so once a word is known to be Māori its sounds follow from its letters. Each voice is told them in
/// the form it takes: phonetic letters (IPA) where its maker documents them, else the word with the
/// letters English misreads changed ("Fangāray"). Only what the voice is handed changes. Transcripts, captions and the
/// lens keep the written word, and a text with no Māori in it comes back exactly as it was.
///
/// A word is Māori when it has a macron and fits Māori spelling, or when `MaoriWordList` has it. Most
/// English words that fit the spelling ("more", "take", "here") are neither. Nothing changes in a
/// reply written in another language, Māori included: these are sounds for an English voice.
///
/// Pure. The sounds are approximations made from English ones, and need a fluent speaker's ear.
enum MaoriPronunciation {

    /// For the live voices, which take words of instruction and nothing else.
    static let liveVoiceInstruction = """
    Say te reo Māori names and words (Whangārei, Taupō, Kia ora) with Māori pronunciation, not as \
    English, and write them with their macrons.
    """

    /// How a voice is told the sounds.
    enum Style: Equatable {
        /// The word, with only the letters English misreads changed: "Tōpō", "Fangāray".
        case respelled
        /// IPA between slashes: /ˈtəʊpɔː/.
        case slashedIPA
        /// IPA between slashes and quotation marks, as Murf writes it.
        case quotedIPA
        /// The word with its macrons, for a voice that speaks Māori itself.
        case macrons
    }

    /// The form for each voice. ElevenLabs takes IPA on other models than the one the app uses. The
    /// iOS voice takes it too, but broke words up when it did ("Taupō" came out as "to the board").
    static func style(for engine: TTSEngine) -> Style {
        switch engine {
        case .murf: return .quotedIPA
        case .inworld, .xai: return .slashedIPA
        case .openAI: return .macrons
        case .system, .elevenLabs, .gemini, .neutts, .kokoro: return .respelled
        }
    }

    // MARK: - Entry points

    /// The copy of `text` to hand `engine`.
    static func spokenForm(of text: String, for engine: TTSEngine,
                           appLanguage: String = Config.preferredLanguageCode) -> String {
        spokenForm(of: text, style: style(for: engine), appLanguage: appLanguage)
    }

    static func spokenForm(of text: String, style: Style, appLanguage: String = "en") -> String {
        let found = englishReplyWords(in: text, appLanguage: appLanguage)
        guard !found.isEmpty else { return text }
        let result = NSMutableString(string: text)
        // From the end, so each range still refers to the original string.
        for word in found.reversed() { result.replaceCharacters(in: word.range, with: word.written(style)) }
        return result as String
    }

    // MARK: - Finding the words

    struct Word: Equatable {
        /// In UTF-16 units, with any plural or possessive "s".
        let range: NSRange
        /// As it should be written, macrons included, in lower case. May carry a `·`.
        let spelling: String
        /// "", "s", "'s" or "’s".
        let ending: String
        let capitalised: Bool
    }

    private struct Token {
        let range: NSRange
        let key: String
        let capitalised: Bool
        /// The macroned spelling, when the word has one and fits.
        let macroned: String?
        let ending: String
    }

    private static let macrons: [Character: Character] = ["ā": "a", "ē": "e", "ī": "i", "ō": "o", "ū": "u"]
    private static let doubled: [(String, String)] = [("aa", "ā"), ("ee", "ē"), ("ii", "ī"), ("oo", "ō"), ("uu", "ū")]

    /// Lower case, without macrons or the list's own mark.
    private static func folded(_ word: String) -> String {
        String(word.lowercased().filter { $0 != "·" }.map { macrons[$0] ?? $0 })
    }

    /// A run of letters, with the possessive it carries. Not part of a name with digits or an
    /// underscore in it, and not the end of a French "aujourd'hui".
    private static let wordPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{M}\p{N}_@#]|\p{L}['’])([\p{L}\p{M}]+)(['’]s)?(?![\p{L}\p{M}\p{N}_]|['’]\p{L})"#)

    private static func table(_ words: String) -> [String: String] {
        Dictionary(words.split(separator: " ").map { entry in
            let spelling = entry.lowercased()
            return (folded(spelling), spelling)
        }, uniquingKeysWith: { first, _ in first })
    }

    private static let words = table(MaoriWordList.words)
    private static let lowercaseWords = table(MaoriWordList.lowercaseWords)
    private static let names = table(MaoriWordList.names)
    /// Each phrase's spellings, by its first folded word, longest first.
    private static let phrases: [String: [[String]]] = {
        let split = MaoriWordList.phrases.map { phrase in
            phrase.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
        }
        return Dictionary(grouping: split.sorted { $0.count > $1.count }, by: { folded($0[0]) })
    }()

    /// Words that start this way are Māori whether listed or not; no English word does.
    private static let prefixes = ["whaka", "whanga", "whare"]
    /// The word after one of these is the rest of an iwi's name.
    private static let iwiOpenings: Set<String> = ["ngati", "kati"]
    /// Small words that belong to the Māori word they stand in front of.
    private static let articles: Set<String> = ["te", "nga"]
    /// Small words joined by hyphens inside a longer name: Te Whanganui-a-Tara.
    private static let joiners: Set<String> = ["a", "o", "i", "te", "nga"]

    /// The Māori words in `text`, in order, when the rest of it is English.
    static func englishReplyWords(in text: String, appLanguage: String) -> [Word] {
        let found = words(in: text)
        guard !found.isEmpty else { return [] }
        // The language of everything else: the recogniser doesn't know Māori and takes it for Dutch
        // or Indonesian. Too little left to tell means the app's own language.
        let rest = NSMutableString(string: text)
        for word in found.reversed() { rest.deleteCharacters(in: word.range) }
        let language = TextToSpeechService.confidentLanguage(of: rest as String) ?? appLanguage
        return language == "en" || language.hasPrefix("en-") ? found : []
    }

    /// The Māori words in `text`, whatever the rest is.
    static func words(in text: String) -> [Word] {
        let source = text as NSString
        let tokens = wordPattern.matches(in: text, range: NSRange(location: 0, length: source.length))
            .map { token(source, $0) }
        var spellings = [String?](repeating: nil, count: tokens.count)

        for index in tokens.indices {
            for phrase in phrases[tokens[index].key] ?? [] where index + phrase.count <= tokens.count {
                let end = index + phrase.count
                guard (index + 1..<end).allSatisfy({ folded(phrase[$0 - index]) == tokens[$0].key
                    && gap(source, tokens[$0 - 1], tokens[$0]).isJoined }) else { continue }
                for (offset, spelling) in phrase.enumerated() { spellings[index + offset] = spelling }
                break
            }
            if spellings[index] == nil { spellings[index] = spelling(of: tokens[index]) }
        }
        for index in tokens.indices.dropFirst() where spellings[index] == nil {
            let previous = tokens[index - 1]
            guard let opening = spellings[index - 1], iwiOpenings.contains(folded(opening)), tokens[index].capitalised,
                  gap(source, previous, tokens[index]) == .space,
                  MaoriSyllable.syllables(of: tokens[index].key) != nil else { continue }
            spellings[index] = tokens[index].key
        }
        for index in tokens.indices.dropLast().reversed()
        where spellings[index] == nil && spellings[index + 1] != nil && articles.contains(tokens[index].key)
            && gap(source, tokens[index], tokens[index + 1]).isJoined {
            spellings[index] = tokens[index].key == "nga" ? "ngā" : "te"
        }
        for index in tokens.indices.dropFirst().dropLast()
        where spellings[index] == nil && spellings[index - 1] != nil && spellings[index + 1] != nil
            && joiners.contains(tokens[index].key)
            && gap(source, tokens[index - 1], tokens[index]) == .hyphen
            && gap(source, tokens[index], tokens[index + 1]) == .hyphen {
            spellings[index] = tokens[index].key
        }

        return zip(tokens, spellings).compactMap { token, spelling in
            spelling.map { Word(range: token.range, spelling: $0, ending: token.ending, capitalised: token.capitalised) }
        }
    }

    private static func token(_ source: NSString, _ match: NSTextCheckingResult) -> Token {
        // Precomposed, so "a" and a combining macron are one letter.
        let written = source.substring(with: match.range(at: 1)).precomposedStringWithCanonicalMapping
        let possessive = match.range(at: 2)
        var word = written.lowercased()
        var ending = possessive.location == NSNotFound ? "" : source.substring(with: possessive)
        // No Māori word ends in "s", so one is an English plural.
        if ending.isEmpty, word.hasSuffix("s"), word.count > 3 {
            word.removeLast()
            ending = "s"
        }
        let macroned = word.count > 1 && word.contains(where: { macrons[$0] != nil })
            && MaoriSyllable.syllables(of: word) != nil ? word : nil
        return Token(range: match.range, key: folded(word), capitalised: written.first?.isUppercase == true,
                     macroned: macroned, ending: ending)
    }

    private static func spelling(of token: Token) -> String? {
        if let macroned = token.macroned { return macroned }
        // A name takes no plural "s": "Porous" is not the iwi Ngāti Porou.
        let canBeName = token.capitalised && token.ending != "s"
        func listed(_ key: String) -> String? {
            words[key] ?? (canBeName ? names[key] : nil) ?? (token.capitalised ? nil : lowercaseWords[key])
        }
        if let spelling = listed(token.key) { return spelling }
        // "Maaori", "Whaanau": long vowels written twice, as Waikato does.
        let single = doubled.reduce(token.key) { $0.replacingOccurrences(of: $1.0, with: String($1.0.prefix(1))) }
        if single != token.key, let spelling = listed(single) { return spelling }
        return prefixes.contains(where: token.key.hasPrefix) && MaoriSyllable.syllables(of: token.key) != nil
            ? token.key : nil
    }

    private enum Gap: Equatable {
        case space, hyphen, other
        var isJoined: Bool { self != .other }
    }

    private static func gap(_ source: NSString, _ left: Token, _ right: Token) -> Gap {
        let start = NSMaxRange(left.range)
        // "Kia's ora" is not a greeting.
        guard left.ending.isEmpty else { return .other }
        switch source.substring(with: NSRange(location: start, length: right.range.location - start)) {
        case " ", "\u{00A0}": return .space
        case "-", "\u{2011}": return .hyphen
        default: return .other
        }
    }
}

// MARK: - Writing the sounds

extension MaoriPronunciation.Word {

    /// The word's syllables, with the exceptions the list names.
    private var syllables: [MaoriSyllable] {
        MaoriSyllable.syllables(of: MaoriWordList.respelled[spelling] ?? spelling) ?? []
    }

    var ipa: String { MaoriSyllable.ipa(syllables) + (ending.isEmpty ? "" : "z") }

    func written(_ style: MaoriPronunciation.Style) -> String {
        switch style {
        case .slashedIPA: return "/\(ipa)/"
        case .quotedIPA: return "\"/\(ipa)/\""
        case .respelled: return cased(MaoriWordList.spokenLetters[spelling] ?? MaoriSyllable.respelling(syllables)) + ending
        case .macrons: return cased(spelling.replacingOccurrences(of: "·", with: "")) + ending
        }
    }

    private func cased(_ word: String) -> String {
        capitalised ? word.prefix(1).uppercased() + word.dropFirst() : word
    }
}

/// One Māori syllable: an optional consonant and a vowel, or two vowels said as one.
struct MaoriSyllable: Equatable {
    let consonant: String
    /// "a", "ā" or a pair such as "au", without its macron when it is a pair.
    let vowel: String
    /// The vowel as the word has it, macron and all.
    let written: String
    /// The first syllable after a `·`.
    var opensPart = false

    private static let long: [String: String] = ["ā": "a", "ē": "e", "ī": "i", "ō": "o", "ū": "u"]
    private static let short: Set<Character> = ["a", "e", "i", "o", "u"]
    private static let pairs: Set<String> = ["ai", "ae", "ao", "au", "ei", "oi", "ou"]
    /// A long first vowel still runs into these: Ngāi, Māori. Not "āu", which keeps its "ah": pāua.
    private static let longPairs: Set<String> = ["āi", "āe", "āo"]

    /// `word` (lower case) as syllables, or nil when it doesn't fit Māori spelling.
    static func syllables(of word: String) -> [MaoriSyllable]? {
        let letters = Array(word)
        var result: [MaoriSyllable] = []
        var index = 0
        var opensPart = false
        while index < letters.count {
            if letters[index] == "·" {
                opensPart = true
                index += 1
                continue
            }
            var consonant = ""
            let two = String(letters[index...].prefix(2))
            if two == "ng" || two == "wh" {
                consonant = two
            } else if "hkmnprtw".contains(letters[index]) {
                consonant = String(letters[index])
            }
            index += consonant.count
            guard index < letters.count else { return nil }
            var vowel = String(letters[index])
            guard short.contains(letters[index]) || long[vowel] != nil else { return nil }
            let start = index
            index += 1
            if index < letters.count {
                let pair = vowel + String(letters[index])
                if pair.first == pair.last, let macroned = long.first(where: { $0.value == vowel })?.key {
                    vowel = macroned
                    index += 1
                } else if pairs.contains(pair) {
                    vowel = pair
                    index += 1
                } else if longPairs.contains(pair) {
                    vowel = "a" + String(letters[index])
                    index += 1
                }
            }
            result.append(MaoriSyllable(consonant: consonant, vowel: vowel,
                                        written: String(letters[start..<index]), opensPart: opensPart))
            opensPart = false
        }
        return result.isEmpty ? nil : result
    }

    /// The stressed syllable, by a simplified rule: the first long vowel that doesn't end the word,
    /// else the first pair that doesn't, else the first of the last four.
    private static func stressed(_ syllables: [MaoriSyllable]) -> Int {
        let start = syllables.lastIndex(where: \.opensPart) ?? 0
        let inner = syllables[start...].dropLast()
        return inner.firstIndex { long[$0.vowel] != nil } ?? inner.firstIndex { $0.vowel.count > 1 }
            ?? max(start, syllables.count - 4)
    }

    // MARK: IPA

    /// English sounds only, the "r" included. An English voice can drop a symbol it doesn't have
    /// without a word: most iOS voices do that with the tapped ɾ.
    private static let ipaVowels = [
        "a": "ʌ", "ā": "ɑː", "e": "ɛ", "ē": "ɛː", "i": "i", "ī": "iː", "o": "ɔ", "ō": "ɔː", "u": "u", "ū": "uː",
        "ai": "aɪ", "ae": "aɪ", "ao": "aʊ", "au": "əʊ", "ei": "eɪ", "oi": "ɔɪ", "ou": "əʊ",
    ]

    static func ipa(_ syllables: [MaoriSyllable]) -> String {
        let stress = stressed(syllables)
        return syllables.enumerated().map { index, syllable in
            let consonant = ["wh": "f", "ng": "ŋ", "r": "ɹ"][syllable.consonant] ?? syllable.consonant
            return (index == stress && syllables.count > 1 ? "ˈ" : "") + consonant + (ipaVowels[syllable.vowel] ?? "")
        }.joined()
    }

    // MARK: Changed letters

    /// The word as written but for the letters English misreads, so a voice still says it in one
    /// flow. Spelled out by syllables ("Fahng-ah-ray") it came out in pieces.
    static func respelling(_ syllables: [MaoriSyllable]) -> String {
        syllables.enumerated().map { index, syllable in
            let consonant: String
            switch syllable.consonant {
            case "wh": consonant = "f"
            // English never starts a word with "ng": "Ngāi" was read as "in gay".
            case "ng" where index == 0: consonant = "n"
            default: consonant = syllable.consonant
            }
            let isLast = index == syllables.count - 1
            let vowel: String
            switch syllable.vowel {
            case "au", "ou": vowel = "ō"
            case "ei": vowel = "ay"
            case "ai" where isLast, "ae" where isLast: vowel = "igh"
            // Silent otherwise: "rohe" was read as "row". A word of one syllable is "te".
            case "e" where isLast && !consonant.isEmpty, "ē" where isLast && !consonant.isEmpty:
                vowel = index == 0 ? "eh" : "ay"
            default: vowel = syllable.written
            }
            // "Rotoiti" would be read with "oi" in the middle.
            return (syllable.opensPart && consonant.isEmpty ? "-" : "") + consonant + vowel
        }.joined()
    }
}
