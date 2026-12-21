import CryptoKit
import Foundation

/// The key a candidate is stored under (Plan NZ P0). Pure and deterministic across launches, so
/// the same list imported twice resolves to the same keys and writes nothing new.
///
/// - A "Label: value" line keeps its label as the key and the rest as the value
///   ("Shop hours: Tuesday to Saturday" → `shop hours` = "Tuesday to Saturday").
/// - Any other line is stored whole, under its category and a short digest of its words
///   (`work (1a2b3c4d)`). The digest is SHA-256 of the normalised words, never `hashValue`, which
///   changes from one launch to the next.
///
/// Keys are lower-cased with single spaces, the form `SemanticMemoryStore` stores them in, so a
/// key's length here is its length in the store's character budget.
enum ImportCandidateKeyer {

    struct Fact: Equatable, Sendable {
        let key: String
        let value: String
    }

    /// The category used when a line had none.
    static let uncategorised = "imported"

    /// The key and value a candidate would be stored as, before any collision with a fact already
    /// held is resolved (`distinctKey`).
    static func fact(for candidate: ImportCandidate) -> Fact {
        if let labelled = label(in: candidate.text) {
            return Fact(key: labelled.label, value: labelled.value)
        }
        let category = candidate.category.map(keyForm) ?? ""
        let prefix = category.isEmpty ? uncategorised : category
        return Fact(key: "\(prefix) (\(digest(candidate.text)))", value: candidate.text)
    }

    /// A key for `fact` that holds no other value in `taken` (key → value): the fact's own key when
    /// it is free or already holds this value, otherwise the key with a digest of the value, and
    /// then a counter. An import never overwrites a fact: a key already in use for something else
    /// gets a new key instead.
    static func distinctKey(for fact: Fact, taken: [String: String]) -> String {
        func free(_ key: String) -> Bool { taken[key] == nil || taken[key] == fact.value }
        if free(fact.key) { return fact.key }
        let valueDigest = digest(fact.value)
        let alternative = "\(fact.key) (\(valueDigest))"
        if free(alternative) { return alternative }
        var counter = 2
        while counter < 1_000 {
            let next = "\(fact.key) (\(valueDigest) \(counter))"
            if free(next) { return next }
            counter += 1
        }
        return "\(fact.key) (\(valueDigest) \(counter))"
    }

    /// The first eight hex digits of SHA-256 over the text's normalised words
    /// (`MemoryTombstone.normalise`), so case and punctuation do not change it.
    static func digest(_ text: String) -> String {
        let hash = SHA256.hash(data: Data(MemoryTombstone.normalise(text).utf8))
        return hash.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - "Label: value"

    /// A short label before the first colon, then a space, then a value. A label is at most four
    /// words and 32 characters, starts with a letter, and holds only letters, digits, spaces and
    /// `-` `'` `&` `/`, so a time ("10:30"), an address ("https://…") or a sentence with a colon
    /// in it is not read as one.
    static func label(in text: String) -> (label: String, value: String)? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let rawLabel = text[..<colon].trimmingCharacters(in: .whitespaces)
        let afterColon = text[text.index(after: colon)...]
        guard let first = afterColon.first, first.isWhitespace else { return nil }
        let value = afterColon.trimmingCharacters(in: .whitespaces)
        let words = rawLabel.split(whereSeparator: \.isWhitespace)
        guard !value.isEmpty, value.contains(where: { $0.isLetter || $0.isNumber }),
              rawLabel.count <= 32, (1...4).contains(words.count),
              rawLabel.first?.isLetter == true,
              rawLabel.allSatisfy({ $0.isLetter || $0.isNumber || $0.isWhitespace || "-'&/’".contains($0) })
        else { return nil }
        return (keyForm(rawLabel), value)
    }

    /// Lower-cased, whitespace collapsed to single spaces.
    static func keyForm(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
