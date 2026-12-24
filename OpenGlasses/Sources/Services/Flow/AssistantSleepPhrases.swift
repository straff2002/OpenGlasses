import Foundation

/// "Go to sleep" and "wake up" in each language the app is offered in (Plan ON), keyed by the
/// recogniser's language, not the app's. Pure. The phrases are `CommandPhrases`' `sleep` and
/// `wakeUp` groups; this reads them and matches the command.
///
/// English is accepted beside every other language. A language with no phrases must never lock
/// anyone out: any wake phrase wakes the app there (`wakePhrases(forLanguage:)` is nil).
enum AssistantSleepPhrases {

    struct PhraseSet: Equatable, Sendable {
        /// The whole command, once the polite words and the assistant's name are taken off.
        let sleep: [String]
        /// What must follow the wake phrase. The first is the one shown and spoken to the wearer.
        let wake: [String]
        /// Words allowed around the sleep command.
        let polite: [String]
        /// Whether the script puts no space between words, so phrases are compared by character.
        var unspaced = false
    }

    /// Every language with a row, by language code.
    static let sets: [String: PhraseSet] = CommandPhrases.shipped.rows.keys.reduce(into: [:]) {
        $0[$1] = AssistantSleepPhrases.set(forLanguage: $1)
    }

    private static let everywherePolite = ["ok", "okay", "hey"]

    static func languageCode(_ identifier: String) -> String {
        CommandPhrases.languageCode(identifier)
    }

    /// This language's phrases, or nil unless it has both the words to sleep and the words to wake.
    static func set(forLanguage identifier: String,
                    in table: CommandPhrases = .shipped) -> PhraseSet? {
        guard let sleep = table.own(.sleep, language: identifier),
              let wake = table.own(.wakeUp, language: identifier) else { return nil }
        return PhraseSet(sleep: sleep.set.phrases, wake: wake.set.phrases,
                         polite: sleep.set.around, unspaced: sleep.isUnspaced)
    }

    /// What may follow the wake phrase in this language, the language's own first, or nil when the
    /// table has none and any wake phrase must be enough.
    static func wakePhrases(forLanguage identifier: String) -> [String]? {
        guard let own = set(forLanguage: identifier) else { return nil }
        let english = set(forLanguage: "en")?.wake ?? []
        return own.wake + english.filter { !own.wake.contains($0) }
    }

    /// The words the wearer is told to say after the wake phrase, or nil when the wake phrase is
    /// enough on its own.
    static func spokenWakePhrase(forLanguage identifier: String) -> String? {
        set(forLanguage: identifier)?.wake.first
    }

    // MARK: - The command

    /// Whether the whole of `text` tells the assistant to go to sleep. Polite words and the
    /// assistant's names may sit on either side; anything else makes it ordinary speech.
    static func isSleepCommand(_ text: String, language: String, names: [String],
                               in table: CommandPhrases = .shipped) -> Bool {
        if languageCode(language) != "en", let own = set(forLanguage: language, in: table),
           isSleepCommand(text, set: own, names: names) { return true }
        guard let english = set(forLanguage: "en", in: table) else { return false }
        return isSleepCommand(text, set: english, names: names)
    }

    private static func isSleepCommand(_ text: String, set: PhraseSet, names: [String]) -> Bool {
        let units = { (phrase: String) in self.units(phrase, unspaced: set.unspaced) }
        let commands = Set(set.sleep.map { units($0).joined() })
        let around = (set.polite + everywherePolite + names).map(units).filter { !$0.isEmpty }
        // A word can be polite and start a command too ("ね" and "ねて"), so every way of taking
        // the words off is tried, each remainder once.
        let said = units(text)
        var toTry = [0..<said.count]
        var tried: Set<Range<Int>> = []
        while let range = toTry.popLast() {
            guard !range.isEmpty, tried.insert(range).inserted else { continue }
            let rest = said[range]
            // Joined, because recognisers differ on spacing: "잠 자" and "잠자" are the same words.
            if commands.contains(rest.joined()) { return true }
            for words in around {
                if rest.starts(with: words) {
                    toTry.append((range.lowerBound + words.count)..<range.upperBound)
                }
                if rest.count >= words.count, rest.suffix(words.count).elementsEqual(words) {
                    toTry.append(range.lowerBound..<(range.upperBound - words.count))
                }
            }
        }
        return false
    }

    /// Words, or characters where words are not spaced, folded so case and accents don't matter.
    private static func units(_ text: String, unspaced: Bool) -> [String] {
        let tokens = foldedTokens(text)
        return unspaced ? tokens.joined().map(String.init) : tokens
    }

    static func foldedTokens(_ text: String) -> [String] {
        PhraseMatcher.tokenize(text.replacingOccurrences(of: "’", with: "'")).map(folded)
    }

    static func folded(_ token: String) -> String {
        token.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
