import Foundation

/// A tool round whose words end on a question to the technician ends the turn.
///
/// On a field report (2026-12-02, a cloud model over Chat Completions) one spoken request to start
/// a start-up sequence became six spoken replies. In every round of the tool loop the model
/// wrote a whole reply ending on a question beside another tool call. Each round's words are said
/// as they stream, and the loop asked for another round because a tool had answered, so the
/// technician heard the same question several ways. Later on the same job the first round asked
/// whether a checklist was done and the next three rounds went on to the following step without
/// waiting for the answer.
///
/// A question to the technician has its answer in their next turn. So once a round's words end on
/// one, its calls run as they always did, their results go into history, and no further round is
/// asked for: those words are the turn's reply. The model reads the results with the answer next
/// turn. Only a round whose every call completed ends this way: a refused or failed call is the
/// model's to correct, and it gets its next round as before.
///
/// What counts is narrow. The round's words, the follow-up tail and trailing citation lines taken
/// off, end in a question mark. A question in the middle ("Is it on? I'll check the manual.") ends
/// nothing. Pure.
enum RoundQuestion {

    /// Words that open a citation the model puts after its answer ("Source: …"). In the languages
    /// the vault prompt has been seen answered in; the label is the model's, so only a closed list.
    static let citationLabels = ["sources", "source", "fuentes", "fuente", "fontes", "fonte",
                                 "quellen", "quelle", "bronnen", "bron"]

    private static let questionMarks: Set<Character> = ["?", "？", "؟"]
    private static let sentenceEnds: Set<Character> = [".", "!", "?", "…", "。", "！", "？", "؟", ";", ")"]
    /// Trailing characters that close a sentence without ending it: quotes, brackets, emphasis.
    private static let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "»", "*", "_", "」", "』", "）"]

    /// Whether this round ends the turn: its words ask the technician something and every call it
    /// made completed.
    static func endsTurn(text: String, outcomes: [ToolDispatchOutcome]) -> Bool {
        guard !outcomes.isEmpty, outcomes.allSatisfy({
            if case .completed = $0.outcome { return true }
            return false
        }) else { return false }
        return asksTechnician(text)
    }

    /// Whether `text` ends on a question, once a follow-up tail and trailing citations are off.
    static func asksTechnician(_ text: String) -> Bool {
        var answer = String(FollowUpTail.streamingVisible(text).visible)
        while let cut = trailingCitationStart(in: answer) {
            answer = String(answer[..<cut])
        }
        var trimmed = Substring(answer)
        while let last = trimmed.last, last.isWhitespace || closers.contains(last) {
            trimmed = trimmed.dropLast()
        }
        guard let last = trimmed.last else { return false }
        return questionMarks.contains(last)
    }

    /// Where the last citation starts, when it begins a sentence or a line and has no question in
    /// it: everything from there on is the citation, not the answer. Nil when there is none.
    static func trailingCitationStart(in text: String) -> String.Index? {
        var best: String.Index?
        for label in citationLabels {
            var searchEnd = text.endIndex
            while let found = text.range(of: label, options: [.caseInsensitive, .backwards],
                                         range: text.startIndex..<searchEnd) {
                searchEnd = found.lowerBound
                // "Source:" or "Source :", a whole word that begins a sentence or a line.
                var after = found.upperBound
                while after < text.endIndex, text[after] == " " { after = text.index(after: after) }
                guard after < text.endIndex, text[after] == ":" || text[after] == "：" else { continue }
                if found.lowerBound > text.startIndex, text[text.index(before: found.lowerBound)].isLetter { continue }
                guard beginsSentence(at: found.lowerBound, in: text) else { continue }
                // A question after it means the answer goes on past this citation.
                guard !text[found.lowerBound...].contains(where: questionMarks.contains) else { break }
                if best.map({ found.lowerBound > $0 }) ?? true { best = found.lowerBound }
                break
            }
        }
        // A citation with nothing before it is the whole text, not a trailer.
        guard let best, text[..<best].contains(where: { !$0.isWhitespace }) else { return nil }
        return best
    }

    private static func beginsSentence(at index: String.Index, in text: String) -> Bool {
        var cursor = index
        while cursor > text.startIndex {
            let before = text.index(before: cursor)
            let character = text[before]
            if character.isNewline { return true }
            if character.isWhitespace || (closers.contains(character) && character != ")") {
                cursor = before
                continue
            }
            return sentenceEnds.contains(character)
        }
        return true
    }
}
