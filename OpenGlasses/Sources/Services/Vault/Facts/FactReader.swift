import Foundation

/// Turns the rows and columns of a [[ManualTable]] into [[ManualFact]]s (Plan MV P0), whether the
/// table is in a vault's core file, was extracted from a PDF or was read from a photographed page.
/// Deterministic and pure.
///
/// **What makes a fact.** Every value cell that prints something. An empty cell or a dash makes
/// none. A code table's row is one fact, the code with everything the row says about it, and so is
/// a row `VaultPartsIndex` reads as a part.
///
/// **What makes none, or one nobody can hear.** A table whose grid couldn't be read, or that the
/// organisation wants checked first, makes no facts. A cell marked uncertain makes a fact whose
/// value is `.unclear`. One uncertain row name, column heading or cell that says which row it is, or
/// a missing piece of the table, makes every value in it unclear: the one that couldn't be read may be the one that was asked for.
struct FactReader {

    /// Part of what facts are cached by, with the vault's id, version and text: change it when the
    /// same table would give different facts.
    static let version = 1

    let vocabulary: FactVocabulary
    let models: FactModelList
    /// The vault's annotations of its manuals' rows (Plan MV P2), used only where a row's own words
    /// can't be read ([[FactAnnotations]]).
    var annotations: [VaultFactWords.Annotation] = []
    /// A company layer's: they annotate only rows the vault's own don't, and never change one.
    var companyAnnotations: [VaultFactWords.Annotation] = []

    private var headings: FactHeadingReader { FactHeadingReader(vocabulary: vocabulary, models: models) }

    /// Every fact in `sources`, in order. `parts` are the rows the vault's parts tables list.
    func facts(in sources: [TableLookup.Source], parts: [VaultPartsIndex.Part] = []) -> [ManualFact] {
        read(sources, parts: parts).facts
    }

    /// What became of each annotation over `sources` (Plan MV P2): the vault's in order, then the
    /// company layer's.
    func annotationOutcomes(in sources: [TableLookup.Source],
                            parts: [VaultPartsIndex.Part] = []) -> [FactAnnotations.Outcome] {
        read(sources, parts: parts).outcomes
    }

    private func read(_ sources: [TableLookup.Source],
                      parts: [VaultPartsIndex.Part]) -> (facts: [ManualFact], outcomes: [FactAnnotations.Outcome]) {
        func name(_ source: TableLookup.Source) -> String { "\(source.documentId)#\(source.table.label.lowercased())" }
        let missingPieces = Set(sources.filter { !$0.table.isExtracted }.map(name))
        let placed = annotate(sources)
        var outcomes = placed.outcomes
        var numbers: [String: Int] = [:]
        var facts: [ManualFact] = []
        for (index, source) in sources.enumerated() {
            let number = numbers[source.documentId, default: 0]
            numbers[source.documentId] = number + 1
            let made = self.facts(in: source, id: .init(document: source.documentId, number: number),
                                  hasMissingPiece: missingPieces.contains(name(source)), parts: parts,
                                  notes: placed.notes[index] ?? [:])
            facts += made.facts
            for (row, outcome) in made.outcomes {
                for annotation in placed.byRow[RowPlace(source: index, row: row)] ?? [] { outcomes[annotation] = outcome }
            }
        }
        return (facts, outcomes)
    }

    // MARK: - Annotations (Plan MV P2)

    private struct RowPlace: Hashable {
        let source: Int
        let row: Int
    }

    /// Where each annotation lands and what it says. A row two of one layer's annotations disagree
    /// about gets neither; one that two say the same of gets it once. A company's annotation of a
    /// row the vault's own annotate is used only through the vault's: the same, it shares its
    /// outcome; different, it is contradicted.
    private func annotate(_ sources: [TableLookup.Source]) -> (notes: [Int: [Int: FactAnnotations.Reading]],
                                                              byRow: [RowPlace: [Int]],
                                                              outcomes: [FactAnnotations.Outcome]) {
        let all = annotations + companyAnnotations
        var outcomes = [FactAnnotations.Outcome](repeating: .noTable, count: all.count)
        guard !all.isEmpty else { return ([:], [:], outcomes) }
        var placed: [(index: Int, key: RowPlace, reading: FactAnnotations.Reading)] = []
        for (index, place) in FactAnnotations.places(of: all, in: sources).enumerated() {
            switch place {
            case .nowhere(let outcome):
                outcomes[index] = outcome
            case .row(let source, let row):
                guard let reading = FactAnnotations.reading(all[index], headings: headings) else {
                    outcomes[index] = .unreadable
                    continue
                }
                placed.append((index: index, key: RowPlace(source: source, row: row), reading: reading))
                // Until its row is read; a row that gives no facts leaves it here.
                outcomes[index] = .differs
            }
        }
        var byRow: [RowPlace: [Int]] = [:]
        var notes: [Int: [Int: FactAnnotations.Reading]] = [:]
        let companyStart = annotations.count
        // Rows the vault's own annotate, used or not: a company's never settles one.
        var vaultRows = Set<RowPlace>()
        for layer in [placed.filter { $0.index < companyStart }, placed.filter { $0.index >= companyStart }] {
            let rows = Dictionary(grouping: layer, by: { $0.key })
            for (key, said) in rows {
                let readings = said.map { $0.reading }
                if vaultRows.contains(key) {
                    let taken = notes[key.source]?[key.row]
                    for entry in said where entry.reading != taken { outcomes[entry.index] = .contradicted }
                    byRow[key, default: []] += said.filter { $0.reading == taken }.map { $0.index }
                    continue
                }
                if said.contains(where: { $0.index < companyStart }) { vaultRows.insert(key) }
                guard let first = readings.first, readings.allSatisfy({ $0 == first }) else {
                    for entry in said { outcomes[entry.index] = .contradicted }
                    continue
                }
                notes[key.source, default: [:]][key.row] = first
                byRow[key, default: []] += said.map { $0.index }
            }
        }
        return (notes, byRow, outcomes)
    }

    // MARK: - One table

    /// A table, and what its own headings say.
    private struct Context {
        let source: TableLookup.Source
        let id: ManualFact.TableID
        /// Nothing says for certain which of its rows or columns is which.
        let isUnclear: Bool
        let titles: [(printed: String, read: FactHeadingReader.Title)]
        let citation: FactCitation?
        /// Columns whose cells say which row it is: its models, a condition, its unit.
        let sideColumns: [Int]
        /// Numbers of the rows that are parts.
        let partNumbers: Set<String>

        var table: ManualTable { source.table }
        var unreadTitles: [String] { titles.filter { !$0.read.isRead }.map(\.printed) }
    }

    /// What a row's name and its side cells say.
    private struct RowReading {
        var printed: [String] = []
        var conditions: [FactCondition] = []
        var quantities: [String] = []
        var scope: [FactScope.Part] = []
        var unit: String?
        var isRead = true
        /// Its models and conditions are an annotation's (Plan MV P2).
        var byAnnotation = false
    }

    /// A table's facts, and what became of the annotations of its rows (`notes`, by row number).
    private func facts(in source: TableLookup.Source, id: ManualFact.TableID, hasMissingPiece: Bool,
                       parts: [VaultPartsIndex.Part], notes: [Int: FactAnnotations.Reading])
        -> (facts: [ManualFact], outcomes: [Int: FactAnnotations.Outcome]) {
        let table = source.table
        guard table.isExtracted, !table.uncheckedWithheld, !table.rows.isEmpty, !table.columns.isEmpty else {
            return ([], notes.mapValues { _ in .tableUnclear })
        }

        var printedTitles = table.title.isEmpty ? [] : [table.title]
        var citation: FactCitation?
        var partNumbers: Set<String> = []
        if case .vaultCore(let file, let sections) = table.source {
            printedTitles = sections
            let own = sections.last.map(CoreCitation.read)
            let cited = sections.reversed().lazy.map { CoreCitation.read($0).references }.first { !$0.isEmpty }
            citation = FactCitation(references: cited ?? [], source: file, heading: own?.title ?? "")
            partNumbers = Set(parts.filter { $0.file == file && $0.heading == sections.last }.map(\.number))
        }
        let sideColumns = self.sideColumns(of: table)
        // A cell that says which row it is counts as part of the row's name.
        let isUnclear = hasMissingPiece || table.continues || table.columns.contains(where: \.uncertain)
            || table.rows.contains { row in
                row.keyUncertain || sideColumns.contains { $0 < row.cells.count && row.cells[$0].uncertain }
            }
        let context = Context(source: source, id: id, isUnclear: isUnclear,
                              titles: printedTitles.map { ($0, headings.readTitle($0)) }, citation: citation,
                              sideColumns: sideColumns, partNumbers: partNumbers)

        let isCodeTable = table.rowHeaders.first.map { vocabulary.codeHeadings.contains(FactText.phraseKey($0)) } == true
        let columns = table.columns.map { read($0) }
        let valueColumns = table.columns.indices.filter { !context.sideColumns.contains($0) }
        var outcomes: [Int: FactAnnotations.Outcome] = [:]
        var facts: [ManualFact] = []
        for (rowNumber, row) in table.rows.enumerated() {
            let note = notes[rowNumber]
            let number = key(of: row, in: table)
            if let number, context.partNumbers.contains(number) {
                if note != nil { outcomes[rowNumber] = .notAValueRow }
                facts += keyedFact(.part, key: number, row: row, number: rowNumber, in: context).map { [$0] } ?? []
                continue
            }
            if isCodeTable, let number {
                if note != nil { outcomes[rowNumber] = .notAValueRow }
                facts += keyedFact(.code, key: number, row: row, number: rowNumber, in: context).map { [$0] } ?? []
                continue
            }
            let own = read(row, in: context)
            func values(_ reading: RowReading) -> [ManualFact] {
                valueColumns.compactMap { index in
                    valueFact(row: row, number: rowNumber, reading: reading, column: index,
                              columnReading: columns[index], in: context)
                }
            }
            guard let note else {
                facts += values(own)
                continue
            }
            let byNote = annotated(own, by: note)
            if context.isUnclear {
                outcomes[rowNumber] = .tableUnclear
                facts += values(own)
            } else if own.isRead {
                let made = values(own)
                outcomes[rowNumber] = FactAnnotations.agrees(note, with: made) ? .agrees : .differs
                facts += made
            } else if let byNote,
                      !clashes(byNote, note: note, columns: valueColumns.map { columns[$0] }, in: context) {
                outcomes[rowNumber] = .used
                facts += values(byNote)
            } else {
                outcomes[rowNumber] = .differs
                facts += values(own)
            }
        }
        return (facts, outcomes)
    }

    /// The row as an annotation reads it, keeping what the row prints, or nil when the row names
    /// more than one quantity or nothing at all, which an annotation can't settle.
    private func annotated(_ own: RowReading, by note: FactAnnotations.Reading) -> RowReading? {
        guard own.quantities.count <= 1, !own.printed.isEmpty else { return nil }
        var reading = own
        reading.isRead = true
        reading.scope = [note.scope]
        reading.conditions = note.conditions
        reading.byAnnotation = true
        return reading
    }

    /// Whether an annotated row says something its column or its table's headings, read for
    /// certain, contradict: another value of a condition, or models they leave out. Then the
    /// annotation isn't used, and the reader's own reading stands.
    private func clashes(_ annotated: RowReading, note: FactAnnotations.Reading, columns: [FactHeadingReader.Result],
                         in context: Context) -> Bool {
        let titleScopes: [FactScope.Part] = context.titles.map(\.read.scope)
        for column in columns {
            let merged = conditions(annotated, column, titles: context.titles)
            if merged.rowsAndColumnsDisagree { return true }
            let without = conditions(RowReading(), column, titles: context.titles)
            if merged.unreadTitles.count > without.unreadTitles.count { return true }
            guard note.scope.isLimited else { continue }
            let covered = Set(note.scope.covered)
            for part in titleScopes + [column.scope] where part.isLimited {
                if !covered.isSubset(of: Set(part.covered)) { return true }
            }
        }
        return false
    }

    /// The columns that say which row it is rather than give a value: one headed "Models" or
    /// "Fits", or headed as a condition ("Fuel") with no numbers in it.
    private func sideColumns(of table: ManualTable) -> [Int] {
        table.columns.indices.filter { index in
            guard let heading = TableExtractor.withoutNoteLeaf(table.columns[index].path).last else { return false }
            if vocabulary.modelHeadings.contains(FactText.phraseKey(heading)) { return true }
            guard vocabulary.condition(headedBy: heading) != nil else { return false }
            return !table.rows.contains { row in
                guard index < row.cells.count else { return false }
                let body = TableExtractor.withoutMarkers(row.cells[index].text).body
                switch FactValue.read(body, vocabulary: vocabulary).value {
                case .number, .range: return true
                case .words, .entries, .unclear: return false
                }
            }
        }
    }

    /// Where the row's own headers start: a group heading printed over the rows comes first.
    private func headerStart(of row: ManualTable.Row, in table: ManualTable) -> Int {
        max(0, row.path.count - table.rowHeaders.count)
    }

    /// The row's first header: a code, or a part's number.
    private func key(of row: ManualTable.Row, in table: ManualTable) -> String? {
        let start = headerStart(of: row, in: table)
        guard start < row.path.count, !row.path[start].isEmpty else { return nil }
        return row.path[start]
    }

    // MARK: - Headings

    private func read(_ column: ManualTable.Column) -> FactHeadingReader.Result {
        let path = TableExtractor.withoutNoteLeaf(column.path)
        var result = headings.read(path.joined(separator: ", "), at: .column(unit: column.unit))
        // A heading that points to a note may be narrower than its own words.
        if path != column.path {
            result.isRead = false
            result.scope = .unread
            result.conditions = []
        }
        return result
    }

    private func read(_ row: ManualTable.Row, in context: Context) -> RowReading {
        let table = context.table
        var reading = RowReading()
        let start = headerStart(of: row, in: table)
        var elements: [(label: String?, text: String)] = row.path.enumerated().map { index, text in
            (index >= start && index - start < table.rowHeaders.count ? table.rowHeaders[index - start] : nil, text)
        }
        for index in context.sideColumns where index < row.cells.count {
            elements.append((TableExtractor.withoutNoteLeaf(table.columns[index].path).last, row.cells[index].text))
        }
        for (label, text) in elements {
            let labelKey = label.map(FactText.phraseKey)
            if labelKey == FactText.phraseKey("unit"), vocabulary.unit(written: text) != nil {
                // A column of units, not of models.
                reading.unit = text
                continue
            }
            if !text.isEmpty { reading.printed.append(text) }
            // Nothing printed may mean "as above", so it isn't nothing said.
            let isBlank = text.isEmpty || TableExtractor.isDash(text)
            let isModels = labelKey.map(vocabulary.modelHeadings.contains) == true
            let result = headings.read(text, at: isModels ? .models : .row(label: label))
            for name in result.quantities where !reading.quantities.contains(name) { reading.quantities.append(name) }
            guard result.isRead, !isBlank else {
                reading.isRead = false
                reading.scope.append(.unread)
                continue
            }
            reading.scope.append(result.scope)
            for condition in result.conditions where !reading.conditions.contains(condition) {
                reading.conditions.append(condition)
            }
        }
        // In a core file, a name alone over some rows may be their heading, or a row with nothing
        // printed. It is said, and never read as either.
        if case .vaultCore = table.source, start > 0 {
            reading.isRead = false
            reading.scope = reading.scope.map { _ in .unread }
        }
        let names = reading.conditions.map(\.name)
        if row.path.isEmpty || Set(names).count != names.count || reading.quantities.count > 1 {
            reading.isRead = false
            reading.scope.append(.unread)
        }
        // One part of a row's name that can't be read may change what another part of it means.
        if !reading.isRead { reading.conditions = [] }
        return reading
    }

    // MARK: - Facts

    private func valueFact(row: ManualTable.Row, number rowNumber: Int, reading: RowReading, column index: Int,
                           columnReading: FactHeadingReader.Result, in context: Context) -> ManualFact? {
        guard index < row.cells.count else { return nil }
        let table = context.table, cell = row.cells[index], column = table.columns[index]
        let body = TableExtractor.withoutMarkers(cell.text).body
        guard cell.uncertain || !(body.isEmpty || TableExtractor.isDash(body)) else { return nil }

        let columnName = TableExtractor.withoutNoteLeaf(column.path).joined(separator: ", ")
        let quantity = self.quantity(reading, rowName: reading.printed.joined(separator: ", "),
                                     columnReading, columnName: columnName, titles: context.titles.map(\.read))
        let merged = conditions(reading, columnReading, titles: context.titles)
        let isUnclear = context.isUnclear || cell.uncertain
        let read = FactValue.read(body, vocabulary: vocabulary)
        var unit: String?
        if !isUnclear {
            unit = read.unit
            if unit == nil, read.value.takesColumnUnit {
                unit = self.unit(of: quantity, reading, columnReading, titles: context.titles.map(\.read))
            }
        }
        var scope: [FactScope.Part] = context.titles.map(\.read.scope)
        scope += reading.scope
        scope.append(columnReading.scope)
        if merged.rowsAndColumnsDisagree { scope.append(.unread) }
        return ManualFact(
            kind: .value, quantity: quantity.name, quantityBasis: quantity.basis,
            conditions: context.isUnclear ? [] : merged.conditions,
            scope: FactScope(parts: context.isUnclear ? [.unread] : scope, list: models),
            value: isUnclear ? .unclear : read.value, printed: isUnclear ? "" : cell.text, unit: unit,
            unitIsInCell: !isUnclear && read.unit != nil, key: nil, row: reading.printed, column: column.path,
            unreadTitles: merged.unreadTitles, unreadRow: !reading.isRead || merged.rowsAndColumnsDisagree,
            unreadColumn: !columnReading.isRead || merged.rowsAndColumnsDisagree,
            notes: notes(row, columns: [index], in: context),
            hasMissingNote: hasMissingNote(row, columns: [index], in: context),
            pictureNote: pictureNote(row, in: context), hasUnclearHeadings: context.isUnclear,
            citation: citation(row, in: context), table: context.id, rowNumber: rowNumber, columnNumber: index,
            isAnnotated: reading.byAnnotation)
    }

    /// A code's or a part's row, as one fact.
    private func keyedFact(_ kind: ManualFact.Kind, key: String, row: ManualTable.Row, number rowNumber: Int,
                           in context: Context) -> ManualFact? {
        let table = context.table
        let start = headerStart(of: row, in: table)
        var entries: [FactValue.Entry] = []
        var scope = context.titles.map(\.read.scope)
        var isRead = true
        func add(_ label: String, _ text: String) {
            if vocabulary.modelHeadings.contains(FactText.phraseKey(label)) {
                let result = text.isEmpty ? nil : headings.read(text, at: .models)
                isRead = isRead && result?.isRead == true && result?.conditions.isEmpty == true
                scope.append(isRead ? (result?.scope ?? FactScope.Part.unread) : FactScope.Part.unread)
            }
            guard !text.isEmpty, !TableExtractor.isDash(text) else { return }
            entries.append(FactValue.Entry(label: label, text: text))
        }
        for (offset, text) in row.path.enumerated() where offset > start {
            add(offset - start < table.rowHeaders.count ? table.rowHeaders[offset - start] : "", text)
        }
        for (index, cell) in row.cells.enumerated() {
            add(index < table.columns.count ? table.columns[index].path.joined(separator: ", ") : "", cell.text)
        }
        // Found by its own name, so only its own row and the headings over it have to be clear.
        let isUnclear = row.keyUncertain || row.cells.contains(where: \.uncertain)
            || table.columns.contains(where: \.uncertain)
        guard isUnclear || !entries.isEmpty else { return nil }
        let columns = Array(table.columns.indices)
        return ManualFact(
            kind: kind, quantity: kind.rawValue, quantityBasis: .known, conditions: [],
            scope: FactScope(parts: scope, list: models), value: isUnclear ? .unclear : .entries(entries),
            printed: key, unit: nil, unitIsInCell: false, key: key, row: [key], column: [],
            unreadTitles: context.unreadTitles, unreadRow: !isRead, unreadColumn: false,
            notes: notes(row, columns: columns, in: context),
            hasMissingNote: hasMissingNote(row, columns: columns, in: context),
            pictureNote: pictureNote(row, in: context), hasUnclearHeadings: false,
            citation: citation(row, in: context), table: context.id, rowNumber: rowNumber, columnNumber: nil)
    }

    // MARK: - What a value is of

    /// The column's quantity, else the row's, else the one its table's own title names. A heading
    /// with something else in it gives only part of a quantity's name, and a title names it only for
    /// a row and a column read in full. With none, the heading as printed.
    private func quantity(_ row: RowReading, rowName: String, _ column: FactHeadingReader.Result, columnName: String,
                          titles: [FactHeadingReader.Title]) -> (name: String, basis: ManualFact.QuantityBasis) {
        let fromColumn = column.quantities.count == 1 ? column.quantities.first : nil
        let fromRow = row.quantities.count == 1 ? row.quantities.first : nil
        if let fromColumn, let fromRow, fromColumn != fromRow { return (fromColumn, .partly) }
        if let fromColumn { return (fromColumn, column.isRead ? .known : .partly) }
        if let fromRow { return (fromRow, row.isRead ? .known : .partly) }
        if let title = titles.last, title.quantities.count == 1, let name = title.quantities.first {
            return (name, column.isRead && row.isRead ? .known : .partly)
        }
        return (column.isPlain || columnName.isEmpty ? rowName : columnName, .printed)
    }

    /// The unit printed beside a value that doesn't print its own: its column's or its row's, and
    /// none when the two differ. Only when neither prints one, the unit its table's title prints
    /// for this one quantity, or the one the vault says it is printed in. Two that could apply and
    /// differ give no unit, since a wrong one is a wrong value.
    private func unit(of quantity: (name: String, basis: ManualFact.QuantityBasis), _ row: RowReading,
                      _ column: FactHeadingReader.Result, titles: [FactHeadingReader.Title]) -> String? {
        if let fromColumn = column.unit {
            guard let fromRow = row.unit else { return fromColumn }
            return vocabulary.isSameUnit(fromColumn, fromRow) ? fromColumn : nil
        }
        guard !column.printsUnit else { return nil }
        if let fromRow = row.unit { return fromRow }
        guard quantity.basis == .known else { return nil }
        let fromTitles = titles.flatMap(\.units)
        let fromVault = vocabulary.quantityUnits[FactText.phraseKey(quantity.name)]
        guard let first = fromTitles.first else { return fromVault }
        guard fromTitles.allSatisfy({ vocabulary.isSameUnit($0, first) }) else { return nil }
        if let fromVault { return vocabulary.isSameUnit(fromVault, first) ? fromVault : nil }
        return titles.last?.quantities == [quantity.name] ? first : nil
    }

    private struct Merged {
        var conditions: [FactCondition]
        var unreadTitles: [String]
        var rowsAndColumnsDisagree: Bool
    }

    /// The row's and the column's conditions, then any the titles add, in the order they are said.
    /// A row and a column that give one condition two values mean one of them was misunderstood, so
    /// neither says anything. A title they contradict is said as printed.
    private func conditions(_ row: RowReading, _ column: FactHeadingReader.Result,
                            titles: [(printed: String, read: FactHeadingReader.Title)]) -> Merged {
        var merged = Merged(conditions: row.conditions, unreadTitles: titles.filter { !$0.read.isRead }.map(\.printed),
                            rowsAndColumnsDisagree: false)
        for condition in column.conditions {
            guard let known = merged.conditions.first(where: { $0.name == condition.name }) else {
                merged.conditions.append(condition)
                continue
            }
            if known != condition { merged.rowsAndColumnsDisagree = true }
        }
        if merged.rowsAndColumnsDisagree { merged.conditions = [] }
        for title in titles {
            for condition in title.read.conditions {
                if let known = merged.conditions.first(where: { $0.name == condition.name }) {
                    if known != condition, !merged.unreadTitles.contains(title.printed) {
                        merged.unreadTitles.append(title.printed)
                    }
                } else {
                    merged.conditions.append(condition)
                }
            }
        }
        let order = vocabulary.conditions.map(\.name)
        merged.conditions.sort { (order.firstIndex(of: $0.name) ?? .max) < (order.firstIndex(of: $1.name) ?? .max) }
        return merged
    }

    // MARK: - Notes and place

    private func notes(_ row: ManualTable.Row, columns: [Int], in context: Context) -> [String] {
        TableLookup.notes(for: .init(source: context.source, rows: [row], columns: columns, between: nil,
                                     unreadPages: [])).map(\.text)
    }

    /// Whether a marker on the value, its row or its column points to no note the table holds.
    private func hasMissingNote(_ row: ManualTable.Row, columns: [Int], in context: Context) -> Bool {
        var markers = Set(row.path.flatMap { TableExtractor.withoutMarkers($0).markers })
        for index in columns {
            if index < row.cells.count { markers.formUnion(row.cells[index].markers) }
            if index < context.table.columns.count {
                markers.formUnion(context.table.columns[index].path.flatMap { TableExtractor.withoutMarkers($0).markers })
            }
        }
        return !markers.subtracting(context.table.notes.compactMap(\.marker)).isEmpty
    }

    private func pictureNote(_ row: ManualTable.Row, in context: Context) -> String? {
        guard context.table.source.isRecognised else { return nil }
        return TableLookup.pictureNote(documentName: context.source.documentName, page: row.page)
    }

    private func citation(_ row: ManualTable.Row, in context: Context) -> FactCitation {
        if let citation = context.citation { return citation }
        let table = context.table
        // The row's own page: the number printed on it when the manual prints one, and the PDF's
        // own beside it, so the page that opens is this one (Plan MV P2).
        let place = FactCitation.Reference(table: table.label.isEmpty ? nil : table.label,
                                           book: context.source.documentName, page: row.page.spoken,
                                           isPDFPage: row.page.printed == nil,
                                           documentId: context.source.documentId, physicalPage: row.page.physical)
        return FactCitation(references: [place], source: context.source.documentName, heading: table.title)
    }
}
