import Foundation

/// How a vault's `facts.json` annotations reach the rows of its imported manuals' tables (Plan MV
/// P2). Pure.
///
/// An annotation says, for one row as printed, its models and its conditions in the vault's words
/// ("Table 39", row "Low, 090XV60C natural gas": models 090XV60C, low fire, natural gas). Its words
/// are read by the same [[FactHeadingReader]] as a row's own headings, so it can say only what a
/// heading could, and it never carries a value: every value is still read from the manual's table.
///
/// - **Where it lands.** A table of an imported manual whose label is the annotation's
///   (`TableChecks.sameLabel`, as a table check is matched), in the manual it names when it names
///   one. A row whose headings, compared as `table_lookup` compares a row (`TableLookup.normalised`),
///   are the annotation's row: all of them, or those after a group heading printed over them. Only
///   one table and one row may fit. A core file's tables are the vault's own text, and are never
///   annotated.
/// - **When it is used.** Only for a row the reader couldn't read from its own words. A row read in
///   full keeps its reading, and an annotation that says otherwise is reported, never applied.
/// - **When it is not.** When the row's column or its table's headings were read and say another
///   condition or other models, the reader's reading stands and the row stays unread. A row of a
///   code or a part, a table that couldn't be read clearly, and two annotations of one row that
///   disagree are never changed.
///
/// The validator reports what became of each one ([[FactReader]]`.annotationOutcomes`).
enum FactAnnotations {

    /// What became of one annotation.
    enum Outcome: Equatable {
        /// It gave its row the models and conditions the row's own words couldn't.
        case used
        /// The row was read in full, and it says what the annotation says.
        case agrees
        /// The row was read in full, or its column or its table's headings were, and they say
        /// something else or less. The app's own reading stands.
        case differs
        /// None of the vault's manuals has a table by that label (in the manual it names).
        case noTable
        /// The table prints no row that way.
        case noRow
        /// More than one table or row fits. Naming the manual may settle it.
        case ambiguous
        /// Its models or conditions aren't all words and models the vault knows, or it says neither.
        case unreadable
        /// A code's or a part's row, which an annotation doesn't change.
        case notAValueRow
        /// Its table couldn't be read clearly, so nothing says which row is which.
        case tableUnclear
        /// Another annotation of the same row says otherwise, so neither is used.
        case contradicted
    }

    /// An annotation's models and conditions, read as a row's headings are.
    struct Reading: Equatable {
        let scope: FactScope.Part
        let conditions: [FactCondition]
    }

    /// What `annotation` says, or nil when any of it can't be read with the vault's words and
    /// models, or it says nothing. Its models are read as a "Models" cell is, and its conditions as a
    /// row's name, with no quantity, unit or model among them.
    static func reading(_ annotation: VaultFactWords.Annotation, headings: FactHeadingReader) -> Reading? {
        var scope = FactScope.Part.unstated
        if let models = annotation.models {
            let read = headings.read(models, at: .models)
            guard read.isRead, read.conditions.isEmpty, read.quantities.isEmpty else { return nil }
            scope = read.scope
        }
        var conditions: [FactCondition] = []
        if let words = annotation.conditions {
            let read = headings.read(words, at: .row(label: nil))
            guard read.isRead, read.quantities.isEmpty, read.scope.reading == .unstated else { return nil }
            conditions = read.conditions
        }
        guard scope.reading != .unstated || !conditions.isEmpty else { return nil }
        return Reading(scope: scope, conditions: conditions)
    }

    /// Where an annotation lands.
    enum Place: Equatable {
        case row(source: Int, row: Int)
        case nowhere(Outcome)
    }

    /// Where each of `annotations` lands among `sources`, in order.
    static func places(of annotations: [VaultFactWords.Annotation], in sources: [TableLookup.Source]) -> [Place] {
        annotations.map { place(of: $0, in: sources) }
    }

    static func place(of annotation: VaultFactWords.Annotation, in sources: [TableLookup.Source]) -> Place {
        var tables = sources.indices.filter { index in
            let source = sources[index]
            if case .vaultCore = source.table.source { return false }
            return TableChecks.sameLabel(source.table.label, annotation.table)
        }
        if let document = annotation.document {
            let wanted = FactText.phraseKey(document)
            tables = tables.filter { FactText.phraseKey(sources[$0].documentName) == wanted }
        }
        guard !tables.isEmpty else { return .nowhere(.noTable) }
        let wanted = TableLookup.normalised(annotation.row)
        guard !wanted.isEmpty else { return .nowhere(.noRow) }
        var found: [(source: Int, row: Int)] = []
        for index in tables {
            let table = sources[index].table
            for (number, row) in table.rows.enumerated() where names(row, in: table).contains(wanted) {
                found.append((index, number))
            }
        }
        guard let first = found.first else { return .nowhere(.noRow) }
        return found.count == 1 ? .row(source: first.source, row: first.row) : .nowhere(.ambiguous)
    }

    /// A row's headings as an annotation may print them: all of them, or those after a group
    /// heading printed over the rows.
    static func names(_ row: ManualTable.Row, in table: ManualTable) -> Set<String> {
        let start = max(0, row.path.count - table.rowHeaders.count)
        let all = TableLookup.normalised(row.path.joined(separator: " "))
        let own = TableLookup.normalised(row.path.dropFirst(start).joined(separator: " "))
        return Set([all, own].filter { !$0.isEmpty })
    }

    /// Whether a row read in full says what `reading` says: each of its conditions, and its models
    /// when it names some, in every value the row gives.
    static func agrees(_ reading: Reading, with facts: [ManualFact]) -> Bool {
        guard !facts.isEmpty else { return false }
        return facts.allSatisfy { fact in
            let conditionsAgree = reading.conditions.allSatisfy { fact.value(of: $0.name) == $0.value }
            guard reading.scope.isLimited else { return conditionsAgree }
            let covered: Set<FactModelList.Model>? = fact.scope.coveredModels.map { Set($0) }
            return conditionsAgree && covered == Set(reading.scope.covered)
        }
    }
}
