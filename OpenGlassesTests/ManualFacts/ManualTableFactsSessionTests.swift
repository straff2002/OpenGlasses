import XCTest
@testable import OpenGlasses

/// Plan MV P2 on a real job: the example vault with one made-up manual imported, whose stored
/// table is replaced by an invented one, read through the session as a turn reads it.
@MainActor
final class ManualTableFactsSessionTests: XCTestCase {

    private static let vaultID = "mv_manual_table_facts"
    private static let title = "Invented Service Manual"
    private var root: URL!
    private var entitlement: FieldAssistEntitlementProvider!
    private var wasFieldAssistOn: Any?
    private var wasOn: Any?

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ManualTableFacts-\(UUID().uuidString)",
                                                                             isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        wasFieldAssistOn = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        wasOn = UserDefaults.standard.object(forKey: "manualFactsEnabled")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        Config.manualFactsEnabled = true
        entitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
    }

    override func tearDown() {
        VaultImporter.uninstall(id: Self.vaultID)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        try? FileManager.default.removeItem(at: root)
        for (key, value) in [("fieldAssistEnabled", wasFieldAssistOn), ("manualFactsEnabled", wasOn)] {
            if let value {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        EntitlementTestScope.restore(entitlement)
        super.tearDown()
    }

    /// The made-up manual's table: on its first PDF page, which prints "67".
    private static func table(label: String = "Table 7", title: String = "Manifold pressure",
                              low: String = "0.35\u{2013}0.85") -> ManualTable {
        let page = ManualTable.Page(physical: 1, printed: "67")
        return ManualTable(
            label: label, title: title, page: page, rowHeaders: ["Firing rate"],
            columns: [.init(path: ["Natural gas"])],
            rows: [.init(path: ["Low"], cells: [.init(text: low)], page: page),
                   .init(path: ["High"], cells: [.init(text: "3.00\u{2013}3.80")], page: page)])
    }

    private struct Job {
        let service: FieldSessionService
        let store: DocumentStore
        let documentId: String
    }

    /// The example vault under another id, with one invented one-page manual imported and its
    /// stored tables replaced by `table()`.
    private func startJob(on model: String = "090XV60C") async throws -> Job {
        let folder = root.appendingPathComponent("vault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: ManualFactSupport.lennoxDirectory, to: folder)
        _ = try TableFixtures.write(TableFixtures.pdf([TableFixtures.prosePage()]), named: "invented.pdf",
                                    in: folder.appendingPathComponent("documents", isDirectory: true))
        let url = folder.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        manifest["id"] = Self.vaultID
        manifest["documents"] = [["file": "invented.pdf", "title": Self.title]]
        try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]).write(to: url)

        let installed = try VaultImporter.install(from: folder)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        let directory = root.appendingPathComponent("store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DocumentStore(directory: directory)
        _ = try await VaultImporter.syncDocuments(manifest: installed, into: store)
        let documentId = try XCTUnwrap(VaultImporter.documentLedger(for: installed.id).entries.first?.documentId)
        _ = await store.replaceTables([Self.table()], documentId: documentId)

        let service = FieldSessionService(sessionsRoot: root.appendingPathComponent("sessions", isDirectory: true))
        service.documentStore = store
        service.sourceCenter = ShowSourceCenter()
        service.sourceCenter.isAppActive = { true }
        service.sourceCenter.announce = { _ in }
        _ = try service.startSession(vaultId: installed.id, assetId: nil, jobReference: "1005")
        service.setEquipment(try ManualFactSupport.lennoxUnit(model))
        return Job(service: service, store: store, documentId: documentId)
    }

    func testAnImportedManualsStoredTableIsReadIntoTheJobsFacts() async throws {
        let job = try await startJob()
        XCTAssertEqual(job.service.manualFactTables(store: try XCTUnwrap(job.service.activeVault)).sources.count, 1)
        let book = try XCTUnwrap(job.service.manualFacts).book
        let facts = book.facts.facts.filter { $0.table.document == job.documentId }
        XCTAssertEqual(facts.map(\.conditionText), ["firing rate=low fire fuel=natural gas",
                                                    "firing rate=high fire fuel=natural gas"])
        XCTAssertEqual(facts.first?.citation.spoken(book.vocabulary), "Table 7, Invented Service Manual page 67")
    }

    /// The page a manual's fact opens is its own document's, by the PDF's page, and the line says
    /// the printed one beside it.
    func testItsPageOpensByThePDFsPageWithThePrintedOneSaid() async throws {
        let job = try await startJob()
        let book = try XCTUnwrap(job.service.manualFacts).book
        let fact = try XCTUnwrap(book.facts.facts.first { $0.table.document == job.documentId })
        let session = try XCTUnwrap(job.service.activeSession?.id)
        let line = job.service.noteSource(fact.citation, book: book, turn: 1, sessionID: session)
        XCTAssertEqual(line, "Source: Invented Service Manual, page 1 (printed 67), Table 7")
        XCTAssertNil(job.service.unopenedFact)
    }

    /// The manual and the vault's own notes differ for this unit's low fire: no value is given as
    /// the answer, none without a model, and "show me" reads out both places.
    func testADisputeOnTheJobGivesNoValue() async throws {
        let job = try await startJob()
        let turn = "What should the manifold be on low fire, natural gas?"
        let found = try XCTUnwrap(job.service.lookUpFact(said: turn, turn: 1))
        guard case .disputed(let facts) = found.outcome else { return XCTFail("a dispute: \(found.text)") }
        XCTAssertEqual(facts.count, 2)
        XCTAssertTrue(found.text.contains("0.30 to 0.85"), found.text)
        XCTAssertTrue(found.text.contains("0.35 to 0.85"), found.text)
        XCTAssertFalse(found.text.contains("Source:"), "neither page is the answer's")
        let place = try XCTUnwrap(job.service.unopenedFactReply(turn: 1))
        XCTAssertTrue(place.contains("Table 7, Invented Service Manual page 67"), place)
        XCTAssertTrue(place.contains("service values"), place)

        XCTAssertNil(job.service.factReplyWithoutModel(turn, turn: 2))
        // The same printed in both places is one value, and is given.
        let agreed = try XCTUnwrap(job.service.factReplyWithoutModel("What should the manifold be on high fire, natural gas?",
                                                                     turn: 3))
        XCTAssertTrue(agreed.text.contains("3.0") || agreed.text.contains("3.00"), agreed.text)
    }

    func testWithTheSwitchOffNoManualIsRead() async throws {
        let job = try await startJob()
        Config.manualFactsEnabled = false
        XCTAssertNil(job.service.manualFacts)
        XCTAssertNil(job.service.lookUpFact(said: "What should the manifold be on low fire, natural gas?", turn: 1))
        XCTAssertNil(job.service.factReplyWithoutModel("What should the manifold be on high fire, natural gas?", turn: 2))
    }

    // MARK: - Read once, until something they depend on changes (Plan MV P2)

    private static let highFire = "What should the manifold be on high fire, natural gas?"

    /// Every way a turn reads the facts, several times over.
    private func turns(_ job: Job, count: Int = 3) {
        for turn in 1...count {
            _ = job.service.manualFacts
            _ = job.service.lookUpFact(said: Self.highFire, turn: turn)
            _ = job.service.factReplyWithoutModel(Self.highFire, turn: turn)
            _ = job.service.heldForLocalModel
            _ = job.service.safetyPlace(said: Self.highFire)
        }
    }

    func testWhileNothingChangesNoTableIsReadAgain() async throws {
        let job = try await startJob()
        let first = try XCTUnwrap(job.service.manualFacts)
        let tableReads = job.service.manualTableCache.builds
        let books = job.service.manualFactCache.builds
        XCTAssertGreaterThan(tableReads, 0)
        turns(job)
        XCTAssertEqual(job.service.manualTableCache.builds, tableReads, "no table read again")
        XCTAssertEqual(job.service.manualFactCache.builds, books, "no book built again")
        XCTAssertEqual(job.service.manualFacts?.key, first.key)
    }

    func testTheTablesAreReadAgainWhenAnythingTheyDependOnChanges() async throws {
        let job = try await startJob()
        let service = job.service
        let vault = try XCTUnwrap(service.activeVault)
        let overlay = VaultImporter.overlayDirectory(for: vault.manifest.id)
        let wasRequired = UserDefaults.standard.object(forKey: "organizationRequiresTableChecks")
        defer {
            if let wasRequired {
                UserDefaults.standard.set(wasRequired, forKey: "organizationRequiresTableChecks")
            } else {
                UserDefaults.standard.removeObject(forKey: "organizationRequiresTableChecks")
            }
        }
        var keys: Set<String> = [try XCTUnwrap(service.manualFacts).key]
        var reads = service.manualTableCache.builds
        func expectReadAgain(_ what: String, line: UInt = #line) {
            turns(job, count: 2)
            reads += 1
            XCTAssertEqual(service.manualTableCache.builds, reads, what, line: line)
            XCTAssertTrue(keys.insert(service.manualFacts?.key ?? "").inserted, "a new book: \(what)", line: line)
        }

        // A stored table replaced: the new value is the one read.
        _ = await job.store.replaceTables([Self.table(low: "0.36\u{2013}0.85")], documentId: job.documentId)
        expectReadAgain("a table replaced")
        let replaced = try XCTUnwrap(service.manualFacts).book.facts.facts.filter { $0.table.document == job.documentId }
        XCTAssertTrue(replaced.contains { $0.value.isSame(as: .range(low: "0.36", high: "0.85")) })

        // The vault's ledger.
        let ledger = VaultImporter.documentLedger(for: vault.manifest.id)
        try VaultDocumentLedger(entries: ledger.entries + ledger.entries).save(to: overlay)
        expectReadAgain("the ledger changed")
        try ledger.save(to: overlay)
        expectReadAgain("the ledger changed back")

        // A check of the table.
        let hash = try XCTUnwrap(VaultTableChecks.documentHashes(ledger)[job.documentId])
        let check = TableCheck(documentHash: hash, table: "Table 7", row: ["Low"], column: ["Natural gas"],
                               kind: .confirmed, value: "0.36\u{2013}0.85", by: "Vault author",
                               at: Date(timeIntervalSince1970: 0), origin: .phone)
        try VaultTableChecks.record([check], vaultId: vault.manifest.id)
        expectReadAgain("a check made")

        // The organisation's switch.
        UserDefaults.standard.set(true, forKey: "organizationRequiresTableChecks")
        expectReadAgain("checks required")

        // A removal in flight leaves no manual to read, and needs no read to know it.
        let pending = VaultRemovalJournal.Pending(file: "invented.pdf", title: Self.title, documentId: job.documentId,
                                                  startedAt: Date(timeIntervalSince1970: 0))
        try VaultRemovalJournal.record(pending, in: overlay)
        turns(job, count: 2)
        XCTAssertEqual(service.manualTableCache.builds, reads, "nothing to read")
        XCTAssertEqual(service.manualFactTables(store: vault), .noManuals)
        XCTAssertFalse(try XCTUnwrap(service.manualFacts).book.facts.facts.contains { $0.table.document == job.documentId })
        // Cleared, the tables are what they were before it, and aren't read again.
        try VaultRemovalJournal.clear(file: "invented.pdf", in: overlay)
        turns(job, count: 2)
        XCTAssertEqual(service.manualTableCache.builds, reads, "the same tables")
        XCTAssertTrue(try XCTUnwrap(service.manualFacts).book.facts.facts.contains { $0.table.document == job.documentId })

        // The document taken out of the store.
        _ = try job.store.forget(documentId: job.documentId, inNamespace: DocumentStore.vaultNamespace(vault.manifest.id))
        XCTAssertEqual(service.manualFactTables(store: vault), .noManuals)
        XCTAssertFalse(try XCTUnwrap(service.manualFacts).book.facts.facts.contains { $0.table.document == job.documentId })
    }

    /// A manual with two hundred stored tables is read once, and a turn after that reads none of them.
    func testTwoHundredTablesAreReadOnceAndNotOnEveryTurn() async throws {
        let job = try await startJob()
        let tables = (1...200).map { Self.table(label: "Table \($0)", title: "Invented reading \($0)") }
        _ = await job.store.replaceTables(tables, documentId: job.documentId)
        let vault = try XCTUnwrap(job.service.activeVault)
        XCTAssertEqual(job.service.manualFactTables(store: vault).sources.count, 200)
        _ = try XCTUnwrap(job.service.manualFacts)
        let tableReads = job.service.manualTableCache.builds
        let books = job.service.manualFactCache.builds
        turns(job, count: 10)
        XCTAssertEqual(job.service.manualTableCache.builds, tableReads)
        XCTAssertEqual(job.service.manualFactCache.builds, books)
    }

    // MARK: - Which one to use (owner, 2026-12-02)

    private static let lowFire = "What should the manifold be on low fire, natural gas?"

    /// The dispute, asked in turn `turn`, and its two facts.
    private func dispute(_ job: Job, turn: Int = 1) throws -> (reply: FieldSessionService.FactLookup, facts: [ManualFact]) {
        let found = try XCTUnwrap(job.service.lookUpFact(said: Self.lowFire, turn: turn))
        guard case .disputed(let facts) = found.outcome else {
            XCTFail("a dispute: \(found.text)")
            return (found, [])
        }
        return (found, facts)
    }

    private func isManual(_ fact: ManualFact?, _ job: Job) -> Bool { fact?.table.document == job.documentId }

    func testTheDisputeEndsByAskingWhichToUse() async throws {
        let job = try await startJob()
        let (found, facts) = try dispute(job)
        let book = try XCTUnwrap(job.service.manualFacts).book
        let question = book.whichQuestion(facts)
        XCTAssertTrue(found.text.hasSuffix(question), found.text)
        XCTAssertTrue(question.contains("the Invented Service Manual"), question)
        XCTAssertTrue(question.contains("the vault's own notes"), question)
        // After the values, the limits and the safety notes; the notes stay a piece of their own.
        XCTAssertLessThan(try XCTUnwrap(found.text.range(of: "Safety notes.")).lowerBound,
                          try XCTUnwrap(found.text.range(of: question)).lowerBound)
        XCTAssertFalse(found.reply.notes.isEmpty)
        guard case .words(let last)? = found.reply.pieces.last else { return XCTFail("the question is words") }
        XCTAssertEqual(last, question)
    }

    func testEachPlainAnswerPicksItsValue() async throws {
        let job = try await startJob()
        let answers: [(said: String, manual: Bool)] = [
            ("the service manual", true), ("Invented Service Manual", true), ("the manual's", true),
            ("the vault", false), ("the vault's own notes", false), ("0.35 to 0.85", true), ("use 0.30-0.85", false),
        ]
        for (said, manual) in answers {
            job.service.forgetManualFacts()
            _ = try dispute(job, turn: 10)
            let chosen = job.service.lookUpFact(said: said, turn: 11)
            XCTAssertEqual(chosen?.isChoice, true, said)
            XCTAssertEqual(isManual(chosen?.fact, job), manual, said)
            XCTAssertTrue(chosen?.text.hasPrefix("You chose the value from ") == true, said)
            XCTAssertFalse(chosen?.text.contains("This is printed in more than one place") == true, said)
        }
        for (index, said) in ["the first", "the second"].enumerated() {
            job.service.forgetManualFacts()
            let facts = try dispute(job, turn: 20).facts
            let chosen = job.service.chosenFact(said: said, turn: 21)
            XCTAssertEqual(chosen?.fact, facts[index], said)
        }
    }

    func testAnUnclearOrOtherAnswerPicksNothingAndTheTurnGoesOn() async throws {
        let job = try await startJob()
        for said in ["both", "the one", "0.85", "what's the temperature rise", "the first manual and the vault"] {
            job.service.forgetManualFacts()
            _ = try dispute(job, turn: 1)
            XCTAssertNil(job.service.chosenFact(said: said, turn: 2), said)
            // The question is gone: the next turn is no answer to it.
            XCTAssertNil(job.service.chosenFact(said: "the manual", turn: 3), said)
            XCTAssertNotEqual(job.service.lookUpFact(said: "the manual", turn: 3)?.isChoice, true, said)
        }
        // Only the very next turn answers it.
        job.service.forgetManualFacts()
        _ = try dispute(job, turn: 1)
        XCTAssertNil(job.service.chosenFact(said: "the manual", turn: 3))
    }

    func testTheChoiceHoldsForTheJobAndIsForgotten() async throws {
        let job = try await startJob()
        _ = try dispute(job, turn: 1)
        XCTAssertNotNil(job.service.chosenFact(said: "the manual", turn: 2))
        // Later in the same job, the chosen value is given with the line, and the other isn't said.
        let later = try XCTUnwrap(job.service.lookUpFact(said: Self.lowFire, turn: 7))
        XCTAssertTrue(later.isChoice)
        XCTAssertTrue(later.text.contains("You chose the value from Invented Service Manual."), later.text)
        XCTAssertTrue(later.text.contains("0.35 to 0.85"), later.text)
        XCTAssertFalse(later.text.contains("0.30 to 0.85"), later.text)
        XCTAssertTrue(later.text.contains("Source:"), later.text)

        // Another unit and back: forgotten.
        job.service.setEquipment(try ManualFactSupport.lennoxUnit("070XV36B"))
        job.service.setEquipment(try ManualFactSupport.lennoxUnit("090XV60C"))
        XCTAssertNotEqual(try XCTUnwrap(job.service.lookUpFact(said: Self.lowFire, turn: 8)).isChoice, true)

        // The book changing: forgotten.
        _ = try dispute(job, turn: 10)
        XCTAssertNotNil(job.service.chosenFact(said: "the vault", turn: 11))
        _ = await job.store.replaceTables([Self.table()], documentId: job.documentId)
        guard case .disputed = try XCTUnwrap(job.service.lookUpFact(said: Self.lowFire, turn: 12)).outcome else {
            return XCTFail("a new book has no choice")
        }

        // The job's facts forgotten, as at its end: forgotten.
        XCTAssertNotNil(job.service.chosenFact(said: "the vault", turn: 13))
        job.service.forgetManualFacts()
        guard case .disputed = try XCTUnwrap(job.service.lookUpFact(said: Self.lowFire, turn: 14)).outcome else {
            return XCTFail("forgotten with the job")
        }
    }

    func testAChosenValueIsComparedAndNeverGivenWithoutAModel() async throws {
        let job = try await startJob()
        let reading = "log manifold pressure 0.32 inches of water column on low fire, natural gas"
        func compare() -> ManualReply? {
            job.service.readingComparison(said: reading, quantity: "manifold pressure", value: "0.32", unit: "in. w.c.")
        }
        XCTAssertNil(compare(), "a dispute isn't compared")
        _ = try dispute(job, turn: 1)
        XCTAssertNotNil(job.service.chosenFact(said: "the service manual", turn: 2))
        let compared = try XCTUnwrap(compare()).text
        XCTAssertTrue(compared.hasPrefix("That's below the range you chose."), compared)
        XCTAssertTrue(compared.contains("You chose the value from Invented Service Manual."), compared)
        // Nobody can be asked without signal, so a chosen value isn't said there either.
        XCTAssertNil(job.service.factReplyWithoutModel(Self.lowFire, turn: 3))
    }

    func testWithTheSwitchOffNoChoiceIsAskedOrMade() async throws {
        let job = try await startJob()
        _ = try dispute(job, turn: 1)
        Config.manualFactsEnabled = false
        XCTAssertNil(job.service.chosenFact(said: "the manual", turn: 2))
        XCTAssertNil(job.service.lookUpFact(said: "the manual", turn: 2))
        XCTAssertNil(job.service.readingComparison(said: "log manifold pressure 0.32 inches of water column on low fire, natural gas",
                                                   quantity: "manifold pressure", value: "0.32", unit: "in. w.c."))
    }
}
