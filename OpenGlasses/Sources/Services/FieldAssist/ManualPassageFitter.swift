import Foundation

/// Fits the manual passages a search found into the room a small model has (Plan MP P0). Pure.
///
/// Passages are kept in the search's order, whole, for as long as they fit. The first that doesn't
/// is cut at the end of a sentence and nothing after it is used: a lower-ranked passage never takes
/// the place of a better one because it is shorter. What was cut and left out is reported, so the
/// caller can say the manual has more or hand the question on.
///
/// The room is measured, never estimated: `count` is given every chosen passage at once, as the
/// model will be, because a tokenizer's counts for two texts don't add up to its count for both.
enum ManualPassageFitter {

    struct Passage: Equatable, Sendable {
        /// What a reading cites it by (`ManualReading.passage`).
        let id: String
        let text: String
        /// Kept whole or left out, never cut: a table row's sentence, or a warning.
        let keepsWhole: Bool

        init(id: String, text: String, keepsWhole: Bool = false) {
            self.id = id
            self.text = text
            self.keepsWhole = keepsWhole
        }
    }

    struct Fit: Equatable, Sendable {
        /// In the order given. Only the last can be cut, and it then ends in an ellipsis.
        let passages: [Passage]
        /// The passage that was cut, when one was.
        let cutID: String?
        /// The passages with nothing kept, in the order given.
        let droppedIDs: [String]
        /// What `count` gave for `passages`; 0 when none are kept.
        let tokens: Int

        var isComplete: Bool { cutID == nil && droppedIDs.isEmpty }
    }

    /// - Parameters:
    ///   - passages: best first.
    ///   - budget: the most `count` may give for the passages kept.
    ///   - count: the tokens the passages take together, as the model will be given them.
    static func fit(_ passages: [Passage], budget: Int, count: ([Passage]) throws -> Int) rethrows -> Fit {
        var kept: [Passage] = []
        var tokens = 0
        for (index, passage) in passages.enumerated() {
            let whole = try count(kept + [passage])
            if whole <= budget {
                kept.append(passage)
                tokens = whole
                continue
            }
            var cutID: String?
            if !passage.keepsWhole {
                // The longest first. A count can't be relied on to shrink evenly, so each is measured.
                for end in sentenceEnds(in: passage.text).reversed() {
                    let shorter = Passage(id: passage.id, text: String(passage.text[..<end]) + " \u{2026}")
                    let taken = try count(kept + [shorter])
                    guard taken <= budget else { continue }
                    kept.append(shorter)
                    tokens = taken
                    cutID = passage.id
                    break
                }
            }
            let dropped = passages[(index + (cutID == nil ? 0 : 1))...].map(\.id)
            return Fit(passages: kept, cutID: cutID, droppedIDs: dropped, tokens: tokens)
        }
        return Fit(passages: kept, cutID: nil, droppedIDs: [], tokens: tokens)
    }

    // MARK: - Where a passage may be cut

    /// Where a sentence ends and another begins, in order, the end of the text aside.
    ///
    /// Missing one only cuts more. A false one could leave a value without its unit or a limit
    /// without its condition, so anything doubtful isn't one:
    /// - a full stop, question or exclamation mark counts only before a capital, after white space;
    /// - not after a short form ("No. 4", "Fig. A", "0.5 in. Maximum"), or after a single letter
    ///   ("w.c. Do not");
    /// - a line break alone never counts, since a PDF breaks lines inside sentences;
    /// - nothing inside a table counts, so a table is never cut between or within its rows.
    static func sentenceEnds(in text: String) -> [String.Index] {
        let range = NSRange(text.startIndex..., in: text)
        return boundary.matches(in: text, range: range).compactMap { match -> String.Index? in
            guard let end = Range(match.range, in: text)?.upperBound, end < text.endIndex else { return nil }
            let before = text[..<end]
            let line = before.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
            let restOfLine = text[end...].prefix { $0 != "\n" }
            guard !line.contains("|"), !restOfLine.contains("|") else { return nil }
            return endsInShortForm(before) ? nil : end
        }
    }

    /// A Western mark, with any closing bracket or quotation mark, before white space and a capital
    /// (past an opening bracket or quotation mark). A Chinese or Japanese one needs neither.
    private static let boundary = try! NSRegularExpression(
        pattern: #"[.!?][)\]"'”’]*(?=\s+["'(\[“‘]?\p{Lu})|[。！？][」』）]*"#)

    private static func endsInShortForm(_ text: Substring) -> Bool {
        guard text.last == "." else { return false }
        let body = text.dropLast()
        let start = body.lastIndex { !$0.isLetter }.map { body.index(after: $0) } ?? body.startIndex
        let word = body[start...]
        return word.count == 1 || shortForms.contains(word.lowercased())
    }

    private static let shortForms: Set<String> = [
        "no", "nos", "fig", "figs", "eq", "ref", "sec", "ch", "vol", "pt", "pg", "pp", "para", "art", "app", "ed", "rev",
        "approx", "max", "min", "nom", "dia", "temp", "qty", "vs", "etc", "incl", "excl", "cf", "al", "mr", "mrs", "ms",
        "dr", "st", "co", "corp", "inc", "ltd", "dept", "model", "ser",
        "in", "ft", "yd", "lb", "lbs", "oz", "gal", "qt", "psi", "psig", "hr", "hrs", "sq", "cu", "deg", "amp", "amps",
    ]
}
