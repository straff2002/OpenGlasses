import Foundation

/// Other ways of asking the turn's question, tried only when the first retrieval found little
/// (Plan FQ §2, built in Plan NY P2). Pure: from the turn's text alone, no model, no network, no
/// state, so the same turn gives the same variants on every phone and in every test.
///
/// A spoken turn is embedded whole, filler and all: "right so what's the pressure switch doing
/// when the inducer starts" carries four content terms and eight words that only pull its vector
/// towards the middle of the manual. Each rule below makes one shorter query from it:
///
/// 1. **Content terms** — `LexicalSupport.orderedContentTerms`, joined by spaces, when there are
///    at least two and the result differs from the turn.
/// 2. **Quoted spans** — any span the turn puts in double quotes, whole. Rare from speech, common
///    from a typed or pasted fault description.
/// 3. **The question word dropped** — a leading "what is", "how do I", "tell me" and the like, and
///    any filler before or after it ("right", "ok", "um"), when what is left changed and still has
///    two content terms.
/// 4. **Clauses** — the turn split at `,` `;` "and" "but" "then" (not a comma in a number), each clause with at least three
///    content terms: "no ignition and the pressure switch is chattering" asks two things the manual
///    answers in two places.
///
/// At most `cap` of them, in that order, de-duplicated case-insensitively against each other and
/// the turn, each at least `minimumCharacters` long. The cap is the latency budget: each variant is
/// one more search of the whole namespace.
///
/// **A variant reaches a passage; it never justifies one.** The retriever judges every passage with
/// the evidence gate against the turn's own words (`VaultRetriever`), and tries variants only when
/// the turn's own words were already enough to answer.
enum RetrievalQueryVariants {

    /// The most variants one turn is given, and separately the most extra queries a rewrite may add.
    static let cap = 3

    /// The shortest query worth a search.
    static let minimumCharacters = 4

    /// Content terms the content-term and stripped variants need.
    static let minimumTerms = 2

    /// Content terms a clause needs to be searched on its own.
    static let minimumClauseTerms = 3

    /// The deterministic variants of `turn`, at most `cap`, never the turn itself.
    static func variants(of turn: String) -> [String] {
        let trimmed = turn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let candidates = [contentTermVariant(of: trimmed)].compactMap { $0 }
            + quotedSpans(in: trimmed)
            + [interrogativeStripped(trimmed)].compactMap { $0 }
            + clauses(of: trimmed)
        return distinct(candidates, excluding: [trimmed], cap: cap)
    }

    /// Everything one low-recall turn searches beyond its own words: the deterministic variants
    /// when `deterministic`, then the rewrite's strings (a later model-written rewrite, Plan NY P2's
    /// decision), each source capped at `cap`, none repeating the turn or each other.
    static func extraQueries(for turn: String, deterministic: Bool, rewrites: [String]) -> [String] {
        let trimmed = turn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let own = deterministic ? variants(of: trimmed) : []
        let rewritten = distinct(rewrites.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) },
                                 excluding: [trimmed] + own, cap: cap)
        return own + rewritten
    }

    /// Whether the first retrieval found little (Plan FQ §2's trigger): fewer than `limit`
    /// passages, or fewer than twice `limit` with none of them carrying a code the turn named. A
    /// turn whose code already found its passage does not need help.
    ///
    /// `found` is what the caller counts as found. `VaultRetriever` counts the passages the
    /// evidence gate keeps, not every candidate: every route now searches to full depth, so the
    /// raw candidate count is twice the limit or more on nearly every turn, and FQ's rule on it
    /// would never fire.
    static func isLowRecall(found: Int, anyCarriesToken: Bool, limit: Int) -> Bool {
        let limit = max(limit, 1)
        return found < limit || (found < 2 * limit && !anyCarriesToken)
    }

    // MARK: - The rules

    /// Rule 1: the turn's content terms in the order said, when there are enough and they differ
    /// from the turn.
    static func contentTermVariant(of turn: String) -> String? {
        let terms = LexicalSupport.orderedContentTerms(turn)
        guard terms.count >= minimumTerms else { return nil }
        let joined = terms.joined(separator: " ")
        return key(joined) == key(turn) ? nil : joined
    }

    /// Rule 2: every span in straight or curly double quotes, or guillemets, trimmed.
    static func quotedSpans(in turn: String) -> [String] {
        let pattern = #"["“„«]([^"“”„«»]+)["”»]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = turn as NSString
        return regex.matches(in: turn, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            let span = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            return span.isEmpty ? nil : span
        }
    }

    /// Filler said before (or after) a question: dropped from the front only.
    static let fillers: [String] = ["right", "ok", "okay", "so", "um", "umm", "uh", "er", "erm", "look", "listen",
                                    "well", "hey", "hi"]

    /// The question words dropped from the front, longest first so "how do i" wins over "how".
    static let interrogatives: [String] = [
        "can you tell me", "could you tell me", "tell me", "show me",
        "what is", "what's", "whats", "what are", "how do i", "how do you", "how does", "how do",
        "why does", "why is", "where is", "where's", "which", "when does", "when is",
    ].sorted { $0.count > $1.count }

    /// Rule 3: the turn without its leading filler and question word, when that changed it and
    /// what is left still has `minimumTerms` content terms.
    static func interrogativeStripped(_ turn: String) -> String? {
        var rest = Substring(turn.replacingOccurrences(of: "\u{2019}", with: "'"))
        func dropLeading(_ words: [String]) -> Bool {
            for phrase in words where rest.prefix(phrase.count).lowercased() == phrase {
                let after = rest.dropFirst(phrase.count)
                // A whole word or phrase only: "sold" does not start with the filler "so".
                guard after.first.map({ !$0.isLetter && !$0.isNumber && $0 != "'" }) ?? true else { continue }
                rest = after.drop { $0.isWhitespace || $0.isPunctuation }
                return true
            }
            return false
        }
        rest = rest.drop { $0.isWhitespace || $0.isPunctuation }
        while dropLeading(fillers) {}
        let asked = dropLeading(interrogatives)
        if asked { while dropLeading(fillers) {} }
        let remainder = String(rest).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard key(remainder) != key(turn), LexicalSupport.orderedContentTerms(remainder).count >= minimumTerms else { return nil }
        return remainder
    }

    /// Rule 4: the turn's clauses, each with `minimumClauseTerms` content terms, when it has more
    /// than one.
    static func clauses(of turn: String) -> [String] {
        // A comma inside a number ("1,200 Btu") is not a clause break.
        let pattern = #"\s*(?:;|,(?!\d))\s*|\s+(?:and|but|then)\s+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = turn as NSString
        var pieces: [String] = []
        var from = 0
        for match in regex.matches(in: turn, range: NSRange(location: 0, length: ns.length)) {
            pieces.append(ns.substring(with: NSRange(location: from, length: match.range.location - from)))
            from = match.range.location + match.range.length
        }
        pieces.append(ns.substring(from: from))
        let clauses = pieces.map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)) }
        guard clauses.filter({ !$0.isEmpty }).count > 1 else { return [] }
        return clauses.filter { LexicalSupport.orderedContentTerms($0).count >= minimumClauseTerms }
    }

    // MARK: - De-duplication

    /// How two queries are compared: case folded, letters and digits only, one space between
    /// runs, so "Inducer motor?" and "inducer  motor" are one query.
    static func key(_ text: String) -> String {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// `candidates` in order, each long enough, none equal to another or to `excluding`, at most `cap`.
    private static func distinct(_ candidates: [String], excluding: [String], cap: Int) -> [String] {
        var seen = Set(excluding.map(key))
        var out: [String] = []
        for candidate in candidates where out.count < cap {
            guard candidate.count >= minimumCharacters, seen.insert(key(candidate)).inserted else { continue }
            out.append(candidate)
        }
        return out
    }
}
