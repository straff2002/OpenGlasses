import Foundation

/// Reads one cell of a table extracted from the vault's own loaded manuals or code books (Plan JJ
/// P1): by table, row and column, with the cell's headers, units, notes and printed page, and a
/// `Source:` line that opens the table's page. Resolution is [[TableLookup]]'s, which never
/// interpolates, rounds, or picks a neighbouring row, and asks when the words fit more than one.
@MainActor
final class TableLookupTool: NativeTool {
    let name = "table_lookup"
    /// With the facts switch off, both are exactly what they were (Plan MV P1).
    var description: String {
        Self.takesFacts ? Self.factsDescription + "\n" + Self.baseDescription : Self.baseDescription
    }
    var parametersSchema: [String: Any] { Self.takesFacts ? Self.factsSchema : Self.baseSchema }

    /// Whether a lookup can name a value, which needs an open job's vault.
    static var takesFacts: Bool { Config.manualFactsEnabled && Config.fieldAssistActive }

    static let baseDescription = """
    Read one value from a table printed in the manuals or code books loaded on this phone: the cell at a row and a column, with its row and column headings, units, the \
    notes it refers to, and the page it is printed on. Pass 'table' (its number as printed, e.g. \
    "Table 99", or words of its title), 'row' (the row's heading, e.g. a size, a type or a range, \
    or a number to find), and 'column' (the column's heading, e.g. "Rating group 2" or a path such \
    as "Rating group 2 › Band B"); leave 'column' out to read the whole row. Pass 'document' when \
    the technician names the book. If the number asked for falls between two rows it returns both \
    rows and says so: say both, and never interpolate, round, or pick the next row yourself. If it \
    asks which row, column, table or book, ask the technician. Read the value out as printed with \
    its row, column and page, and repeat the Source line. A value from a table printed as a picture \
    comes back marked "read from a picture of the table": say so, read it back for the technician \
    to check, and offer the page, and a cell the picture did not show clearly is never given, so \
    never supply it yourself. Uses your loaded manuals, or the active Field Assist session. In a personal library, name the manual when several are loaded; camera lookup requires Field Assist.
    """
    /// What comes first with the facts switch on. A small model is sent only the start of it all.
    static let factsDescription = """
    Look up a specification, a code or a part number printed in the open job's vault: pass 'what' \
    (its name, as the technician said it) and 'condition' (what it depends on, such as a firing \
    rate or a fuel, only as they said it), and leave out 'table' and 'row'. The app finds the value for the unit on the job. Give \
    its reply word for word, with its conditions, limits and safety notes. If it asks a question, \
    ask the technician that question and don't answer it yourself. If it gives no value, give none.
    """
    private static let baseSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "table": [
                "type": "string",
                "description": "The table: its number as printed (\"Table 99\") or words of its title."
            ],
            "row": [
                "type": "string",
                "description": "The row: its heading as printed, a number to find, or words of the heading."
            ],
            "column": [
                "type": "string",
                "description": "Optional: the column heading, or a path of headings separated by ›. Leave out to read the whole row."
            ],
            "document": [
                "type": "string",
                "description": "Optional: the manual or code book the technician named, by title or part of it."
            ]
        ],
        "required": ["table", "row"]
    ]
    private static let factsSchema: [String: Any] = {
        var schema = baseSchema
        var properties = schema["properties"] as? [String: Any] ?? [:]
        let what: [String: Any] = [
            "type": "string",
            "description": "The value, code or part number to look up, as the technician said it. Use it instead of table and row."
        ]
        let condition: [String: Any] = [
            "type": "string",
            "description": "With what: what it depends on, such as a firing rate or a fuel, only as the technician said it."
        ]
        properties["what"] = what
        properties["condition"] = condition
        schema["properties"] = properties
        schema["required"] = [String]()
        return schema
    }()

    private let documentStore: DocumentStore?
    private let injectedSession: FieldSessionService?
    /// The technician's words this turn, for the edition a lookup reads (Plan IV P2).
    private let currentUtterance: @MainActor () -> String?
    /// That turn's number, for a question asked back about a value (Plan MV P1).
    private let currentTurn: @MainActor () -> Int?

    init(documentStore: DocumentStore?, sessionService: FieldSessionService? = nil,
         currentUtterance: @escaping @MainActor () -> String? = { TechnicianWords.current() },
         currentTurn: @escaping @MainActor () -> Int? = { TechnicianWords.currentTurn() }) {
        self.documentStore = documentStore
        self.injectedSession = sessionService
        self.currentUtterance = currentUtterance
        self.currentTurn = currentTurn
    }

    func execute(args: [String: Any]) async throws -> String {
        if !Config.fieldAssistActive {
            // Records nothing for a support report, so the report shows its size only (Plan NI).
            return PersonalManualLibrary.shared.table(args, documentStore: documentStore)
        }
        let result = lookUp(args)
        // Everything `lookUp` returns without recording is its own words (Plan NI): a refusal, a
        // question back, a miss. A cell it found recorded the version without the book's text.
        ToolReportText.recordIfNone(.asReturned)
        return result
    }

    private func lookUp(_ args: [String: Any]) -> String {
        guard Config.fieldAssistActive else {
            return "Field Assist is disabled. Enable it in Settings → Field Assist."
        }
        let session = injectedSession ?? FieldSessionService.shared
        guard let store = session.activeVault else {
            return "No active Field Assist session. Start a session to look up a table in its manuals."
        }
        guard VaultRegistry.shared.isUnlocked(store.manifest) else { return MyManualsPaywallCopy.locked }
        if let reply = lookUpFact(args, session: session) { return reply }
        guard let documentStore else { return "Table lookup is unavailable in this context." }
        let table = (args["table"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let row = (args["row"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !table.isEmpty, !row.isEmpty else {
            return "Say which table ('table') and which row ('row') to read, and the column when the table has several."
        }
        let column = (args["column"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let document = (args["document"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let refusal = Self.sizeRefusal(row: row, said: currentUtterance()) { return refusal }

        let sources = Self.sources(store: store, session: session, documentStore: documentStore,
                                   namedDocument: document?.isEmpty == false,
                                   said: [table, row, column, document, currentUtterance()].compactMap { $0 }.joined(separator: " "))
        let outcome = TableLookup.resolve(.init(table: table, row: row, column: column?.isEmpty == true ? nil : column,
                                                document: document), in: sources)
        if let reply = readCoreTable(.init(table: table, row: row, column: column?.isEmpty == true ? nil : column,
                                           document: document?.isEmpty == true ? nil : document),
                                     after: outcome, session: session) { return reply }
        noteForShowing(outcome, session: session, documentStore: documentStore)
        ToolReportText.record(Self.reportEntry(outcome))
        return TableLookup.render(outcome)
    }

    // MARK: - Facts (Plan MV P1)

    /// A lookup that names a value, or nil for one that names a table. The technician's own turn
    /// decides what it finds; the arguments only explain it. The reply is the app's own words, so a
    /// local model's turn ends with it.
    ///
    /// When it finds nothing and the call names a table and a row as well, those are tried.
    private func lookUpFact(_ args: [String: Any], session: FieldSessionService) -> String? {
        func text(_ name: String) -> String? {
            let given = (args[name] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return given?.isEmpty == false ? given : nil
        }
        guard Self.takesFacts, text("what") != nil || text("condition") != nil else { return nil }
        let namesTable = text("table") != nil && text("row") != nil
        guard let said = currentUtterance() else {
            return namesTable ? nil : "Nothing was looked up. Looking a value up by name needs the technician's own "
                + "words, and this session doesn't have them. Use 'table' and 'row', or manual_lookup."
        }
        guard let found = session.lookUpFact(what: text("what"), condition: text("condition"), said: said,
                                             turn: currentTurn()) else { return nil }
        if case .nothing = found.outcome, namesTable { return nil }
        return give(found.reply)
    }

    /// The vault's own tables, when none of its manuals' is the one asked for: what a manual's table
    /// says never changes. The technician's turn by itself comes first, as it may be enough to find
    /// the value for the unit on the job. Nil when this isn't about them.
    private func readCoreTable(_ request: TableLookup.Request, after outcome: TableLookup.Outcome,
                               session: FieldSessionService) -> String? {
        guard Self.takesFacts, let said = currentUtterance() else { return nil }
        switch outcome {
        case .noTables, .notFound(.table, _, _): break
        case .found, .ambiguous, .notFound, .notExtracted, .unclear: return nil
        }
        guard let reading = session.readCoreTable(request, said: said, turn: currentTurn()) else { return nil }
        if let found = session.lookUpFact(said: said, turn: currentTurn()) {
            switch found.outcome {
            case .fact, .question, .disputed: return give(found.reply)
            case .nothing: break
            }
        }
        guard reading.isForTechnician else {
            ToolReportText.record(.sizeOnly)
            return reading.text
        }
        return give(reading.reply)
    }

    /// The reply, which a local model's turn ends with and a support report shows the size of: it
    /// has the manual's own words in it.
    private func give(_ reply: ManualReply) -> String {
        ExactToolReply.record(reply, isRequired: true)
        ToolReportText.record(.sizeOnly)
        return reply.text
    }

    /// What a support report may show of this lookup's result (Plan NI): the cell's version with
    /// the book's text left out when it found one, else its own words as they are. Pure.
    static func reportEntry(_ outcome: TableLookup.Outcome) -> ToolReportText.Entry {
        guard let report = TableLookup.reportText(outcome) else { return .asReturned }
        return .bookTextLeftOut(report.text, leftOut: report.leftOut)
    }

    /// Why a lookup is refused before it runs (Plan KD P0): the technician said an aught size —
    /// "4/0", "four aught" — and the model passed the bare number it starts with, which is No. 4,
    /// a different conductor. Nil when the words name no aught size, when the row passed is one,
    /// or when the technician also said the bare number on its own. Pure.
    static func sizeRefusal(row: String, said: String?) -> String? {
        guard let said, let size = AWGSize.find(in: said), AWGSize.find(in: row) == nil else { return nil }
        var bare = row.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["no.", "no ", "#"] where bare.hasPrefix(prefix) {
            bare = String(bare.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        guard bare == String(size.prefix(1)) else { return nil }
        let withoutSizes = said.replacingOccurrences(of: #"[1-4]\s*/\s*0"#, with: " ", options: .regularExpression)
        guard !TechnicianRequest.words(withoutSizes).contains(bare) else { return nil }
        return "Not looked up: the technician said \(size), an aught size, and row \"\(row)\" is No. \(bare) — a "
            + "different conductor. Call again with row \"\(size)\"."
    }

    /// The vault's tables a lookup may read: its manuals' (never a team learning's, which has
    /// none), in documents still in the vault, of the newest edition unless the technician's words
    /// reach past it or a document is named.
    static func sources(store: VaultStore, session: FieldSessionService, documentStore: DocumentStore,
                        namedDocument: Bool, said: String) -> [TableLookup.Source] {
        let vaultId = store.manifest.id
        let available = VaultManualRemoval.availabilityCheck(forVault: vaultId, documentStore: documentStore,
                                                             capturedCatalog: session.capturedManuals)
        // Checks of tables read from a picture applied (Plan JN P3): a corrected cell is given as
        // checked, a disagreeing one is not given, and with the organisation's requirement an
        // unchecked one gives nothing.
        var stored = VaultTableChecks.applied(
            documentStore.storedTables(namespace: DocumentStore.vaultNamespace(vaultId)).filter { available($0.documentId) },
            checks: VaultTableChecks.checks(vaultId: vaultId),
            hashes: VaultTableChecks.documentHashes(VaultImporter.documentLedger(for: vaultId)),
            requireChecked: Config.organizationRequiresTableChecks)
        let editions = session.documentEditions(of: store)
        func key(_ table: DocumentStore.StoredTable) -> String {
            editions.key(documentId: table.documentId, title: table.documentName)
        }
        if !namedDocument,
           let keys = editions.searchableKeys(for: EditionRequest.parse(said, editions: editions),
                                              among: Array(Set(stored.map(key)))) {
            stored = stored.filter { keys.contains(key($0)) }
        }
        // The tables of the photographed manuals this job may read (Plan JN P4), with the phone's
        // checks of them, keyed by each captured revision's identity. Not an edition of a vault
        // manual, so never filtered by one.
        stored += capturedTables(vaultId: vaultId, session: session, documentStore: documentStore)
        return stored.map {
            TableLookup.Source(documentId: $0.documentId, documentName: $0.documentName, table: $0.table, termRule: $0.termRule)
        }
    }

    /// The stored tables of the photographed manuals eligible for the active job (Plan JN P4) — the
    /// catalog's own scope, policy and supersession rules decide which — with their checks applied.
    static func capturedTables(vaultId: String, session: FieldSessionService,
                               documentStore: DocumentStore) -> [DocumentStore.StoredTable] {
        let captured = session.capturedManuals.eligible(for: session.activeSession, vaultID: vaultId)
        guard !captured.isEmpty else { return [] }
        let stored = captured.flatMap { documentStore.storedTables(namespace: CapturedManualCatalog.namespace($0)) }
        guard !stored.isEmpty else { return [] }
        return VaultTableChecks.applied(stored, checks: VaultTableChecks.capturedChecks(vaultId: vaultId),
                                        hashes: CapturedManualTables.checkHashes(captured),
                                        requireChecked: Config.organizationRequiresTableChecks)
    }

    /// The stored row passages of the rows a set of lookups read, for "show me the table" to mark —
    /// a `rule_chain`'s lookups note theirs the same way (Plan JJ P2). None for a table read from a
    /// picture (Plan JN P2): its rows are not text on the page, so its region is outlined instead.
    static func rowPassages(for founds: [TableLookup.Found], documentStore: DocumentStore) -> [AnswerSourceMemory.Retrieved] {
        var out: [AnswerSourceMemory.Retrieved] = []
        for found in founds where !found.source.table.source.isRecognised {
            let table = found.source.table
            let wanted = Set(found.rows.compactMap { TableRowPassage.sentence(for: $0, in: table) })
            out += documentStore.passages(figure: table.label, documentIds: [found.source.documentId], limit: Int.max)
                .filter { $0.kind == .tableRow && wanted.contains($0.text) }
                .map {
                    AnswerSourceMemory.Retrieved(documentId: $0.documentId, documentName: $0.documentName,
                                                 chunkIndex: $0.chunkIndex, page: $0.page, section: $0.section, text: $0.text,
                                                 figure: $0.figure, isTableRow: true)
                }
        }
        return out
    }

    /// What "show me the table" opens next: the cited pages, each marking the row it was read from
    /// or, for a table read from a picture, outlining where the picture was read (Plan JN P2).
    private func noteForShowing(_ outcome: TableLookup.Outcome, session: FieldSessionService,
                                documentStore: DocumentStore) {
        let sessionId = session.activeSession?.id
        // The table read is the one a retrieved page may go to the model under (Plan KD P3).
        switch outcome {
        case .found(let found): session.noteLookedUpTable(found.source.table.label)
        case .notExtracted(let source), .unclear(let source, _, _): session.noteLookedUpTable(source.table.label)
        case .ambiguous, .notFound, .noTables: return
        }
        // This page is what "show me" means now (Plan MV P1).
        session.unopenedFact = nil
        switch outcome {
        case .found(let found):
            let table = found.source.table
            session.sourceCenter.noteTableLookup(
                rows: Self.rowPassages(for: [found], documentStore: documentStore),
                citations: TableLookup.citations(documentName: found.source.documentName, label: table.label,
                                                 pages: TableLookup.pages(of: found)),
                pictureAreas: table.pictureAreas,
                sessionId: sessionId)
        case .notExtracted(let source):
            session.sourceCenter.noteTableLookup(
                rows: [],
                citations: TableLookup.citations(documentName: source.documentName, label: source.table.label,
                                                 pages: [source.table.page]),
                sessionId: sessionId)
        case .unclear(let source, let pages, _):
            session.sourceCenter.noteTableLookup(
                rows: [],
                citations: TableLookup.citations(documentName: source.documentName, label: source.table.label,
                                                 pages: pages),
                pictureAreas: source.table.pictureAreas,
                sessionId: sessionId)
        case .ambiguous, .notFound, .noTables:
            break
        }
    }
}
