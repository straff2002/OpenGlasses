import Foundation

/// Pure: which saved things a spoken name means. "Garage remote" finds "spare garage remote";
/// "the keys" finds "keys"; "keys" with car keys and house keys saved finds both, and the caller
/// says both rather than choosing.
///
/// Whole words only, apart from a plural: a prefix match would have "car" find "cardigan", and a
/// wrong place told with confidence is worse than none.
enum ObjectNameMatcher {

    /// How closely a saved name matches what was asked for, closest first.
    enum Closeness: Int, Comparable {
        /// The same words, whatever the article or plural: "the keys" and "key".
        case same
        /// The saved name says more than was asked: "garage remote" and "spare garage remote".
        case fuller
        /// The saved name says less than was asked: "spare keys" and "keys". It may well be a
        /// different thing, so it is only ever offered as the closest there is.
        case looser

        static func < (lhs: Closeness, rhs: Closeness) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    static func closeness(of saved: String, to asked: String) -> Closeness? {
        let askedWords = words(asked), savedWords = words(saved)
        guard !askedWords.isEmpty, !savedWords.isEmpty else { return nil }
        let savedHasAll = contains(askedWords, in: savedWords)
        let askedHasAll = contains(savedWords, in: askedWords)
        if savedHasAll, askedHasAll { return .same }
        if savedHasAll { return .fuller }
        if askedHasAll { return .looser }
        // Chinese, Japanese and Thai write a phrase without spaces, so there it is one long word.
        guard isWrittenWithoutSpaces(asked) else { return nil }
        let askedText = askedWords.joined(), savedText = savedWords.joined()
        if savedText.contains(askedText) { return .fuller }
        if askedText.contains(savedText) { return .looser }
        return nil
    }

    /// Every item at the closest level any of them reaches, in the order given.
    static func closest<Item>(to asked: String, in items: [Item],
                              name: (Item) -> String) -> (closeness: Closeness, items: [Item])? {
        let scored = items.compactMap { item in closeness(of: name(item), to: asked).map { ($0, item) } }
        guard let best = scored.map(\.0).min() else { return nil }
        return (best, scored.filter { $0.0 == best }.map(\.1))
    }

    /// The items a whole question is about ("where is the garage remote"): those with the most of
    /// their own words in it, and at least half. For a question no one has picked the name out of.
    static func mentioned<Item>(in question: String, items: [Item], name: (Item) -> String) -> [Item] {
        let asked = words(question)
        let scored: [(Double, Item)] = items.compactMap { item in
            let own = words(name(item))
            guard !own.isEmpty else { return nil }
            let shared = own.filter { word in asked.contains { isSameWord($0, word) } }.count
            let share = Double(shared) / Double(own.count)
            return share >= 0.5 ? (share, item) : nil
        }
        guard let best = scored.map(\.0).max() else { return [] }
        return scored.filter { $0.0 == best }.map(\.1)
    }

    // MARK: - Words

    /// Words that say whose or which, not what. English only: other languages' articles stay, and
    /// at worst make a name less close.
    private static let determiners: Set<String> = ["the", "a", "an", "my", "our", "your", "some"]

    static func words(_ text: String) -> [String] {
        let all = MemoryTombstone.normalise(text.folding(options: [.diacriticInsensitive], locale: nil))
            .split(separator: " ")
            .map(String.init)
            // What is left of "Sam's".
            .filter { $0 != "s" }
        let telling = all.filter { !determiners.contains($0) }
        return telling.isEmpty ? all : telling
    }

    private static func contains(_ needed: [String], in words: [String]) -> Bool {
        needed.allSatisfy { need in words.contains { isSameWord($0, need) } }
    }

    static func isSameWord(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        guard short.count >= 3 else { return false }
        if long == short + "s" || long == short + "es" { return true }
        return short.hasSuffix("y") && long == String(short.dropLast()) + "ies"
    }

    private static func isWrittenWithoutSpaces(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x0E00...0x0E7F,   // Thai
                 0x3040...0x30FF,   // Hiragana and Katakana
                 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:   // Han
                return true
            default:
                return false
            }
        }
    }
}

/// Pure: what the wearer's other saved facts say about where a thing is. "Remember that the spare
/// keys are in the kitchen drawer" is kept as a fact, not in `ObjectMemoryStore`, so looking for a
/// thing in only one of the two would deny knowing it.
enum ObjectFactFinder {

    /// Facts and saved places the wearer would recognise as an answer. Health stays out: it is read
    /// aloud only when asked about. The assistant's own diary and notes stay out too.
    static func searchable(_ facts: [MemoryFact]) -> [MemoryFact] {
        facts.filter { fact in
            guard fact.group != .health else { return false }
            return fact.id.store == .semantic || fact.id.store == .savedPlace
        }
    }

    /// Facts *about* the thing (its words are in "spare keys" of "spare keys: kitchen drawer"), or
    /// failing those, facts that mention it anywhere. Newest first.
    static func facts(about name: String, in facts: [MemoryFact]) -> [MemoryFact] {
        let pool = searchable(facts).sorted { $0.createdAt > $1.createdAt }
        let headed = self.headed(name, in: pool)
        return headed.isEmpty ? pool.filter { isAnswer($0.text, to: name) } : headed
    }

    /// Facts about the thing kept after `date`: it may have been moved since it was put away.
    static func facts(about name: String, in facts: [MemoryFact], after date: Date) -> [MemoryFact] {
        headed(name, in: searchable(facts).sorted { $0.createdAt > $1.createdAt })
            .filter { $0.createdAt > date }
    }

    private static func headed(_ name: String, in pool: [MemoryFact]) -> [MemoryFact] {
        pool.filter { fact in
            guard let colon = fact.text.firstIndex(of: ":") else { return false }
            return isAnswer(String(fact.text[..<colon]), to: name)
        }
    }

    private static func isAnswer(_ text: String, to name: String) -> Bool {
        guard let closeness = ObjectNameMatcher.closeness(of: text, to: name) else { return false }
        return closeness != .looser
    }
}
