import XCTest
@testable import OpenGlasses

/// Old and duplicate manuals in a real vault (Plan NY P4 items 2, 5, 6 and 8), with
/// `Config.manualRevisionsEnabled` as it starts, on, unless a test says otherwise: the revision read at import and
/// backfilled, the newest of two same-titled copies answering, its `Source:` line naming the
/// revision, a citation opening the copy it names, and rows the ledger does not list forgotten at
/// sync. Synthetic text files only.
@MainActor
final class ManualRevisionVaultTests: XCTestCase {

    private static let vaultId = "ny_p4_revisions"
    private static let flagKey = "manualNewestCopyAnswers"

    private var tempRoot: URL!
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ManualRevisionVaultTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        UserDefaults.standard.removeObject(forKey: Self.flagKey)
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
    }

    override func tearDown() {
        VaultImporter.uninstall(id: Self.vaultId)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        try? FileManager.default.removeItem(at: tempRoot)
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        UserDefaults.standard.removeObject(forKey: Self.flagKey)
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    // MARK: - On for everyone

    /// Since 2026-12-27 it is part of the app: in every build, whatever its old switch had saved.
    func testItIsOnInEveryBuildWhateverTheOldSwitchSaved() {
        let old = "manualRevisionsEnabled"
        let saved = UserDefaults.standard.object(forKey: old)
        defer {
            UserDefaults.standard.set(saved, forKey: old)
            ExperimentalFeaturePolicy.includedForTesting = nil
        }
        UserDefaults.standard.set(false, forKey: old)
        for included in [true, false] {
            ExperimentalFeaturePolicy.includedForTesting = included
            XCTAssertTrue(Config.manualRevisionsEnabled)
        }
        XCTAssertFalse(ExperimentalFeature.allCases.contains { $0.storage?.key == old || $0.storage?.key == Self.flagKey })
    }

    // MARK: - Fixtures

    private static let title = "Invented Boiler Service Manual"

    private static func manualText(revision: String, clearance: String) -> String {
        """
        Page 1

        Invented Boiler Service Manual
        Document revision: Rev \(revision)

        Clearances
        The flue clearance for the QZ7 burner is \(clearance) millimetres from combustible material.
        """
    }

    /// A manual with no page breaks that prints its edition only in its running footer, the way a
    /// code book converted to Markdown does: ten "Page n" sections, each long enough that the
    /// footer repeats past the first pages, with no revision word beside the date.
    private static func footerManualText(year: Int, clearance: String) -> String {
        let filler = String(repeating: "This section describes general installation practice for the burner range. ", count: 11)
        return (1...10).map { n in
            let rule = n == 7 ? "The flue clearance for the QZ7 burner is \(clearance) millimetres from combustible material.\n" : ""
            return "Page \(n)\n\nSection \(n)\n\(filler)\n\(rule)\nInvented Code Book · March \(year)\n"
        }.joined(separator: "\n")
    }

    /// Two copies of one manual under one title: Rev B says 100, Rev C says 150. With `footer`,
    /// two Markdown copies dated only in their footers: March 2021 says 100, March 2024 says 150.
    private func writeVault(pinOlder: Bool = false, footer: Bool = false) throws -> URL {
        let dir = tempRoot.appendingPathComponent("vault-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let docs = dir.appendingPathComponent("documents", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let (older, newer) = footer
            ? (Self.footerManualText(year: 2021, clearance: "100"), Self.footerManualText(year: 2024, clearance: "150"))
            : (Self.manualText(revision: "B", clearance: "100"), Self.manualText(revision: "C", clearance: "150"))
        try older.write(to: docs.appendingPathComponent("boiler-b.txt"), atomically: true, encoding: .utf8)
        try newer.write(to: docs.appendingPathComponent("boiler-c.txt"), atomically: true, encoding: .utf8)
        let manifest = VaultManifest(
            id: Self.vaultId, name: "Revision Fixture", version: "1.0.0", files: ["safety.md"],
            proceduresDir: nil, documentsDir: "documents",
            documents: [VaultDocument(file: "boiler-b.txt", title: Self.title, kind: "service_manual",
                                      pinned: pinOlder ? true : nil),
                        VaultDocument(file: "boiler-c.txt", title: Self.title, kind: "service_manual")],
            gating: .init(iap: "enterprise"), promptRules: ["Never fabricate.", "Cite the source."])
        try JSONEncoder().encode(manifest).write(to: dir.appendingPathComponent("manifest.json"))
        try "# Safety\n\nIsolate the supply first.".write(to: dir.appendingPathComponent("safety.md"),
                                                         atomically: true, encoding: .utf8)
        return dir
    }

    private func makeStore() throws -> DocumentStore {
        let dir = tempRoot.appendingPathComponent("store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return DocumentStore(directory: dir)
    }

    private func install(into store: DocumentStore, pinOlder: Bool = false, footer: Bool = false) async throws -> VaultManifest {
        let manifest = try VaultImporter.install(from: try writeVault(pinOlder: pinOlder, footer: footer))
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        _ = try await VaultImporter.syncDocuments(manifest: manifest, into: store)
        return manifest
    }

    private func startSession(pinOlder: Bool = false, footer: Bool = false) async throws -> (FieldSessionService, DocumentStore, VaultStore) {
        let store = try makeStore()
        let manifest = try await install(into: store, pinOlder: pinOlder, footer: footer)
        let service = FieldSessionService(sessionsRoot: tempRoot.appendingPathComponent("sessions", isDirectory: true))
        service.documentStore = store
        service.retrievalPolicy = RetrievalEvidencePolicy(similarityFloor: 0)
        _ = try service.startSession(vaultId: manifest.id, assetId: nil)
        return (service, store, VaultRegistry.shared.store(for: manifest))
    }

    private var namespace: String { DocumentStore.vaultNamespace(Self.vaultId) }

    private func entry(_ file: String) throws -> VaultDocumentLedger.Entry {
        try XCTUnwrap(VaultImporter.documentLedger(for: Self.vaultId).entries.first { $0.file == file })
    }

    // MARK: - Item 2: read at import, backfilled without re-indexing

    func testTheRevisionIsReadAtImportAndStoredWithTheDocument() async throws {
        let store = try makeStore()
        _ = try await install(into: store)
        XCTAssertEqual(try entry("boiler-b.txt").printedRevision?.letter, "B")
        XCTAssertEqual(try entry("boiler-c.txt").printedRevision?.letter, "C")
    }

    func testAnEntryWrittenBeforeRevisionsWereReadIsBackfilledFromTheStoredText() async throws {
        let store = try makeStore()
        _ = try await install(into: store)
        let overlay = VaultImporter.overlayDirectory(for: Self.vaultId)
        var ledger = VaultDocumentLedger.load(from: overlay)
        let ids = ledger.entries.map(\.documentId)
        for index in ledger.entries.indices { ledger.entries[index].printedRevision = nil }
        try ledger.save(to: overlay)

        let backfilled = VaultImporter.backfillPrintedRevisions(ledger, store: store, directory: overlay)
        XCTAssertEqual(Set(backfilled.entries.compactMap { $0.printedRevision?.letter }), ["B", "C"])
        XCTAssertEqual(VaultDocumentLedger.load(from: overlay).entriesMissingPrintedRevision.count, 0, "saved")
        XCTAssertEqual(backfilled.entries.map(\.documentId), ids, "nothing was re-indexed")
    }

    // MARK: - A manual with no page breaks (found on a phone, 2026-12-17)

    func testAManualWithNoPageBreaksIsReadFromItsChunksAndItsFooterDateOrdersTheCopies() async throws {
        let text = Self.footerManualText(year: 2024, clearance: "150")
        XCTAssertFalse(PrintedRevision.read(pages: [text]).hasRevision,
                       "read as one page, the footer repeats nowhere: what the import read before")

        let (service, _, vault) = try await startSession(footer: true)
        XCTAssertEqual(try entry("boiler-b.txt").printedRevision?.year, 2021)
        XCTAssertEqual(try entry("boiler-c.txt").printedRevision?.year, 2024)
        XCTAssertEqual(try entry("boiler-c.txt").printedRevisionReadByChunks, true)

        let plain = try XCTUnwrap(service.manualPassagesContext(turn: "QZ7 burner flue clearance", store: vault))
        XCTAssertTrue(plain.contains("150 millimetres"), plain)
        XCTAssertFalse(plain.contains("100 millimetres"), "the older copy does not answer: \(plain)")
    }

    func testAManualWithNoPageBreaksReadAsOnePageIsReadAgainOnceFromItsChunks() async throws {
        let store = try makeStore()
        _ = try await install(into: store, footer: true)
        let overlay = VaultImporter.overlayDirectory(for: Self.vaultId)
        var ledger = VaultDocumentLedger.load(from: overlay)
        // What a ledger written before 2026-12-17 holds: read, nothing found, not by chunks.
        for index in ledger.entries.indices {
            ledger.entries[index].printedRevision = PrintedRevision()
            ledger.entries[index].printedRevisionReadByChunks = nil
        }
        try ledger.save(to: overlay)
        XCTAssertEqual(VaultDocumentLedger.load(from: overlay).entriesMissingPrintedRevision.count, 2)

        let backfilled = VaultImporter.backfillPrintedRevisions(ledger, store: store, directory: overlay)
        XCTAssertEqual(Set(backfilled.entries.compactMap { $0.printedRevision?.year }), [2021, 2024])
        XCTAssertEqual(VaultDocumentLedger.load(from: overlay).entriesMissingPrintedRevision.count, 0, "read once, saved")
    }

    // MARK: - Items 5 and 6: the newest answers and its Source line names it

    func testTheNewestOfTwoSameTitledCopiesAnswersAndItsSourceLineNamesTheRevision() async throws {
        let (service, _, vault) = try await startSession()
        let plain = try XCTUnwrap(service.manualPassagesContext(turn: "QZ7 burner flue clearance", store: vault))
        XCTAssertTrue(plain.contains("150 millimetres"), plain)
        XCTAssertFalse(plain.contains("100 millimetres"), "the older copy does not answer: \(plain)")
        XCTAssertTrue(plain.contains("Source: \(Self.title) (edition: Rev C)"), plain)
        XCTAssertTrue(plain.contains("EDITIONS:"), plain)

        let older = try XCTUnwrap(service.manualPassagesContext(turn: "what did rev b say about the QZ7 burner flue clearance",
                                                                store: vault))
        XCTAssertTrue(older.contains("100 millimetres"), older)
        XCTAssertTrue(older.contains("Source: \(Self.title) (edition: Rev B)"), older)
    }

    func testAPinnedOlderCopyAnswers() async throws {
        let (service, _, vault) = try await startSession(pinOlder: true)
        let plain = try XCTUnwrap(service.manualPassagesContext(turn: "QZ7 burner flue clearance", store: vault))
        XCTAssertTrue(plain.contains("100 millimetres"), plain)
        XCTAssertFalse(plain.contains("150 millimetres"), plain)
        XCTAssertTrue(plain.contains("the edition your company chose"), plain)
    }

    func testACitationOpensTheCopyItsEditionNames() async throws {
        let (service, _, _) = try await startSession()
        let cited = CitationLineParser.parse("Source: \(Self.title) (edition: Rev B), page 1")
        let olderCitation = try XCTUnwrap(cited.first)
        XCTAssertEqual(olderCitation.title, Self.title)
        XCTAssertEqual(service.stagedFigure(for: olderCitation)?.sourceFile, "boiler-b.txt")
        XCTAssertEqual(service.stagedFigure(for: olderCitation)?.documentId, try entry("boiler-b.txt").documentId)

        let newer = try XCTUnwrap(CitationLineParser.parse("Source: \(Self.title) (edition: Rev C), page 1").first)
        XCTAssertEqual(service.stagedFigure(for: newer)?.sourceFile, "boiler-c.txt")

        // A citation without its edition opens the copy that answers.
        let bare = Citation(kind: .manual, title: Self.title, page: 1)
        XCTAssertEqual(service.stagedFigure(for: bare)?.sourceFile, "boiler-c.txt")
    }

    func testWithTheSwitchOffBothCopiesAnswerAndNothingIsMarked() async throws {
        UserDefaults.standard.set(false, forKey: Self.flagKey)
        let (service, _, vault) = try await startSession()
        let plain = try XCTUnwrap(service.manualPassagesContext(turn: "QZ7 burner flue clearance", store: vault))
        XCTAssertTrue(plain.contains("150 millimetres") && plain.contains("100 millimetres"), plain)
        XCTAssertFalse(plain.contains("(edition:"), plain)
        XCTAssertFalse(plain.contains("EDITIONS:"), plain)
    }

    // MARK: - Item 8: rows the ledger does not list

    /// A row in the vault's manual namespace that no ledger entry names, carrying `phrase`.
    private func plantOrphan(_ store: DocumentStore, phrase: String) -> String {
        let id = "orphan-\(UUID().uuidString)"
        store.ingestWhole(documentId: id, name: Self.title, text: "Page 1\nThe \(phrase) setting is 42.",
                          sourceType: "vault_document", namespace: namespace)
        return id
    }

    private func assertNamespaceMatchesLedger(_ store: DocumentStore, file: StaticString = #filePath, line: UInt = #line) {
        let stored = Set(store.list(namespace: namespace).map(\.id))
        let listed = Set(VaultImporter.documentLedger(for: Self.vaultId).entries.map(\.documentId))
        XCTAssertEqual(stored, listed, file: file, line: line)
        XCTAssertEqual(stored.count, 2, file: file, line: line)
    }

    func testAnUnreadableLedgerLeavesNoOldRowsBehind() async throws {
        let store = try makeStore()
        let manifest = try await install(into: store)
        let before = Set(store.list(namespace: namespace).map(\.id))
        let ledgerURL = VaultImporter.overlayDirectory(for: Self.vaultId).appendingPathComponent(VaultDocumentLedger.filename)
        try Data("not json".utf8).write(to: ledgerURL)

        _ = try await VaultImporter.syncDocuments(manifest: manifest, into: store)

        assertNamespaceMatchesLedger(store)
        XCTAssertTrue(before.isDisjoint(with: Set(store.list(namespace: namespace).map(\.id))),
                      "the copies indexed under the lost ledger are gone, not answering twice")
    }

    func testAnIngestKilledPartWayLeavesNoRowBehind() async throws {
        let store = try makeStore()
        let manifest = try await install(into: store)
        // What a kill between the document row and its ledger entry leaves.
        let orphan = plantOrphan(store, phrase: "zephyrine")
        XCTAssertFalse(store.passages(containingToken: "zephyrine", namespace: namespace, limit: 4).isEmpty)

        _ = try await VaultImporter.syncDocuments(manifest: manifest, into: store)

        XCTAssertFalse(store.list(namespace: namespace).contains { $0.id == orphan })
        XCTAssertTrue(store.passages(containingToken: "zephyrine", namespace: namespace, limit: 4).isEmpty)
        assertNamespaceMatchesLedger(store)
    }

    func testAnUninstallWithoutAStoreThenAReinstallLeavesNoOldRowsBehind() async throws {
        let store = try makeStore()
        _ = try await install(into: store)
        let before = Set(store.list(namespace: namespace).map(\.id))
        VaultImporter.uninstall(id: Self.vaultId)   // no store: the rows stay
        XCTAssertEqual(Set(store.list(namespace: namespace).map(\.id)), before)

        _ = try await install(into: store)

        assertNamespaceMatchesLedger(store)
        XCTAssertTrue(before.isDisjoint(with: Set(store.list(namespace: namespace).map(\.id))))
    }

    func testTheSweepTouchesOnlyTheVaultsOwnManualNamespace() async throws {
        let store = try makeStore()
        let manifest = try await install(into: store)
        let learning = DocumentStore.learningNamespace(Self.vaultId)
        store.ingestWhole(documentId: "learning-keep", name: "Team learning", text: "A crew finding about the QZ7.",
                          sourceType: "team_learning", namespace: learning)
        let otherVault = DocumentStore.vaultNamespace(Self.vaultId + "_other")
        store.ingestWhole(documentId: "other-vault-keep", name: "Other", text: "Another vault's manual.",
                          sourceType: "vault_document", namespace: otherVault)
        let captured = "captured:ny-p4-test:1"
        store.ingestWhole(documentId: captured, name: "Photographed", text: "A photographed page.",
                          sourceType: "captured_manual_ocr", namespace: captured)
        _ = plantOrphan(store, phrase: "quillwort")

        _ = try await VaultImporter.syncDocuments(manifest: manifest, into: store)

        assertNamespaceMatchesLedger(store)
        XCTAssertEqual(store.list(namespace: learning).map(\.id), ["learning-keep"])
        XCTAssertEqual(store.list(namespace: otherVault).map(\.id), ["other-vault-keep"])
        XCTAssertEqual(store.list(namespace: captured).map(\.id), [captured])
        XCTAssertEqual(try VaultImporter.forgetUnlisted(ledger: VaultDocumentLedger(), namespace: learning, store: store), 0,
                       "a namespace that is not a vault's manuals is refused")
        XCTAssertEqual(store.list(namespace: learning).count, 1)
    }

    func testWithTheSwitchOffAnUnlistedRowIsLeftAsBefore() async throws {
        let store = try makeStore()
        let manifest = try await install(into: store)
        UserDefaults.standard.set(false, forKey: Self.flagKey)
        let orphan = plantOrphan(store, phrase: "marrowfat")

        _ = try await VaultImporter.syncDocuments(manifest: manifest, into: store)

        XCTAssertTrue(store.list(namespace: namespace).contains { $0.id == orphan })
    }
}
