import Foundation

/// A core file's sections and what is in them (Plan MV P0): the one scan [[CoreTableReader]] and
/// [[CardBuilder]] share, so a line is a table's or it is prose, never both and never neither. Pure.
enum CoreMarkdown {

    struct Table: Equatable {
        let header: [String]
        /// Each row's cells, as many as it has.
        let rows: [[String]]
    }

    struct Section: Equatable {
        /// The headings it is under, outermost first, without their `#`s. Empty for text before any.
        let headings: [String]
        /// Its lines that aren't a table's.
        var prose: [String] = []
        var tables: [Table] = []
    }

    /// The file's sections, in order. A table is a line of cells over a `|---|---|` line with as
    /// many, then the lines of cells under it. Anything in a code fence is prose.
    static func sections(in markdown: String) -> [Section] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var out: [Section] = []
        var open = Section(headings: [])
        var stack: [(level: Int, title: String)] = []
        var isFenced = false
        func close() {
            if !open.headings.isEmpty || !open.tables.isEmpty || open.prose.contains(where: { !$0.isEmpty }) {
                out.append(open)
            }
        }
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                isFenced.toggle()
                index += 1
                continue
            }
            if !isFenced {
                let level = line.prefix { $0 == "#" }.count
                if (1...6).contains(level), line.dropFirst(level).first == " " {
                    close()
                    while let last = stack.last, last.level >= level { stack.removeLast() }
                    stack.append((level, line.dropFirst(level).trimmingCharacters(in: .whitespaces)))
                    open = Section(headings: stack.map(\.title))
                    index += 1
                    continue
                }
                if line.hasPrefix("|"), index + 1 < lines.count, isDelimiter(lines[index + 1]) {
                    let header = cells(line)
                    if cells(lines[index + 1]).count == header.count {
                        var rows: [[String]] = []
                        index += 2
                        while index < lines.count, lines[index].hasPrefix("|") {
                            rows.append(cells(lines[index]))
                            index += 1
                        }
                        open.tables.append(Table(header: header, rows: rows))
                        continue
                    }
                }
            }
            open.prose.append(line)
            index += 1
        }
        close()
        return out
    }

    private static func isDelimiter(_ line: String) -> Bool {
        line.hasPrefix("|") && line.contains("-") && line.allSatisfy { "|-: ".contains($0) }
            && cells(line).allSatisfy { !$0.isEmpty }
    }

    /// A line's cells, trimmed. `\|` is a bar in a cell, not the end of one. Bold and code marks
    /// are the file's, not the manual's, and are left out; a lone asterisk is a footnote's and stays.
    static func cells(_ line: String) -> [String] {
        var body = Substring(line)
        if body.hasPrefix("|") { body = body.dropFirst() }
        if body.hasSuffix("|"), !body.hasSuffix("\\|") { body = body.dropLast() }
        var out: [String] = []
        var cell = ""
        var isEscaped = false
        for character in body {
            if isEscaped {
                cell += character == "|" ? "|" : "\\" + String(character)
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if character == "|" {
                out.append(cell)
                cell = ""
            } else {
                cell.append(character)
            }
        }
        out.append(isEscaped ? cell + "\\" : cell)
        return out.map(plain)
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: #"\*\*(?=\S)([^*]+?)(?<=\S)\*\*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}

/// The pipe tables in a vault's core files as [[ManualTable]]s (Plan MV P0), so the values an
/// author wrote into `service_values.md` are read by the rules a PDF's are. In memory only: the
/// source is `.vaultCore`, which can't be stored. Pure.
///
/// - The first column names the rows, and any after it that never hold a value, by the rule
///   extracted tables use (`TableExtractor.stubCount`).
/// - A row with a name and nothing else goes over the rows under it, up to the next one. It may be
///   their heading or a row with nothing printed, so no row under it is read.
/// - A row with more or fewer cells than the header could have its values under the wrong heading,
///   so the row and its cells are marked uncertain: no value is given from it, nor from its table.
/// - The page, and the book's own number for the table, are in the heading ([[CoreCitation]]). The
///   table has the book's label when its section gives one and holds one table. Otherwise it has
///   its heading for a label, numbered when the section holds several.
enum CoreTableReader {

    static func tables(in files: [(filename: String, contents: String)]) -> [ManualTable] {
        files.flatMap { tables(in: $0.contents, file: $0.filename) }
    }

    static func tables(in markdown: String, file: String) -> [ManualTable] {
        CoreMarkdown.sections(in: markdown).flatMap { section in
            section.tables.enumerated().compactMap { number, table in
                self.table(table, number: number, in: section, file: file)
            }
        }
    }

    private static func table(_ table: CoreMarkdown.Table, number: Int, in section: CoreMarkdown.Section,
                              file: String) -> ManualTable? {
        let count = table.header.count
        guard count >= 2, !table.rows.isEmpty else { return nil }
        let whole = table.rows.filter { $0.count == count }
        let stubs = TableExtractor.stubCount(
            columns: count,
            prints: { column in whole.contains { !$0[column].isEmpty } },
            holdsNumber: { column in whole.contains { isNumeric($0[column]) } })

        let columns = table.header[stubs...].map { heading in
            ManualTable.Column(path: heading.isEmpty ? [] : [heading], unit: TableExtractor.unit(in: [heading]))
        }
        var group: String?
        let rows = table.rows.map { cells -> ManualTable.Row in
            let isWhole = cells.count == count
            // Nothing but a name goes over the rows under it, as a heading printed alone does in a
            // table read off a page. It could be only a row with no values, so [[FactReader]]
            // reads no row under one.
            if isWhole, !cells[0].isEmpty, cells.dropFirst().allSatisfy(\.isEmpty) {
                group = cells[0]
                let blanks = columns.map { _ in ManualTable.Cell(text: "") }
                return ManualTable.Row(path: [cells[0]], cells: blanks, page: .unpaged)
            }
            let padded = cells + Array(repeating: "", count: max(0, count - cells.count))
            let values = zip(padded[stubs..<count], columns).map { text, column -> ManualTable.Cell in
                var cell = TableExtractor.parseCell(text, markers: [], columnUnit: column.unit)
                cell.uncertain = !isWhole
                return cell
            }
            return ManualTable.Row(path: (group.map { [$0] } ?? []) + padded[..<stubs], cells: values,
                                   page: .unpaged, keyUncertain: !isWhole)
        }

        let heading = CoreCitation.read(section.headings.last ?? "")
        let name = heading.title.isEmpty ? file : heading.title
        let label: String, title: String
        if section.tables.count == 1, let book = heading.references.first?.table {
            (label, title) = (book, name)
        } else {
            (label, title) = (section.tables.count == 1 ? name : "\(name), table \(number + 1)", "")
        }
        return ManualTable(label: label, title: title, page: .unpaged, rowHeaders: Array(table.header[..<stubs]),
                           columns: Array(columns), rows: rows,
                           source: .vaultCore(file: file, headings: section.headings))
    }

    /// A cell that is one number or two joined by a dash, with or without a unit.
    private static func isNumeric(_ text: String) -> Bool {
        if TableExtractor.parseCell(text, markers: [], columnUnit: nil).value != nil { return true }
        return TableExtractor.withoutMarkers(text).body.range(
            of: #"^[-+\x{2212}]?\d[\d.,]*\s*(?:[\x{2013}\x{2014}-]|to)\s*\d[\d.,]*(?:\s*[^\s\d]{1,8})?$"#,
            options: .regularExpression) != nil
    }
}
