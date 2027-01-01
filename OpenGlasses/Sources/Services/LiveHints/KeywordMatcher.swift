import Foundation

/// The on-keyword mode's ear for the wearer's trigger words (Plan MO §2).
///
/// The wearer lists words or names; when one is said, by anyone, it fires. Whole words only, with
/// case and diacritics ignored, so "cart" never fires inside "cartridge" and "Müller" fires on
/// "muller". A trigger of several words ("price list") fires when they are said together, in that
/// order. A word that fired is held for `HintLimits.keywordHold` seconds so a topic that keeps
/// coming up puts one card on the lens, not one per sentence.
///
/// Not every script sets a word off by spaces:
/// - **Han and kana** are matched a character at a time inside the run, so "保証" fires in
///   "保証期間はどうですか". A katakana word is the exception: it ends where the script changes, so
///   "カート" (cart) does not fire inside "カートリッジ" (cartridge). The cost is a katakana compound,
///   which is a word of its own here as a German one is.
/// - **Thai** is matched a character at a time too, a vowel or tone mark staying with its consonant.
///   So a short keyword also fires inside a longer word.
/// - **Korean** keeps its spaces but writes a particle onto the word, so the last word of a keyword
///   may carry one ("보증이", "보증은"). Anything else after it makes another word: "보증서".
/// - **A change of script ends a word**, so "R-410A" fires in "冷媒はR-410Aを使います" and in
///   "R-410A를".
///
/// Pure apart from its own hold state; the clock is the `at` passed to `match`.
struct KeywordMatcher: Equatable {

    /// The wearer's keywords as they typed them, without blanks or folded repeats.
    let keywords: [String]
    private let folded: [[Unit]]
    private var firedAt: [String: Date] = [:]

    init(keywords: [String]) {
        var seen = Set<String>()
        var kept: [String] = []
        var folded: [[Unit]] = []
        for keyword in keywords {
            let units = Self.units(keyword)
            guard !units.isEmpty, seen.insert(Self.key(units)).inserted else { continue }
            kept.append(keyword.trimmingCharacters(in: .whitespacesAndNewlines))
            folded.append(units)
        }
        self.keywords = kept
        self.folded = folded
    }

    var isEmpty: Bool { keywords.isEmpty }

    /// The keywords `text` says that are not being held, in the order the text first says them.
    /// Each one returned is held from `now`.
    mutating func match(_ text: String, at now: Date) -> [String] {
        let units = Self.units(text)
        guard !units.isEmpty else { return [] }
        var hits: [(position: Int, index: Int)] = []
        for (index, keyword) in folded.enumerated() {
            guard let position = Self.firstPosition(of: keyword, in: units) else { continue }
            if let fired = firedAt[Self.key(keyword)],
               now.timeIntervalSince(fired) < HintLimits.keywordHold - HintLimits.timeTolerance {
                continue
            }
            hits.append((position, index))
        }
        hits.sort { $0.position == $1.position ? $0.index < $1.index : $0.position < $1.position }
        for hit in hits { firedAt[Self.key(folded[hit.index])] = now }
        return hits.map { keywords[$0.index] }
    }

    /// Whether `text` says any of the keywords, held or not. Holds nothing.
    func isSaid(in text: String) -> Bool {
        guard !isEmpty else { return false }
        let units = Self.units(text)
        return folded.contains { Self.firstPosition(of: $0, in: units) != nil }
    }

    /// Forget every hold (a new session).
    mutating func reset() { firedAt.removeAll() }

    /// This matcher with `keyword` added ("hint me about …", P2), every hold kept. A blank or a
    /// folded repeat adds nothing.
    func adding(_ keyword: String) -> KeywordMatcher {
        var matcher = KeywordMatcher(keywords: keywords + [keyword])
        matcher.firedAt = firedAt
        return matcher
    }

    /// Where `phrase` first occurs in `units`, said together and in order.
    private static func firstPosition(of phrase: [Unit], in units: [Unit]) -> Int? {
        guard !phrase.isEmpty, phrase.count <= units.count else { return nil }
        return (0...(units.count - phrase.count)).first { says(phrase, in: units, at: $0) }
    }

    private static func says(_ phrase: [Unit], in units: [Unit], at start: Int) -> Bool {
        let last = phrase.count - 1
        for (offset, wanted) in phrase.enumerated() {
            let said = units[start + offset]
            guard said.text == wanted.text || (offset == last && said.isWithParticles(wanted)) else { return false }
            // "価格表" is not said by "価格、表". A keyword typed "価格 表" is said by either.
            if offset > 0, wanted.isJoined, !said.isJoined { return false }
        }
        // A katakana word has to start and end where the katakana does.
        if phrase[0].script == .katakana, start > 0, units[start].isJoined,
           units[start - 1].script == .katakana { return false }
        let next = start + phrase.count
        if phrase[last].script == .katakana, next < units.count, units[next].isJoined,
           units[next].script == .katakana { return false }
        return true
    }

    // MARK: - Units

    /// How a character's script sets one word off from the next.
    private enum Script: Equatable {
        case han, hiragana, katakana, thai
        /// Korean: spaces between words, particles written onto them.
        case hangul
        /// Every other script, and everything that is not a letter.
        case other

        /// Written without spaces, so read a character at a time.
        var isUnspaced: Bool { [.han, .hiragana, .katakana, .thai].contains(self) }

        /// `previous` is the script of the character before: "ー" draws out whatever it follows.
        init(_ character: Character, after previous: Script) {
            guard let value = character.unicodeScalars.first?.value else { self = .other; return }
            switch value {
            case 0x30FC: self = previous.isUnspaced ? previous : .katakana
            case 0x3041...0x3096, 0x309D...0x309F: self = .hiragana
            case 0x30A1...0x30FA, 0x30FD...0x30FF, 0x31F0...0x31FF: self = .katakana
            case 0x3005, 0x3007, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: self = .han
            case 0xAC00...0xD7A3: self = .hangul
            case 0x0E01...0x0E3A, 0x0E40...0x0E4E: self = .thai
            default: self = .other
            }
        }
    }

    /// What is compared: a folded word, or one Han, kana or Thai character.
    private struct Unit: Equatable {
        let text: String
        let script: Script
        /// Han, kana or Thai written straight after another of them, with no space or mark between them.
        let isJoined: Bool

        /// Whether this is the Korean word `stem` with nothing but particles after it.
        func isWithParticles(_ stem: Unit) -> Bool {
            guard script == .hangul, stem.script == .hangul, text.hasPrefix(stem.text) else { return false }
            return KoreanParticles.areAll(text.dropFirst(stem.text.count), after: stem.text.last)
        }
    }

    /// `text` in the order it is said. Text with no Han, kana or Hangul comes back as exactly
    /// `HintText.words`; full-width letters and half-width katakana are read as the usual ones.
    private static func units(_ text: String) -> [Unit] {
        let plain = text.folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
        var units: [Unit] = []
        var run = ""
        var runScript = Script.other
        var previous = Script.other
        func closeRun() {
            units += HintText.words(run).map { Unit(text: $0, script: runScript, isJoined: false) }
            run = ""
        }
        for character in plain {
            let script = Script(character, after: previous)
            if script.isUnspaced {
                closeRun()
                units.append(Unit(text: String(character), script: script, isJoined: previous.isUnspaced))
            } else {
                if script != runScript {
                    closeRun()
                    runScript = script
                }
                run.append(character)
            }
            previous = script
        }
        closeRun()
        return units
    }

    /// The units as one string, the same for two keywords that fire on the same words.
    private static func key(_ units: [Unit]) -> String {
        units.map { $0.isJoined ? $0.text : " " + $0.text }.joined()
    }
}

/// The particles and polite endings of "to be" that Korean writes onto a noun.
///
/// Many come in two forms, one after a consonant and one after a vowel ("보증이", "차가"), and only
/// the right one counts: "차이" (a difference) is not "차" (a car) with a particle.
private enum KoreanParticles {
    private static let afterEither = [
        "의", "에", "에서", "에게", "에게서", "한테", "한테서", "께", "께서", "도", "만", "까지", "부터", "보다",
        "처럼", "마다", "밖에", "조차", "마저", "대로", "뿐", "하고", "요",
        "입니다", "입니까", "인가요", "인데", "인데요", "인지",
    ]
    private static let afterConsonant = [
        "이", "은", "을", "과", "이랑", "이나", "이란", "이라는", "이라고", "이라도", "이에요", "이야", "이죠",
    ]
    private static let afterVowel = [
        "가", "는", "를", "와", "랑", "나", "란", "라는", "라고", "라도", "예요", "죠",
    ]

    /// Whether `rest` is one or more particles ("에서는" is two), each in the form that follows
    /// what comes before it.
    static func areAll(_ rest: Substring, after stem: Character?) -> Bool {
        guard !rest.isEmpty, let ending = finalConsonant(of: stem) else { return false }
        var allowed = afterEither
        switch ending {
        case 0: allowed += afterVowel + ["로"]
        case rieul: allowed += afterConsonant + ["로"]
        default: allowed += afterConsonant + ["으로"]
        }
        return allowed.contains { particle in
            guard rest.hasPrefix(particle) else { return false }
            let left = rest.dropFirst(particle.count)
            return left.isEmpty || areAll(left, after: particle.last)
        }
    }

    /// ㄹ, which takes "로" where the other consonants take "으로".
    private static let rieul: UInt32 = 8

    /// The number of the consonant a Hangul syllable ends in, 0 for none.
    private static func finalConsonant(of syllable: Character?) -> UInt32? {
        guard let value = syllable?.unicodeScalars.first?.value, (0xAC00...0xD7A3).contains(value) else { return nil }
        return (value - 0xAC00) % 28
    }
}
