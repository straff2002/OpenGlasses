import Foundation

/// The card a hint shows with no model (Plan MO §5 step 4): keyword mode, no provider reachable,
/// or the moment before the model's answer lands.
///
/// From the passages the search returned, the sentence that holds the most of the query's content
/// words, trimmed to two lens lines (`HintLimits.passageCardMaxCharacters`) at a word boundary,
/// with its document's name and the ids that open it on the phone. Ties go to the earlier passage,
/// then the earlier sentence: the search ranks passages best first. A sentence that shares no
/// content word with the query is no card at all.
///
/// Words are compared folded, with a plural "s" ignored ("prices" matches "price"). A keyword is also
/// looked for as `KeywordMatcher` hears it, so one that fires in a Japanese, Chinese or Korean
/// sentence finds the sentence that says it in a document.
struct PassageHint: Equatable, Sendable {
    let text: String
    let documentName: String
    let documentId: String
    let chunkIndex: Int
    /// Field Assist's citation for a passage from the job's manuals (§5a); nil otherwise.
    var citation: String? = nil
    /// The manual page, when the passage names one.
    var page: Int? = nil

    /// How the card names its source: the citation for a manual, else the document's name.
    var sourceName: String { citation ?? documentName }

    /// `isKeyword`: the query is one of the wearer's keywords, and a sentence that says it holds all
    /// of it. In a language with spaces that is the score such a sentence has anyway.
    static func pick(from passages: [HintPassage], for query: String, isKeyword: Bool = false) -> PassageHint? {
        let terms = Set(HintText.contentWords(query).subtracting(HintText.questionWords).map(stem))
        guard !terms.isEmpty else { return nil }
        let keyword = KeywordMatcher(keywords: isKeyword ? [query] : [])
        var best: (score: Int, sentence: String, passage: HintPassage)?
        for passage in passages {
            for sentence in HintText.sentences(HintText.collapsingWhitespace(passage.text)) {
                let words = Set(HintText.words(sentence).map(stem))
                let score = keyword.isSaid(in: sentence) ? terms.count : terms.intersection(words).count
                if score > (best?.score ?? 0) { best = (score, sentence, passage) }
            }
        }
        guard let best else { return nil }
        let (line, wasCut) = HintText.cut(best.sentence, maxCharacters: HintLimits.passageCardMaxCharacters)
        return PassageHint(text: HintText.trimmingTrailingPunctuation(line, includingStops: wasCut),
                           documentName: best.passage.documentName,
                           documentId: best.passage.documentId,
                           chunkIndex: best.passage.chunkIndex,
                           citation: best.passage.citation,
                           page: best.passage.page)
    }

    /// A word without a plural "s" ("prices" → "price", "glass" stays).
    private static func stem(_ word: String) -> String {
        guard word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") else { return word }
        return String(word.dropLast())
    }
}
