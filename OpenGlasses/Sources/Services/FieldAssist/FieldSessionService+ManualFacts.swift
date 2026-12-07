import Foundation

/// The open job's printed values (Plan MV P1). Everything here is behind
/// `Config.manualFactsEnabled`: with it off, `manualFacts` is nil and nothing else runs.
extension FieldSessionService {

    /// The active vault's book and what identifies it, or nil when the switch is off, there's no
    /// job, or its vault can't be read now. Its files are read each time, so an edit is seen at
    /// once. Its manuals' tables are read again only when something they depend on has changed
    /// ([[ManualTableCache]]). The book itself is built only when they, its words or its version
    /// change.
    var manualFacts: ManualFactCache.Entry? {
        guard Config.manualFactsEnabled, Config.fieldAssistActive, mayReadActiveVault, let store = activeVault else {
            return nil
        }
        let words = store.factWordsData()
        let manuals = manualFactTables(store: store)
        var input = ManualFactCache.Input(
            vaultID: store.manifest.id, vaultName: store.manifest.name, version: store.manifest.version,
            template: VaultAuthoring.template(for: store.manifest), files: store.readAll(),
            vaultWords: words.vault, companyWords: words.company, manuals: manuals.sources)
        input.manualsRevision = manuals.revision
        return manualFactCache.entry(for: input)
    }

    /// The tables a vault's facts are read from beside its own files (Plan MV P2): those stored for
    /// each manual imported into it, as `table_lookup` reads them. Only a manual still in the
    /// vault, never a photographed one, and only the newest edition of a manual the vault holds in
    /// several. The vault's checks of tables read from a picture are applied, and a table the
    /// organisation wants checked first gives nothing. Nothing is written: the facts are derived
    /// from these each time the book is built, and kept in memory only.
    ///
    /// Read on the main actor several times a turn, so the stored tables are queried and decoded
    /// only when what they depend on has changed: the store's tables, the vault's ledger, which of
    /// its manuals are still there, its checks, the organisation's switch and its editions. Each of
    /// those is cheap to read; none of them is a table.
    func manualFactTables(store: VaultStore) -> ManualTableCache.Entry {
        guard let documentStore,
              let signal = Self.manualTableSignal(store: store, documentStore: documentStore,
                                                  capturedCatalog: capturedManuals) else { return .noManuals }
        let editions = documentEditions(of: store)
        return manualTableCache.entry(for: signal) {
            Self.manualTables(signal, documentStore: documentStore, editions: editions)
        }
    }

    /// What a vault's manual tables depend on, read without a table, or nil when it has no manual
    /// they could come from: none imported, none still there, or every one photographed. Also what
    /// the vault check reads them by (Plan MV P2).
    static func manualTableSignal(store: VaultStore, documentStore: DocumentStore,
                                  capturedCatalog: CapturedManualCatalog?) -> ManualTableSignal? {
        let vaultId = store.manifest.id
        let ledger = VaultImporter.documentLedger(for: vaultId)
        let imported = ledger.entries.filter { $0.capturedManual == nil }.map(\.documentId)
        guard !imported.isEmpty else { return nil }
        let available = VaultManualRemoval.availabilityCheck(forVault: vaultId, documentStore: documentStore,
                                                             capturedCatalog: capturedCatalog)
        let ids = Array(Set(imported.filter(available))).sorted()
        guard !ids.isEmpty else { return nil }
        return ManualTableSignal(
            vaultID: vaultId, store: ObjectIdentifier(documentStore), tableGeneration: documentStore.tableGeneration,
            ledger: ledger, documentIds: ids, checks: VaultTableChecks.checks(vaultId: vaultId),
            requireChecked: Config.organizationRequiresTableChecks, documents: store.manifest.documents)
    }

    /// The tables `signal` stands for, read from the store: a job reads them through its cache.
    static func manualTables(_ signal: ManualTableSignal, documentStore: DocumentStore,
                             editions: DocumentEditions) -> [TableLookup.Source] {
        let stored = documentStore.storedTables(namespace: DocumentStore.vaultNamespace(signal.vaultID),
                                                documentIds: signal.documentIds)
        guard !stored.isEmpty else { return [] }
        var checked = VaultTableChecks.applied(stored, checks: signal.checks,
                                               hashes: VaultTableChecks.documentHashes(signal.ledger),
                                               requireChecked: signal.requireChecked)
        // Keyed by document id when editions are read from copies (Plan NY P4), by title before.
        let keys = Array(Set(checked.map { editions.key(documentId: $0.documentId, title: $0.documentName) }))
        if let newest = editions.searchableKeys(for: .newest, among: keys) {
            checked = checked.filter { newest.contains(editions.key(documentId: $0.documentId, title: $0.documentName)) }
        }
        return checked.map {
            TableLookup.Source(documentId: $0.documentId, documentName: $0.documentName, table: $0.table,
                               termRule: $0.termRule)
        }
    }

    /// Nothing of a job's facts outlives it: its book, a question still waiting, or a place to read
    /// out.
    func forgetManualFacts() {
        manualFactCache.removeAll()
        manualTableCache.removeAll()
        factConversation.forget()
        unopenedFact = nil
        lastSafetyNotes = nil
        forgetSafetyReadings()
    }

    /// What a lookup came to, and the words for it.
    struct FactLookup: Equatable {
        let outcome: FactResolver.Outcome
        /// The whole reply for the technician: the value with its limits and safety cards, the
        /// question back, or why there's nothing. Its last line is a `Source:` line when the page
        /// can be opened.
        let reply: ManualReply
        /// The fact is the one the technician chose where places print it differently (owner,
        /// 2026-12-02).
        var isChoice = false
        var text: String { reply.text }

        /// The one fact, when there is one.
        var fact: ManualFact? {
            if case .fact(let fact, _) = outcome { return fact }
            return nil
        }
        var isQuestion: Bool {
            if case .question = outcome { return true }
            return false
        }
    }

    /// The value the turn chooses when it answers "Which one should I use?", whatever else the turn
    /// looks like: "the first", the manual's title or the value itself. Nil for any other turn,
    /// which goes where it would have.
    func chosenFact(said: String, turn: Int?) -> FactLookup? {
        guard factConversation.isWaitingForChoice, let entry = manualFacts, let session = activeSession else { return nil }
        let place = FactConversation.Place(job: session.id, book: entry.key, unit: activeEquipment?.unitKey)
        guard let chosen = factConversation.choose(said, turn: turn, place: place, vocabulary: entry.book.vocabulary)
        else { return nil }
        return chosenLookup(chosen, book: entry.book, said: said, turn: turn, sessionID: session.id)
    }

    /// Look up a printed value for the open job. `said` is the technician's own turn, always, and
    /// `turn` its number. `what` and `condition` are a model's, and only explain it
    /// ([[FactGrounding]]). Nil when there are no facts to look in.
    func lookUpFact(what: String? = nil, condition: String? = nil, said: String, turn: Int?) -> FactLookup? {
        guard let entry = manualFacts, let session = activeSession else { return nil }
        let book = entry.book
        let place = FactConversation.Place(job: session.id, book: entry.key, unit: activeEquipment?.unitKey)
        // The answer to "Which one should I use?", when this turn is it.
        if let chosen = factConversation.choose(said, turn: turn, place: place, vocabulary: book.vocabulary),
           let found = chosenLookup(chosen, book: book, said: said, turn: turn, sessionID: session.id) {
            return found
        }
        let outcome = factConversation.resolve(what: what, condition: condition, said: said, turn: turn, place: place,
                                               equipment: activeEquipment, in: book.facts)
        // A value printed in more than one place that the technician chose earlier on this job.
        if case .disputed(let facts) = outcome, let chosen = factConversation.choice(among: facts, place: place),
           let found = chosenLookup(chosen, book: book, said: said, turn: turn, sessionID: session.id) {
            return found
        }
        switch outcome {
        case .fact(let fact, let answer):
            let source = noteSource(fact.citation, book: book, turn: turn, sessionID: session.id)
            let reply = ManualReply.joined([book.reply(for: fact, answer), source.map { ManualReply($0) }],
                                           separator: "\n\n")
            return FactLookup(outcome: outcome, reply: reply.at(safetyPlace(for: [fact], said: said)))
        case .question(let question):
            return FactLookup(outcome: outcome, reply: ManualReply(question.spoken))
        case .disputed(let facts):
            // Neither page is the answer's, so "show me" reads out where both are. The reply ends
            // by asking which to use, and the next turn may answer it.
            unopenedFact = turn.map { UnopenedFact(turn: $0, sessionID: session.id, place: book.places(of: facts)) }
            factConversation.askedWhich(facts, place: place, turn: turn)
            return FactLookup(outcome: outcome, reply: book.disputed(facts).at(safetyPlace(for: facts, said: said)))
        case .nothing(let reason):
            return FactLookup(outcome: outcome, reply: ManualReply(
                book.miss(reason, quantity: book.quantitiesWithValues(in: said).first)))
        }
    }

    /// A chosen fact said as any fact is, with its limits, safety cards and `Source:` line, after a
    /// line saying the technician chose it and where it is printed. The other place isn't said again.
    private func chosenLookup(_ fact: ManualFact, book: ManualFactBook, said: String, turn: Int?,
                              sessionID: String) -> FactLookup? {
        guard let answer = FactAnswer(fact, vocabulary: book.vocabulary) else { return nil }
        let source = noteSource(fact.citation, book: book, turn: turn, sessionID: sessionID)
        let reply = ManualReply.joined([ManualReply(book.choiceLine(fact)), book.reply(for: fact, answer),
                                        source.map { ManualReply($0) }], separator: "\n\n")
        return FactLookup(outcome: .fact(fact, answer), reply: reply.at(safetyPlace(for: [fact], said: said)),
                          isChoice: true)
    }

    // MARK: - The page a fact is printed on

    /// Where a fact or a card is printed, when its page can't be opened here: for the turn it was
    /// given in and the next.
    struct UnopenedFact: Equatable {
        let turn: Int
        let sessionID: String
        let place: String
    }

    /// Make the printed pages of `citation` what "show me" opens, and return the `Source:` line the
    /// reply carries for them, so the answer's own citation is the one that opens. Each is found by
    /// its book's title and its printed page number, through the manual's own page labels, never as
    /// the PDF page of the same number. With none to open, the place is kept for `show_source` to
    /// read out.
    func noteSource(_ citation: FactCitation, book: ManualFactBook, turn: Int?, sessionID: String) -> String? {
        let pages = citation.references.compactMap { factPage($0, book: book) }
        guard !pages.isEmpty else {
            unopenedFact = turn.map {
                UnopenedFact(turn: $0, sessionID: sessionID, place: citation.spoken(book.vocabulary))
            }
            return nil
        }
        unopenedFact = nil
        if let table = pages.lazy.compactMap(\.citation.figure).first { noteLookedUpTable(table) }
        sourceCenter.noteTableLookup(rows: [], citations: pages.map(\.citation), sessionId: sessionID)
        return "Source: " + pages.map(\.line).joined(separator: "; ")
    }

    private func factPage(_ reference: FactCitation.Reference,
                          book: ManualFactBook) -> (citation: Citation, line: String)? {
        if let documentId = reference.documentId { return manualTablePage(reference, documentId: documentId) }
        guard !reference.isPDFPage, let store = activeVault, let documentStore, let name = reference.book,
              let printed = reference.page?.split(whereSeparator: { $0 == "-" || $0 == "\u{2013}" }).first.map(String.init)
        else { return nil }
        let title = " " + FactText.phraseKey(book.vocabulary.abbreviations[name] ?? name) + " "
        let named = VaultImporter.documentLedger(for: store.manifest.id).entries.filter {
            (" " + FactText.phraseKey($0.title) + " ").contains(title)
        }
        // Two manuals by that name: neither is a guess worth opening.
        guard named.count == 1, let manual = named.first,
              let page = documentStore.pageLabels(documentId: manual.documentId)
                  .physical(forPrinted: printed.trimmingCharacters(in: .whitespaces)) else { return nil }
        let citation = Citation(kind: .manual, title: manual.title, page: page, figure: reference.table)
        guard case .figure(let figure) = resolveCitation(citation), figure.documentId == manual.documentId else {
            return nil
        }
        let line = "\(manual.title), page \(page) (printed \(printed))" + (reference.table.map { ", \($0)" } ?? "")
        return (citation, line)
    }

    /// The page of a row in an imported manual's table (Plan MV P2): that document's own page, by
    /// the PDF's number the row was read on. Its printed label is only said beside it, never looked
    /// up as a page number. Nil when the manual is no longer in the vault, or its title now opens
    /// another document.
    private func manualTablePage(_ reference: FactCitation.Reference,
                                 documentId: String) -> (citation: Citation, line: String)? {
        guard let store = activeVault, let physical = reference.physicalPage, physical >= 1 else { return nil }
        let entries = VaultImporter.documentLedger(for: store.manifest.id).entries
        guard let manual = entries.first(where: { $0.documentId == documentId }), manual.capturedManual == nil else {
            return nil
        }
        let citation = Citation(kind: .manual, title: manual.title, page: physical, figure: reference.table)
        guard case .figure(let figure) = resolveCitation(citation), figure.documentId == documentId else { return nil }
        let printed = reference.isPDFPage ? nil : reference.page
        let line = "\(manual.title), page \(physical)" + (printed.map { " (printed \($0))" } ?? "")
            + (reference.table.map { ", \($0)" } ?? "")
        return (citation, line)
    }

    /// What `show_source` says when the last answer was a fact whose page can't be opened here: where
    /// it is printed. Only in the turn the fact was given in and the next, on the same job.
    func unopenedFactReply(turn: Int?) -> String? {
        guard Config.manualFactsEnabled, let unopenedFact, let turn, unopenedFact.sessionID == activeSession?.id,
              turn == unopenedFact.turn || turn == unopenedFact.turn &+ 1 else { return nil }
        return "It's printed here: \(unopenedFact.place). I can't open that page on this phone."
    }

    // MARK: - Without a model

    /// The reply to a turn that can be answered with no model at all (decision 10), or nil for
    /// anything less certain. The unit has to be one the vault lists for certain, the fact's
    /// headings all read, and every one of its conditions said. Nothing here keeps or answers a
    /// question, so a turn without signal is whole by itself.
    func factReplyWithoutModel(_ said: String, turn: Int?) -> ManualReply? {
        if let asked = safetyNotesReply(to: said) { return asked }
        guard mayAnswerManualTurns, activeProcedurePresentation == nil, activeChain == nil,
              let entry = manualFacts, let equipment = activeEquipment,
              LocalManualTurn.kind(of: said, routing: manualTurnRouting()) != .other,
              case .fact(let fact, let answer) = entry.book.facts.resolver.resolve(.init(turn: said, equipment: equipment)),
              entry.book.isCertain(fact, said: said, equipment: equipment) else { return nil }
        let source = noteSource(fact.citation, book: entry.book, turn: turn, sessionID: activeSession?.id ?? "")
        return ManualReply.joined([entry.book.reply(for: fact, answer), source.map { ManualReply($0) }],
                                  separator: "\n\n")
            .at(safetyPlace(for: [fact], said: said))
    }

    /// Where a recorded reading falls against the one range printed for it, or nil when that isn't
    /// certain ([[ReadingComparison]]). Changes nothing.
    func readingComparison(said: String, quantity: String, value: String, unit: String?) -> ManualReply? {
        guard mayAnswerManualTurns, let entry = manualFacts, let session = activeSession,
              let equipment = activeEquipment else { return nil }
        // A value the technician chose between places may be compared, and the reply says so.
        let place = FactConversation.Place(job: session.id, book: entry.key, unit: equipment.unitKey)
        let conversation = factConversation
        return ReadingComparison.comparison(said: said, quantity: quantity, value: value, unit: unit,
                                            equipment: equipment, book: entry.book,
                                            chosen: { conversation.choice(among: $0, place: place) })?
            .at(safetyPlace(for: [], said: said))
    }

    // MARK: - A local turn

    /// Whether the open job's turns may be answered from its manuals: a job, and not a paused one,
    /// whose turns may be about something else.
    var mayAnswerManualTurns: Bool {
        guard let session = activeSession else { return false }
        return session.isActive && session.pausedAt == nil
    }

    /// Counts for the local model's job context, when its turns may be answered from the vault.
    var heldForLocalModel: LocalJobContext.Held? {
        guard mayAnswerManualTurns, let held = manualFacts?.book.holdings else { return nil }
        return .init(values: held.values, codes: held.codes, parts: held.parts, cards: held.cards)
    }

    /// What tells a manual question from a job action, whatever tools the turn offers. A running
    /// rule chain takes short answers as a procedure's step does.
    func manualTurnRouting() -> LocalTurnRouter.Context {
        var routing = LLMService.localTurnRouting(offered: Set(FieldAssistLocalToolSet.priority), service: self)
        if activeChain != nil { routing.procedureActive = true }
        return routing
    }

    /// What a downloaded model's turn needs to answer from the open job's manuals, or nil for
    /// today's path. Taken afresh for each turn, so the next one sees a change of job, vault or
    /// unit. The closures check the job again when they are called.
    func localManualTurn() -> LocalManualTurnSource? {
        guard mayAnswerManualTurns, let entry = manualFacts, let store = activeVault,
              let session = activeSession else { return nil }
        let unit = activeEquipment?.unitKey
        return LocalManualTurnSource(
            book: entry.book, rules: store.manifest.promptRules, equipment: activeEquipment,
            routing: manualTurnRouting(),
            lookUp: { [weak self] said, turn in self?.lookUpFact(said: said, turn: turn) },
            refusal: { [weak self] said in
                self?.equipmentScope(turn: ManualTurnScope.removingJobReferences(from: said)).refusalSentence
            },
            search: { [weak self] said in self?.passagesForReader(said) ?? [] },
            isStillOpen: { [weak self] in
                self?.mayAnswerManualTurns == true && self?.activeSession?.id == session.id
                    && self?.activeEquipment?.unitKey == unit && self?.manualFacts?.key == entry.key
            },
            noteSource: { [weak self] source, turn in
                self?.noteReaderSource(source, book: entry.book, turn: turn, sessionID: session.id)
            },
            place: { [weak self] said in self?.safetyPlace(for: [], said: said) },
            safetyNotes: { [weak self] said in self?.safetyNotesReply(to: said) },
            gave: { [weak self] reply in self?.noteGiven(reply) },
            choose: { [weak self] said, turn in self?.chosenFact(said: said, turn: turn) })
    }

    /// Make where an accepted answer came from what "show me" opens, and return its `Source:` line.
    private func noteReaderSource(_ source: LocalManualReader.Source, book: ManualFactBook, turn: Int?,
                                  sessionID: String) -> String? {
        switch source {
        case .card(let card):
            // A card from a retrieved chunk opens and marks the chunk, as the passage would (Plan MV P2).
            if let passage = card.passage {
                unopenedFact = nil
                sourceCenter.noteLookup([passage], sessionId: sessionID)
                return "Source: " + passage.citation
            }
            return noteSource(card.citation, book: book, turn: turn, sessionID: sessionID)
        case .passage(let passage):
            unopenedFact = nil
            sourceCenter.noteLookup([passage], sessionId: sessionID)
            return "Source: " + passage.citation
        }
    }

    /// The job's manuals searched for a question a small model will read, as `manual_lookup` starts:
    /// the job's number taken out, the equipment checked, its edition, every language, in this vault
    /// and nowhere else. It changes nothing.
    ///
    /// Less is kept than a cloud model is given. A row or a chart the app wrote out, a page read by
    /// recognition, an older edition, a passage about another model, a photographed manual and a
    /// team learning are all left out: each needs something said with it that only a larger model is
    /// asked to say, and a small one can read the wrong row with every number right.
    private func passagesForReader(_ said: String) -> [VaultRetriever.Passage] {
        guard let store = activeVault, let documentStore, mayReadActiveVault,
              retrievableCorpus(store: store, documentStore: documentStore).manuals,
              case .searched(let search) = searchManuals(turn: said, store: store, procedureStep: nil),
              search.scopeNote == nil, case .sufficient(let passages) = search.outcome else { return [] }
        return passages.filter {
            $0.source == .manual && $0.kind == .prose && $0.modelPenalty == 0 && !$0.recognisedFromScan
                && $0.editionLabel == nil
        }
    }
}

/// What a downloaded model's turn is given to answer from the open job's manuals (Plan MV P1).
@MainActor
struct LocalManualTurnSource {
    let book: ManualFactBook
    /// The manifest's `prompt_rules`.
    let rules: [String]
    let equipment: EquipmentIdentity?
    let routing: LocalTurnRouter.Context
    let lookUp: (_ said: String, _ turn: Int?) -> FieldSessionService.FactLookup?
    /// What to say when the vault isn't for the machine the turn names.
    let refusal: (_ said: String) -> String?
    /// Manual passages that cleared the search's own gate, best first.
    let search: (_ said: String) -> [VaultRetriever.Passage]
    /// Whether the job, its unit, its vault and its words are still the ones this was made from.
    let isStillOpen: () -> Bool
    /// Notes where an accepted answer came from, and returns its `Source:` line.
    let noteSource: (_ source: LocalManualReader.Source, _ turn: Int?) -> String?
    /// What a reply to this turn is for, when its safety notes are read out.
    let place: (_ said: String) -> ManualSafetyNotes.Place?
    /// The last safety notes, when the turn asks for them.
    let safetyNotes: (_ said: String) -> ManualReply?
    /// The reply the turn ends with.
    let gave: (_ reply: ManualReply) -> Void
    /// The answer to "Which one should I use?", when the turn is it (owner, 2026-12-02).
    var choose: (_ said: String, _ turn: Int?) -> FieldSessionService.FactLookup? = { _, _ in nil }
}
