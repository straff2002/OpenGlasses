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
    private static func table() -> ManualTable {
        let page = ManualTable.Page(physical: 1, printed: "67")
        return ManualTable(
            label: "Table 7", title: "Manifold pressure", page: page, rowHeaders: ["Firing rate"],
            columns: [.init(path: ["Natural gas"])],
            rows: [.init(path: ["Low"], cells: [.init(text: "0.35\u{2013}0.85")], page: page),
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
        XCTAssertEqual(job.service.manualFactTables(store: try XCTUnwrap(job.service.activeVault)).count, 1)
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
}
