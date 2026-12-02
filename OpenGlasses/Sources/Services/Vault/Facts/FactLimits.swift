import Foundation

/// What the prose round a table says that could limit its values (Plan MV P1). "Valid 0–7,500 ft"
/// under a pressure table is as much a part of each value as its row, and no fact carries it. Pure.
///
/// Nothing here decides whether a limit applies. Every sentence with a number in it, or a word that
/// sets a limit or a condition, is given word for word with its units written out, and anything
/// else in the section is said to be there. So a limit in words this doesn't know is still never
/// hidden: the technician hears that the section says more.
struct FactLimits: Equatable {

    /// The sentences given with each of the table's values, in the order printed.
    let sentences: [String]
    /// The section says something else as well.
    let hasMore: Bool
    /// Whether the prose round the table was read at all (Plan MV P2). A table in an imported
    /// manual has none read: its page's extracted text runs the table's own cells into the prose,
    /// so no sentence there can be told for certain to be about it. Its values then say so,
    /// rather than seem to have no limits.
    var wasRead = true

    static let nothing = FactLimits(sentences: [], hasMore: false)
    /// A manual's table, whose prose wasn't read (Plan MV P2).
    static let unread = FactLimits(sentences: [], hasMore: false, wasRead: false)

    var isEmpty: Bool { sentences.isEmpty && !hasMore && wasRead }

    /// What is said after the value, or nil when the prose says nothing.
    var spoken: String? {
        guard wasRead else { return Self.unreadLine }
        var parts: [String] = []
        if !sentences.isEmpty { parts.append("The manual also says: " + sentences.joined(separator: " ")) }
        if hasMore { parts.append(sentences.isEmpty ? "That section has notes I haven't read out." : "It has other notes there too.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Said after a value whose table's prose wasn't read: never "no limits", only that nobody
    /// looked.
    static let unreadLine = "I haven't read the manual's text round that table, so check its page for any limits."

    /// The limits in `sections`' prose, outermost first: the section a table is in, and those round
    /// it, since a limit at the top of a file covers everything under it.
    static func reading(_ sections: [CoreMarkdown.Section], vocabulary: FactVocabulary) -> FactLimits {
        var kept: [String] = []
        var hasMore = false
        for sentence in sections.flatMap({ sentences($0.prose, vocabulary: vocabulary) }) {
            if isLimiting(sentence) {
                if !kept.contains(sentence) { kept.append(sentence) }
            } else {
                hasMore = true
            }
        }
        return FactLimits(sentences: kept, hasMore: hasMore)
    }

    private static let listMark = try! NSRegularExpression(pattern: #"^(?:[-*+]\s+|\d{1,2}[.)]\s+)"#)

    /// The prose as sentences, written out. A line that continues a paragraph is part of it; a list
    /// item and a line after a blank one start afresh.
    private static func sentences(_ lines: [String], vocabulary: FactVocabulary) -> [String] {
        var blocks: [String] = []
        var isOpen = false
        for line in lines {
            let range = NSRange(line.startIndex..., in: line)
            let mark = listMark.firstMatch(in: line, range: range)
            if line.isEmpty {
                isOpen = false
            } else if isOpen, mark == nil, !line.hasPrefix("|") {
                blocks[blocks.count - 1] += " " + line
            } else {
                blocks.append(mark.flatMap { Range($0.range, in: line) }.map { String(line[$0.upperBound...]) } ?? line)
                isOpen = true
            }
        }
        return blocks.flatMap { CardBuilder.sentences(vocabulary.spelledOut($0)) }.map(FactText.sentence)
    }

    /// Page references are where something is printed, not a limit on it.
    private static let pageReference = try! NSRegularExpression(
        pattern: #"\bpages?\s+\d+(?:\s*[\x{2013}-]\s*\d+)?|\b(?:TABLES?|FIGURES?)\s+\d+(?:\s*[\x{2013}-]\s*\d+)?"#)
    private static let number = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}.])\d[\d.,]*(?![\p{L}\p{N}])"#)

    static func isLimiting(_ sentence: String) -> Bool {
        let bare = pageReference.stringByReplacingMatches(
            in: sentence, range: NSRange(sentence.startIndex..., in: sentence), withTemplate: " ")
        if number.firstMatch(in: bare, range: NSRange(bare.startIndex..., in: bare)) != nil { return true }
        return FactText.words(bare).contains { limitingWords.contains($0.key) }
    }

    private static let limitingWords: Set<String> = Set([
        "valid", "invalid", "only", "except", "excluding", "unless", "until", "not", "never", "no", "none", "cannot",
        "must", "above", "below", "over", "under", "between", "within", "beyond", "outside", "minimum", "maximum",
        "least", "most", "more", "less", "before", "after", "during", "while", "when", "if", "where", "with", "without",
        "depending", "depends", "apply", "applies", "require", "requires", "required", "altitude", "elevation",
        "first", "second", "warning", "caution", "danger", "do",
    ].map(FactText.phraseKey))
}
