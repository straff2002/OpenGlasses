import Foundation

/// One value a manual's table prints, typed so the app can find it and say it (Plan MV P0): what it
/// is, what it depends on, which models it is for, the value exactly as printed, and where.
///
/// Read from a [[ManualTable]] by [[FactReader]], never beside one, so a table written in a vault's
/// core file, one extracted from a PDF and one read from a photographed page give facts by the same
/// rules. Kept in memory: a fact is derived on the phone and never stored, packed or exported.
///
/// **A value is never worked out.** Its digits are the printed ones, a missing cell makes no fact,
/// nothing is rounded, interpolated or converted, and a value that couldn't be read clearly is
/// `.unclear`, which no answer can be made from.
struct ManualFact: Equatable {

    enum Kind: String, Equatable {
        /// A table cell's value.
        case value
        /// A code and everything its row says about it.
        case code
        /// A part number and everything its row says about it.
        case part
    }

    /// How a fact's quantity was settled.
    enum QuantityBasis: String, Equatable {
        /// Its headings name it, in words the vocabulary has.
        case known
        /// Its heading names it beside a word that couldn't be read, so it may be something
        /// narrower. Never an answer by itself: the resolver asks, with the heading as printed.
        case partly
        /// No known quantity: the heading, as printed.
        case printed
    }

    let kind: Kind
    /// "manifold pressure"; the printed heading for one the vocabulary doesn't have; "code" or
    /// "part".
    let quantity: String
    let quantityBasis: QuantityBasis
    /// What the value depends on, in the order it is said. Read only from headings read in full.
    let conditions: [FactCondition]
    let scope: FactScope
    let value: FactValue
    /// The cell as printed, footnote marker included; a code's or a part's number.
    let printed: String
    /// The unit as printed: the cell's own, else its column's, else what the vault says this
    /// quantity is printed in. Nil when none of them names one.
    let unit: String?
    /// The cell itself prints the unit.
    let unitIsInCell: Bool
    /// A code's or a part's own number, as printed.
    let key: String?

    /// The row's and the column's headings as printed, for the read-back. The row's hold any cell
    /// that says which row it is, such as one in a "Models" column.
    let row: [String]
    let column: [String]
    /// What couldn't be read in full, and so is said as printed: the headings over the table, and
    /// whether the row's and the column's are among them.
    let unreadTitles: [String]
    let unreadRow: Bool
    let unreadColumn: Bool

    /// The notes printed for this value, its row, its column or the whole table.
    let notes: [String]
    /// A marker points to a note that isn't with the table.
    let hasMissingNote: Bool
    /// For a value read from a picture: where, in words.
    let pictureNote: String?
    /// Something in its table's headings wasn't read clearly, or part of the table wasn't read, so
    /// nothing says which row or column this is. It is never dropped and never an answer.
    let hasUnclearHeadings: Bool
    let citation: FactCitation
    /// The table it is from.
    let table: TableID
    /// Its row and its value column there. A code's or a part's is the whole row.
    let rowNumber: Int
    let columnNumber: Int?
    /// Its row's models and conditions are a `facts.json` annotation's, because the row's own words
    /// couldn't be read (Plan MV P2). It is given as any fact is, but never without a model.
    var isAnnotated = false

    /// A document, and which of its tables, in the order they were given.
    struct TableID: Equatable, Hashable {
        let document: String
        let number: Int
    }

    /// Every heading was read in full.
    var isRead: Bool { unreadTitles.isEmpty && !unreadRow && !unreadColumn && !hasUnclearHeadings && !scope.isUnread }

    func value(of condition: String) -> String? { conditions.first { $0.name == condition }?.value }
}

/// Something a fact's value depends on: "firing rate" = "low fire".
struct FactCondition: Equatable, Hashable {
    let name: String
    let value: String
}

/// What a cell says, with its digits as printed.
enum FactValue: Equatable {
    case number(String)
    case range(low: String, high: String)
    /// Anything else, as printed: "manual reset", "under 2", "1/2".
    case words(String)
    /// A code's or a part's row: each heading, and what is under it.
    case entries([Entry])
    /// Printed, but not read clearly enough to give. It holds no text, so nothing can say it.
    case unclear

    struct Entry: Equatable {
        let label: String
        let text: String
    }
}

// MARK: - Reading a cell

extension FactValue {

    private static let number = #"(?:\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:[.,]\d+)?|\.\d+)"#
    private static let single = try! NSRegularExpression(
        pattern: #"^([-+\x{2212}]?"# + number + #")\s*([^\d\s].*)?$"#)
    private static let span = try! NSRegularExpression(
        pattern: #"^([-+\x{2212}]?"# + number + #")(\s*(?:\x{2013}|\x{2014}|-|\bto\b)\s*)("# + number + #")\s*([^\d\s].*)?$"#)
    /// Words round one number, or a fraction, that a column's unit still belongs to.
    private static let measured = try! NSRegularExpression(
        pattern: #"^(?:(?:under|over|below|above|up to|at least|at most|less than|more than|greater than|about|max\.?|min\.?|maximum|minimum|[<>\x{2264}\x{2265}~\x{00B1}])\s*"#
            + number + #"|(?:\d+[- ])?\d+/\d+)$"#, options: [.caseInsensitive])

    /// A cell's value and the unit it prints itself. `body` has its footnote markers taken off.
    ///
    /// Two numbers are a range when a dash joins them and the first is no larger than the second. A
    /// plain hyphen with no spaces joins two whole numbers in a screw size or a part ("10-32") as
    /// often as in a range, so that is left as printed.
    static func read(_ body: String, vocabulary: FactVocabulary) -> (value: FactValue, unit: String?) {
        let ns = body as NSString
        let whole = NSRange(location: 0, length: ns.length)
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range).trimmingCharacters(in: .whitespaces)
        }
        if let match = single.firstMatch(in: body, range: whole), let written = group(match, 1) {
            let unit = group(match, 2)
            if unit == nil || unit.flatMap(vocabulary.unit(written:)) != nil { return (.number(written), unit) }
        }
        if let match = span.firstMatch(in: body, range: whole), let low = group(match, 1), let high = group(match, 3),
           let first = decimal(low), let second = decimal(high), first <= second {
            let unit = group(match, 4)
            let isTightHyphen = match.range(at: 2).length == 1 && ns.substring(with: match.range(at: 2)) == "-"
            let hasPoint = low.contains(".") || high.contains(".")
            if unit == nil || unit.flatMap(vocabulary.unit(written:)) != nil, !isTightHyphen || hasPoint {
                return (.range(low: low, high: high), unit)
            }
        }
        return (.words(body), nil)
    }

    /// Whether a unit printed in the column's heading belongs to this value too. Not to words such
    /// as "see note 3", nor to a cell that holds more than one number.
    var takesColumnUnit: Bool {
        switch self {
        case .number, .range: return true
        case .words(let text):
            return Self.measured.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
        case .entries, .unclear: return false
        }
    }

    /// Whether two printed values are the same value (Plan MV P2), for telling a value printed in
    /// two places from two values. Numbers are the same when they are equal as numbers, so "3.0"
    /// and "3" are, and "3.0" and "3.05" aren't. Words are the same when every word is. A value that
    /// isn't clear is never the same as anything. Nothing is rounded or converted.
    func isSame(as other: FactValue) -> Bool {
        switch (self, other) {
        case (.number(let one), .number(let two)):
            return Self.isSameNumber(one, two)
        case (.range(let low, let high), .range(let otherLow, let otherHigh)):
            return Self.isSameNumber(low, otherLow) && Self.isSameNumber(high, otherHigh)
        case (.words(let one), .words(let two)):
            return FactText.phraseKey(one) == FactText.phraseKey(two)
        case (.entries(let one), .entries(let two)):
            let first = one.map { FactText.phraseKey($0.text) }
            let second = two.map { FactText.phraseKey($0.text) }
            return first == second
        default:
            return false
        }
    }

    private static func isSameNumber(_ one: String, _ two: String) -> Bool {
        guard let first = decimal(one), let second = decimal(two) else { return one == two }
        return first == second
    }

    /// For telling which of two numbers is larger, and nothing else.
    private static func decimal(_ written: String) -> Decimal? {
        var plain = written.replacingOccurrences(of: "\u{2212}", with: "-").replacingOccurrences(of: "+", with: "")
        if plain.range(of: #"\d,\d{3}(?:,|\.|$)"#, options: .regularExpression) != nil {
            plain = plain.replacingOccurrences(of: ",", with: "")
        } else {
            plain = plain.replacingOccurrences(of: ",", with: ".")
        }
        if plain.hasPrefix(".") { plain = "0" + plain }
        return Decimal(string: plain, locale: Locale(identifier: "en_US_POSIX"))
    }

    // MARK: - Saying it

    /// The value in words, with `unit` after it. Nil for one that isn't clear.
    func spoken(unit: String?, vocabulary: FactVocabulary) -> String? {
        func withUnit(_ text: String, after number: String) -> String {
            unit.map { text + " " + vocabulary.spokenUnit($0, after: number) } ?? text
        }
        switch self {
        case .number(let written): return withUnit(Self.signed(written), after: written)
        case .range(let low, let high): return withUnit(Self.signed(low) + " to " + Self.signed(high), after: "")
        case .words(let text): return withUnit(text, after: "")
        case .entries(let entries):
            return entries.map { entry -> String in
                // What a code means and what a part is need no label. What to do about one does.
                let isPlain = entry.label.isEmpty || Self.unsaidLabels.contains(FactText.phraseKey(entry.label))
                return FactText.sentence(isPlain ? entry.text : "\(entry.label): \(entry.text)")
            }.joined(separator: " ")
        case .unclear: return nil
        }
    }

    private static let unsaidLabels: Set<String> = Set(["meaning", "description"].map(FactText.phraseKey))

    private static func signed(_ written: String) -> String {
        switch written.first {
        case "-", "\u{2212}": return "minus " + written.dropFirst()
        case "+": return "plus " + written.dropFirst()
        default: return written
        }
    }
}
