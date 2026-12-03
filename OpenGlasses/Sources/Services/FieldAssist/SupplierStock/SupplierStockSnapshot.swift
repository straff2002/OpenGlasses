import Foundation
import CryptoKit

// Plan NS §3 — what a supplier's sheet says, read once: the supplier, the sheet it came from (by a
// digest, never its link), when it was read, and a line per part and branch with its figure.
// Pure and headless: the sheet's CSV export and the Sheets API's `values.get` reply both come here.

/// One read of a supplier's stock sheet.
///
/// **Price columns are never read** (decision 7): the column finder keeps only the part, the
/// description, the branch and the figure, a CSV is parsed a second time keeping only those
/// columns, and there is no member here for anything else.
struct SupplierStockSnapshot: Codable, Equatable, Sendable {

    /// A branch's figure for a part, as the sheet gives it.
    enum Figure: Codable, Equatable, Sendable {
        /// A whole number: 6, or 0.
        case count(Int)
        /// The sheet says only that it has some ("in stock", "yes").
        case inStock
        /// The sheet says only that it has none ("out", "no").
        case out
        /// "TBD", "-", blank, or anything that isn't a figure.
        case unknown

        /// Whether the branch has any by this figure.
        var hasSome: Bool {
            switch self {
            case .count(let n): return n > 0
            case .inStock: return true
            case .out, .unknown: return false
            }
        }
    }

    struct Line: Codable, Equatable, Sendable {
        /// The part number as the sheet prints it. Nil for a line with none.
        var part: String?
        /// What it is. The part number when the sheet gives no description.
        var description: String
        /// The branch the figure is for. Nil when the sheet has no branch column (one list, or one
        /// tab per branch).
        var branch: String?
        var figure: Figure
    }

    /// The header cells the read used, for Settings' Test button.
    struct Columns: Codable, Equatable, Sendable {
        var part: String?
        var description: String?
        var branch: String?
        var quantity: String
    }

    let supplierId: String
    let supplierName: String
    /// `SupplierSheetIdentity.digest` of the tab: which sheet this copy is of, without its link.
    let sheet: String
    let readAt: Date
    let lines: [Line]
    let columns: Columns
}

/// Which sheet a copy is of, kept without the link: the first 16 hex characters of the SHA-256 of
/// the sheet's kind, id and tab. A copy whose digest is not the configured sheet's is not used.
enum SupplierSheetIdentity {
    static func digest(_ reference: SupplierSheetReference, tab: String? = nil) -> String {
        digest([(reference, tab)], branches: []) ?? ""
    }

    /// Every sheet a supplier is read from, and the company's branches (a copy filtered to other
    /// branches is not this one's). Nil for no sheet.
    static func digest(_ sheets: [(SupplierSheetReference, String?)], branches: [SupplierContract.Branch]) -> String? {
        guard !sheets.isEmpty else { return nil }
        let parts = sheets.map { reference, tab in
            [reference.kind.rawValue, reference.key, reference.gid ?? "", tab ?? ""].joined(separator: "\n")
        } + [branches.map { SupplierContract.branchKey($0.name) }.sorted().joined(separator: "\n")]
        let input = parts.joined(separator: "\n--\n")
        return SHA256.hash(data: Data(input.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

/// The columns a profile names outright (`SupplierContract.Entry.columns`), when the header words
/// don't find them.
struct SupplierColumnNames: Equatable, Sendable {
    var part: String?
    var description: String?
    var branch: String?
    var quantity: String?

    init(part: String? = nil, description: String? = nil, branch: String? = nil, quantity: String? = nil) {
        self.part = part; self.description = description; self.branch = branch; self.quantity = quantity
    }

    init(_ columns: [String: String]?) {
        self.init(part: columns?["part"], description: columns?["description"], branch: columns?["branch"],
                  quantity: columns?["quantity"])
    }
}

/// Reads a supplier's sheet into lines (§3). The header is found among the first ten rows by its
/// words (IH's synonyms plus branch, location, store, available, on hand, qty), so titles above it
/// are passed over; section rows (no part, no description), repeated headers and totals are skipped.
enum SupplierStockSheetReader {

    enum Failure: Error, Equatable, Sendable {
        case notText
        case tooLarge
        case tooManyRows
        case unterminatedQuote
        /// No row in the first ten names a part or description and a figure.
        case noHeader
        /// A header, and no line under it.
        case noRows
        /// The Sheets API's reply was not a `values.get` reply.
        case notASheetsReply
    }

    struct Read: Equatable, Sendable {
        let lines: [SupplierStockSnapshot.Line]
        let columns: SupplierStockSnapshot.Columns
    }

    /// How many rows down the header may be.
    static let headerSearchRows = 10
    /// The most bytes a Sheets API reply may weigh: its JSON carries quotes and commas a CSV doesn't.
    static let maximumSheetsReplyBytes = 4 * 1_024 * 1_024

    enum Role: CaseIterable { case part, description, branch, quantity }

    /// The header words, by role. IH's van stock synonyms, without the ones that mean something
    /// else on a supplier's list ("location" is a branch here, not a bin), plus the branch words.
    static let headerWords: [Role: Set<String>] = {
        var part = VanStockSheet.headerSynonyms[.partNumber] ?? []
        part.formUnion(["part no.", "part num", "mfr part", "mfg part", "manufacturer part", "item number", "item no"])
        var description = VanStockSheet.headerSynonyms[.description] ?? []
        description.formUnion(["product", "product name", "product description"])
        var quantity = VanStockSheet.headerSynonyms[.onHand] ?? []
        quantity.formUnion(["available", "avail", "qty available", "quantity available", "available qty", "in stock",
                            "stock level", "on hand", "qty", "branch qty", "free stock"])
        let branch: Set<String> = ["branch", "location", "store", "warehouse", "site", "branch name", "store name", "depot"]
        return [.part: part, .description: description, .branch: branch, .quantity: quantity]
    }()

    /// Header words that are never a column we read, even where another list would take them as one.
    static let neverRead: Set<String> = ["price", "cost", "unit price", "list price", "net price", "sell", "sell price",
                                         "your price", "dealer price", "msrp", "retail", "margin", "discount"]

    // MARK: Sources

    /// The tab's CSV export. The first ten records are read to find the header; the file is then
    /// read again keeping only the four columns, so no other cell is held.
    static func read(csv data: Data, names: SupplierColumnNames = SupplierColumnNames()) -> Result<Read, Failure> {
        guard data.count <= CSVReader.maximumFileBytes else { return .failure(.tooLarge) }
        guard var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
            return .failure(.notText)
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let top: [[String]]
        switch CSVReader.read(prefix(of: text, records: headerSearchRows)) {
        case .success(let rows): top = rows
        case .failure(let failure): return .failure(map(failure))
        }
        guard let header = header(in: top, names: names) else { return .failure(.noHeader) }
        let kept = header.indices
        switch CSVReader.read(text, keeping: kept) {
        case .failure(let failure): return .failure(map(failure))
        case .success(let rows):
            // `keeping` gives each row its kept columns in index order: map the roles onto them.
            var position: [Int: Int] = [:]
            for (offset, index) in kept.enumerated() { position[index] = offset }
            let roles = header.columns.mapValues { position[$0]! }
            return lines(Array(rows.dropFirst(header.row + 1)), roles: roles, headerCells: header.cells)
        }
    }

    /// A Sheets API `spreadsheets.values.get` reply (`majorDimension` ROWS). Only the four columns
    /// are taken from each row.
    static func read(sheetsValues data: Data, names: SupplierColumnNames = SupplierColumnNames()) -> Result<Read, Failure> {
        guard data.count <= maximumSheetsReplyBytes else { return .failure(.tooLarge) }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.notASheetsReply)
        }
        if let dimension = object["majorDimension"] as? String, dimension != "ROWS" { return .failure(.notASheetsReply) }
        guard object["range"] is String || object["values"] != nil else { return .failure(.notASheetsReply) }
        guard let raw = object["values"] as? [Any] ?? (object["values"] == nil ? [] : nil) else {
            return .failure(.notASheetsReply)
        }
        guard raw.count <= CSVReader.maximumRows + headerSearchRows else { return .failure(.tooManyRows) }
        let rows: [[String]] = raw.map { row in
            ((row as? [Any]) ?? []).prefix(CSVReader.maximumColumns).map(cellText)
        }
        return read(rows: rows, names: names)
    }

    /// Rows already split into cells.
    static func read(rows: [[String]], names: SupplierColumnNames = SupplierColumnNames()) -> Result<Read, Failure> {
        guard let header = header(in: Array(rows.prefix(headerSearchRows)), names: names) else { return .failure(.noHeader) }
        return lines(Array(rows.dropFirst(header.row + 1)), roles: header.columns, headerCells: header.cells)
    }

    // MARK: The header

    struct Header: Equatable {
        let row: Int
        /// Role → column index in the row.
        let columns: [Role: Int]
        /// Role → the header cell, for the Test button.
        let cells: [Role: String]
        /// The column indices to keep, ascending.
        var indices: [Int] { Array(Set(columns.values)).sorted() }
    }

    /// The first row among `rows` that names a part or a description, and a figure. A column the
    /// profile names outright wins over the words.
    static func header(in rows: [[String]], names: SupplierColumnNames) -> Header? {
        let named: [Role: String] = [.part: names.part, .description: names.description, .branch: names.branch,
                                     .quantity: names.quantity].compactMapValues { $0.map(VanStockSheet.headerWord) }
        for (offset, row) in rows.enumerated() {
            var columns: [Role: Int] = [:]
            var cells: [Role: String] = [:]
            for (index, raw) in row.enumerated() {
                let word = VanStockSheet.headerWord(raw)
                guard !word.isEmpty, !neverRead.contains(word) else { continue }
                if let role = named.first(where: { $0.value == word })?.key, columns[role] == nil {
                    columns[role] = index
                    cells[role] = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            for (index, raw) in row.enumerated() where !columns.values.contains(index) {
                let word = VanStockSheet.headerWord(raw)
                guard !word.isEmpty, !neverRead.contains(word) else { continue }
                for role in Role.allCases where columns[role] == nil && named[role] == nil
                    && headerWords[role]?.contains(word) == true {
                    columns[role] = index
                    cells[role] = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
            if (columns[.part] != nil || columns[.description] != nil) && columns[.quantity] != nil {
                return Header(row: offset, columns: columns, cells: cells)
            }
        }
        return nil
    }

    // MARK: Lines

    private static func lines(_ rows: [[String]], roles: [Role: Int],
                              headerCells: [Role: String]) -> Result<Read, Failure> {
        guard rows.count <= CSVReader.maximumRows else { return .failure(.tooManyRows) }
        func cell(_ row: [String], _ role: Role) -> String {
            guard let index = roles[role], index < row.count else { return "" }
            return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var lines: [SupplierStockSnapshot.Line] = []
        for row in rows {
            let part = cell(row, .part), description = cell(row, .description)
            guard !part.isEmpty || !description.isEmpty else { continue }
            // A header repeated down the sheet, or a totals row.
            if VanStockSheet.headerWord(part) == headerCells[.part].map(VanStockSheet.headerWord)
                || VanStockSheet.headerWord(description) == headerCells[.description].map(VanStockSheet.headerWord) { continue }
            if isTotal(part) || isTotal(description) { continue }
            let branch = cell(row, .branch), quantity = cell(row, .quantity)
            // A section row ("MOTORS"): one name, no branch, no figure.
            if quantity.isEmpty, branch.isEmpty, part.isEmpty || description.isEmpty { continue }
            lines.append(.init(part: part.isEmpty ? nil : part, description: description.isEmpty ? part : description,
                               branch: branch.isEmpty ? nil : branch, figure: figure(quantity)))
        }
        guard !lines.isEmpty else { return .failure(.noRows) }
        let columns = SupplierStockSnapshot.Columns(part: headerCells[.part], description: headerCells[.description],
                                                    branch: headerCells[.branch], quantity: headerCells[.quantity] ?? "")
        return .success(Read(lines: lines, columns: columns))
    }

    private static func isTotal(_ text: String) -> Bool {
        let word = text.lowercased()
        return word == "total" || word.hasPrefix("total ") || word.hasPrefix("total:") || word.hasPrefix("subtotal")
            || word.hasPrefix("grand total")
    }

    // MARK: Figures

    static let unknownWords: Set<String> = ["-", "–", "—", "tbd", "tba", "?", "n/a", "na", "call", "ask", "unknown", "x", "pending"]
    static let inStockWords: Set<String> = ["in stock", "yes", "y", "available", "in", "✓", "✔", "true", "stocked", "plenty"]
    static let outWords: Set<String> = ["out", "out of stock", "no", "n", "none", "sold out", "false", "oos", "nil", "nla"]

    /// A cell as a figure: a whole number (thousands commas and a ".0" allowed), "in stock" or "out"
    /// where the sheet says only that, and unknown for anything else, a negative or a fraction among
    /// them.
    static func figure(_ raw: String) -> SupplierStockSnapshot.Figure {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.isEmpty || unknownWords.contains(text) { return .unknown }
        if inStockWords.contains(text) { return .inStock }
        if outWords.contains(text) { return .out }
        var digits = text.replacingOccurrences(of: ",", with: "")
        if let point = digits.firstIndex(of: ".") {
            let fraction = digits[digits.index(after: point)...]
            guard !fraction.isEmpty, fraction.allSatisfy({ $0 == "0" }) else { return .unknown }
            digits = String(digits[..<point])
        }
        guard !digits.isEmpty, digits.count <= 9, digits.unicodeScalars.allSatisfy({ (48...57).contains($0.value) }),
              let value = Int(digits) else { return .unknown }
        return .count(value)
    }

    // MARK: Helpers

    /// The first `records` records of a CSV text, whole: a line break inside quotes is not a record's end.
    static func prefix(of text: String, records: Int) -> String {
        var inQuotes = false
        var seen = 0
        var end = text.endIndex
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "\"" { inQuotes.toggle() }
            else if (character == "\n" || character == "\r\n") && !inQuotes {
                seen += 1
                if seen == records { end = text.index(after: index); break }
            }
            index = text.index(after: index)
        }
        return String(text[..<end])
    }

    private static func cellText(_ value: Any) -> String {
        switch value {
        case let text as String: return text
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        default: return ""
        }
    }

    private static func map(_ failure: CSVReader.Failure) -> Failure {
        switch failure {
        case .notText: return .notText
        case .tooLarge: return .tooLarge
        case .tooManyRows: return .tooManyRows
        case .unterminatedQuote: return .unterminatedQuote
        }
    }
}
