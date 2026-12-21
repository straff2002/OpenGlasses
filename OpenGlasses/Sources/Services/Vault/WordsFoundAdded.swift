import Foundation

/// How much of a page one reading got, and how much it wrote that isn't there (Plan MA §1, P4,
/// P7). The two counts that need no reading order: a reading that put every word of the page in a
/// different order still found them all.
///
/// Both readings are split at whitespace, each word case-folded and trimmed of the punctuation at
/// its ends ("Valve," and "valve" are one word; "3.15" and "R-410A" keep their inner marks), and
/// counted with multiplicity: a word printed three times and read twice was found twice.
///
/// - **Found** is the sum over words of the smaller of the two counts, over the reference's word
///   total: how much of the page came through.
/// - **Added** is the sum of how far each word's count in the reading under test exceeds the
///   reference's, over the test reading's word total: how much of the output isn't on the page.
///
/// Empty readings are defined rather than divided by zero: an empty reference has nothing to find,
/// so `found` is 1; an empty test reading wrote nothing, so `added` is 0. Against a text layer the
/// text layer is the reference; against another reader neither side is truth, and a caller prints
/// both directions.
///
/// Pure: Foundation only, no text kept beyond the counts. Shared by the Mac bench, P4 and P7.
struct WordsFoundAdded: Equatable, Sendable {
    /// Words in the reference reading, counted with multiplicity.
    let referenceWords: Int
    /// Words in the reading under test, counted with multiplicity.
    let testWords: Int
    /// Σ over words of min(reference count, test count).
    let foundWords: Int
    /// Σ over words of max(0, test count − reference count).
    let addedWords: Int

    init(reference: String, test: String) {
        let ref = Self.counts(of: reference)
        let tested = Self.counts(of: test)
        referenceWords = ref.values.reduce(0, +)
        testWords = tested.values.reduce(0, +)
        foundWords = ref.reduce(0) { $0 + min($1.value, tested[$1.key] ?? 0) }
        addedWords = tested.reduce(0) { $0 + max(0, $1.value - (ref[$1.key] ?? 0)) }
    }

    /// The share of the reference's words the test reading found, 0–1; 1 for an empty reference.
    var found: Double {
        referenceWords == 0 ? 1 : Double(foundWords) / Double(referenceWords)
    }

    /// The share of the test reading's words that aren't in the reference, 0–1; 0 for an empty
    /// test reading.
    var added: Double {
        testWords == 0 ? 0 : Double(addedWords) / Double(testWords)
    }

    /// A reading's words, normalised: split at whitespace, case-folded, trimmed of punctuation at
    /// both ends; a word that was only punctuation ("—", "-") is dropped.
    static func words(in text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).compactMap { piece in
            let word = String(piece)
                .trimmingCharacters(in: .punctuationCharacters)
                .folding(options: [.caseInsensitive], locale: nil)
            return word.isEmpty ? nil : word
        }
    }

    private static func counts(of text: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        for word in words(in: text) { counts[word, default: 0] += 1 }
        return counts
    }
}
