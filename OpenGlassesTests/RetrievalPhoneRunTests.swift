import XCTest
@testable import OpenGlasses

/// Plan NY P2: the developer's retrieval run on the phone. The questions file, the result lines
/// (which never carry a question, a rewrite or a passage's words), the two arms with a stub search
/// and a stub model, and the production search over an invented vault with no job open. Every
/// question, rewrite and manual line here is invented for these tests.
@MainActor
final class RetrievalPhoneRunTests: XCTestCase {

    // MARK: - The questions file

    func testQuestionLinesAreReadAndBadOnesNumbered() {
        let text = """
        {"id": "a1", "q": "the little fan keeps rattling", "vault": "pumps"}

        not json
        {"id": "a2", "q": "how do I prime it", "vault": "Garden pumps", "extra": 1}
        {"id": "a3", "vault": "pumps"}
        {"id": "", "q": "empty id", "vault": "pumps"}
        """
        XCTAssertEqual(RetrievalPhoneRun.parseQuestions(text), [
            .question(.init(id: "a1", q: "the little fan keeps rattling", vault: "pumps")),
            .malformed(line: 3),
            .question(.init(id: "a2", q: "how do I prime it", vault: "Garden pumps")),
            .malformed(line: 5),
            .malformed(line: 6),
        ])
        XCTAssertEqual(RetrievalPhoneRun.parseQuestions(""), [])
    }

    // MARK: - The result lines

    private func passage(_ name: String, page: Int?, section: String?, kind: DocumentChunker.Kind = .prose,
                         source: RetrievalSource = .manual, breaks: [Int] = []) -> VaultRetriever.Passage {
        var p = VaultRetriever.Passage(documentId: "d", documentName: name, chunkIndex: 0,
                                       text: "SECRET PASSAGE WORDS", page: page, section: section,
                                       similarity: 0.5, score: 0.5, matchedTokens: [])
        p.kind = kind
        p.source = source
        p.pageBreaks = breaks.enumerated().map { DocumentChunker.PageBreak(offset: $0.offset * 10, page: $0.element) }
        return p
    }

    func testASentPassageSaysWhereItIsFromAndNeverWhatItSays() throws {
        let prose = RetrievalPhoneRun.SentPassage(passage("QMX90 Pump Guide", page: 12, section: "2 PRIMING", breaks: [12, 13]))
        XCTAssertEqual(prose, .init(document: "QMX90 Pump Guide", pages: [12, 13], section: "§2 PRIMING", source: "manual"))
        // The citation names a table row by its figure, not a section: no "§" part.
        let row = RetrievalPhoneRun.SentPassage(passage("QMX90 Pump Guide", page: 4, section: "Specs", kind: .tableRow))
        XCTAssertNil(row.section)
        let learning = RetrievalPhoneRun.SentPassage(passage("Crew finding 7", page: nil, section: nil, source: .teamLearning))
        XCTAssertEqual(learning, .init(document: nil, pages: [], section: nil, source: "teamLearning"))

        let line = String(decoding: RetrievalPhoneRun.line(learning), as: UTF8.self)
        XCTAssertEqual(line, #"{"document":null,"pages":[],"section":null,"source":"teamLearning"}"# + "\n")
        XCTAssertFalse(String(decoding: RetrievalPhoneRun.line(prose), as: UTF8.self).contains("SECRET"))
        XCTAssertTrue(prose == RetrievalPhoneRun.SentPassage(passage("QMX90 Pump Guide", page: 12, section: "2 PRIMING",
                                                                    breaks: [12, 13])))
    }

    // MARK: - The two arms

    private let manual = RetrievalPhoneRun.SentPassage(document: "QMX90 Pump Guide", pages: [3], section: "§1 STATUS LIGHTS", source: "manual")
    private let other = RetrievalPhoneRun.SentPassage(document: "QMX90 Pump Guide", pages: [7], section: nil, source: "manual")

    /// A stub vault whose search answers `manual` for the rewrite and `other` for the words.
    private func seams(rewriteQuery: String, reply: @escaping () async throws -> String = { "impeller blocked intake basket" },
                       modelAsked: Bool = true, searches: @escaping (String, String?) -> Void = { _, _ in },
                       asked: @escaping (String, String) -> Void = { _, _ in }) -> RetrievalPhoneRun.Seams {
        let vault = RetrievalPhoneRun.Vault(embeddingModel: "test-model") { turn, rewrite, merge in
            searches(turn, rewrite)
            // As `searchManuals` reads it: the words without their job references, then the guard.
            let searched = ManualQueryRewrite.standIn(turn: ManualTurnScope.removingJobReferences(from: turn), rewrite: rewrite)
            guard searched == rewriteQuery else { return .init(sent: [self.other], refused: true) }
            // Merged with the words: the rewrite's passage first, then the words'.
            return merge ? .init(sent: [self.manual, self.other], refused: false) : .init(sent: [self.manual], refused: false)
        }
        return RetrievalPhoneRun.Seams(
            vault: { $0 == "pumps" ? .found(vault) : ($0 == "locked one" ? .unavailable("locked") : .unavailable("vault")) },
            modelAsked: { modelAsked },
            ask: { text, system in asked(text, system); return try await reply() },
            timeout: .milliseconds(300))
    }

    func testBothArmsAreSearchedInTurnAndTheRewriteAskedAsTheStepAsks() async {
        var searched: [String?] = []
        var asks: [(String, String)] = []
        let question = RetrievalPhoneRun.Question(id: "q1", q: "job 1005 the spinning part keeps jamming up solid", vault: "pumps")
        let result = await RetrievalPhoneRun.run(question, seams: seams(
            rewriteQuery: "impeller blocked intake basket",
            searches: { _, rewrite in searched.append(rewrite) },
            asked: { asks.append(($0, $1)) }))
        XCTAssertEqual(searched, [nil, "impeller blocked intake basket", "impeller blocked intake basket"],
                       "as said first, then the rewrite, then the rewrite merged with the words")
        XCTAssertEqual(asks.count, 1)
        XCTAssertEqual(asks.first?.0, ManualTurnScope.removingJobReferences(from: question.q),
                       "the words the step sends: without the job reference")
        XCTAssertFalse(asks.first?.0.contains("1005") ?? true)
        XCTAssertEqual(asks.first?.1, ManualQueryRewrite.systemPrompt)
        XCTAssertEqual(result.asSaid, .init(sent: [other], refused: true, embeddingModel: "test-model"))
        XCTAssertEqual(result.rewrite?.sent, [manual])
        XCTAssertEqual(result.rewrite?.refused, false)
        XCTAssertEqual(result.rewrite?.rewriteOutcome, "used")
        XCTAssertNotNil(result.rewrite?.rewriteMs)
        XCTAssertEqual(result.rewrite?.embeddingModel, "test-model")
        XCTAssertEqual(result.merged, .init(sent: [manual, other], refused: false, embeddingModel: "test-model"))
    }

    func testARewriteTheGuardRefusesTimesOutOrFailsSearchesTheWords() async {
        let question = RetrievalPhoneRun.Question(id: "q1", q: "the spinning part keeps jamming up solid", vault: "pumps")
        struct Failure: Error {}
        let cases: [(String, () async throws -> String)] = [
            ("rejected", { "impeller blocked QMX90 model" }),
            ("timed-out", { try await Task.sleep(for: .seconds(5)); return "impeller blocked" }),
            ("failed", { throw Failure() }),
            ("failed", { "   " }),
        ]
        for (outcome, reply) in cases {
            var rewrites: [String?] = []
            let result = await RetrievalPhoneRun.run(question, seams: seams(
                rewriteQuery: "impeller blocked intake basket", reply: reply,
                searches: { _, rewrite in rewrites.append(rewrite) }))
            XCTAssertEqual(result.rewrite?.rewriteOutcome, outcome)
            XCTAssertEqual(rewrites, [nil, nil], outcome)
            XCTAssertEqual(result.rewrite?.sent, result.asSaid?.sent, outcome)
            XCTAssertNil(result.merged, "no rewrite used, nothing to merge: \(outcome)")
        }
    }

    func testAnIneligibleTurnIsNotAskedAndAnOnDeviceModelIsAnError() async {
        var asks = 0
        let exact = await RetrievalPhoneRun.run(.init(id: "e", q: "what does status E5 mean", vault: "pumps"),
                                                seams: seams(rewriteQuery: "x", asked: { _, _ in asks += 1 }))
        XCTAssertEqual(exact.rewrite?.rewriteOutcome, "ineligible")
        XCTAssertEqual(exact.rewrite?.sent, exact.asSaid?.sent)
        XCTAssertNil(exact.rewrite?.rewriteMs)

        let local = await RetrievalPhoneRun.run(.init(id: "l", q: "the spinning part keeps jamming up solid", vault: "pumps"),
                                                seams: seams(rewriteQuery: "x", modelAsked: false, asked: { _, _ in asks += 1 }))
        XCTAssertEqual(local.rewrite?.error, "model")
        XCTAssertNil(local.rewrite?.sent)
        XCTAssertNotNil(local.asSaid?.sent)
        XCTAssertEqual(asks, 0)
    }

    func testTheRunWritesOneLinePerQuestionInOrderThenDoneAndNoText() async throws {
        let questions = RetrievalPhoneRun.parseQuestions("""
        {"id": "q1", "q": "the spinning part keeps jamming up solid", "vault": "pumps"}
        {"id": "q2", "q": "the spinning part keeps jamming up solid", "vault": "no such vault"}
        broken
        {"id": "q3", "q": "the spinning part keeps jamming up solid", "vault": "locked one"}
        {"id": "q4", "q": "the spinning part keeps jamming up solid", "vault": "still indexing"}
        """)
        var lines: [String] = []
        let count = await RetrievalPhoneRun.runAll(questions, seams: seams(rewriteQuery: "impeller blocked intake basket"),
                                                   unindexed: ["still indexing"]) {
            lines.append(String(decoding: $0, as: UTF8.self))
        }
        XCTAssertEqual(count, 5)
        XCTAssertEqual(lines.count, 6)
        XCTAssertTrue(lines.allSatisfy { $0.hasSuffix("\n") && $0.filter { $0 == "\n" }.count == 1 })
        let objects = try lines.map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]) }
        XCTAssertEqual(objects.map { $0["id"] as? String }, ["q1", "q2", "line-3", "q3", "q4", nil])
        XCTAssertEqual(objects.map { $0["error"] as? String }, [nil, "vault", "parse", "locked", "indexing", nil])
        XCTAssertEqual(objects[5]["done"] as? Bool, true)
        XCTAssertEqual(objects[5]["count"] as? Int, 5)
        let rewrite = try XCTUnwrap(objects[0]["rewrite"] as? [String: Any])
        XCTAssertEqual(rewrite["rewriteOutcome"] as? String, "used")
        let joined = lines.joined()
        for text in ["spinning", "jamming", "impeller", "intake basket"] {
            XCTAssertFalse(joined.contains(text), "a result line carries \(text)")
        }
    }

    func testAnImportLineCarriesACaseNameNotAMessage() {
        XCTAssertEqual(RetrievalPhoneRun.importErrorToken(VaultImporter.ImportError.invalid(["/private/var/x missing"])), "invalid")
        XCTAssertEqual(RetrievalPhoneRun.importErrorToken(VaultImporter.ImportError.notEntitled), "notEntitled")
        XCTAssertEqual(RetrievalPhoneRun.importErrorToken(CocoaError(.fileNoSuchFile)), "other")
        let line = String(decoding: RetrievalPhoneRun.line(RetrievalPhoneRun.ImportResult(vault: "pumps", import: "already")),
                          as: UTF8.self)
        XCTAssertEqual(line, #"{"import":"already","vault":"pumps"}"# + "\n")
    }

    // MARK: - The switch and the file

    func testTheSwitchIsOffByDefaultAndReadsItsKey() {
        let key = "retrievalPhoneRunEnabled"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(Config.retrievalPhoneRunEnabled)
        UserDefaults.standard.set("YES", forKey: key)
        XCTAssertFalse(Config.retrievalPhoneRunEnabled, "a plain YES arrives as a string")
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertTrue(Config.retrievalPhoneRunEnabled)
    }

    func testTheResultsFileIsReplacedAppendedKeptOutOfBackupAndRemoved() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RetrievalPhoneRunTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(RetrievalPhoneRun.folderName, isDirectory: true)
        let url = folder.appendingPathComponent(RetrievalPhoneRun.resultsFile)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("old run\n".utf8).write(to: url)
        do {
            let file = try XCTUnwrap(RetrievalPhoneRun.ResultsFile(url: url))
            file.append(Data("one\n".utf8))
            file.append(Data("two\n".utf8))
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "one\ntwo\n")
        let excluded = try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertEqual(excluded, SensitiveStore.retrievalPhoneRun.record.backupExcluded)
        RetrievalPhoneRun.removeAll(in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }
}

/// The run's search is the per-turn block's, over an installed vault, with no job open.
@MainActor
final class RetrievalPhoneRunSearchTests: XCTestCase {

    private static let vaultId = "retrieval_phone_run_test"
    private var tempRoot: URL!
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("RetrievalPhoneRunSearchTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
    }

    override func tearDown() {
        VaultImporter.uninstall(id: Self.vaultId)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        try? FileManager.default.removeItem(at: tempRoot)
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    private static let manualText = """
    QMX90 PUMP GUIDE

    1 STATUS LIGHTS
    A blocked impeller stops the pump. Switch the pump off, clear the intake basket and run it again.

    2 PRIMING
    Fill the priming chamber with water before the first run. Close the priming cap hand-tight.
    """

    private func installVault() async throws -> FieldSessionService {
        let dir = tempRoot.appendingPathComponent("vault", isDirectory: true)
        let docs = dir.appendingPathComponent("documents", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let manifest = VaultManifest(id: Self.vaultId, name: "Garden pumps", version: "1.0.0",
                                     files: ["models.md"], proceduresDir: nil, documentsDir: "documents",
                                     documents: [VaultDocument(file: "pump.txt", title: "QMX90 Pump Guide",
                                                               kind: "service_manual")],
                                     gating: .init(iap: "enterprise"),
                                     promptRules: ["Never fabricate.", "Cite the source."])
        try JSONEncoder().encode(manifest).write(to: dir.appendingPathComponent("manifest.json"))
        try "# Models\n\n## QMX90 (QMX-90)\n\nThe QMX90 garden pump.\n"
            .write(to: dir.appendingPathComponent("models.md"), atomically: true, encoding: .utf8)
        try Self.manualText.write(to: docs.appendingPathComponent("pump.txt"), atomically: true, encoding: .utf8)
        let installed = try VaultImporter.install(from: dir)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        let storeDir = tempRoot.appendingPathComponent("store", isDirectory: true)
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        let store = DocumentStore(directory: storeDir)
        _ = try await VaultImporter.syncDocuments(manifest: installed, into: store)
        let service = FieldSessionService(sessionsRoot: tempRoot.appendingPathComponent("sessions", isDirectory: true))
        service.documentStore = store
        service.retrievalPolicy = RetrievalEvidencePolicy(similarityFloor: 0)
        return service
    }

    func testAVaultIsFoundByIdOrNameAndSearchedAsTheTurnsBlockSearchesIt() async throws {
        let service = try await installVault()
        XCTAssertNil(service.activeSession, "no job is open")
        for name in [Self.vaultId, "garden PUMPS"] {
            guard case .found(let vault) = RetrievalPhoneRun.lookUpVault(name, service: service) else {
                return XCTFail("\(name) found")
            }
            XCTAssertFalse(vault.embeddingModel.isEmpty)
            let searched = vault.search("the spinning part keeps jamming up solid", "impeller blocked intake basket", false)
            XCTAssertFalse(searched.refused)
            XCTAssertEqual(searched.sent.first?.document, "QMX90 Pump Guide")
            XCTAssertEqual(searched.sent.first?.source, "manual")

            // The same passages, in the same order, as the block's own search bounded by its budget.
            let evidence = service.turnManualEvidence(turn: "the spinning part keeps jamming up solid", store:
                VaultRegistry.shared.store(forId: Self.vaultId)!, rewrite: "impeller blocked intake basket")
            let bounded = VaultRetriever.boundedOutcome(evidence.outcome,
                                                        characterLimit: VaultRetriever.promptBlockCharacterLimit).outcome
            XCTAssertEqual(searched.sent, bounded.passages.map(RetrievalPhoneRun.SentPassage.init))
        }
        guard case .unavailable("vault") = RetrievalPhoneRun.lookUpVault("no such vault", service: service) else {
            return XCTFail("unknown vault")
        }
        // The search changed nothing a turn reads: no job, and no page staged.
        XCTAssertNil(service.activeSession)
    }
}
