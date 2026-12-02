import Foundation

/// Where a fact or a card is printed (Plan MV P0).
struct FactCitation: Equatable {

    /// One printed place: a table or figure, the book it is in and the page.
    struct Reference: Equatable {
        /// "Table 39", "Tables 36–37", "Figure 65".
        var table: String?
        /// The book as the heading writes it ("SM"), or a manual's title.
        var book: String?
        /// The page or pages as printed ("67", "65–66").
        var page: String?
        /// `page` is the PDF's own number, because none is printed.
        var isPDFPage = false
        /// For a table in a manual imported into the vault (Plan MV P2): the stored document it is
        /// in and the PDF's own page of its row, so the page opens by them and never by a page
        /// label read as a PDF page. Nil for a vault's own file, whose places are in its headings.
        var documentId: String? = nil
        var physicalPage: Int? = nil

        fileprivate var isWhole: Bool { table != nil && book != nil && page != nil }

        /// The two as one place, when neither says what the other does.
        fileprivate func joined(with other: Reference) -> Reference? {
            guard !isWhole, !other.isWhole, table == nil || other.table == nil,
                  (book == nil && page == nil) || (other.book == nil && other.page == nil) else { return nil }
            return Reference(table: table ?? other.table, book: book ?? other.book, page: page ?? other.page)
        }
    }

    /// The places the heading or the table gives, in the order printed. Empty when it gives none.
    let references: [Reference]
    /// The file or manual.
    let source: String
    /// The heading it is under, without its references.
    let heading: String

    /// The first place, as it is said: "Table 9, service manual page 12". With none, the file and
    /// its heading.
    func spoken(_ vocabulary: FactVocabulary) -> String {
        guard let first = references.first else {
            let file = (source as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
            return FactText.capitalised([file, heading].filter { !$0.isEmpty }.joined(separator: ", "))
        }
        var place: [String] = []
        if let book = first.book { place.append(vocabulary.abbreviations[book]?.lowercased() ?? book) }
        if let page = first.page {
            let isRange = page.contains("\u{2013}") || page.contains("-")
            let said = page.replacingOccurrences(of: "\u{2013}", with: " to ").replacingOccurrences(of: "-", with: " to ")
            place.append((first.isPDFPage ? "PDF " : "") + (isRange ? "pages " : "page ") + said)
        }
        let table = first.table?.replacingOccurrences(of: "\u{2013}", with: " to ")
        return FactText.capitalised([table, place.isEmpty ? nil : place.joined(separator: " ")].compactMap { $0 }
            .joined(separator: ", "))
    }

    /// Every place as printed ("Table 9, SM p.12; Table 5, II p.14"), or the file and heading.
    var display: String {
        guard !references.isEmpty else { return heading.isEmpty ? source : "\(source) \u{00A7} \(heading)" }
        return references.map { reference in
            let page = reference.page.map { (reference.isPDFPage ? "PDF p." : "p.") + $0 }
            let place = [reference.book, page].compactMap { $0 }.joined(separator: " ")
            return [reference.table, place.isEmpty ? nil : place].compactMap { $0 }.joined(separator: ", ")
        }.joined(separator: "; ")
    }
}

/// The places a core file's heading says its section was taken from (Plan MV P0): after its last
/// dash ("… — TABLE 9 SM p.12, TABLE 5 II p.14"), or in brackets at its end ("(integrated
/// control, II p.70)"). Pure.
///
/// Two neighbouring parts are one place when each gives what the other leaves out ("TABLE 34, SM
/// p.64"; "SM p.68, TABLE 40"). Two that both name a book or a page are two places, so a table is
/// never put on another book's page. A part that is neither is left out.
enum CoreCitation {

    private static let part = try! NSRegularExpression(
        pattern: #"^(?:(TABLES?|FIGURES?)\s+(\d{1,4}[A-Za-z]?(?:\s*[\x{2013}-]\s*\d{1,4}[A-Za-z]?)?))?\s*(?:(?:([A-Z][A-Za-z]{0,5})\s+)?p\.\s?(\d{1,4}(?:\s*[\x{2013}-]\s*\d{1,4})?))?$"#)

    /// The heading's own title, without its references, and the references.
    static func read(_ heading: String) -> (title: String, references: [FactCitation.Reference]) {
        let trimmed = heading.trimmingCharacters(in: .whitespaces)
        if let dash = trimmed.range(of: " \u{2014} ", options: .backwards) {
            let found = references(in: String(trimmed[dash.upperBound...]))
            if !found.isEmpty { return (trimmed[..<dash.lowerBound].trimmingCharacters(in: .whitespaces), found) }
        }
        if trimmed.hasSuffix(")"), let open = trimmed.range(of: "(", options: .backwards) {
            // The words in the brackets can be part of the title, so it keeps them.
            return (trimmed, references(in: String(trimmed[open.upperBound...].dropLast())))
        }
        return (trimmed, [])
    }

    static func references(in text: String) -> [FactCitation.Reference] {
        let read = text.split(separator: ",").map { reference(in: $0.trimmingCharacters(in: .whitespaces)) }
        var out: [FactCitation.Reference] = []
        // Whether the part just before was a place this one may be more of.
        var mayJoin = false
        for (index, reference) in read.enumerated() {
            guard let reference else {
                mayJoin = false
                continue
            }
            // A table between two pages could be on either, so it is joined to neither.
            let after = index + 1 < read.count ? read[index + 1] : nil
            let isBetweenPages = reference.book == nil && reference.page == nil && mayJoin
                && out.last?.table == nil && after != nil && after?.table == nil
            if mayJoin, !isBetweenPages, let joined = out.last?.joined(with: reference) {
                out[out.count - 1] = joined
            } else {
                out.append(reference)
            }
            mayJoin = !isBetweenPages
        }
        return out
    }

    private static func reference(in piece: String) -> FactCitation.Reference? {
        let ns = piece as NSString
        guard ns.length > 0,
              let match = part.firstMatch(in: piece, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
        var label: String?
        if let word = group(1), let number = group(2) {
            label = String(word.prefix(1)) + word.dropFirst().lowercased() + " " + number
        }
        return FactCitation.Reference(table: label, book: group(3), page: group(4))
    }
}
