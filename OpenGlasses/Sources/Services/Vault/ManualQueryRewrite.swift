import Foundation

/// A short, manual-worded search query a cloud model writes for a spoken question, searched
/// **instead of** the question in the turn's manual passage block (Plan NY P2, the owner's decision
/// of 2026-12-08). Pure: the prompt, the reading of the model's reply and the guard that decides
/// whether the reply may stand in. The call itself is `ManualQueryRewriteStep`'s, in the app.
///
/// Why it stands in rather than joins: on the spoken copy of the answer keys, a rewrite searched
/// beside the question and judged on the question's words gained nothing (29 of 60 at hit@4 either
/// way); the same rewrite searched in its place, with the evidence gate reading it too, reached 45
/// of 60, the written wording's figure. The loss is in what the search and the gate are given, so
/// both read the rewrite.
///
/// Why it is short: a longer restatement that kept every particular was measured too, and it let
/// out-of-scope questions through (52 and 54 of 107 refused, against 63 and 57 with no rewrite). The
/// prompt asks for three to six words, and `standIn` refuses anything over `maximumWords`.
///
/// **A turn that names an exact thing is never reworded.** A clause, a table, a page, a code or a
/// model number is routed by its exact token (`ClauseReference`, `TableReference`, `PageReference`,
/// `CodeTokenizer`), and a model that respells it, drops it or invents a neighbour of it sends the
/// search somewhere else. Such a turn is not worth a call (`eligible`), and a rewrite of one is
/// never used (`standIn`). For the rest, the rewrite must keep every number and designation the
/// turn gives and add none of its own.
enum ManualQueryRewrite {

    /// The instructions the model is given, with the question (and nothing else) as the request.
    static let systemPrompt = """
        You turn a technician's spoken question into a search query for the equipment manuals they \
        are working from. Reply with ONE short search query of about 3 to 6 words, on a single \
        line, and nothing else: no explanation, no quotes, no label, no list.

        Word it the way a manual prints things: use the proper technical term for whatever the \
        question describes, and leave out filler, pronouns and question words.

        Do not answer the question. Do not invent model numbers, values, units, codes or page \
        numbers. If the question gives a code, model number, clause, table or page number, keep it \
        exactly as given. If the question is already worded the way a manual would print it, reply \
        with its own key words.
        """

    /// The longest reply kept, in characters. A query is a handful of words; anything longer was
    /// not one.
    static let maximumCharacters = 120

    /// The most words a rewrite may have and still stand in. The prompt asks for three to six; a
    /// longer one was measured and let out-of-scope questions through.
    static let maximumWords = 10

    /// The fewest words a turn needs before a rewrite is worth a call. A shorter one is already
    /// close to keywords, and a model call costs every turn that makes one.
    static let minimumTurnWords = 4

    // MARK: - Reading the reply

    /// The query in a model's reply: its first non-empty line, without surrounding quotes or
    /// backticks, a leading bullet or number, or a leading label such as "Query:"; whitespace
    /// collapsed, cut to `maximumCharacters` at a word boundary. Nil when nothing is left.
    static func parse(_ reply: String) -> String? {
        guard let line = reply.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            // A line of quotes alone, or a code fence ("```", "```text"), is not the query.
            .first(where: { !$0.isEmpty && !$0.hasPrefix("```") && !$0.allSatisfy { "`\"'“”‘’".contains($0) } })
        else { return nil }
        var text = line
        // Strip in rounds: a reply can be a bullet, then a label, then quotes ("- Query: "…"").
        for _ in 0..<3 {
            let before = text
            text = strippingQuotes(text)
            for pattern in [#"^(?:[-*•–—]+|\d{1,2}[.)])\s+"#, labelPattern] {
                text = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
            }
            text = text.trimmingCharacters(in: .whitespaces)
            if text == before { break }
        }
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // A sentence's full stop is not part of a query; a decimal's point is kept ("0.5" ends in 5).
        while let last = text.last, ".;:!".contains(last) { text.removeLast() }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.count > maximumCharacters {
            let cut = String(text.prefix(maximumCharacters))
            text = cut.range(of: " ", options: .backwards).map { String(cut[..<$0.lowerBound]) } ?? cut
        }
        return text.isEmpty ? nil : text
    }

    /// "Query:", "Search query -", "Keywords:" at the start of a line.
    private static let labelPattern = #"^(?:search\s+)?(?:query|search|keywords?|rewrite|rewritten\s+query)\s*[:\-–—]\s*"#

    private static func strippingQuotes(_ text: String) -> String {
        let quotes: Set<Character> = ["`", "\"", "'", "“", "”", "‘", "’", "«", "»"]
        var text = Substring(text)
        while let first = text.first, let last = text.last, text.count >= 2, quotes.contains(first), quotes.contains(last) {
            text = text.dropFirst().dropLast()
        }
        // A reply opened with a backtick fence or a quote and never closed it.
        while let first = text.first, quotes.contains(first) { text = text.dropFirst() }
        while let last = text.last, quotes.contains(last), last != "'" { text = text.dropLast() }
        return String(text).trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Whether a turn is worth a call

    /// Whether a turn is worth a rewrite call at all: at least `minimumTurnWords` words, and none of
    /// the exact things a rewrite must never touch (`namesExactThing`). Conservative on purpose:
    /// every call adds a model round trip to the turn, and a turn this refuses is searched exactly
    /// as it was said, which is what it always was.
    static func eligible(turn: String) -> Bool {
        words(in: turn).count >= minimumTurnWords && !namesExactThing(turn)
    }

    /// The turn names a clause or rule number, a table label, a page, a range a table keys its
    /// rows by, or a code-like token (any token of two or more characters with a digit in it,
    /// which includes a plain number such as "24": `CodeTokenizer.isCodeLike`). Each is routed by
    /// its exact form, so the turn is searched as said.
    static func namesExactThing(_ turn: String) -> Bool {
        !ClauseReference.references(in: turn).isEmpty
            || !TableReference.labels(in: turn).isEmpty
            || !PageReference.pages(in: turn).isEmpty
            || !CodeTokenizer.rangeKeys(from: turn).isEmpty
            || !CodeTokenizer.codeTokens(from: turn).isEmpty
    }

    // MARK: - Whether a rewrite may stand in

    /// The string to search instead of `turn`, or nil to search the turn as said.
    ///
    /// Nil when there is no rewrite, when it is the turn again (compared without case, spacing or
    /// punctuation, `RetrievalQueryVariants.key`), when it has more than `maximumWords` words, when
    /// the turn names an exact thing (`namesExactThing`: such a turn is never reworded), when the
    /// rewrite drops a particular the turn gives (any number, a designation written in capitals),
    /// or when it adds a code-like token or a number the turn does not have (an invented model
    /// number or value).
    static func standIn(turn: String, rewrite: String?) -> String? {
        guard let rewrite = rewrite?.trimmingCharacters(in: .whitespacesAndNewlines), !rewrite.isEmpty,
              !namesExactThing(turn) else { return nil }
        let keyed = RetrievalQueryVariants.key(rewrite)
        guard !keyed.isEmpty, keyed != RetrievalQueryVariants.key(turn),
              words(in: rewrite).count <= maximumWords else { return nil }
        // Every particular the turn gives is kept, compared as whole tokens without case.
        for particular in particulars(of: turn) where !CodeTokenizer.contains(rewrite, token: particular) {
            return nil
        }
        // Nothing exact is added: no code, model number or number the turn did not say.
        let added = CodeTokenizer.codeTokens(from: rewrite)
            + CodeTokenizer.words(in: rewrite).filter(CodeTokenizer.isNumber)
        for token in added where !CodeTokenizer.contains(turn, token: token) {
            return nil
        }
        // A clause, table or page reference is exact even when its number is not new to the turn.
        guard !namesExactThing(rewrite) || namesExactThing(turn) else { return nil }
        return rewrite
    }

    /// What a turn names exactly that a rewrite must keep: its numbers (a code-like turn never
    /// gets this far, so these are single digits and decimals: "step 3", "0.5") and the
    /// designations it writes in capitals ("the QXRT cord").
    static func particulars(of turn: String) -> [String] {
        CodeTokenizer.words(in: turn).filter(CodeTokenizer.isNumber)
            + CodeTokenizer.capitalisedDesignations(from: turn)
    }

    /// The words of `text`: whitespace-separated runs that carry a letter or a digit.
    static func words(in text: String) -> [Substring] {
        text.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }
    }
}
