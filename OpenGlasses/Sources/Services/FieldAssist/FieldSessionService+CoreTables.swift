import Foundation

/// `table_lookup` by table, row and column in a vault's own core tables (Plan MV P1).
///
/// The cell is found as it is in a manual's table, and said as a fact: its models, its conditions,
/// its own place, and no page the core doesn't print. `TableLookup.render` would say page 0.
extension FieldSessionService {

    struct CoreTableReading: Equatable {
        let reply: ManualReply
        var text: String { reply.text }
        /// Written for the technician. Otherwise it is for the model, and gives no value.
        let isForTechnician: Bool
    }

    /// What a core table says at a table, row and column, or nil when no core table is meant. A row
    /// decides which value it is, so the model can't choose one: every word of the table, the row
    /// and the column has to be in the technician's own turn.
    func readCoreTable(_ request: TableLookup.Request, said: String, turn: Int?) -> CoreTableReading? {
        guard request.document == nil, let entry = manualFacts, let session = activeSession else { return nil }
        let book = entry.book
        let outcome = TableLookup.resolve(request, in: book.tables)
        switch outcome {
        case .noTables, .notFound(.table, _, _), .notFound(.document, _, _), .ambiguous(.document, _, _): return nil
        case .ambiguous, .notFound:
            return CoreTableReading(reply: .init(TableLookup.render(outcome)), isForTechnician: false)
        case .notExtracted, .unclear: return CoreTableReading(reply: .init(book.miss(.unclear)), isForTechnician: true)
        case .found(let found):
            func answered(_ text: String) -> CoreTableReading { .init(reply: .init(text), isForTechnician: true) }
            let saidWords = Set(FactText.turnWords(said).map(\.key))
            let chosen = [request.table, request.row, request.column].compactMap { $0 }.joined(separator: " ")
            guard FactText.turnWords(chosen).allSatisfy({ saidWords.contains($0.key) }) else {
                return answered("Say which table and row you want, as the manual has them, or the value and its conditions.")
            }
            if let mismatch = TableLookup.mismatchLine(found) {
                return .init(reply: .init(mismatch), isForTechnician: false)
            }
            switch Self.coreFacts(found, said: said, equipment: activeEquipment, book: book) {
            case .nothing(let reason): return answered(book.miss(reason))
            case .needsModel: return answered("Which model is it?")
            case .facts(let facts):
                guard let first = facts.first else { return answered(book.miss(.notInManual)) }
                let between = found.between.map { _ in
                    ManualReply("\(request.row) is between two rows, so the manual prints no value for it. "
                                + "These are the two.")
                }
                let source = noteSource(first.fact.citation, book: book, turn: turn, sessionID: session.id)
                let values = ManualReply.joined([between, book.reply(for: facts)], separator: " ")
                return CoreTableReading(
                    reply: ManualReply.joined([values, source.map { ManualReply($0) }], separator: "\n\n")
                        .at(safetyPlace(for: facts.map(\.fact), said: said)),
                    isForTechnician: true)
            }
        }
    }

    enum CoreFacts {
        case facts([(fact: ManualFact, answer: FactAnswer)])
        case needsModel
        case nothing(FactResolver.Reason)
    }

    /// The facts at the cells a lookup found, for the unit the turn names or the one on the job.
    /// Pure.
    static func coreFacts(_ found: TableLookup.Found, said: String, equipment: EquipmentIdentity?,
                          book: ManualFactBook) -> CoreFacts {
        let document = book.tables.filter { $0.documentId == found.source.documentId }
        // Two tables alike in every word are in one section, under the same headings.
        guard let number = document.firstIndex(of: found.source) else { return .nothing(.notInManual) }
        let table = ManualFact.TableID(document: found.source.documentId, number: number)
        let rows = Set(found.rows.compactMap { found.source.table.rows.firstIndex(of: $0) })
        var facts = book.facts.facts.filter { fact in
            fact.table == table && rows.contains(fact.rowNumber) && fact.columnNumber.map(found.columns.contains) != false
        }
        guard !facts.isEmpty else { return .nothing(.notInManual) }

        let heard = FactGrounding.hear(said, vocabulary: book.vocabulary, models: book.models)
        guard heard.models.count <= 1 else { return .nothing(.severalModels) }
        if heard.models.isEmpty, let equipment, book.models.isUncovered(equipment) { return .nothing(.unitNotCovered) }
        let model = heard.models.first ?? equipment.flatMap(book.models.model(of:))
        if let model { facts.removeAll { $0.scope.verdict(for: model) == .excluded } }
        guard !facts.isEmpty else { return .nothing(.notForThisUnit) }
        if model == nil, facts.contains(where: { $0.kind == .value && $0.scope.isLimited }) { return .needsModel }

        facts.removeAll { fact in
            heard.values.contains { name, values in fact.value(of: name).map(values.contains) == false }
        }
        guard !facts.isEmpty else { return .nothing(.conditionNotInManual) }
        let answers = facts.map { ($0, FactAnswer($0, vocabulary: book.vocabulary)) }
        // One cell that can't be read clearly may be the one that was wanted.
        guard answers.allSatisfy({ $0.1 != nil }) else { return .nothing(.unclear) }
        return .facts(answers.compactMap { fact, answer in answer.map { (fact: fact, answer: $0) } })
    }
}
