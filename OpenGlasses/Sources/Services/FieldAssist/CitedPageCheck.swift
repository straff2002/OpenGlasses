import Foundation

// MARK: - The cited page, checked against what the model was given (Plan KR follow-up, build 808)
//
// A technician on a manual page asked how to change one of the unit's settings. The turn's search gave
// the model passages from several pages of the manual, the instruction among them on one page; the
// answer was right, but its `Source:` line named two other pages it had been given. The vault's
// pages were correct, so the chip, the job's record and "show me the page" all opened a page that
// did not hold the instruction.
//
// Here each manual page a reply cites is scored against the passages the model was actually given
// that turn, page by page, and a page of the same document that holds the cited words clearly
// better takes its place. Only a page the model was given can be chosen, never another document's,
// and anything in doubt is left as the model wrote it. Pure.

enum CitedPageCheck {

    /// One page changed in one citation.
    struct Correction: Equatable {
        let title: String
        let from: Int
        let to: Int
    }

    /// One `Source:` line as the model wrote it and as it is kept, from the marker to the end of
    /// its body. The speech stream uses it to recognise what it already said (`undo`), and the
    /// model's history is given the corrected line.
    struct Replacement: Equatable {
        let original: String
        let corrected: String
    }

    struct Result: Equatable {
        /// The reply, with its corrected citations.
        let text: String
        let corrections: [Correction]
        let replacements: [Replacement]
        /// How many manual page citations were weighed (a count for the log).
        let checked: Int

        static func unchanged(_ text: String) -> Result {
            Result(text: text, corrections: [], replacements: [], checked: 0)
        }
    }

    // MARK: The rule

    /// A token on exactly one given page counts 1 there (a content word) or 2 (a code: "QL42",
    /// "ZEN"); on two pages, half that on each; and so on. A word every page prints is worth little.
    static let codeWeight = 2.0
    /// The least a page must score to replace a cited page that was given: two words, or one code,
    /// found on that page alone.
    static let minimumScore = 2.0
    /// The least a page must score to replace a cited page the model was never given at all.
    static let notGivenMinimumScore = 3.0
    /// How much better the replacement must be than the cited page: at least twice its score, and
    /// at least this much more.
    static let ratio = 2.0
    static let margin = 1.5
    /// The replacement must stand clear of the next best page too: the runner-up may score at most
    /// this share of it. Two pages that hold the words alike are a near-tie, and the citation stays.
    static let runnerUpShare = 0.75

    // MARK: Pages

    /// One page's words, from every given passage on it.
    struct PageWords: Equatable {
        let documentKey: String
        let page: Int
        var terms: Set<String> = []
        var words: Set<String> = []
    }

    struct PageKey: Hashable {
        let documentKey: String
        let page: Int
    }

    /// The given passages, split into pages: a passage across a page break is split where each page
    /// starts — by its page breaks, or by the `[page 12]` / `[page 12 (printed 3-4)]` marks in its
    /// text — so each page is scored on its own words.
    static func pages(from given: [AnswerSourceMemory.Retrieved]) -> [PageKey: PageWords] {
        var pages: [PageKey: PageWords] = [:]
        for passage in given {
            let documentKey = passage.documentName.lowercased()
            for (page, text) in segments(text: passage.text, page: passage.page, pageBreaks: passage.pageBreaks) {
                let key = PageKey(documentKey: documentKey, page: page)
                var words = pages[key] ?? PageWords(documentKey: documentKey, page: page)
                words.terms.formUnion(LexicalSupport.contentTerms(text))
                words.words.formUnion(CodeTokenizer.words(in: text).map { $0.uppercased() })
                pages[key] = words
            }
        }
        return pages
    }

    private static let pageMark = try! NSRegularExpression(
        pattern: #"\[page (\d+)(?: \(printed [^\]]*\))?\]"#, options: [.caseInsensitive])

    /// A passage's text by page. Page breaks win (`DocumentChunker.PageBreak`, offsets in
    /// characters); otherwise the marks in the text; otherwise the passage's own page.
    static func segments(text: String, page: Int?, pageBreaks: [DocumentChunker.PageBreak]) -> [(page: Int, text: String)] {
        if !pageBreaks.isEmpty {
            let characters = Array(text)
            let breaks = pageBreaks.filter { $0.offset >= 0 && $0.offset <= characters.count }.sorted { $0.offset < $1.offset }
            var found: [(page: Int, text: String)] = []
            if let first = breaks.first, first.offset > 0, let page {
                found.append((page, String(characters[0..<first.offset])))
            }
            for (index, pageBreak) in breaks.enumerated() {
                let end = index + 1 < breaks.count ? breaks[index + 1].offset : characters.count
                guard end > pageBreak.offset else { continue }
                found.append((pageBreak.page, String(characters[pageBreak.offset..<end])))
            }
            if !found.isEmpty { return found }
        }
        let ns = text as NSString
        let marks = pageMark.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !marks.isEmpty else { return page.map { [($0, text)] } ?? [] }
        var found: [(page: Int, text: String)] = []
        if let page, marks[0].range.location > 0 {
            found.append((page, ns.substring(to: marks[0].range.location)))
        }
        for (index, mark) in marks.enumerated() {
            guard let number = Int(ns.substring(with: mark.range(at: 1))) else { continue }
            let start = mark.range.location + mark.range.length
            let end = index + 1 < marks.count ? marks[index + 1].range.location : ns.length
            found.append((number, ns.substring(with: NSRange(location: start, length: max(0, end - start)))))
        }
        return found
    }

    // MARK: Scoring

    /// The distinctive words of the text a citation covers: its content terms, and its codes —
    /// code-like tokens with a digit and designations written in capitals — as the page prints
    /// them. A bare number is a value, not a code, and is left out.
    static func replyTokens(_ text: String) -> (terms: Set<String>, codes: Set<String>) {
        let codes = (CodeTokenizer.codeTokens(from: text) + CodeTokenizer.capitalisedDesignations(from: text))
            .filter { !CodeTokenizer.isNumber($0) }
            .map { $0.uppercased() }
        return (LexicalSupport.contentTerms(text), Set(codes))
    }

    /// How well each page holds the covered text's tokens, weighted towards the tokens fewest given
    /// pages print.
    static func scores(terms: Set<String>, codes: Set<String>, pages: [PageKey: PageWords]) -> [PageKey: Double] {
        var termPages: [String: Int] = [:]
        var codePages: [String: Int] = [:]
        for page in pages.values {
            for term in terms where page.terms.contains(term) { termPages[term, default: 0] += 1 }
            for code in codes where page.words.contains(code) { codePages[code, default: 0] += 1 }
        }
        var scores: [PageKey: Double] = [:]
        for (key, page) in pages {
            var score = 0.0
            for term in terms where page.terms.contains(term) { score += 1.0 / Double(termPages[term] ?? 1) }
            for code in codes where page.words.contains(code) { score += codeWeight / Double(codePages[code] ?? 1) }
            scores[key] = score
        }
        return scores
    }

    /// The page to cite instead of `cited`, or nil to leave it. `candidates` are the same
    /// document's given pages, less any the same line already cites.
    static func replacement(cited: Int, citedScore: Double?, candidates: [(page: Int, score: Double)]) -> Int? {
        let ranked = candidates.sorted { $0.score != $1.score ? $0.score > $1.score : $0.page < $1.page }
        guard let best = ranked.first else { return nil }
        let runnerUp = ranked.dropFirst().first?.score ?? 0
        guard runnerUp <= runnerUpShare * best.score else { return nil }
        guard let citedScore else {
            // A page the model was never given: replaced only by one that holds the words strongly.
            return best.score >= notGivenMinimumScore ? best.page : nil
        }
        guard best.score >= minimumScore, best.score >= ratio * citedScore,
              best.score - citedScore >= margin else { return nil }
        return best.page
    }

    // MARK: The reply

    private static let markerPattern = #"(?i)(?<![\p{L}\p{N}])sources?:"#
    private static let pageMention = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{N}])(?<!printed )(?:pdf\s+)?(?:page|p\.)\s+(\d+)(?![\d\-\x{2013}\x{2014}])"#)
    private static let printedNote = try! NSRegularExpression(pattern: #"^\s*\(printed[^)]*\)"#, options: [.caseInsensitive])

    /// Check every manual page `reply` cites against the passages given this turn.
    static func check(reply: String, given: [AnswerSourceMemory.Retrieved]) -> Result {
        guard !given.isEmpty else { return .unchanged(reply) }
        let pages = Self.pages(from: given)
        guard !pages.isEmpty else { return .unchanged(reply) }

        // Every marker, and where its body ends: the end of its line, or the next marker on it.
        var markers: [Range<String.Index>] = []
        var from = reply.startIndex
        while let found = reply.range(of: markerPattern, options: .regularExpression, range: from..<reply.endIndex) {
            markers.append(found)
            from = found.upperBound
        }
        guard !markers.isEmpty else { return .unchanged(reply) }

        var output = ""
        var copied = reply.startIndex
        var coveredFrom = reply.startIndex
        var corrections: [Correction] = []
        var replacements: [Replacement] = []
        var checked = 0

        for (index, marker) in markers.enumerated() {
            let lineEnd = reply[marker.upperBound...].firstIndex(where: { $0 == "\n" }) ?? reply.endIndex
            let next = index + 1 < markers.count ? markers[index + 1].lowerBound : reply.endIndex
            let bodyEnd = min(lineEnd, next)
            let covered = String(reply[coveredFrom..<marker.lowerBound])
            coveredFrom = bodyEnd
            let lineStart = reply[..<marker.lowerBound].lastIndex(of: "\n").map { reply.index(after: $0) } ?? reply.startIndex
            guard let body = CitationLineParser.sourceBodies(of: String(reply[lineStart..<bodyEnd])).last else { continue }
            let citations = CitationLineParser.citations(inBody: body)
            let tokens = replyTokens(covered)
            guard !tokens.terms.isEmpty || !tokens.codes.isEmpty else { continue }
            let scored = scores(terms: tokens.terms, codes: tokens.codes, pages: pages)

            // The page each checkable citation is to name, in the order the line names them.
            var citedPages = Set(citations.compactMap { citation in
                citation.page.map { PageKey(documentKey: citation.title.lowercased(), page: $0) }
            })
            var plan: [(from: Int, to: Int?)] = []
            for citation in citations {
                guard let page = citation.page else { continue }
                guard citation.kind == .manual, citation.throughPage == nil, citation.figure == nil,
                      !citation.isDiagram else { plan.append((page, nil)); continue }
                let documentKey = citation.title.lowercased()
                let candidates = pages.keys.filter { $0.documentKey == documentKey }
                guard !candidates.isEmpty else { plan.append((page, nil)); continue }
                checked += 1
                let citedKey = PageKey(documentKey: documentKey, page: page)
                let others = candidates.filter { $0.page != page && !citedPages.contains($0) }
                    .map { (page: $0.page, score: scored[$0] ?? 0) }
                let to = replacement(cited: page, citedScore: pages[citedKey] == nil ? nil : (scored[citedKey] ?? 0),
                                     candidates: others)
                if let to {
                    citedPages.remove(citedKey)
                    citedPages.insert(PageKey(documentKey: documentKey, page: to))
                    corrections.append(Correction(title: citation.title, from: page, to: to))
                }
                plan.append((page, to))
            }
            guard plan.contains(where: { $0.to != nil }) else { continue }

            // Rewrite the line's page mentions in order, one per citation that names a page.
            let original = String(reply[marker.lowerBound..<bodyEnd])
            let rewritten = rewrite(original, plan: plan)
            guard rewritten != original else { continue }
            output += String(reply[copied..<marker.lowerBound]) + rewritten
            copied = bodyEnd
            replacements.append(Replacement(original: original, corrected: rewritten))
        }
        guard !replacements.isEmpty else { return .unchanged(reply) }
        output += String(reply[copied...])
        return Result(text: output, corrections: corrections, replacements: replacements, checked: checked)
    }

    /// `line` with the page numbers `plan` changes put in, mention by mention: each citation's page
    /// is the next mention of that number. A "(printed …)" note after a changed page described the
    /// old page and is dropped.
    static func rewrite(_ line: String, plan: [(from: Int, to: Int?)]) -> String {
        let ns = line as NSString
        let mentions = pageMention.matches(in: line, range: NSRange(location: 0, length: ns.length))
        var edits: [(range: NSRange, with: String)] = []
        var next = 0
        for step in plan {
            guard let at = mentions[next...].firstIndex(where: { Int(ns.substring(with: $0.range(at: 1))) == step.from })
            else { continue }
            next = at + 1
            guard let to = step.to else { continue }
            let number = mentions[at].range(at: 1)
            var range = number
            let afterNumber = number.location + number.length
            let rest = ns.substring(from: afterNumber)
            if let note = printedNote.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)) {
                range.length += note.range.length
            }
            edits.append((range, String(to)))
            if next >= mentions.count { break }
        }
        var result = line
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
            guard let range = Range(edit.range, in: result) else { continue }
            result.replaceSubrange(range, with: edit.with)
        }
        return result
    }

    // MARK: Text that was written one way and kept another

    /// `text` with each corrected line put in place of the line as written (first match of each).
    static func apply(_ replacements: [Replacement], to text: String) -> String {
        replacements.reduce(text) { text, replacement in
            guard let range = text.range(of: replacement.original) else { return text }
            return text.replacingCharacters(in: range, with: replacement.corrected)
        }
    }

    /// `text` with each line as the model wrote it, in place of its correction.
    static func undo(_ replacements: [Replacement], in text: String) -> String {
        replacements.reduce(text) { text, replacement in
            guard let range = text.range(of: replacement.corrected) else { return text }
            return text.replacingCharacters(in: range, with: replacement.original)
        }
    }
}
