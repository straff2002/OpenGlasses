import Foundation

/// Plan MV P2 — the vault check's questions about values, pure.
///
/// An author asks for a value as a technician would ("manifold pressure on low fire, natural gas"),
/// for one of the vault's models or none, and says which manual and PDF page print it. The check asks
/// the same resolver a job asks, over the vault's own files and its manuals' stored tables, with
/// their annotations, and shows what it gives: one value with its place, the question it would ask
/// back, two places that disagree, or nothing. A question is **right** when it gives one value printed
/// on that page of that manual. The author reads the value beside it, on this phone, and judges
/// whether it is the right one for the model. No model, no network, and nothing kept but the question.
///
/// Beside the score: each table of the vault's manuals with rows the app can't read, and how many of
/// the vault's annotations are used.
enum VaultFactCheck {

    struct Question: Equatable {
        let text: String
        /// The model it is asked for, as the vault lists it; nil for no unit.
        let model: String?
        /// The manual and PDF page that print the value; nil when the author hasn't said.
        let expected: VaultCheck.PageRef?
    }

    enum Answer: Equatable {
        /// One value, as shown, and where it is printed: a manual's page, or none for the vault's
        /// own notes.
        case value(display: String, place: VaultCheck.PageRef?)
        /// What a job would ask back.
        case askedBack(String)
        /// Printed differently in more than one place.
        case disputed(places: Int)
        /// No value.
        case nothing
    }

    struct Result: Equatable {
        let question: Question
        let answer: Answer
        var isRight: Bool {
            guard let expected = question.expected, case .value(_, let place) = answer else { return false }
            return place == expected
        }
    }

    struct Score: Equatable {
        /// Questions with a page to be right about.
        let asked: Int
        let right: Int
        let results: [Result]
    }

    /// A table of a manual with rows whose models or conditions the app can't read.
    struct UnreadTable: Equatable {
        let manual: String
        let table: String
        let rows: Int
    }

    /// What a resolver's outcome shows. `keyForDocument` gives a stored manual's key.
    static func answer(_ outcome: FactResolver.Outcome, keyForDocument: (String) -> String?) -> Answer {
        switch outcome {
        case .fact(let fact, let answer):
            let reference = fact.citation.references.first
            var place: VaultCheck.PageRef?
            if let document = reference?.documentId, let page = reference?.physicalPage, let key = keyForDocument(document) {
                place = VaultCheck.PageRef(key: key, page: page)
            }
            return .value(display: answer.display, place: place)
        case .question(let question): return .askedBack(question.spoken)
        case .disputed(let facts): return .disputed(places: facts.count)
        case .nothing: return .nothing
        }
    }

    static func score(_ questions: [Question], answers: [Answer]) -> Score {
        let results = zip(questions, answers).map { Result(question: $0, answer: $1) }
        let asked = results.filter { $0.question.expected != nil }
        return Score(asked: asked.count, right: asked.filter(\.isRight).count, results: results)
    }

    /// The tables of imported manuals with value rows the app can't read, by manual and label, in
    /// the order the facts give them. A vault's own files aren't among them: their rows are its
    /// author's text to rewrite.
    static func unreadTables(_ facts: [ManualFact]) -> [UnreadTable] {
        var order: [ManualFact.TableID] = []
        var rows: [ManualFact.TableID: Set<Int>] = [:]
        var names: [ManualFact.TableID: (manual: String, table: String)] = [:]
        for fact in facts where fact.kind == .value && fact.unreadRow && !fact.hasUnclearHeadings
            && !ManualFactSet.isCore(document: fact.table.document) {
            if rows[fact.table] == nil {
                order.append(fact.table)
                names[fact.table] = (fact.citation.source, fact.citation.references.first?.table ?? fact.citation.heading)
            }
            rows[fact.table, default: []].insert(fact.rowNumber)
        }
        return order.compactMap { id in
            guard let name = names[id] else { return nil }
            return UnreadTable(manual: name.manual, table: name.table, rows: rows[id]?.count ?? 0)
        }
    }
}

/// Plan MV P2 — the vault check's value questions, run on the phone against the vault as a job reads
/// it. Nothing is stored but the author's questions, and no value is.
@MainActor
enum VaultFactCheckRunner {

    struct Report: Equatable {
        let score: VaultFactCheck.Score
        let unread: [VaultFactCheck.UnreadTable]
        /// The vault's annotations (its own and its company layer's), and how many are used or agree.
        let annotations: Int
        let annotationsUsed: Int
    }

    static func run(manifest: VaultManifest, documentStore: DocumentStore,
                    questions: [VaultFactCheck.Question]) -> Report {
        let store = VaultRegistry.shared.store(for: manifest)
        let editions = FieldSessionService.documentEditions(of: store.manifest)
        let signal = FieldSessionService.manualTableSignal(store: store, documentStore: documentStore, capturedCatalog: nil)
        let tables: [TableLookup.Source] = signal.map {
            FieldSessionService.manualTables($0, documentStore: documentStore, editions: editions)
        } ?? []
        let data = store.factWordsData()
        func words(_ data: Data?) -> VaultFactWords? { data.flatMap { try? VaultFactWords.decode($0).get() } }
        let vaultWords = words(data.vault), companyWords = words(data.company)
        let files = store.readAll()
        let book = ManualFactBook(vaultName: manifest.name, files: files, template: VaultAuthoring.template(for: manifest),
                                  vaultWords: vaultWords, companyWords: companyWords, manuals: tables)
        let index = VaultModelIndex(vaultName: manifest.name, files: files)
        let keys = VaultCheckRunner.keysByDocumentId(manifest: manifest, ledger: VaultImporter.documentLedger(for: manifest.id))
        let answers = questions.map { question -> VaultFactCheck.Answer in
            let unit = question.model.map { model -> EquipmentIdentity in
                EquipmentRecognition.identity(stated: model, resolution: EquipmentRecognition.resolve(stated: model, index: index),
                                              source: .spoken)
            }
            let outcome = book.facts.resolver.resolve(.init(turn: question.text, equipment: unit))
            return VaultFactCheck.answer(outcome, keyForDocument: { keys[$0] })
        }
        let reader = FactReader(vocabulary: book.vocabulary, models: book.models,
                                annotations: vaultWords?.annotations ?? [],
                                companyAnnotations: companyWords?.annotations ?? [])
        let outcomes = reader.annotationOutcomes(in: tables)
        let used = outcomes.filter { $0 == .used || $0 == .agrees }.count
        return Report(score: VaultFactCheck.score(questions, answers: answers),
                      unread: VaultFactCheck.unreadTables(book.facts.facts), annotations: outcomes.count,
                      annotationsUsed: used)
    }
}
