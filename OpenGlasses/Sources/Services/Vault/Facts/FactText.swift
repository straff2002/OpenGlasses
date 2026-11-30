import Foundation

/// How the fact reader and the fact resolver split text into words (Plan MV P0), so a heading, a
/// lookup's argument and a technician's turn are all compared the same way. Pure.
enum FactText {

    /// One word, as written and as compared.
    struct Word: Equatable {
        let raw: String
        /// Lower-cased, without its apostrophes; a plural as its singular.
        let key: String

        var hasDigit: Bool { raw.contains(where: \.isNumber) }
    }

    /// A model, a number or a fraction stays one word with its hyphens, slashes and points
    /// ("-090XV36C/48C", "1/2", "0.30"), leading hyphen included. Commas, brackets, quotes, colons
    /// and full stops separate. Any other sign is a word of its own — a dash between two models is
    /// a range, and a sign nobody can place must not be read past.
    private static let wordPattern = try! NSRegularExpression(
        pattern: #"-?[\p{L}\p{N}]+(?:[.,/\-][\p{L}\p{N}]+)*|[^\s\p{L}\p{N},;:()\[\]"“”.!?…/]"#)

    static func words(_ text: String) -> [Word] {
        let folded = text.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
        let ns = folded as NSString
        return wordPattern.matches(in: folded, range: NSRange(location: 0, length: ns.length))
            .flatMap { match -> [Word] in
                let raw = ns.substring(with: match.range)
                guard !raw.contains(where: \.isNumber) else { return [Word(raw: raw, key: key(raw))] }
                // Ordinary words joined by a hyphen or a slash are words of their own: "low-fire",
                // "LP/propane". A sign by itself stays as it is.
                guard raw.contains(where: \.isLetter) else { return [Word(raw: raw, key: raw)] }
                return raw.split(whereSeparator: { "-/.,".contains($0) })
                    .map { Word(raw: String($0), key: key(String($0))) }
            }
    }

    /// A turn's words: the same, without the dashes speech and typing punctuate with.
    static func turnWords(_ text: String) -> [Word] {
        words(text).filter { !["-", "\u{2013}", "\u{2014}"].contains($0.raw) }
    }

    /// A phrase as it is looked up: its words' keys, joined by single spaces.
    static func phraseKey(_ text: String) -> String { words(text).map(\.key).joined(separator: " ") }

    private static func key(_ raw: String) -> String {
        let lower = raw.lowercased()
        guard lower.count > 3, lower.hasSuffix("s"), !lower.hasSuffix("ss"), lower.allSatisfy(\.isLetter) else {
            return lower
        }
        return String(lower.dropLast())
    }

    /// `text` with its first letter upper-cased, the rest as it is.
    static func capitalised(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// `text` as a sentence: trimmed, and ended when it is not.
    static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, !".!?".contains(last) else { return trimmed }
        return trimmed + "."
    }

    /// "A", "A and B", "A, B and C".
    static func list(_ items: [String], joiner: String = "and") -> String {
        guard items.count > 1, let last = items.last else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " \(joiner) " + last
    }
}
