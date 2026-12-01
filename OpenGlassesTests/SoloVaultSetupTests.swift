import XCTest
@testable import OpenGlasses

private typealias AppStarter = OpenGlasses.VaultStarter
private typealias AppTemplate = OpenGlasses.TradeTemplate

/// Plan NN P1: setting up a first vault, what is said while it has no manual, and the reference
/// vaults. The real importer, document store, session service and lookup. Every vault, manual, model
/// and code is invented.
@MainActor
final class SoloVaultSetupTests: XCTestCase {
    private var previousEntitlement: FieldAssistEntitlementProvider!
    private var previousEnabled: Any?
    private var temp: URL!
    private var made: Set<String> = []
    private var reference: Set<String>?
    private var stored: String?
    private var fallback: KeptFallbackVault.State?

    override func setUp() async throws {
        try await super.setUp()
        previousEntitlement = EntitlementTestScope.grant()
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider.subscriber()
        previousEnabled = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("SoloVaultSetup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        reference = []
        stored = nil
        fallback = .notKept
    }

    override func tearDown() async throws {
        for id in made { VaultImporter.uninstall(id: id) }
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        if let previousEnabled { UserDefaults.standard.set(previousEnabled, forKey: "fieldAssistEnabled") }
        else { UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled") }
        EntitlementTestScope.restore(previousEntitlement)
        try? FileManager.default.removeItem(at: temp)
        try await super.tearDown()
    }

    /// A Solo phone holding the built-in vaults and whatever this test made.
    private func jobVaults() -> JobVaults {
        var seams = JobVaults.Seams()
        seams.manifests = { [unowned self] in
            VaultRegistry.shared.allManifests.filter {
                VaultRegistry.builtInManifest(id: $0.id) != nil || self.made.contains($0.id)
            }
        }
        seams.storedChoice = { [unowned self] in self.stored }
        seams.storeChoice = { [unowned self] in self.stored = $0 }
        seams.manager = { OrgProfileManager(seams: OrgProfileManager.Seams()) }
        seams.licence = { .none }
        seams.choiceIsLocked = { false }
        seams.loadFallback = { [unowned self] in self.fallback }
        seams.saveFallback = { [unowned self] in self.fallback = $0 }
        seams.fieldAssistOn = { true }
        seams.loadReferenceVaults = { [unowned self] in self.reference }
        seams.saveReferenceVaults = { [unowned self] in self.reference = $0 }
        return JobVaults(seams: seams)
    }

    private func setUpVault(models: String = "QX-100") throws -> VaultManifest {
        let setup = VaultSetupModel()
        setup.choose(.hvacR)
        setup.name = "NN P1 Rooftops"
        setup.modelsText = models
        for _ in 0..<3 { setup.next() }
        XCTAssertNil(setup.errorMessage)
        XCTAssertEqual(setup.step, .manual)
        let vault = try XCTUnwrap(setup.vault)
        made.insert(vault.id)
        return vault
    }

    /// A document store in a folder of its own. SQLite doesn't make the folder, and a store that
    /// couldn't open indexes nothing.
    private func documentStore(_ name: String) throws -> DocumentStore {
        let folder = temp.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return DocumentStore(directory: folder)
    }

    private func service(documents: DocumentStore, vaults: JobVaults) -> FieldSessionService {
        let service = FieldSessionService(sessionsRoot: temp.appendingPathComponent("sessions-\(UUID().uuidString)"))
        service.documentStore = documents
        service.offersVaultForNewJob = { vaults.decision().allows($0) }
        return service
    }

    // MARK: - The steps

    func testNothingIsChosenAndNothingIsMadeBeforeTheLastStep() {
        var calls = 0
        let setup = VaultSetupModel(make: { _, _, _ in calls += 1; throw VaultAuthoring.Failure.notOwned })
        XCTAssertNil(setup.trade)
        setup.next()
        XCTAssertEqual(setup.step, .trade, "a trade has to be chosen")

        setup.choose(.general)
        setup.next()
        XCTAssertFalse(setup.name.isEmpty, "a name is suggested")
        setup.name = "   "
        setup.next()
        XCTAssertEqual(setup.step, .name)
        setup.name = "Workshop"
        setup.next()
        XCTAssertEqual(setup.step, .equipment)
        XCTAssertEqual(calls, 0, "cancelling here leaves nothing")

        setup.next()
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(setup.step, .equipment, "a failure stays where it can be tried again")
        XCTAssertNil(setup.vault)
        XCTAssertNotNil(setup.errorMessage)
        XCTAssertTrue(setup.canGoBack)
    }

    func testChangingTheTradeKeepsATypedName() {
        let setup = VaultSetupModel()
        setup.choose(.hvacR)
        let suggested = setup.name
        setup.choose(.general)
        XCTAssertNotEqual(setup.name, suggested, "an unedited suggestion follows the trade")
        setup.name = "Workshop"
        setup.choose(.hvacR)
        XCTAssertEqual(setup.name, "Workshop")
    }

    func testANameplateAddsOnlyWhatIsTappedAndOnlyOnce() {
        let setup = VaultSetupModel()
        setup.addModel("QX-100")
        setup.addModel("QX100")
        setup.addModel("ZR-20")
        XCTAssertEqual(setup.models.map(\.name), ["QX-100", "ZR-20"])
    }

    func testSetupLeavesTheTradeTilesAndTheDefaultAlone() throws {
        let defaults = UserDefaults.standard
        let previousTiles = defaults.string(forKey: FieldTradeSetting.key)
        defer {
            if let previousTiles { defaults.set(previousTiles, forKey: FieldTradeSetting.key) }
            else { defaults.removeObject(forKey: FieldTradeSetting.key) }
        }
        // An explicit choice of no tiles, which an HVAC-R vault must not change.
        defaults.set("", forKey: FieldTradeSetting.key)
        let before = Config.fieldAssistDefaultVaultId
        let vault = try setUpVault()
        XCTAssertEqual(FieldTradeSetting.explicitChoice(), [])
        XCTAssertEqual(Config.fieldAssistDefaultVaultId, before)
        let decision = jobVaults().decision()
        XCTAssertEqual(decision.selection, .use(vault.id))
        XCTAssertTrue(decision.isWorkedOut)
        XCTAssertNil(stored)
    }

    func testTheStarterHasNoProceduresCodesOrRegionalRules() throws {
        let vault = try setUpVault()
        XCTAssertNil(vault.proceduresDir)
        let store = try XCTUnwrap(VaultRegistry.shared.store(forId: vault.id))
        let text = vault.files.compactMap { store.read($0) }.joined(separator: "\n")
        XCTAssertFalse(text.contains("EPA"))
        let codes = try XCTUnwrap(store.read(AppStarter.faultCodesFile))
        XCTAssertFalse(codes.split(separator: "\n").contains { line in
            line.hasPrefix("|") && !line.hasPrefix("| Code") && !line.hasPrefix("|--")
        }, "the code table starts empty")
    }

    func testEveryOfferedTradeMakesAVaultThatSaysItsRemindersAreGeneral() throws {
        for template in AppTemplate.all {
            let setup = VaultSetupModel()
            setup.choose(template.id)
            setup.name = "NN P2 \(template.name)"
            for _ in 0..<3 { setup.next() }
            let vault = try XCTUnwrap(setup.vault, "\(template.name): \(setup.errorMessage ?? "")")
            made.insert(vault.id)
            XCTAssertEqual(VaultAuthoring.template(for: vault).id, template.id)
            XCTAssertEqual(vault.trades, template.trades)
            XCTAssertNil(vault.proceduresDir, template.name)
            XCTAssertTrue(NoManualYet.applies(to: vault), template.name)
            let safety = try XCTUnwrap(VaultRegistry.shared.store(forId: vault.id)?.read(AppStarter.safetyFile))
            XCTAssertTrue(safety.contains("They don't replace your site rules"), template.name)
        }
    }

    // MARK: - From no vault to an answered question

    func testANewSubscriberGoesFromNoVaultToAnAnswerFromTheirManual() async throws {
        let vaults = jobVaults()
        XCTAssertEqual(vaults.decision().selection, .none)
        XCTAssertEqual(JobVaultAction.actions(for: vaults.decision(), managerIsLocked: false,
                                              canMakeVault: vaults.canMakeVault).first, .setUpFirstVault)

        // Not now: the vault stands by itself, and a job can start in it.
        let vault = try setUpVault()
        let documents = try documentStore("documents")
        let sessions = service(documents: documents, vaults: vaults)
        _ = try sessions.startSession(vaultId: try vaults.vaultToStartOn(), assetId: nil)
        let lookup = ManualLookupTool(documentStore: documents, sessionService: sessions)

        let before = try await lookup.execute(args: ["query": "What does E9 mean on the QX-100?"])
        XCTAssertEqual(before, NoManualYet.lookupAnswer(vaultName: vault.name))
        let prompt = try XCTUnwrap(sessions.promptContext(turn: "What does E9 mean on the QX-100?"))
        XCTAssertTrue(prompt.contains(NoManualYet.promptNote(vaultName: vault.name)))
        XCTAssertFalse(prompt.contains("Low suction pressure"))
        let local = try XCTUnwrap(sessions.localPromptContext(turn: "What does E9 mean?", fieldToolsOffered: false,
                                                              budgetTokens: 2_000, modelSettingsPath: "Settings"))
        XCTAssertTrue(local.contains("NO MANUAL YET"))

        // The manual is added to the same vault, and the same question is answered from it.
        let file = temp.appendingPathComponent("fixture.txt")
        try VaultAuthoringInstallTests.pages.joined(separator: VaultDocumentExtractor.pageSeparator)
            .write(to: file, atomically: true, encoding: .utf8)
        let manifest = try await VaultAuthoring.addManual(
            .init(original: file, readingPDF: file, converted: false, title: "Installation manual"), to: vault.id)
        _ = try await VaultImporter.syncDocuments(manifest: manifest, into: documents)
        XCTAssertFalse(NoManualYet.applies(to: manifest))

        let later = service(documents: documents, vaults: vaults)
        _ = try later.startSession(vaultId: try vaults.vaultToStartOn(), assetId: nil)
        let after = try await ManualLookupTool(documentStore: documents, sessionService: later)
            .execute(args: ["query": "E9 low suction pressure"])
        XCTAssertTrue(after.contains("Low suction pressure"), after)
        XCTAssertTrue(after.contains("Installation manual"), after)
        XCTAssertFalse(try XCTUnwrap(later.promptContext(turn: "What does E9 mean?")).contains("NO MANUAL YET"))
    }

    func testAFailedManualLeavesTheVaultAsItWas() async throws {
        let vault = try setUpVault()
        let missing = temp.appendingPathComponent("missing.txt")
        do {
            _ = try await VaultAuthoring.addManual(
                .init(original: missing, readingPDF: missing, converted: false, title: "Missing"), to: vault.id)
            XCTFail("a manual that can't be read was added")
        } catch {}
        let installed = try XCTUnwrap(VaultImporter.installedManifest(id: vault.id))
        XCTAssertEqual(installed.files, AppStarter.fileNames)
        XCTAssertFalse(installed.hasDocuments)
        XCTAssertTrue(NoManualYet.applies(to: installed))
        XCTAssertEqual(jobVaults().decision().selection, .use(vault.id))
    }

    func testTheReminderIsOnlyForAVaultMadeOnThisPhone() throws {
        for id in ["refrigeration", "it_network", "electrical"] {
            XCTAssertFalse(NoManualYet.applies(to: try XCTUnwrap(VaultRegistry.shared.manifest(id: id))), id)
        }
    }

    // MARK: - Reference vaults

    func testTheOneTimeUnlockCanAddAndUseEachReferenceVaultAndNothingElse() throws {
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider.retiredUnlock()
        let vaults = jobVaults()
        XCTAssertFalse(vaults.canMakeVault)
        XCTAssertEqual(JobVaultAction.actions(for: vaults.decision(), managerIsLocked: false,
                                              canMakeVault: vaults.canMakeVault), [.referenceVaults])
        XCTAssertEqual(Set(vaults.referenceManifests().map(\.id)), ["refrigeration", "it_network", "electrical"])
        for id in ["refrigeration", "it_network", "electrical"] {
            reference = []
            XCTAssertTrue(vaults.setReferenceVault(id, shown: true))
            let sessions = service(documents: try documentStore(id), vaults: vaults)
            XCTAssertEqual(try sessions.startSession(vaultId: try vaults.vaultToStartOn(), assetId: nil).vaultId, id)
        }
        XCTAssertFalse(vaults.setReferenceVault("health", shown: true))
        XCTAssertFalse(vaults.setReferenceVault("notes", shown: true))
    }

    func testAVaultThePurchaseDoesNotCoverCantBeAdded() {
        FieldAssistEntitlement.shared.provider = DeniedEntitlementProvider()
        XCTAssertFalse(jobVaults().setReferenceVault("electrical", shown: true))
        XCTAssertEqual(reference, [])
    }

    func testTheVaultForNewJobsIsNeverHidden() {
        let vaults = jobVaults()
        reference = ["electrical", "it_network"]
        XCTAssertTrue(vaults.choose("electrical"))
        XCTAssertFalse(vaults.setReferenceVault("electrical", shown: false))
        XCTAssertTrue(vaults.choose("it_network"))
        XCTAssertTrue(vaults.setReferenceVault("electrical", shown: false))
        XCTAssertEqual(vaults.decision().selection, .use("it_network"))

        stored = nil
        fallback = .kept
        reference = ["refrigeration"]
        XCTAssertFalse(vaults.setReferenceVault("refrigeration", shown: false), "the kept fallback is in use too")
    }

    func testHidingAndAddingAVaultAgainKeepsTheUsersEdits() throws {
        let store = try XCTUnwrap(VaultRegistry.shared.store(forId: "electrical"))
        let file = try XCTUnwrap(store.manifest.files.first)
        let original = try XCTUnwrap(store.read(file))
        let edited = original + "\nAn invented site note.\n"
        try store.write(file, contents: edited)
        defer { _ = try? store.write(file, contents: original) }

        let vaults = jobVaults()
        XCTAssertTrue(vaults.setReferenceVault("electrical", shown: true))
        XCTAssertTrue(vaults.setReferenceVault("electrical", shown: false))
        XCTAssertFalse(vaults.decision().allows("electrical"))
        XCTAssertTrue(vaults.setReferenceVault("electrical", shown: true))
        VaultRegistry.shared.resetCache()
        XCTAssertEqual(VaultRegistry.shared.store(forId: "electrical")?.read(file), edited)
    }

    func testTheListIsRecordedOnceAndThePreviewStillShowsWhatAPurchaseCovers() {
        let vaults = jobVaults()
        reference = nil
        vaults.recordReferenceVaults()
        XCTAssertEqual(reference, ["refrigeration", "it_network", "electrical"], "Field Assist was on")
        reference = []
        vaults.recordReferenceVaults()
        XCTAssertEqual(reference, [])
        XCTAssertEqual(Set(vaults.previewManifests().map(\.id)), ["refrigeration", "it_network", "electrical"])
    }
}
