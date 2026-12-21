import Foundation

/// The revision printed on a manual (Plan NY P4 item 1): its revision letter ("Rev C"), its
/// revision or issue number ("Rev. 3", "Issue 2"), the date it was issued ("03/2021", "March
/// 2024"), the manual's own part or document number, and the part numbers it supersedes.
///
/// Read from the text of the manual's first pages and from the lines it repeats on page after page
/// (its running header and footer), never from its body. **Conservative on purpose:** a page
/// number, a model number, a telephone number, a standard the body cites and a date in the body are
/// not a revision. A revision is read only where a manual prints its own: beside a revision word
/// on its first pages, or in a line its pages repeat. A manual that prints none reads as empty
/// (`hasRevision` false), which is the honest answer and leaves its copies to the title rule.
///
/// Pure: strings in, a value out. Stored with the document in its vault's ledger
/// (`VaultDocumentLedger.Entry.printedRevision`); an empty value there means "read, nothing
/// printed", so a later sync does not read it again. A manual with no page breaks (Markdown, plain
/// text, EPUB) is read from its stored chunks (`read(chunks:)`), never as one page.
struct PrintedRevision: Codable, Equatable, Hashable, Sendable {
    /// "C" of "Rev C"; "AA" after "Z".
    var letter: String?
    /// 3 of "Rev. 3", 2 of "Issue 2", 3 of "3rd edition".
    var number: Int?
    /// The word the number was printed with, normalised: "Rev", "Issue" or "Edition".
    var numberWord: String?
    var year: Int?
    /// 1–12, when the date printed one.
    var month: Int?
    /// The only date found was a copyright year in a repeating footer.
    var copyrightOnly: Bool?
    /// The manual's own part or document number, uppercased, as printed ("900123-02").
    var partNumber: String?
    /// The part numbers a "Supersedes …" line names, uppercased.
    var supersedes: [String]?

    init(letter: String? = nil, number: Int? = nil, numberWord: String? = nil, year: Int? = nil, month: Int? = nil,
         copyrightOnly: Bool? = nil, partNumber: String? = nil, supersedes: [String]? = nil) {
        self.letter = letter
        self.number = number
        self.numberWord = numberWord
        self.year = year
        self.month = month
        self.copyrightOnly = copyrightOnly
        self.partNumber = partNumber
        self.supersedes = supersedes
    }

    /// Whether anything that orders copies was printed: a letter, a number or a date.
    var hasRevision: Bool { letter != nil || number != nil || year != nil }

    /// What a technician would say: "Rev C", "Issue 2", "March 2021", "Rev C, March 2021". Nil
    /// when nothing that orders copies was printed.
    var label: String? {
        var parts: [String] = []
        if let letter { parts.append("Rev \(letter)") }
        if let number { parts.append("\(numberWord ?? "Rev") \(number)") }
        if let year {
            if let month, (1...12).contains(month) { parts.append("\(Self.monthNames[month - 1]) \(year)") }
            else { parts.append(String(year)) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Ways a technician might say this revision, normalised as `EditionRequest` reads a turn
    /// (lowercased, words separated by single spaces): "rev c", "revision c", "march 2021", "2021".
    var spokenForms: [String] {
        var forms: [String] = []
        if let letter {
            let l = letter.lowercased()
            forms += ["rev \(l)", "revision \(l)"]
        }
        if let number {
            switch numberWord {
            case "Issue": forms += ["issue \(number)"]
            case "Edition": forms += ["edition \(number)", Self.ordinal(number) + " edition"]
            default: forms += ["rev \(number)", "revision \(number)"]
            }
        }
        if let year {
            if let month, (1...12).contains(month) { forms.append("\(Self.monthNames[month - 1].lowercased()) \(year)") }
            forms.append(String(year))
        }
        return forms
    }

    // MARK: - Ordering

    /// How two printed revisions of the same work compare, or nil when they cannot be ordered.
    ///
    /// **The rule.** Within one document's revision a date is read before a letter or number
    /// ("Rev C, 03/2021" is first of all March 2021). Between two copies:
    /// 1. When both printed a date, the dates decide (a month only when both printed one). Equal
    ///    years with no month apart go on to step 2.
    /// 2. When both printed a letter, the letters decide (A < B … < Z < AA). When both printed a
    ///    number with the same word ("Rev 2" and "Rev 3", not "Issue 2" and "Rev 3"), the numbers
    ///    decide.
    /// 3. Nothing differed: the same revision when both printed exactly the same kinds of thing,
    ///    otherwise nil.
    ///
    /// So a date outranks a letter only when both copies printed a date: a copy that printed only
    /// "Rev C" and one that printed only "March 2021" are not ordered (nil), and neither hides the
    /// other. A supersedes line is stronger than all of this and is read by the caller
    /// (`supersedes(_:)`), because it names the other copy's part number rather than a revision.
    static func compare(_ a: PrintedRevision, _ b: PrintedRevision) -> ComparisonResult? {
        guard a.hasRevision, b.hasRevision else { return nil }
        var compared = false
        if let ay = a.year, let by = b.year {
            compared = true
            if ay != by { return ay < by ? .orderedAscending : .orderedDescending }
            if let am = a.month, let bm = b.month, am != bm { return am < bm ? .orderedAscending : .orderedDescending }
        }
        if let al = a.letter, let bl = b.letter {
            compared = true
            let ak = (al.count, al), bk = (bl.count, bl)
            if ak != bk { return ak < bk ? .orderedAscending : .orderedDescending }
        }
        if let an = a.number, let bn = b.number, (a.numberWord ?? "Rev") == (b.numberWord ?? "Rev") {
            compared = true
            if an != bn { return an < bn ? .orderedAscending : .orderedDescending }
        }
        guard compared else { return nil }
        let sameShape = (a.year == nil) == (b.year == nil) && (a.letter == nil) == (b.letter == nil)
            && (a.number == nil) == (b.number == nil)
        return sameShape ? .orderedSame : nil
    }

    /// Whether this copy says it supersedes `other` by `other`'s printed part number.
    func supersedes(_ other: PrintedRevision) -> Bool {
        guard let theirs = other.partNumber, let list = supersedes else { return false }
        return list.contains { Self.samePart($0, theirs) }
    }

    /// Two printed part numbers that name one document: equal, or equal once a short trailing
    /// revision suffix is set aside ("900123-01" and "900123-02"). The base must still hold a digit
    /// and five characters, so "ABC-12" and "ABC-13" are not one document.
    static func samePart(_ a: String, _ b: String) -> Bool {
        let x = normalisedPart(a), y = normalisedPart(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        let bx = partBase(x), by = partBase(y)
        guard let bx, let by, bx.count >= 5, bx.contains(where: \.isNumber) else { return false }
        return bx == by
    }

    static func normalisedPart(_ part: String) -> String {
        part.uppercased().filter { !$0.isWhitespace }
    }

    private static func partBase(_ part: String) -> String? {
        guard let r = part.range(of: #"[-_.](?:\d{1,2}|[A-Z])$"#, options: .regularExpression) else { return nil }
        return String(part[part.startIndex..<r.lowerBound])
    }

    // MARK: - Reading a manual

    /// How many of a manual's first pages are read whole.
    static let frontPages = 2
    /// When a manual's text has no page breaks, how much of its start counts as its first pages.
    static let frontCharacters = 6_000
    /// A line (its digits set aside) printed on at least this many pages is the manual's running
    /// header or footer: the same rule as the extractor's furniture (`VaultDocumentExtractor`).
    static let repeatPages = 3

    /// The revision printed on a manual, read from its pages' text. Always a value: an empty one
    /// when nothing was printed (`hasRevision` false, no part number).
    static func read(pages: [String]) -> PrintedRevision {
        let pages = pages.map { $0.replacingOccurrences(of: "\r\n", with: "\n") }
        var front = Array(pages.prefix(frontPages))
        if pages.count == 1, let only = pages.first, only.count > frontCharacters {
            front = [String(only.prefix(frontCharacters))]
        }
        return read(front: front, all: pages)
    }

    /// The same, from a document's stored chunks in order (a manual indexed before its revision
    /// was read). A chunk is a part of a page, so the first pages are the chunks up to
    /// `frontCharacters`, and a running footer is a line that `repeatPages` chunks or more print.
    /// The chunks are read as stored, line breaks kept: text rebuilt page by page joins a footer
    /// to the line before it, and a footer joined to a different line on every page repeats nowhere.
    static func read(chunks: [String]) -> PrintedRevision {
        let chunks = chunks.map { $0.replacingOccurrences(of: "\r\n", with: "\n") }
        var front: [String] = []
        var characters = 0
        for chunk in chunks {
            guard characters < frontCharacters else { break }
            front.append(String(chunk.prefix(frontCharacters - characters)))
            characters += chunk.count
        }
        return read(front: front, all: chunks)
    }

    private static func read(front: [String], all pages: [String]) -> PrintedRevision {
        let frontLines = front.flatMap(lines(of:))
        let footer = repeatingLines(pages)

        var found = PrintedRevision()
        // The footer first: a line printed on every page is the manual describing itself.
        let footerLetters = footer.compactMap(letter(in:))
        let frontLetters = frontLines.compactMap(letter(in:))
        found.letter = highestLetter(footerLetters) ?? highestLetter(frontLetters)

        let footerNumbers = footer.compactMap(number(in:))
        let numbers = footerNumbers.isEmpty ? frontLines.compactMap(number(in:)) : footerNumbers
        if let best = numbers.max(by: { $0.number < $1.number }) {
            found.number = best.number
            found.numberWord = best.word
        }

        let footerDates = footer.flatMap { dates(in: $0) }
        let frontDates = frontLines.filter(isRevisionContext).flatMap { dates(in: $0) }
        if let date = latest(footerDates) ?? latest(frontDates) {
            found.year = date.year
            found.month = date.month
        } else if let year = footer.compactMap(copyrightYear(in:)).max() {
            found.year = year
            found.copyrightOnly = true
        }

        found.partNumber = footer.lazy.compactMap { labelledPart(in: $0) ?? partBeforeRevision(in: $0) }.first
            ?? frontLines.lazy.compactMap(labelledPart(in:)).first
        var superseded: [String] = []
        for line in footer + frontLines {
            for part in supersededParts(in: line, allowReplaces: footer.contains(line)) where !superseded.contains(part) {
                superseded.append(part)
            }
        }
        if let own = found.partNumber { superseded.removeAll { normalisedPart($0) == normalisedPart(own) } }
        found.supersedes = superseded.isEmpty ? nil : superseded
        return found
    }

    /// A short label someone typed (a manifest's `edition`, "Rev C", "2024", "3rd edition"), read
    /// leniently: any year in it, any revision letter or number, else a bare number as an edition.
    /// Nil when it says nothing that orders.
    static func parse(label raw: String) -> PrintedRevision? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var found = PrintedRevision()
        found.letter = letter(in: text)
        if let n = number(in: text) {
            found.number = n.number
            found.numberWord = n.word
        }
        if let date = latest(dates(in: text)) {
            found.year = date.year
            found.month = date.month
        } else if let year = years(in: text).last {
            found.year = year
        }
        if !found.hasRevision, let r = text.range(of: #"(?<![\p{L}\p{N}])\d{1,3}(?![\p{N}])"#, options: .regularExpression),
           let n = Int(text[r]) {
            found.number = n
            found.numberWord = "Edition"
        }
        return found.hasRevision ? found : nil
    }

    /// The last year in a title, as `DocumentEditions` reads it today.
    static func titleYear(_ title: String) -> PrintedRevision? {
        years(in: title).last.map { PrintedRevision(year: $0) }
    }

    // MARK: - Pieces

    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August",
                             "September", "October", "November", "December"]

    private static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 10, n % 100) {
        case (_, 11...13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }

    private static func lines(of page: String) -> [String] {
        page.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Lines printed on `repeatPages` pages or more, their digits set aside (a folio changes from
    /// page to page; the rest of a footer does not). Each such line once, as first printed.
    static func repeatingLines(_ pages: [String]) -> [String] {
        guard pages.count >= repeatPages else { return [] }
        func key(_ line: String) -> String { line.filter { !$0.isNumber } }
        var count: [String: Int] = [:]
        var first: [String: String] = [:]
        var order: [String] = []
        for page in pages {
            for line in Set(lines(of: page)) where line.count <= 160 {
                let k = key(line)
                guard k.contains(where: \.isLetter) || k.contains("©") else { continue }
                count[k, default: 0] += 1
            }
            for line in lines(of: page) where first[key(line)] == nil {
                first[key(line)] = line
                order.append(key(line))
            }
        }
        return order.filter { (count[$0] ?? 0) >= repeatPages }.compactMap { first[$0] }
    }

    private static func matches(_ pattern: String, in text: String) -> [[String?]] {
        guard let rx = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return rx.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            (0..<match.numberOfRanges).map { i in
                let r = match.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
        }
    }

    /// "Rev C", "REV. B", "Revision: AA". The letter must be printed uppercase and stand alone, so
    /// "Revision History", "rev the engine" and "Rev. No." are not letters.
    static func letter(in line: String) -> String? {
        let pattern = #"(?<![\p{L}\p{N}])(?i:rev(?:ision)?)\.?\s*[:#]?\s*([A-Z]{1,2})(?![\p{L}\p{N}])"#
        // "REV. NO. 3" prints the word "No", not a letter.
        return matches(pattern, in: line).compactMap { $0[1] }.filter { $0 != "NO" }
            .max { ($0.count, $0) < ($1.count, $1) }
    }

    /// "Rev. 3", "Revision No. 4", "Issue 2", "Edition 3", "3rd Edition". Not "Rev 03/2021" (a
    /// date) and not "rev 3000 rpm" (three digits at most, then no digit).
    static func number(in line: String) -> (number: Int, word: String)? {
        let labelled = #"(?<![\p{L}\p{N}])(?i:(rev(?:ision)?|issue|edition))\.?\s*(?i:no\.?\s*)?[:#]?\s*(\d{1,3})(?![\p{N}/.\-])"#
        var found: [(Int, String)] = matches(labelled, in: line).compactMap { m in
            guard let word = m[1], let digits = m[2], let n = Int(digits) else { return nil }
            let lower = word.lowercased()
            return (n, lower.hasPrefix("rev") ? "Rev" : (lower == "issue" ? "Issue" : "Edition"))
        }
        let ordinal = #"(?<![\p{L}\p{N}])(\d{1,2})(?:st|nd|rd|th)\s+(?i:edition)(?![\p{L}])"#
        found += matches(ordinal, in: line).compactMap { m in m[1].flatMap(Int.init).map { ($0, "Edition") } }
        return found.max { $0.0 < $1.0 }.map { (number: $0.0, word: $0.1) }
    }

    /// A line on a first page that prints a revision: a revision word or an issue date. Dates
    /// elsewhere in the body are not the manual's revision.
    private static func isRevisionContext(_ line: String) -> Bool {
        line.range(of: #"(?i)(?<![\p{L}])(rev(?:ision|ised)?\.?|issued?|edition|printed|published|effective|supersedes|supercedes)(?![\p{L}])"#,
                   options: .regularExpression) != nil
            || labelledPart(in: line) != nil
    }

    /// The dates a line prints: MM/YYYY, MM/DD/YYYY, YYYY-MM(-DD), Month YYYY, Month D, YYYY. A
    /// bare year is not a date here.
    static func dates(in line: String) -> [(year: Int, month: Int?)] {
        var out: [(Int, Int?)] = []
        let mdy = #"(?<![\p{N}/.\-])(0?[1-9]|1[0-2])/(?:0?[1-9]|[12]\d|3[01])/((?:19|20)\d{2})(?![\p{N}/])"#
        out += matches(mdy, in: line).compactMap { m in
            guard let mo = m[1].flatMap(Int.init), let y = m[2].flatMap(Int.init) else { return nil }
            return (y, mo)
        }
        let my = #"(?<![\p{N}/.\-])(0?[1-9]|1[0-2])/((?:19|20)\d{2})(?![\p{N}/])"#
        out += matches(my, in: line).compactMap { m in
            guard let mo = m[1].flatMap(Int.init), let y = m[2].flatMap(Int.init) else { return nil }
            return (y, mo)
        }
        let ym = #"(?<![\p{N}\-./])((?:19|20)\d{2})-(0[1-9]|1[0-2])(?![\p{N}])"#
        out += matches(ym, in: line).compactMap { m in
            guard let y = m[1].flatMap(Int.init), let mo = m[2].flatMap(Int.init) else { return nil }
            return (y, mo)
        }
        let monthWords = #"(?<![\p{L}])(?i:(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?))\.?\s+(?:\d{1,2},?\s+)?((?:19|20)\d{2})(?![\p{N}])"#
        out += matches(monthWords, in: line).compactMap { m in
            guard let word = m[1]?.lowercased(), let y = m[2].flatMap(Int.init) else { return nil }
            guard let index = monthNames.firstIndex(where: { $0.lowercased().hasPrefix(String(word.prefix(3))) }) else { return nil }
            return (y, index + 1)
        }
        return out.map { (year: $0.0, month: $0.1) }
    }

    private static func latest(_ dates: [(year: Int, month: Int?)]) -> (year: Int, month: Int?)? {
        dates.max { ($0.year, $0.month ?? 0) < ($1.year, $1.month ?? 0) }
    }

    private static func highestLetter(_ letters: [String]) -> String? {
        letters.max { ($0.count, $0) < ($1.count, $1) }
    }

    private static func years(in text: String) -> [Int] {
        matches(#"(?<![\p{N}])((?:19|20)\d{2})(?![\p{N}])"#, in: text).compactMap { $0[1].flatMap(Int.init) }
    }

    /// "© 2021", "(c) 2019-2021", "Copyright 2020": the last year.
    static func copyrightYear(in line: String) -> Int? {
        let pattern = #"(?i:©|\(c\)|copyright)\s*(?:©\s*)?((?:19|20)\d{2})(?:\s*[-\x{2013}]\s*((?:19|20)\d{2}))?(?![\p{N}])"#
        return matches(pattern, in: line).compactMap { m in (m[2] ?? m[1]).flatMap(Int.init) }.max()
    }

    private static let partToken = #"([A-Z0-9][A-Z0-9\-./]{2,24}[A-Z0-9])"#

    /// A part or document number printed with its label: "Part No. 900123-02", "P/N 1234-5678",
    /// "Document No: SM-1001", "Form 88-401". It must hold a digit and must not be a date. A
    /// standard the body cites ("CSA C22.2 No. 236") has no such label.
    static func labelledPart(in line: String) -> String? {
        let label = #"(?<![\p{L}])(?i:(?:part|form|doc(?:ument)?|manual|publication|pub|literature|lit)\.?\s*(?:no|number|#)\.?|p/n)\s*[:#]?\s*"#
        return matches(label + partToken, in: line).compactMap { $0[1] }
            .first(where: isPartNumber)
    }

    /// In a running footer, the token printed right before a revision letter: "900123-02 Rev C".
    private static func partBeforeRevision(in line: String) -> String? {
        matches(partToken + #"\s+(?i:rev(?:ision)?)\.?\s*[A-Z]{1,2}(?![\p{L}\p{N}])"#, in: line).compactMap { $0[1] }
            .first { isPartNumber($0) && $0.count >= 5 }
    }

    private static func isPartNumber(_ token: String) -> Bool {
        token.contains(where: \.isNumber) && dates(in: token).isEmpty
            && token.range(of: #"^\d{1,4}$"#, options: .regularExpression) == nil
    }

    /// "Supersedes 900123-01", "Supersedes Part No. 1234-01 and 1234-02". "Replaces …" only in a
    /// running footer: in the body it is as often a part that replaces another.
    static func supersededParts(in line: String, allowReplaces: Bool) -> [String] {
        let words = allowReplaces ? "supersedes|supercedes|replaces" : "supersedes|supercedes"
        guard let start = line.range(of: "(?i)(?<![\\p{L}])(?:\(words))(?![\\p{L}])", options: .regularExpression) else { return [] }
        let rest = line[start.upperBound...].prefix(80)
        let tokens = rest.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" || $0 == ":" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "()[]")) }
        let labels: Set<String> = ["part", "no", "no.", "number", "form", "p/n", "doc", "doc.", "document", "manual", "#", "pub", "pub."]
        var parts: [String] = []
        for token in tokens {
            let lower = token.lowercased()
            if labels.contains(lower) || lower == "and" || lower == "&" { continue }
            guard token.range(of: "^" + partToken + "$", options: .regularExpression) != nil, isPartNumber(token) else { break }
            parts.append(token.uppercased())
        }
        return parts
    }
}
