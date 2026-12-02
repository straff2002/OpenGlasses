import XCTest
@testable import OpenGlasses

/// Plan MV P1: facts on a real job, through the installed example vault and the real tools.
@MainActor
final class ManualFactSessionTests: XCTestCase {

    private static let vaultID = "mv_session_facts"
    private var root: URL!
    private var entitlement: FieldAssistEntitlementProvider!
    private var wasFieldAssistOn: Any?
    private var wasOn: Any?

    private let turn = "What should the manifold be on low fire, natural gas?"

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ManualFacts-\(UUID().uuidString)",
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

    // MARK: - A job

    private enum Words {
        case vaults, none, newer, broken
    }

    /// The example vault under another id and with no manuals, and the words asked for.
    private func folder(words: Words = .vaults, vaultOnly: Bool = false) throws -> URL {
        let source = ManualFactSupport.lennoxDirectory
        let folder = root.appendingPathComponent("vault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: source, to: folder)
        let url = folder.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        manifest["id"] = Self.vaultID
        manifest["documents"] = [[String: Any]]()
        if vaultOnly { manifest["vault_only"] = true }
        let facts = folder.appendingPathComponent("facts.json")
        switch words {
        case .vaults: break
        case .none:
            manifest["facts"] = nil
            try FileManager.default.removeItem(at: facts)
        case .newer: try Data(#"{"schema_version": "9.0"}"#.utf8).write(to: facts)
        case .broken: try Data("not json".utf8).write(to: facts)
        }
        try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]).write(to: url)
        return folder
    }

    private func job(words: Words = .vaults, vaultOnly: Bool = false, on model: String? = "090XV60C") throws
        -> (service: FieldSessionService, store: DocumentStore) {
        let manifest = try VaultImporter.install(from: try folder(words: words, vaultOnly: vaultOnly))
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        let directory = root.appendingPathComponent("store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DocumentStore(directory: directory)
        let service = FieldSessionService(sessionsRoot: root.appendingPathComponent("sessions", isDirectory: true))
        service.documentStore = store
        _ = try service.startSession(vaultId: manifest.id, assetId: nil, jobReference: "1005")
        if let model { service.setEquipment(try ManualFactSupport.lennoxUnit(model)) }
        return (service, store)
    }

    /// One `table_lookup` call, and the reply it gives for the technician.
    private func lookUp(_ args: [String: Any], said: String?, turn: Int? = 1, _ service: FieldSessionService,
                        _ store: DocumentStore) async throws -> (result: String, exact: LocalToolLoop.ExactReply?) {
        let tool = TableLookupTool(documentStore: store, sessionService: service, currentUtterance: { said },
                                   currentTurn: { turn })
        let (result, reply) = try await ExactToolReply.collect(for: "table_lookup") { try await tool.execute(args: args) }
        return (result, reply?.exact)
    }

    // MARK: - table_lookup

    /// The 090XV60C's low fire row and the other models', both ways, through the real tool.
    func testTheLowFireRowIsTheUnitsOwnBothWays() async throws {
        let (service, store) = try job()
        let rows = [("090XV60C", "0.30 to 0.85", "0.40"), ("070XV36B", "0.40 to 0.95", "0.30")]
        for (number, row) in (rows + rows).enumerated() {
            service.setEquipment(try ManualFactSupport.lennoxUnit(row.0))
            let found = try await lookUp(["what": "manifold pressure", "condition": "low fire, natural gas"], said: turn,
                                         turn: number + 1, service, store)
            XCTAssertTrue(found.result.contains("manifold pressure \(row.1) inches of water column. "
                                                + "Table 39, service manual page 67."), found.result)
            XCTAssertFalse(found.result.contains(row.2), found.result)
            XCTAssertFalse(found.result.contains("page 0"))
            XCTAssertEqual(found.exact, .init(text: found.result, isRequired: true))
        }
    }

    func testAConditionOnlyTheModelGaveIsAskedForAndTheAnswerIsTheNextTurns() async throws {
        let (service, store) = try job()
        let args: [String: Any] = ["what": "manifold pressure", "condition": "low fire, natural gas"]
        let asked = try await lookUp(args, said: "what's the manifold on low fire", turn: 1, service, store)
        XCTAssertEqual(asked.result, "Natural gas or LP?")
        XCTAssertEqual(asked.exact, .init(text: asked.result, isRequired: true))
        let answered = try await lookUp(["what": "manifold pressure", "condition": "LP"], said: "LP", turn: 2, service, store)
        XCTAssertTrue(answered.result.contains("manifold pressure 1.2 to 2.8"), answered.result)
        let later = try await lookUp(["what": "manifold pressure"], said: "LP", turn: 3, service, store)
        XCTAssertFalse(later.result.contains("1.2"), later.result)
    }

    func testWhatWithNoFactGivesNoValue() async throws {
        let (service, store) = try job()
        for (what, said) in [("superheat", "what's the superheat"), ("flue draft", "what's the flue draft"),
                             ("manifold pressure", "what's the manifold on the low side"), ("E999", "what's E999")] {
            let found = try await lookUp(["what": what], said: said, service, store)
            XCTAssertNotNil(found.exact, what)
            for value in ["0.3", "0.4", "0.85", "3.5"] { XCTAssertFalse(found.result.contains(value), found.result) }
        }
    }

    /// A live session has no words to hold a lookup to.
    func testWithNoWordsNothingIsLookedUpByName() async throws {
        let (service, store) = try job()
        let found = try await lookUp(["what": "manifold pressure", "condition": "low fire, natural gas"], said: nil,
                                     turn: nil, service, store)
        XCTAssertTrue(found.result.hasPrefix("Nothing was looked up."), found.result)
        XCTAssertNil(found.exact)
    }

    func testACoreTablesRowIsReadOnlyInTheTechniciansWordsAndForTheUnit() async throws {
        let (service, store) = try job()
        let row: [String: Any] = ["table": "Table 34", "row": "Natural"]
        // The row the model chose isn't one the technician said.
        let chosen = try await lookUp(["table": "Table 39", "row": "Low, all models except 090XV60C"],
                                      said: "what does table 39 say", service, store)
        XCTAssertFalse(chosen.result.contains("0.40"), chosen.result)
        XCTAssertFalse(chosen.result.contains("page 0"), chosen.result)
        let said = try await lookUp(row, said: "read me the natural row of table 34", service, store)
        XCTAssertTrue(said.result.contains("4.5 to 10.5 inches of water column"), said.result)
        XCTAssertTrue(said.result.contains("Table 34, service manual page 64."), said.result)
        XCTAssertFalse(said.result.contains("page 0"), said.result)
        XCTAssertFalse(said.result.contains("4.5 \u{2013} 10.5"), "never the raw row")
    }

    /// Words of a row for other models never give this unit their value.
    func testAnotherModelsRowIsNeverReadForThisUnit() throws {
        let book = try ManualFactSupport.lennoxBook()
        let table = try XCTUnwrap(book.tables.first { $0.table.label.contains("39") && $0.documentName == "service_values.md" })
        let row = try XCTUnwrap(table.table.rows.first { $0.path.joined().contains("except 090XV60C") })
        let found = TableLookup.Found(source: table, rows: [row], columns: [0], between: nil, unreadPages: [])
        func read(_ model: String?) throws -> FieldSessionService.CoreFacts {
            FieldSessionService.coreFacts(found, said: "", equipment: try model.map(ManualFactSupport.lennoxUnit), book: book)
        }
        guard case .nothing(.notForThisUnit) = try read("090XV60C") else { return XCTFail("given for the 090XV60C") }
        guard case .needsModel = try read(nil) else { return XCTFail("given with no unit") }
        guard case .facts(let facts) = try read("070XV36B") else { return XCTFail("not given") }
        XCTAssertEqual(facts.map(\.fact.printed), ["0.40 \u{2013} 0.95"])
        let uncovered = EquipmentRecognition.identity(stated: "58MVB080", resolution: .unmatched, source: .spoken)
        guard case .nothing(.unitNotCovered) = FieldSessionService.coreFacts(found, said: "", equipment: uncovered, book: book)
        else { return XCTFail("given for another machine") }
        guard case .nothing(.conditionNotInManual) = FieldSessionService.coreFacts(
            found, said: "on high fire", equipment: try ManualFactSupport.lennoxUnit("070XV36B"), book: book)
        else { return XCTFail("given for another firing rate") }
    }

    // MARK: - The book

    func testTheBookIsBuiltOnceForAJobAndForgottenWithIt() throws {
        let (service, _) = try job()
        for _ in 0..<4 { XCTAssertNotNil(service.manualFacts) }
        _ = service.localManualTurn()
        _ = service.lookUpFact(said: turn, turn: 1)
        XCTAssertEqual(service.manualFactCache.builds, 1)
        XCTAssertNotNil(service.lookUpFact(said: "low fire manifold", turn: 2))
        XCTAssertTrue(service.factConversation.isWaiting)
        _ = try service.endSession()
        XCTAssertNil(service.manualFacts)
        XCTAssertFalse(service.factConversation.isWaiting)
        XCTAssertNil(service.unopenedFact)
    }

    /// With no job, a paused one or no access, there is nothing to answer from.
    func testAPausedJobIsNotAnsweredFrom() throws {
        let (service, _) = try job()
        XCTAssertNotNil(service.localManualTurn())
        _ = try service.pauseSession()
        XCTAssertNil(service.localManualTurn())
        XCTAssertNil(service.factReplyWithoutModel(turn, turn: 1))
        XCTAssertNil(service.heldForLocalModel)
    }

    /// What was read for one job or unit is never said on another.
    func testAChangeOfUnitVaultOrJobClosesTheTurnsSource() throws {
        let (service, _) = try job()
        let unit = try XCTUnwrap(service.localManualTurn())
        XCTAssertTrue(unit.isStillOpen())
        service.setEquipment(try ManualFactSupport.lennoxUnit("070XV36B"))
        XCTAssertFalse(unit.isStillOpen())
        let text = try XCTUnwrap(service.localManualTurn())
        XCTAssertTrue(text.isStillOpen())
        let store = try XCTUnwrap(service.activeVault)
        let edited = try store.write("parts.md", contents: "# Parts\n\nEdited on the phone.\n")
        defer { try? FileManager.default.removeItem(at: edited) }
        XCTAssertFalse(text.isStillOpen())
        let last = try XCTUnwrap(service.localManualTurn())
        _ = try service.endSession()
        XCTAssertFalse(last.isStillOpen())
    }

    func testAVaultThatCannotBeReadNowGivesNothing() throws {
        let (service, _) = try job()
        XCTAssertTrue(service.mayReadActiveVault)
        UserDefaults.standard.set(false, forKey: "fieldAssistEnabled")
        XCTAssertNil(service.manualFacts)
        XCTAssertNil(service.lookUpFact(said: turn, turn: 1))
    }

    /// A vault-only job answers from its own vault, which is all this ever reads.
    func testASealedJobIsAnsweredFromItsVault() throws {
        let (service, _) = try job(vaultOnly: true)
        let source = try XCTUnwrap(service.localManualTurn())
        guard case .say(let said) = LocalManualPlan.make(for: turn, turn: 1, source: source, contextWindow: 4096) else {
            return XCTFail("not said")
        }
        XCTAssertTrue(said.text.contains("0.30 to 0.85"), said.text)
    }

    // MARK: - The vault's words

    func testTheWordsAreInstalledAndNeverInAPrompt() throws {
        let (service, _) = try job()
        let words = try XCTUnwrap(service.activeVault?.factWordsData().vault)
        XCTAssertNotNil(try? VaultFactWords.decode(words).get())
        XCTAssertNil(service.activeVault?.factWordsData().company)
        XCTAssertFalse(service.activeVault?.manifest.files.contains("facts.json") ?? true)
        let prompts = [
            service.promptContext(turn: turn),
            service.localPromptContext(turn: turn, fieldToolsOffered: true, budgetTokens: .max, modelSettingsPath: "S"),
        ]
        for prompt in prompts {
            XCTAssertNotNil(prompt)
            XCTAssertFalse(prompt?.contains("schema_version") ?? true)
        }
    }

    /// The vault still installs and its facts are still read; only its own words are missing.
    func testAVaultWithNoUsableWordsStillWorks() async throws {
        for words in [Words.none, .newer, .broken] {
            let (service, store) = try job(words: words)
            let found = try await lookUp(["what": "line pressure"], said: "what's the gas line pressure for natural gas",
                                         service, store)
            XCTAssertTrue(found.result.contains("4.5 to 10.5"), "\(words): \(found.result)")
            let named = try await lookUp(["what": "delta p"], said: "what's the delta p on high fire", service, store)
            XCTAssertFalse(named.result.contains("0.95"), "\(words): the vault's own word for it is missing")
            _ = try service.endSession()
        }
    }

    func testAMissingOrUnusableFileIsAWarningAndNeverAnIssue() throws {
        for (words, isWarned) in [(Words.vaults, false), (.none, false), (.newer, true), (.broken, true)] {
            let result = VaultValidator.validate(directory: try folder(words: words))
            XCTAssertTrue(result.isValid, "\(result.issues)")
            XCTAssertEqual(result.warnings.contains { $0.contains("its words are not used") }, isWarned, "\(words)")
        }
        let missing = try folder()
        try FileManager.default.removeItem(at: missing.appendingPathComponent("facts.json"))
        let result = VaultValidator.validate(directory: missing)
        XCTAssertTrue(result.isValid)
        XCTAssertTrue(result.warnings.contains { $0.contains("isn't there") })
    }

    func testAnExportAndItsImportKeepTheWords() throws {
        _ = try job().service.endSession()
        let exported = try VaultExporter.export(id: Self.vaultID)
        let original = try Data(contentsOf: ManualFactSupport.lennoxDirectory.appendingPathComponent("facts.json"))
        XCTAssertEqual(try Data(contentsOf: exported.appendingPathComponent("facts.json")), original)
        let manifest = try VaultImporter.install(from: exported)
        XCTAssertEqual(manifest.factsFile, "facts.json")
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        XCTAssertEqual(VaultRegistry.shared.store(forId: Self.vaultID)?.factWordsData().vault, original)
    }

    // MARK: - show_source

    private func show(_ args: [String: Any] = [:], said: String = "show me the page", turn: Int?,
                      _ service: FieldSessionService, _ store: DocumentStore) async throws
        -> (result: String, exact: LocalToolLoop.ExactReply?) {
        let tool = ShowSourceTool(documentStore: store, sessionService: service, currentUtterance: { said },
                                  currentTurn: { turn })
        let (result, reply) = try await ExactToolReply.collect(for: "show_source") { try await tool.execute(args: args) }
        return (result, reply?.exact)
    }

    func testAPageThatIsNotOnThePhoneIsReadOutThatTurnAndTheNext() async throws {
        let (service, store) = try job()
        let place = "It's printed here: Table 39, service manual page 67. I can't open that page on this phone."
        let found = try await lookUp(["what": "manifold pressure"], said: turn, turn: 5, service, store)
        XCTAssertFalse(found.result.contains("Source:"), found.result)
        for number in [5, 6] {
            let shown = try await show(turn: number, service, store)
            XCTAssertEqual(shown.result, place)
            XCTAssertEqual(shown.exact, .init(text: place, isRequired: true))
        }
        for number in [4, 7, nil] as [Int?] {
            let shown = try await show(turn: number, service, store)
            XCTAssertNotEqual(shown.result, place)
            XCTAssertNil(shown.exact)
        }
        for args in [["which": "Table 12"], ["document": "Other manual"]] as [[String: Any]] {
            let other = try await show(args, turn: 6, service, store)
            XCTAssertNotEqual(other.result, place)
        }
        let unasked = try await show(said: "thanks", turn: 6, service, store)
        XCTAssertEqual(unasked.result, ShowSourceTool.notAskedReply)
        _ = try service.endSession()
        XCTAssertNil(service.unopenedFactReply(turn: 6))
    }

    // MARK: - A reading

    func testAReadingIsRecordedTheSameWithOrWithoutAComparison() async throws {
        let (service, _) = try job()
        let args: [String: Any] = ["action": "record_reading", "quantity": "manifold pressure", "value": "0.6",
                                   "unit": "in. w.c."]
        let said = "log manifold pressure 0.6 inches of water column on low fire, natural gas"
        func record(_ said: String?) async throws -> (result: String, exact: LocalToolLoop.ExactReply?) {
            let tool = ReadingTool(sessionService: service, currentUtterance: { said })
            let (result, reply) = try await ExactToolReply.collect(for: "reading") { try await tool.execute(args: args) }
            return (result, reply?.exact)
        }
        let plain = try await record("log the manifold at 0.6")
        XCTAssertNil(plain.exact)
        let none = try await record(nil)
        XCTAssertNil(none.exact)
        let compared = try await record(said)
        XCTAssertEqual(compared.result, plain.result, "what a model reads never has the comparison")
        XCTAssertEqual(compared.exact?.isRequired, false)
        XCTAssertTrue(try XCTUnwrap(compared.exact?.text).hasPrefix(
            compared.result + " That's inside the manual's printed range. Low fire, natural gas, on the 090XV60C"))
        Config.manualFactsEnabled = false
        let off = try await record(said)
        XCTAssertNil(off.exact)
        XCTAssertEqual(off.result, plain.result)
        let readings = try XCTUnwrap(service.activeSession?.spokenReadings)
        XCTAssertEqual(readings.count, 4)
        XCTAssertEqual(Set(readings.map { "\($0.quantity)|\($0.value)|\($0.unit ?? "")" }).count, 1)
    }

    // MARK: - No signal

    func testOnlyOneCertainFactIsSaidWithNoModel() throws {
        let (service, _) = try job()
        let said = try XCTUnwrap(service.factReplyWithoutModel(turn, turn: 1)).text
        XCTAssertTrue(said.hasPrefix("Low fire, natural gas, on the 090XV60C: manifold pressure 0.30 to 0.85"), said)
        XCTAssertTrue(said.contains("Safety notes."))
        XCTAssertTrue(said.contains("Valid 0\u{2013}7,500"))
        for held in ["low fire manifold", "manifold on natural gas", "why is the manifold pressure high?",
                     "log manifold pressure 0.6 on low fire, natural gas", "what's the capital of France",
                     "low fire manifold natural gas on the 070XV36B", "natural gas", "thanks"] {
            XCTAssertNil(service.factReplyWithoutModel(held, turn: 2), held)
        }
        XCTAssertFalse(service.factConversation.isWaiting, "nothing is asked with no model to ask it")
    }

    func testWithNoCertainUnitNothingIsSaidWithNoModel() throws {
        let (service, _) = try job(on: nil)
        XCTAssertNil(service.factReplyWithoutModel(turn, turn: 1))
        XCTAssertNil(service.factReplyWithoutModel("what's the gas line pressure for natural gas", turn: 1))
        service.setEquipment(try ManualFactSupport.lennoxUnit("SLP99UH090XV60DK"))
        XCTAssertNil(service.factReplyWithoutModel(turn, turn: 1))
    }

    // MARK: - The job tier

    func testTheJobTierSaysWhatThereIsAndHoldsNoneOfIt() throws {
        let (service, _) = try job()
        func context(_ budget: Int = .max) throws -> String {
            try XCTUnwrap(service.localPromptContext(turn: turn, fieldToolsOffered: true, budgetTokens: budget,
                                                     modelSettingsPath: "Settings"))
        }
        let on = try context()
        let held = try XCTUnwrap(service.heldForLocalModel)
        XCTAssertTrue(on.contains(LocalJobContext.heldLine(held, fieldToolsOffered: true)))
        XCTAssertFalse(on.contains("0.30 \u{2013} 0.85"))
        XCTAssertFalse(on.contains("Never use an open flame"))
        let budget = LocalModelBudget.jobContextBudget(for: "mlx-community/gemma-4-e2b-it-4bit")
        XCTAssertLessThanOrEqual(LocalJobContext.estimatedTokens(try context(budget)), budget)
        XCTAssertTrue(try context(budget).contains(LocalJobContext.heldLine(held, fieldToolsOffered: true)))

        Config.manualFactsEnabled = false
        let off = try context()
        XCTAssertTrue(off.contains(LocalJobContext.manualsLine(fieldToolsOffered: true, settingsPath: "Settings")))
        XCTAssertEqual(off, on.replacingOccurrences(
            of: LocalJobContext.heldLine(held, fieldToolsOffered: true),
            with: LocalJobContext.manualsLine(fieldToolsOffered: true, settingsPath: "Settings")))
        XCTAssertFalse(LocalJobContext.heldLine(held, fieldToolsOffered: false).contains("table_lookup"))
    }

    // MARK: - The switch off

    func testWithTheSwitchOffTheToolIsWhatItWas() async throws {
        let (service, store) = try job()
        let tool = TableLookupTool(documentStore: store, sessionService: service, currentUtterance: { self.turn },
                                   currentTurn: { 1 })
        XCTAssertTrue(tool.description.contains("'what'"))
        let on = tool.parametersSchema["properties"] as? [String: Any] ?? [:]
        XCTAssertEqual(Set(on.keys), ["table", "row", "column", "document", "what", "condition"])
        XCTAssertEqual(tool.parametersSchema["required"] as? [String], [])

        Config.manualFactsEnabled = false
        XCTAssertEqual(tool.description, TableLookupTool.baseDescription)
        XCTAssertFalse(tool.description.contains("'what'"))
        let off = tool.parametersSchema["properties"] as? [String: Any] ?? [:]
        XCTAssertEqual(Set(off.keys), ["table", "row", "column", "document"])
        XCTAssertEqual(tool.parametersSchema["required"] as? [String], ["table", "row"])
        XCTAssertNil(service.manualFacts)
        XCTAssertNil(service.localManualTurn())
        XCTAssertNil(service.factReplyWithoutModel(turn, turn: 1))

        let named = try await lookUp(["what": "manifold pressure"], said: turn, service, store)
        XCTAssertEqual(named.result, "Say which table ('table') and which row ('row') to read, and the column when the "
                       + "table has several.")
        let core = try await lookUp(["table": "Table 34", "row": "Natural"], said: "the natural row of table 34",
                                    service, store)
        XCTAssertEqual(core.result, TableLookup.render(.noTables), "a vault's own tables aren't searched")
        XCTAssertNil(named.exact)
        XCTAssertNil(core.exact)
    }

    /// The default, and what a support report may show of a lookup by name.
    func testItIsOffByDefaultAndItsArgumentsAreNeverReported() {
        UserDefaults.standard.removeObject(forKey: "manualFactsEnabled")
        XCTAssertFalse(Config.manualFactsEnabled)
        XCTAssertEqual(ToolReportPolicy.argumentNames["table_lookup"], ["table", "row", "column", "document"])
    }

    func testAReportShowsOnlyTheSizeOfAFact() async throws {
        let (service, store) = try job()
        let tool = TableLookupTool(documentStore: store, sessionService: service, currentUtterance: { self.turn },
                                   currentTurn: { 1 })
        let (_, entry) = try await ToolReportText.collect { try await tool.execute(args: ["what": "manifold pressure"]) }
        XCTAssertEqual(entry, .sizeOnly)
    }
}
