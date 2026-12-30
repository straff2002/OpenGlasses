import Foundation

/// Pure: which of the wearer's contextual notes some spoken words refer to.
///
/// Search takes a note that shares any word with the query, best match first. A delete is stricter:
/// a note must share most of the words, and every note that shares equally many is returned, so the
/// caller can tell one from several and ask instead of guessing.
enum PlaceNoteMatcher {

    /// The share of the query's words a note must have to be changed by it, as in
    /// `MemoryFactMatcher.changeShare`: one shared word out of two is not enough.
    static let changeShare = 2.0 / 3.0

    /// Words that say nothing about which note is meant.
    private static let stopwords: Set<String> = [
        "the", "and", "that", "this", "my", "me", "you", "your", "about", "what", "where", "when",
        "who", "how", "is", "are", "was", "were", "for", "with", "from", "it", "its", "of", "to",
        "in", "on", "at", "an", "or", "did", "do", "does", "have", "had", "please", "note", "notes",
    ]

    // MARK: - Matching

    /// Every note that shares a word with the query, most shared words first and then newest first.
    static func search(_ query: String, in notes: [ContextualNote]) -> [ContextualNote] {
        ranked(query, in: notes).map(\.note)
    }

    /// The notes a request to change one most plausibly means: those sharing the most words,
    /// provided that is at least `changeShare` of them.
    static func candidates(_ query: String, in notes: [ContextualNote]) -> [ContextualNote] {
        let ranked = ranked(query, in: notes)
        guard let best = ranked.first?.share, best >= changeShare - 1e-9 else { return [] }
        return ranked.filter { $0.share == best }.map(\.note)
    }

    private static func ranked(_ query: String,
                               in notes: [ContextualNote]) -> [(note: ContextualNote, share: Double)] {
        let queryWords = Set(words(query)).subtracting(stopwords)
        let texts = notes.map { (note: $0, text: folded(searchableText($0))) }
        if !queryWords.isEmpty {
            let hits = texts.compactMap { entry -> (note: ContextualNote, share: Double)? in
                let noteWords = words(entry.text)
                let count = queryWords.filter { matches($0, words: noteWords, text: entry.text) }.count
                return count == 0 ? nil : (entry.note, Double(count) / Double(queryWords.count))
            }
            if !hits.isEmpty {
                return hits.sorted {
                    $0.share == $1.share ? $0.note.createdAt > $1.note.createdAt : $0.share > $1.share
                }
            }
        }
        // No whole word matched: the query as it stands, inside a word ("market" in "Supermarket").
        let phrase = folded(query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return [] }
        return texts.filter { $0.text.contains(phrase) }
            .map { (note: $0.note, share: 1) }
            .sorted { $0.note.createdAt > $1.note.createdAt }
    }

    /// "cafe" finds "cafes" and "lives" finds "live", with no table of endings. A word of a script
    /// written without spaces is looked for anywhere, because where such words are cut depends on
    /// the text around them.
    private static func matches(_ word: String, words: [String], text: String) -> Bool {
        if isWrittenWithoutSpaces(word) { return text.contains(word) }
        return words.contains { other in
            other == word || (word.count >= 3 && other.hasPrefix(word))
                || (other.count >= 4 && word.hasPrefix(other))
        }
    }

    // MARK: - Words

    private static func searchableText(_ note: ContextualNote) -> String {
        ([note.content] + note.tags + [note.locationName].compactMap { $0 }).joined(separator: "\n")
    }

    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The words of a text, folded. Single letters are left out; single digits are kept ("gate 5").
    static func words(_ text: String) -> [String] {
        let text = folded(text)
        var words: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, _, _, _ in
            guard let word, word.count >= 2 || word.allSatisfy(\.isNumber) else { return }
            words.append(word)
        }
        return words
    }

    /// Chinese characters, kana, Thai, Lao, Khmer and Burmese.
    private static func isWrittenWithoutSpaces(_ word: String) -> Bool {
        word.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3040...0x30FF,
                 0x3400...0x4DBF, 0x4E00...0x9FFF, 0x20000...0x323AF:
                return true
            default:
                return false
            }
        }
    }
}
