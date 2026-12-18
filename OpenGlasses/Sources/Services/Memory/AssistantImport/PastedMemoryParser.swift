import Foundation
import NaturalLanguage

/// Reads an old assistant's memory list, pasted or taken from an export, into candidate lines
/// (Plan NZ § The inputs, A). Pure.
///
/// It reads structure only, never meaning: headings (`## Work`, `**Work**`, a short `Work:` line)
/// set the category of the lines under them; bullets, numbered lines and a leading
/// `[2026-03-02] -` or `[unknown] -` are stripped; code fences and rules are dropped; a plain line
/// that holds several sentences is split into them. No model, and no word list that decides what a
/// line means: whether a line is kept is the write gate's call, later, on the review.
///
/// Each candidate is cut to `ImportCandidate.maximumCharacters`; a repeated line (same words,
/// whatever the case and punctuation) is read once; and only the first
/// `ImportCandidate.maximumPerImport` are returned, the rest counted as left out.
enum PastedMemoryParser {

    /// One piece of text to read: a paste, or one text field of an export.
    struct Piece: Equatable, Sendable {
        let text: String
        let source: ImportCandidate.Source
        /// The category for lines before the piece's first heading.
        let category: String?

        init(text: String, source: ImportCandidate.Source = .pasted, category: String? = nil) {
            self.text = text
            self.source = source
            self.category = category
        }
    }

    struct Result: Equatable, Sendable {
        let candidates: [ImportCandidate]
        /// Candidates past the per-import limit, not returned.
        let leftOut: Int
        /// Returned candidates that were cut to the character limit.
        let cut: Int
        /// Lines dropped because an earlier line said the same.
        let duplicates: Int
    }

    static func parse(_ text: String, source: ImportCandidate.Source = .pasted) -> Result {
        parse([Piece(text: text, source: source)])
    }

    /// Several pieces read as one import: one de-duplication and one limit across all of them.
    static func parse(_ pieces: [Piece], limit: Int = ImportCandidate.maximumPerImport) -> Result {
        var kept: [ImportCandidate] = []
        var seen = Set<String>()
        var leftOut = 0
        var cut = 0
        var duplicates = 0
        for (pieceIndex, piece) in pieces.enumerated() {
            for candidate in lines(of: piece, index: pieceIndex) {
                let fingerprint = MemoryTombstone.normalise(candidate.text)
                guard !fingerprint.isEmpty else { continue }
                guard seen.insert(fingerprint).inserted else {
                    duplicates += 1
                    continue
                }
                guard kept.count < max(0, limit) else {
                    leftOut += 1
                    continue
                }
                if candidate.wasCut { cut += 1 }
                kept.append(candidate)
            }
        }
        return Result(candidates: kept, leftOut: leftOut, cut: cut, duplicates: duplicates)
    }

    // MARK: - Lines

    /// Every candidate line of one piece, in order, before de-duplication and the limit. `index`
    /// is the piece's place among the pieces of one import.
    static func lines(of piece: Piece, index: Int = 0) -> [ImportCandidate] {
        let unified = piece.text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var category = cleanedHeading(piece.category ?? "")
        var out: [ImportCandidate] = []
        for (number, raw) in unified.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            var line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty || isFence(line) || isRule(line) { continue }
            if let heading = markdownHeading(line) {
                category = heading
                continue
            }
            var marked = false
            if let rest = strippingListMarker(line) {
                line = rest
                marked = true
            }
            var savedOn: String?
            if let dated = strippingDatePrefix(line) {
                savedOn = dated.savedOn
                line = dated.rest
                marked = true
                if let rest = strippingListMarker(line) { line = rest }
            }
            line = line.replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .trimmingCharacters(in: .whitespaces)
            guard line.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            if let heading = labelHeading(line) {
                category = heading
                continue
            }
            // A list item is one fact however many sentences it has; a plain line of prose is split.
            for sentence in marked ? [line] : sentences(in: line) {
                let (text, wasCut) = cutToLimit(sentence)
                out.append(ImportCandidate(text: text, category: category, savedOn: savedOn,
                                           lineNumber: number + 1, source: piece.source,
                                           wasCut: wasCut, pieceIndex: index))
            }
        }
        return out
    }

    // MARK: - Structure

    private static func isFence(_ line: String) -> Bool {
        line.hasPrefix("```") || line.hasPrefix("~~~")
    }

    /// `---`, `***`, `___`, `===`: a divider, not a line.
    private static func isRule(_ line: String) -> Bool {
        let marks = line.filter { !$0.isWhitespace }
        return marks.count >= 3 && marks.allSatisfy { "-*_=".contains($0) }
    }

    /// `## Work` (one to six `#` and a space), or a line that is only bold (`**Work**`).
    private static func markdownHeading(_ line: String) -> String?? {
        if line.hasPrefix("#") {
            let hashes = line.prefix(while: { $0 == "#" })
            let rest = line.dropFirst(hashes.count)
            guard hashes.count <= 6, rest.first == " " else { return nil }
            return .some(cleanedHeading(String(rest)))
        }
        if let match = firstMatch(boldOnlyLine, in: line) {
            return .some(cleanedHeading(match))
        }
        return nil
    }

    /// A short line that ends in a colon and has nothing after it ("Work:", "Preferences:").
    private static func labelHeading(_ line: String) -> String?? {
        guard let last = line.last, last == ":" || last == "：" else { return nil }
        let body = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
        let words = body.split(whereSeparator: \.isWhitespace)
        guard !body.isEmpty, body.count <= 60, words.count <= 8, !body.contains(". ") else { return nil }
        return .some(cleanedHeading(body))
    }

    /// The heading's words, without `#`, emphasis or a closing colon; nil when nothing is left.
    private static func cleanedHeading(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "#*_:：").union(.whitespaces))
        return trimmed.contains(where: { $0.isLetter || $0.isNumber }) ? trimmed : nil
    }

    private static let listMarker = try? NSRegularExpression(
        pattern: #"^(?:[-*•·–—+‣▪◦]|\d{1,3}[.)]|\(\d{1,3}\))\s+(?:\[[ xX]\]\s+)?"#)

    private static let boldOnlyLine = try? NSRegularExpression(
        pattern: #"^(?:\*\*|__)([^*_]+)(?:\*\*|__)\s*[:：]?$"#)

    private static let bracketedPrefix = try? NSRegularExpression(
        pattern: #"^\[([^\]]{1,40})\]\s*(?:[-–—:]\s*)?"#)

    private static let bareDatePrefix = try? NSRegularExpression(
        pattern: #"^(\d{4}-\d{2}-\d{2})\s*[-–—:]\s+"#)

    private static let isoDay = try? NSRegularExpression(
        pattern: #"^(\d{4})-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$"#)

    /// The line without a leading bullet or number, or nil when it has none.
    private static func strippingListMarker(_ line: String) -> String? {
        guard let listMarker,
              let match = listMarker.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range, in: line) else { return nil }
        return String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
    }

    /// A leading `[2026-03-02] -`, `[unknown] -` or `2026-03-02 -`, read off the line. A bracket
    /// that holds neither a day nor "unknown" ("[Work]") is left as part of the text.
    private static func strippingDatePrefix(_ line: String) -> (savedOn: String?, rest: String)? {
        let whole = NSRange(line.startIndex..., in: line)
        if let bracketedPrefix, let match = bracketedPrefix.firstMatch(in: line, range: whole),
           let all = Range(match.range, in: line), let inner = Range(match.range(at: 1), in: line) {
            let content = line[inner].trimmingCharacters(in: .whitespaces)
            let rest = String(line[all.upperBound...]).trimmingCharacters(in: .whitespaces)
            if isISODay(content) { return (content, rest) }
            if content.lowercased() == "unknown" { return (nil, rest) }
            return nil
        }
        if let bareDatePrefix, let match = bareDatePrefix.firstMatch(in: line, range: whole),
           let all = Range(match.range, in: line), let day = Range(match.range(at: 1), in: line),
           isISODay(String(line[day])) {
            return (String(line[day]), String(line[all.upperBound...]).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    private static func isISODay(_ text: String) -> Bool {
        guard let isoDay else { return false }
        return isoDay.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func firstMatch(_ regex: NSRegularExpression?, in text: String) -> String? {
        guard let regex,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    // MARK: - Sentences and the length limit

    /// The sentences of a line of prose; the line itself when it is one sentence.
    static func sentences(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var found: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if sentence.contains(where: { $0.isLetter || $0.isNumber }) { found.append(sentence) }
            return true
        }
        return found.isEmpty ? [text] : found
    }

    /// The text cut to `ImportCandidate.maximumCharacters` (an ellipsis included), at a space
    /// when there is one in the last third.
    static func cutToLimit(_ text: String) -> (text: String, wasCut: Bool) {
        let limit = ImportCandidate.maximumCharacters
        guard text.count > limit else { return (text, false) }
        var head = String(text.prefix(limit - 1))
        if let space = head.lastIndex(where: \.isWhitespace),
           head.distance(from: head.startIndex, to: space) >= (limit * 2) / 3 {
            head = String(head[..<space])
        }
        return (head.trimmingCharacters(in: .whitespaces) + "…", true)
    }
}
