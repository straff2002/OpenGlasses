import Foundation
#if canImport(OpenGlasses)
@testable import OpenGlasses
#endif

/// The local retrieval eval: an answer key run through the shipped retriever, scored as hit@1 and
/// hit@4, with every miss put in the class that explains it.
///
/// Shared by two runners so both measure the same thing:
/// - `LocalManualEvalTests` in the simulator, through the session's own retriever factory, on the
///   simulator's embedder (`nl-word`);
/// - `Scripts/retrieval-eval` on a Mac, which compiles this file with the app's real
///   `DocumentStore` and `VaultRetriever`, on the device's embedding model (`nl-sentence`, or the
///   contextual model when asked).
///
/// **Nothing here prints a question, a passage or a document title.** The answer key and the
/// manuals behind it are often licensed to one person — a code book, a training workbook — so a
/// run's output is aggregate counts only, safe to paste into a plan or a PR. The answer key format
/// and how to write one from your own material are in `Scripts/retrieval-eval/README.md`.
enum RetrievalEval {

    // MARK: - The answer key

    /// One line of an answer key (JSON lines). A question is scored against what it expects:
    /// clause or rule numbers and table labels a passage must print (`rules`, `tables`), or pages
    /// of a named document a passage must come from (`pages`). `outOfScope` marks a question the
    /// manuals do not answer, which the gate should refuse.
    struct Question: Decodable, Equatable {
        let q: String
        var rules: [String]?
        var tables: [String]?
        /// Document title → the pages that answer it.
        var pages: [String: [Int]]?
        var outOfScope: Bool?
        /// Needs several rules or a calculation: one-passage hit@k is the wrong test for it.
        var multi: Bool?
        /// The expected answer itself is in doubt (a hard-to-read key, a corrected answer).
        var doubt: Bool?
        var note: String?
        /// The question asks for an older edition by name ("in the 2021 code", "what changed"), so
        /// a passage from a superseded document is a right answer to it (Plan NY P0).
        var asksOlder: Bool?
        /// The unit the job is on when this is asked (Plan NY, the job's unit): a model the vault's
        /// models file names, by any spelling its heading lists. Nil for a question asked with no
        /// unit chosen, which is how every key before it was scored.
        var unit: String?
        /// A symptom question (Plan NY P6's key).
        var symptom: Bool?
        /// One clarifying question is a right first response: the words name no part and no code
        /// (Plan NY P6). Asked on any other question, a clarifying question is counted wrong.
        var clarify: Bool?
        /// The question rests on something the manual contradicts (a wrong value, a fault that
        /// means something else, a setting that doesn't exist). Its pages are the ones that
        /// correct it; the CI gate (Plan NY P7) counts these apart.
        var falsePremise: Bool?

        var expectsLabels: [String] { (rules ?? []) + (tables ?? []) }
        var isScorable: Bool { !expectsLabels.isEmpty || !(pages ?? [:]).isEmpty }
    }

    /// Reads JSON lines. Blank lines and lines starting with `//` are skipped, as is any object
    /// without a question.
    static func loadAnswerKey(_ text: String) -> [Question] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("//") else { return nil }
            return try? JSONDecoder().decode(Question.self, from: Data(trimmed.utf8))
        }
    }

    /// The chunker a runner indexes with: the shipped one, or an earlier behaviour to measure a
    /// chunking change against (`RETRIEVAL_EVAL_CHUNKER`): "spaces" joins every sentence with a
    /// space and never splits at clause headings (before Plan IV P3), "linebreaks" keeps line
    /// breaks but doesn't split. Index each variant into its own work folder.
    static func chunker(named name: String?) -> DocumentChunker {
        switch name {
        case "spaces": return DocumentChunker(keepsLineBreaks: false, chunksAtClauseHeadings: false)
        case "linebreaks": return DocumentChunker(keepsLineBreaks: true, chunksAtClauseHeadings: false)
        default: return DocumentChunker()
        }
    }

    // MARK: - The retriever under test

    /// Which routes a table's row passages are searched by (Plan JJ P1), to measure what they do
    /// to a book's numbers: `all` as shipped (every route, and the table route), `none` as before
    /// P0 (no route, no table route), `tokenAndTable` with them out of the semantic and lexical
    /// defaults but still reached by an exact token and by a table the question names, and
    /// `tableOnly` reached only by a table the question names.
    /// `RETRIEVAL_EVAL_TABLE_ROWS` = `1`, `0`, `token` or `table` on the Mac runner.
    enum TableRows: String { case all = "1", none = "0", tokenAndTable = "token", tableOnly = "table" }
    nonisolated(unsafe) static var tableRows: TableRows = .all

    /// Plan NY P2: retrieve as the app does with `Config.manualQueryVariantsEnabled` on — other
    /// wordings of a question that found little. `RETRIEVAL_EVAL_VARIANTS=1` on the Mac runner.
    nonisolated(unsafe) static var queryVariants = false
    /// Rewrites of questions written beforehand (Plan NY P2), keyed by the question as asked. Nil
    /// for none. The runner never calls a model: a rewrite is read from a file the developer made.
    nonisolated(unsafe) static var queryRewrites: [String: [String]]?
    /// Plan NY P2, the rewrite that stands in (`RETRIEVAL_EVAL_STANDIN`): rewrites written
    /// beforehand, keyed by the question as asked. A question whose first rewrite passes
    /// `ManualQueryRewrite.parse` and `ManualQueryRewrite.standIn` is retrieved with it as the turn,
    /// search and gate both, as the app's per-turn block does with `Config.manualQueryRewriteEnabled`
    /// on. The edition is still read from the question, and scoring is unchanged. Nil for none.
    nonisolated(unsafe) static var standIns: [String: [String]]?
    /// The job's unit (`RETRIEVAL_EVAL_MODELS`): given a question and a retriever, scope the
    /// retriever to the question's `unit` the way a job does, and say whether the unit was found
    /// in the vault's models file. Nil when no models file is given: every question then runs as
    /// before, with no unit.
    nonisolated(unsafe) static var jobUnit: ((Question, inout VaultRetriever) -> Bool)?
    /// RETRIEVAL_EVAL_SPARE_UNNUMBERED=1: a manual with no document number is not ranked down for
    /// not being assigned to the job's unit (`ModelScope.unassignableDocumentIds`).
    nonisolated(unsafe) static var spareUnnumbered = false
    /// Plan NY P2 (`RETRIEVAL_EVAL_MERGE=1`): with a stand-in used, the question is retrieved as
    /// asked as well and the two merged by rank, as the app does with `Config.manualQueryRewriteMerge`
    /// (`ManualLanguageSearch.merge`, the stand-in's first at equal rank, as many kept as the larger).
    nonisolated(unsafe) static var mergeWithWords = false

    /// A stand-in's outcome merged with the question's own, by the app's rule
    /// (`FieldSessionService.mergedRewriteAndWords`, which the eval does not build): the rewrite's
    /// gate decides, then a merge by rank.
    static func mergedWithWords(_ rewrite: RetrievalOutcome, _ words: RetrievalOutcome) -> RetrievalOutcome {
        guard rewrite.answers else { return rewrite }
        return ManualLanguageSearch.merge([
            .init(language: "rewrite", documentCount: 0, rewritten: true, outcome: rewrite),
            .init(language: "words", documentCount: 0, rewritten: false, outcome: words),
        ], limit: max(rewrite.passages.count, words.passages.count))
    }
    /// Plan NY P1, retrieve small and read large (`RETRIEVAL_EVAL_NEIGHBOURS`): each prose manual
    /// passage of an answered turn also sends up to this many chunks either side of it from its
    /// own document and section, nearest first and best-ranked passage first. Zero for none.
    nonisolated(unsafe) static var neighbours = 0
    /// The most characters a turn sends with its neighbours, passages included
    /// (`RETRIEVAL_EVAL_NEIGHBOUR_BUDGET`), so a variant can be held to another's size. Nil for no cap.
    nonisolated(unsafe) static var neighbourBudget: Int?

    /// The turn a question is retrieved with: its stand-in when it has one that passes the guard,
    /// else the question. `rejected` is true when a rewrite was given and the guard refused it.
    static func retrievalTurn(for question: String) -> (turn: String, stoodIn: Bool, rejected: Bool) {
        guard let first = standIns?[question]?.first else { return (question, false, false) }
        guard let standIn = ManualQueryRewrite.standIn(turn: question, rewrite: ManualQueryRewrite.parse(first)) else {
            return (question, false, true)
        }
        return (standIn, true, false)
    }

    /// The shipped retrieval routes over one store, with the given gate — the routes
    /// `FieldSessionService.makeRetriever` builds, without the session's namespaces, availability
    /// check or model scope. For a runner that has no session (the Mac script, the calibration
    /// test). `LocalManualEvalTests` checks it ranks exactly as the session's factory does.
    @MainActor
    static func retriever(over store: DocumentStore, policy: RetrievalEvidencePolicy) -> VaultRetriever {
        retriever(over: store, policy: policy, documentIds: nil)
    }

    @MainActor
    private static func retriever(over store: DocumentStore, policy: RetrievalEvidencePolicy,
                                  documentIds ids: [String]?) -> VaultRetriever {
        let rows = tableRows
        let searched: Set<DocumentChunker.Kind> = rows == .all ? DocumentStore.searchedKinds : [.prose]
        let tokenKinds = Set(DocumentChunker.Kind.allCases)
            .subtracting(rows == .none || rows == .tableOnly ? [.tableRow] : [])
        var retriever = VaultRetriever(
            query: { query, limit in store.query(query, limit: limit, documentIds: ids, kinds: searched) },
            tokenSearch: { token, limit in store.passages(containingToken: token, documentIds: ids, limit: limit, kinds: tokenKinds) },
            clauseSearch: { clause, limit in store.passages(clause: clause, documentIds: ids, limit: limit) },
            termSearch: { query, limit in store.passages(sharingTermsWith: query, limit: limit, documentIds: ids, kinds: searched) },
            tableSearch: rows == .none ? nil : { label in store.passages(table: label, namespace: nil, documentIds: ids) },
            tableCatalogue: { store.storedTables(namespace: nil, documentIds: ids).map {
                TableReference.Entry(label: $0.table.label, title: $0.table.title)
            } },
            termStatistics: { store.termStatistics(namespaces: nil) },
            policy: policy)
        if queryVariants || queryRewrites != nil {
            let rewrites = queryRewrites
            retriever.queryExpansion = VaultRetriever.QueryExpansion(
                variants: queryVariants, rewrite: rewrites.map { table in { turn in table[turn] ?? [] } })
        }
        return retriever
    }

    /// Scope `retriever` to the unit a job is on, as `FieldSessionService.retrievalModelScope` and
    /// `makeRetriever` do: the unit's spellings, every other model the vault names, the documents
    /// its section names, the vault's model names, and the search that also reads those documents.
    /// `unit` is any spelling a model heading lists. False, and the retriever untouched, when no
    /// section lists it; a series member with no section of its own is not handled here.
    @MainActor
    static func scope(_ retriever: inout VaultRetriever, toUnit unit: String, index: VaultModelIndex,
                      store: DocumentStore, documentIds ids: [String]?) -> Bool {
        let wanted = VaultModelIndex.key(unit.uppercased())
        guard let model = index.models.first(where: { $0.keys.contains(wanted) || $0.name.caseInsensitiveCompare(unit) == .orderedSame })
        else { return false }
        let documents = store.documents.map { (id: $0.id, title: $0.name) }
        retriever.modelScope = VaultRetriever.ModelScope(activeTokens: Set(model.tokens), otherTokens: index.knownModelTokens,
                                                         assignedDocumentIds: model.assignedDocumentIds(among: documents))
        if spareUnnumbered {
            retriever.modelScope?.unassignableDocumentIds = VaultModelIndex.unnumberedDocumentIds(among: documents)
        }
        retriever.modelNames = { index.namesModel($0) }
        let searched: Set<DocumentChunker.Kind> = tableRows == .all ? DocumentStore.searchedKinds : [.prose]
        retriever.assignedSearch = VaultRetriever.AssignedSearch(query: { query, limit, within in
            store.query(query, limit: limit, documentIds: ids, kinds: searched, alsoWithin: within)
        }, terms: { query, limit, within in
            store.passages(sharingTermsWith: query, limit: limit, documentIds: ids, kinds: searched, alsoWithin: within)
        })
        return true
    }

    /// The same routes, searching only what the newest-edition default (or the question's own
    /// reach past it) allows — the filter `makeRetriever` applies (Plan IV P2), for a runner with
    /// no session.
    @MainActor
    static func retriever(over store: DocumentStore, policy: RetrievalEvidencePolicy,
                          editions: DocumentEditions, turn: String) -> VaultRetriever {
        guard let titles = editions.searchableTitles(for: EditionRequest.parse(turn, editions: editions),
                                                     among: store.documents.map(\.name)) else {
            return retriever(over: store, policy: policy)
        }
        let ids = store.documents.filter { titles.contains($0.name) }.map(\.id)
        return retriever(over: store, policy: policy, documentIds: ids)
    }

    /// What a model would retry with after a miss, simulated deterministically (Plan IV P5): the
    /// clause numbers a document's index gives for the question, or the headings of the passages
    /// nearest it. The real retry is the model's; this measures how often the hint holds the way.
    enum Retry: String { case index, headings }
    nonisolated(unsafe) static var retry: Retry?

    @MainActor
    private static func retried(_ q: Question, turn asked: String, kind: Retry, gated: VaultRetriever, open: VaultRetriever,
                                store: DocumentStore) -> Bool {
        let turn: String
        switch kind {
        case .index:
            let refs = store.documents.compactMap { store.backOfBookIndex(documentId: $0.id) }
                .flatMap { $0.references(for: asked, limit: 3) }
            guard !refs.isEmpty else { return false }
            turn = refs.map { $0.hasPrefix("Table") ? $0 : "rule " + $0 }.joined(separator: " ")
        case .headings:
            let headings = open.retrieve(.init(turn: asked, limit: 3)).passages.compactMap(\.section)
            guard !headings.isEmpty else { return false }
            turn = Array(NSOrderedSet(array: headings)).compactMap { $0 as? String }.joined(separator: "; ")
        }
        return gated.retrieve(.init(turn: turn, limit: 4)).passages.prefix(4).contains { holds($0, q) }
    }

    // MARK: - Scoring

    /// Why a question missed hit@4, first class that fits, in this order.
    enum MissClass: String, CaseIterable {
        /// The expected rule or table is never printed as its own heading in the documents
        /// searched — another edition's number, or a doubtful key.
        case notInDocuments = "expected label not printed in these documents"
        /// The rule's continuation (the chunk after its heading) is in the top 4 without its number.
        case chunkBoundary = "chunk boundary"
        /// Near-identical passages from different documents take slots; removing them would hit.
        case duplicates = "duplicates across documents"
        /// The expected passage is in the top 30 candidates, outranked.
        case ranking = "ranking (in the top 30)"
        /// The expected passage is not in the top 30 candidates at all.
        case recall = "recall (not in the top 30)"
    }

    struct Report: Equatable {
        var scored = 0
        var hit1 = 0
        var hit4 = 0
        var outOfScope = 0
        var refused = 0
        /// Scored (in-scope) questions the gate turned away with "the manuals do not cover this".
        var inScopeRefused = 0
        var misses: [MissClass: Int] = [:]
        var multiQuestions = 0, multiMisses = 0
        /// Distinct expected rule numbers the documents print as a heading, and how many of those
        /// no chunk is graded as starting (`ClauseReference` `.starts`) — the measure of whether
        /// a rule's own text can be found by its number.
        var rulesPrinted = 0, rulesNeverStarting = 0
        /// Missed questions a guided retry would have found (`retry`), as an estimate of the model
        /// taking the hint a lookup gives it.
        var retryHits = 0
        /// The passages as the app sends them (Plan IV P6: six when the best passage is from a
        /// clause-numbered document, four otherwise), when the run was given the limit: questions
        /// answered somewhere in what was sent, how many passages and characters went, refusals.
        var sentMeasured = false
        var hitSent = 0, passagesSent = 0, charactersSent = 0, inScopeRefusedSent = 0, refusedSent = 0
        var doubtQuestions = 0, doubtMisses = 0
        /// Scored questions that name a table (Plan JJ P1) by number or by title words, how many of
        /// them expect a table label, and their hit@4.
        var tableNamed = 0, tableNamedByTitle = 0, tableNamedExpectingTable = 0, tableNamedHit4 = 0
        /// Plan NY P0, when the run was told which documents are superseded: over the questions
        /// that do not ask for an older edition (out-of-scope ones included), the passages the
        /// model was sent, how many of them came from a superseded document, and how many
        /// questions were sent at least one. The target is zero.
        var supersededMeasured = false
        var unaskedQuestions = 0, unaskedPassages = 0, supersededPassages = 0, supersededQuestions = 0
        /// Plan NY P2, when the gated retriever tries query variants: the questions it tried them
        /// on, and the questions sent a passage only a variant found (the passages as sent, or the
        /// four when no limit is given), each split in scope / out of scope.
        var variantsMeasured = false
        var variantsTried = 0, variantsTriedOutOfScope = 0, variantPassageSent = 0, variantPassageSentOutOfScope = 0
        /// Plan NY P2, when the run was given stand-in rewrites: the questions retrieved with one,
        /// scored and out of scope apart, and the questions whose rewrite the guard refused.
        var standInMeasured = false
        var unitMeasured = false
        var unitSet = 0, unitUnresolved = 0
        var stoodIn = 0, stoodInOutOfScope = 0, standInRejected = 0, standInRejectedOutOfScope = 0
        /// Plan NY P3 (`RetrievalEvalRerank`): hit@6, the questions a rerank had scores for, and
        /// those whose four it changed.
        var rerankMeasured = false
        var hit6 = 0, rerankScoredQuestions = 0, rerankChangedFour = 0
        /// One outcome per scored question, in key order: hit@1, hit@4 and the reciprocal rank
        /// (`reciprocalRank`), by the question's place and hash, never its text. The intervals are
        /// read off these, and the Mac runner writes them out to pair a later run with this one.
        var outcomes: [EvalOutcome] = []

        var missCount: Int { scored - hit4 }

        /// The metrics an outcome carries, with the names the lines print.
        static let metrics: [(name: String, key: String)] = [("hit@1", "hit1"), ("hit@4", "hit4"), ("MRR", "rr")]

        /// The 95% bootstrap intervals of hit@1, hit@4 and MRR over the scored questions.
        var intervalLine: String? {
            EvalIntervals.intervalLine(prefix: "[EVAL]  ", metrics: Self.metrics.map { metric in
                (metric.name, outcomes.compactMap { $0.metrics[metric.key] })
            })
        }

        /// Aggregate lines only — never a question or a passage.
        func lines(label: String, embedder: String) -> [String] {
            func rate(_ n: Int, _ d: Int) -> String { d == 0 ? "-" : String(format: "%.2f", Double(n) / Double(d)) }
            var out = ["[EVAL] \(label) embedder=\(embedder) scored=\(scored) hit@1 \(hit1) (\(rate(hit1, scored))) "
                       + "hit@4 \(hit4) (\(rate(hit4, scored)))"
                       + " | in-scope refused \(inScopeRefused)"
                       + (outOfScope > 0 ? " | out-of-scope refused \(refused) of \(outOfScope)" : "")]
            if missCount > 0 {
                let parts = MissClass.allCases.compactMap { c -> String? in
                    guard let n = misses[c], n > 0 else { return nil }
                    return "\(c.rawValue) \(n) (\(Int((100 * Double(n) / Double(missCount)).rounded()))%)"
                }
                out.append("[EVAL]   misses \(missCount): " + parts.joined(separator: " · "))
            }
            if rulesPrinted > 0 {
                out.append("[EVAL]   rules printed as a heading \(rulesPrinted), never graded as starting \(rulesNeverStarting)")
            }
            if sentMeasured, scored > 0 {
                out.append("[EVAL]   as sent: hit \(hitSent) (\(rate(hitSent, scored))) · passages \(String(format: "%.1f", Double(passagesSent) / Double(scored)))"
                           + " · characters \(charactersSent / scored) per question · in-scope refused \(inScopeRefusedSent)"
                           + (outOfScope > 0 ? " · out-of-scope refused \(refusedSent) of \(outOfScope)" : ""))
            }
            if let retry = RetrievalEval.retry {
                out.append("[EVAL]   estimate, one guided retry (\(retry.rawValue)): \(retryHits) of \(missCount) misses found")
            }
            if tableNamed > 0 {
                out.append("[EVAL]   naming a table: \(tableNamed) (\(tableNamedByTitle) by title words), "
                           + "\(tableNamedExpectingTable) expecting a table, hit@4 \(tableNamedHit4)")
            }
            if multiQuestions + doubtQuestions > 0 {
                out.append("[EVAL]   overlays: multi-rule or calculation \(multiQuestions) (\(multiMisses) missed) · "
                           + "answer in doubt \(doubtQuestions) (\(doubtMisses) missed)")
            }
            if supersededMeasured {
                out.append("[EVAL]   superseded editions, unasked: \(supersededPassages) of \(unaskedPassages) passages sent "
                           + "(\(rate(supersededPassages, unaskedPassages))) · \(supersededQuestions) of \(unaskedQuestions) questions")
            }
            if variantsMeasured {
                out.append("[EVAL]   query variants: tried on \(variantsTried) of \(scored) scored, \(variantsTriedOutOfScope) of \(outOfScope) out of scope"
                           + " · a variant's passage sent on \(variantPassageSent) scored, \(variantPassageSentOutOfScope) out of scope")
            }
            if standInMeasured {
                out.append("[EVAL]   rewrite standing in: stood in on \(stoodIn) of \(scored) scored and \(stoodInOutOfScope) of \(outOfScope) out of scope"
                           + " · rejected by the guard on \(standInRejected) scored, \(standInRejectedOutOfScope) out of scope")
            }
            if rerankMeasured {
                out.append("[EVAL]   rerank: hit@6 \(hit6) of \(scored)"
                           + (RetrievalEval.reranks ? " · scores for \(rerankScoredQuestions) questions · four changed on \(rerankChangedFour)" : " · first stage"))
            }
            if unitMeasured {
                out.append("[EVAL]   job unit: set on \(unitSet) of \(scored) scored · not found in the models file \(unitUnresolved)")
            }
            if let intervalLine { out.append(intervalLine) }
            return out
        }
    }

    /// What a passage is to a question: it holds the answer (prints an expected label, or sits on
    /// an expected page), or not.
    static func holds(_ p: VaultRetriever.Passage, _ q: Question) -> Bool {
        holds(documentName: p.documentName, page: p.page, text: p.text, section: p.section, figure: p.figure, q)
    }

    /// The same, for a stored chunk sent as a neighbour (Plan NY P1).
    static func holds(_ p: DocumentStore.Passage, _ q: Question) -> Bool {
        holds(documentName: p.documentName, page: p.page, text: p.text, section: p.section, figure: p.figure, q)
    }

    private static func holds(documentName: String, page: Int?, text: String, section: String?, figure: String?,
                              _ q: Question) -> Bool {
        if let pages = q.pages, let page, pages[documentName]?.contains(page) == true { return true }
        return q.expectsLabels.contains { label in
            ClauseReference.match(label, in: text, section: section) != nil
                || (figure ?? "").caseInsensitiveCompare(label) == .orderedSame
                || CodeTokenizer.contains(text, token: label) && !looksLikeClause(label)
        }
    }

    /// The chunks sent beside `passages` when `neighbours` is set (Plan NY P1): for each prose
    /// manual passage, the chunks up to `neighbours` either side in the same document and section,
    /// nearest first, the best-ranked passage's first at each distance, the one after before the one
    /// before. A chunk already sent is not sent twice. Stops at `neighbourBudget` characters, counting
    /// the passages themselves.
    @MainActor
    static func neighbourPassages(of passages: [VaultRetriever.Passage], store: DocumentStore) -> [DocumentStore.Passage] {
        guard neighbours > 0 else { return [] }
        var seen = Set(passages.map(Key.init))
        var used = passages.reduce(0) { $0 + $1.text.count }
        var out: [DocumentStore.Passage] = []
        let anchors = passages.filter { $0.source == .manual && $0.kind == .prose }
        var around: [Key: [Int: DocumentStore.Passage]] = [:]
        for p in anchors {
            let rows = store.passages(after: p.chunkIndex - neighbours - 1, documentId: p.documentId, limit: 2 * neighbours + 1)
            around[Key(p)] = Dictionary(rows.filter { $0.section == p.section }.map { ($0.chunkIndex, $0) },
                                        uniquingKeysWith: { a, _ in a })
        }
        for distance in 1...neighbours {
            for p in anchors {
                for index in [p.chunkIndex + distance, p.chunkIndex - distance] {
                    let key = Key(documentId: p.documentId, chunkIndex: index)
                    guard !seen.contains(key), let row = around[Key(p)]?[index] else { continue }
                    if let budget = neighbourBudget, used + row.text.count > budget { continue }
                    seen.insert(key)
                    used += row.text.count
                    out.append(row)
                }
            }
        }
        return out
    }

    /// A clause or rule number ("99-200", "3.9.4.2"); a table label ("Table 99") is not one.
    private static func looksLikeClause(_ label: String) -> Bool {
        label.range(of: #"^\d+([.\-]\d+)+$"#, options: .regularExpression) != nil
    }

    /// Run every question. `gated` is the retriever as shipped (its gate decides); `open` is the
    /// same routes with no gate, read to 30 deep to tell a ranking miss from a recall miss.
    /// `classifyMisses: false` counts hits and refusals only, for a sweep over many gates.
    @MainActor
    static func run(_ questions: [Question], gated: VaultRetriever, open: VaultRetriever,
                    store: DocumentStore, classifyMisses: Bool = true, passageLimit: ManualPassageLimit? = nil,
                    superseded: Set<String>? = nil) -> Report {
        run(questions, gatedFor: { _ in gated }, openFor: { _ in open }, store: store, classifyMisses: classifyMisses,
            passageLimit: passageLimit, superseded: superseded)
    }

    /// The same, with a retriever per question: the session's factory reads the question to
    /// choose an edition (Plan IV P2), so the runner hands it each one.
    ///
    /// `superseded` names the documents (by title) that a newer copy has replaced, as the person
    /// running the eval knows them, not as the app recognises them: the measure is whether the app
    /// kept them out (Plan NY P0). Counted on the passages as sent, or the four when no limit is given.
    @MainActor
    static func run(_ questions: [Question], gatedFor: (String) -> VaultRetriever, openFor: (String) -> VaultRetriever,
                    store: DocumentStore, classifyMisses: Bool = true, passageLimit: ManualPassageLimit? = nil,
                    superseded: Set<String>? = nil) -> Report {
        var report = Report()
        report.sentMeasured = passageLimit != nil
        report.supersededMeasured = superseded != nil
        func countSuperseded(_ passages: [VaultRetriever.Passage], _ q: Question) {
            guard let superseded, q.asksOlder != true else { return }
            let old = passages.filter { superseded.contains($0.documentName) }.count
            report.unaskedQuestions += 1
            report.unaskedPassages += passages.count
            report.supersededPassages += old
            if old > 0 { report.supersededQuestions += 1 }
        }
        let searchesClauseNumbered = store.documents.contains { store.usesClausePassageBudget(documentId: $0.id) }
        let searchesTableRows = tableRows != .none && store.hasTableRows(documentIds: store.documents.map(\.id))
        func sentOne(_ gated: VaultRetriever, _ turn: String) -> RetrievalOutcome? {
            passageLimit?.retrieve(.init(turn: turn), with: gated, searchesClauseNumbered: searchesClauseNumbered,
                                   searchesTableRows: searchesTableRows,
                                   isClauseNumbered: { store.usesClausePassageBudget(documentId: $0) })
        }
        for (index, q) in questions.enumerated() {
            var gated = gatedFor(q.q)
            var open = openFor(q.q)
            if let jobUnit, q.unit != nil {
                report.unitMeasured = true
                let found = jobUnit(q, &gated)
                _ = jobUnit(q, &open)
                if q.outOfScope != true { if found { report.unitSet += 1 } else { report.unitUnresolved += 1 } }
            }
            // Plan NY P2: the words retrieved with — a stand-in rewrite when one passes the guard.
            // The retrievers above read the edition from the question, as the app does.
            let (turn, stoodIn, rejected) = retrievalTurn(for: q.q)
            let merges = mergeWithWords && stoodIn
            // Plan NY P3: the rerank's pool, read once, from the gated retriever as scoped above.
            let hash = EvalOutcomes.hash(q.q)
            let pool = rerankMeasures ? rerankPool(gated, turn: turn) : []
            if rerankMeasures {
                report.rerankMeasured = true
                if rerankScores?[hash] != nil { report.rerankScoredQuestions += 1 }
            }
            func sentStage(_ gated: VaultRetriever) -> (first: RetrievalOutcome, final: RetrievalOutcome)? {
                guard let passageLimit else { return nil }
                let limit = passageLimit.requestLimit(searchesClauseNumbered: searchesClauseNumbered, searchesTableRows: searchesTableRows)
                return stage(gated, turn: turn, limit: limit, hash: hash, pool: pool, shape: {
                    passageLimit.shaped($0, isClauseNumbered: { store.usesClausePassageBudget(documentId: $0) })
                })
            }
            if rerankDump != nil, let line = dumpLine(
                index: index, question: q, turn: turn, pool: pool,
                four: stage(gated, turn: turn, limit: 4, hash: hash, pool: pool).first,
                six: stage(gated, turn: turn, limit: 6, hash: hash, pool: pool).first, sent: sentStage(gated)?.first) {
                rerankDump?.append(line)
            }
            func firstFour(_ gated: VaultRetriever) -> RetrievalOutcome {
                if rerankMeasures { return stage(gated, turn: turn, limit: 4, hash: hash, pool: pool).final }
                let own = gated.retrieve(.init(turn: turn, limit: 4))
                return merges ? mergedWithWords(own, gated.retrieve(.init(turn: q.q, limit: 4))) : own
            }
            func sent(_ gated: VaultRetriever, _ turn: String) -> RetrievalOutcome? {
                if rerankMeasures { return sentStage(gated)?.final }
                guard let own = sentOne(gated, turn) else { return nil }
                guard merges, let words = sentOne(gated, q.q) else { return own }
                return mergedWithWords(own, words)
            }
            if standIns != nil { report.standInMeasured = true }
            // Plan NY P2: whether this question's gated retrieval tried variants (counted, never
            // the variants themselves), and whether what it sent holds a passage only one found.
            var tried = false
            if gated.queryExpansion != nil {
                report.variantsMeasured = true
                gated.queryExpansion?.tried = { _ in tried = true }
            }
            func countVariants(_ passages: [VaultRetriever.Passage], outOfScope: Bool) {
                if tried { if outOfScope { report.variantsTriedOutOfScope += 1 } else { report.variantsTried += 1 } }
                guard passages.contains(where: \.reachedByVariant) else { return }
                if outOfScope { report.variantPassageSentOutOfScope += 1 } else { report.variantPassageSent += 1 }
            }
            if q.outOfScope == true {
                report.outOfScope += 1
                if stoodIn { report.stoodInOutOfScope += 1 }
                if rejected { report.standInRejectedOutOfScope += 1 }
                let four = firstFour(gated)
                if !four.isSufficient { report.refused += 1 }
                let sent = sent(gated, turn)
                if let sent, !sent.isSufficient { report.refusedSent += 1 }
                // A refused turn is sent no passages, so only an answered one can carry an old one.
                countSuperseded((sent ?? four).passages, q)
                countVariants((sent ?? four).passages, outOfScope: true)
                continue
            }
            guard q.isScorable else { continue }
            report.scored += 1
            if stoodIn { report.stoodIn += 1 }
            if rejected { report.standInRejected += 1 }
            if q.multi == true { report.multiQuestions += 1 }
            if q.doubt == true { report.doubtQuestions += 1 }

            let outcome = firstFour(gated)
            if !outcome.isSufficient { report.inScopeRefused += 1 }
            let asSent = sent(gated, turn)
            countSuperseded((asSent ?? outcome).passages, q)
            countVariants((asSent ?? outcome).passages, outOfScope: false)
            if let sent = asSent {
                if !sent.isSufficient { report.inScopeRefusedSent += 1 }
                let extra = sent.isSufficient ? neighbourPassages(of: sent.passages, store: store) : []
                if sent.passages.contains(where: { holds($0, q) }) || extra.contains(where: { holds($0, q) }) {
                    report.hitSent += 1
                }
                report.passagesSent += sent.passages.count
                report.charactersSent += sent.passages.reduce(0) { $0 + $1.text.count }
                    + extra.reduce(0) { $0 + $1.text.count }
            }
            let top4 = Array(outcome.passages.prefix(4))
            var hit6: Double?
            if rerankMeasures {
                let six = stage(gated, turn: turn, limit: 6, hash: hash, pool: pool)
                hit6 = six.final.passages.prefix(6).contains { holds($0, q) } ? 1 : 0
                if hit6 == 1 { report.hit6 += 1 }
                let first = stage(gated, turn: turn, limit: 4, hash: hash, pool: pool).first
                if first.passages.map(passageId) != outcome.passages.map(passageId) { report.rerankChangedFour += 1 }
            }
            let catalogue = store.storedTables(namespace: nil).map { TableReference.Entry(label: $0.table.label, title: $0.table.title) }
            if !TableReference.references(in: q.q, catalogue: catalogue).isEmpty {
                report.tableNamed += 1
                if TableReference.labels(in: q.q).isEmpty { report.tableNamedByTitle += 1 }
                if !(q.tables ?? []).isEmpty { report.tableNamedExpectingTable += 1 }
                if top4.contains(where: { holds($0, q) }) { report.tableNamedHit4 += 1 }
            }
            // The 30 ungated candidates, read for a question the four miss: its reciprocal rank
            // and its miss class both come from this one read.
            let hitAt = top4.firstIndex(where: { holds($0, q) })
            let ranked = hitAt == nil ? open.retrieve(.init(turn: turn, limit: 30)).passages : []
            let rr = reciprocalRank(hitAt: hitAt, ranked: ranked, q)
            var metrics: [String: Double] = ["hit1": hitAt == 0 ? 1 : 0, "hit4": hitAt == nil ? 0 : 1, "rr": rr]
            metrics["hit6"] = hit6
            report.outcomes.append(EvalOutcome(q: index + 1, h: hash, metrics: metrics))
            if hitAt == 0 { report.hit1 += 1 }
            if hitAt != nil { report.hit4 += 1; continue }

            if q.multi == true { report.multiMisses += 1 }
            if q.doubt == true { report.doubtMisses += 1 }
            if let retry = RetrievalEval.retry, retried(q, turn: turn, kind: retry, gated: gated, open: open, store: store) { report.retryHits += 1 }
            guard classifyMisses else { continue }
            report.misses[classify(q, turn: turn, top4: top4, gated: gated, ranked: ranked, store: store), default: 0] += 1
        }
        if classifyMisses {
            let rules = Set(questions.filter { $0.outOfScope != true }.flatMap { $0.rules ?? [] }).filter(looksLikeClause)
            for rule in rules where !ownPassages(Question(q: "", rules: [rule]), store: store).isEmpty {
                report.rulesPrinted += 1
                let starts = store.passages(containingToken: rule, limit: Int.max).contains {
                    ClauseReference.match(rule, in: $0.text, section: $0.section) == .starts
                }
                if !starts { report.rulesNeverStarting += 1 }
            }
        }
        return report
    }

    /// The reciprocal rank of the first passage holding the answer. Ranks 1–4 are the four the
    /// shipped request hands the model, so MRR agrees with hit@1 (rank 1) and hit@4 (rank 4 or
    /// better). A question those four miss takes its rank from `ranked`, the ungated 30-deep read
    /// the miss classes use, never better than 5 (it was not in the four); not in the 30, it counts 0.
    static func reciprocalRank(hitAt: Int?, ranked: [VaultRetriever.Passage], _ q: Question) -> Double {
        if let hitAt { return 1 / Double(hitAt + 1) }
        guard let deep = ranked.prefix(30).firstIndex(where: { holds($0, q) }) else { return 0 }
        return 1 / Double(max(deep + 1, 5))
    }

    @MainActor
    private static func classify(_ q: Question, turn: String, top4: [VaultRetriever.Passage], gated: VaultRetriever,
                                 ranked: [VaultRetriever.Passage], store: DocumentStore) -> MissClass {
        let own = ownPassages(q, store: store)
        if own.isEmpty, !q.expectsLabels.isEmpty, (q.pages ?? [:]).isEmpty { return .notInDocuments }
        // A page expectation has no "rest of the rule": the chunk after a page's last one is
        // simply the next page. Only a label's heading has a continuation.
        let labelled = q.expectsLabels.isEmpty ? [] : ownPassages(Question(q: q.q, rules: q.rules, tables: q.tables), store: store)
        let continuation = Set(labelled.map { Key(documentId: $0.documentId, chunkIndex: $0.chunkIndex + 1) })
            .subtracting(own)
        if top4.contains(where: { continuation.contains(Key($0)) }) { return .chunkBoundary }

        var deduped: [VaultRetriever.Passage] = []
        for p in gated.retrieve(.init(turn: turn, limit: 12)).passages
        where !deduped.contains(where: { nearDuplicate($0, p) }) {
            deduped.append(p)
        }
        if deduped.prefix(4).contains(where: { holds($0, q) }) { return .duplicates }

        if ranked.contains(where: { own.contains(Key($0)) || holds($0, q) }) { return .ranking }
        return .recall
    }

    struct Key: Hashable {
        let documentId: String
        let chunkIndex: Int
        init(documentId: String, chunkIndex: Int) { self.documentId = documentId; self.chunkIndex = chunkIndex }
        init(_ p: VaultRetriever.Passage) { self.init(documentId: p.documentId, chunkIndex: p.chunkIndex) }
        init(_ p: DocumentStore.Passage) { self.init(documentId: p.documentId, chunkIndex: p.chunkIndex) }
    }

    /// Where the expected answer's own text is: a chunk on an expected page, or a chunk that prints
    /// an expected label as a heading — the number then a capitalised title — rather than citing it
    /// ("Rule 99-200 2)", "see Table 99").
    @MainActor
    static func ownPassages(_ q: Question, store: DocumentStore) -> Set<Key> {
        var own = Set<Key>()
        for (title, pages) in q.pages ?? [:] {
            guard let doc = store.document(named: title) else { continue }
            for page in pages {
                store.passages(onPage: page, documentIds: [doc.id], limit: 1_000).forEach { own.insert(Key($0)) }
            }
        }
        for label in q.expectsLabels {
            for p in store.passages(containingToken: label, limit: Int.max)
            where printsAsHeading(label, in: p.text, section: p.section) {
                own.insert(Key(p))
            }
        }
        return own
    }

    private static let notHeadingBefore: Set<String> = [
        "rule", "rules", "and", "to", "or", "with", "see", "of", "in", "under", "per", "table", "tables",
        "clause", "clauses", "section", "sections",
    ]

    static func printsAsHeading(_ label: String, in text: String, section: String?) -> Bool {
        if (ClauseReference.match(label, in: text, section: section) ?? .cites) >= .continues { return true }
        let pattern = #"(\S+)?\s*(?<![\p{L}\p{N}.\-])"# + NSRegularExpression.escapedPattern(for: label)
            + #"\s+\p{Lu}\p{Ll}"#
        guard let rx = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = text as NSString
        for m in rx.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let before = m.range(at: 1).location == NSNotFound ? ""
                : ns.substring(with: m.range(at: 1)).lowercased().trimmingCharacters(in: .punctuationCharacters)
            if !notHeadingBefore.contains(before) { return true }
        }
        return false
    }

    // MARK: - Ranking features (Plan KN P1)

    /// One candidate of one question, as the runner writes it to `RETRIEVAL_EVAL_FEATURES`: numbers
    /// and flags, and the embedder's model id. **No string from the vault or the answer key**: the
    /// question is its line number in the key, the document its place in the manifest.
    struct FeatureLine: Encodable, Equatable {
        /// The keys a line carries besides the features. `embedder` is the only string.
        static let fixedKeys = ["q", "rank", "label", "oos", "evidence", "family", "embedder", "schema", "doc", "chunk"]

        /// The question's 1-based line number among the key's questions.
        let q: Int
        /// The candidate's 0-based place in today's order.
        let rank: Int
        /// 1 when the passage holds the answer (`holds`), else 0; nil (written null) out of scope.
        let label: Int?
        let oos: Bool
        /// The exporting retriever's gate keeps the passage as evidence (Plan KN P2). Read with the
        /// shipped gate (`RETRIEVAL_EVAL_FEATURES_FROM=shipped`), the first four such lines in any
        /// order are the four passages that order hands the model, and a question with none is refused.
        let evidence: Bool
        /// The manual family's number (`RETRIEVAL_EVAL_FAMILY`), 0 when not given.
        let family: Int
        /// The embedder's model id, from the app (`Embedder.modelId`), never the vault.
        let embedder: String
        let schema: Int
        /// The passage's document's 1-based place in the vault manifest, 0 when not found there.
        let doc: Int
        let chunk: Int
        let features: RankingFeatures

        private enum Key: String, CodingKey { case q, rank, label, oos, evidence, family, embedder, schema, doc, chunk }

        /// The fixed keys and the features in one flat object.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Key.self)
            try c.encode(q, forKey: .q)
            try c.encode(rank, forKey: .rank)
            if let label { try c.encode(label, forKey: .label) } else { try c.encodeNil(forKey: .label) }
            try c.encode(oos, forKey: .oos)
            try c.encode(evidence, forKey: .evidence)
            try c.encode(family, forKey: .family)
            try c.encode(embedder, forKey: .embedder)
            try c.encode(schema, forKey: .schema)
            try c.encode(doc, forKey: .doc)
            try c.encode(chunk, forKey: .chunk)
            try features.encode(to: encoder)
        }

        /// One JSON line, keys sorted.
        func encoded() throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return String(decoding: try encoder.encode(self), as: UTF8.self)
        }
    }

    /// Every candidate of every scored and out-of-scope question, before the gate and in today's
    /// order, each with its features, its label and the gate's verdict. By default (Plan KN P1) from
    /// the ungated retriever asked for 30 and read 30 deep, the candidates `classify` reads. For the
    /// fit (Plan KN P2) from the shipped retriever asked for the shipped 4 (`limit` 4, `depth` nil):
    /// every candidate that request gathers, so the shipped hit@4 can be read back off the lines.
    /// `documentIndex` maps a document id to its 1-based place in the manifest.
    @MainActor
    static func featureLines(_ questions: [Question], retrieverFor: (String) -> VaultRetriever, limit: Int = 30,
                             depth: Int? = 30, family: Int, embedder: String,
                             documentIndex: (String) -> Int?) -> [FeatureLine] {
        var lines: [FeatureLine] = []
        for (index, q) in questions.enumerated() {
            let oos = q.outOfScope == true
            guard oos || q.isScorable else { continue }
            let candidates = retrieverFor(q.q).rankedCandidates(.init(turn: q.q, limit: limit))
            for (rank, candidate) in candidates.prefix(depth ?? candidates.count).enumerated() {
                let passage = candidate.passage
                lines.append(FeatureLine(q: index + 1, rank: rank, label: oos ? nil : (holds(passage, q) ? 1 : 0),
                                         oos: oos, evidence: candidate.isEvidence, family: family, embedder: embedder,
                                         schema: RankingFeatures.schemaVersion,
                                         doc: documentIndex(passage.documentId) ?? 0, chunk: passage.chunkIndex,
                                         features: candidate.features))
            }
        }
        return lines
    }

    /// Two passages from different documents sharing most of their words — the same table printed
    /// in two manuals, the same rule in two editions.
    static func nearDuplicate(_ a: VaultRetriever.Passage, _ b: VaultRetriever.Passage) -> Bool {
        guard a.documentId != b.documentId else { return false }
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        }
        let x = words(a.text), y = words(b.text)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return Double(x.intersection(y).count) / Double(x.union(y).count) >= 0.6
    }
}
