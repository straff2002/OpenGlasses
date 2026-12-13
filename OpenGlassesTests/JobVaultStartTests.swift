import XCTest
@testable import OpenGlasses

/// Plan NN §3 — every way to start a job asks the policy, and no existing job ever does. The real
/// session service, job flow, tool and vault registry, with the kind of phone and the stored choice
/// stated. The vaults are invented; the built-in ones are the app's own.
@MainActor
final class JobVaultStartTests: XCTestCase {

    private var root: URL!
    private var service: FieldSessionService!
    private var upcoming: UpcomingJobStore!
    private var flow: GuidedJobFlow!
    private var vaults: JobVaults!
    private var tool: FieldSessionTool!
    private var spoken: [String] = []

    private var enrolled = false
    private var stored: String?
    private var added: [VaultManifest] = []
    private var reference: Set<String> = []
    private var previousEntitlement: FieldAssistEntitlementProvider!
    private var previousEnabled: Any?

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("JobVaultStart-\(UUID().uuidString)", isDirectory: true)
        for folder in ["sessions", "store", "upcoming"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder),
                                                    withIntermediateDirectories: true)
        }
        previousEnabled = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        enrolled = false
        stored = nil
        added = []
        spoken = []

        var seams = JobVaults.Seams()
        // Whatever else this simulator holds is left out.
        seams.manifests = { [unowned self] in
            VaultRegistry.shared.allManifests.filter { VaultRegistry.builtInManifest(id: $0.id) != nil } + self.added
        }
        seams.storedChoice = { [unowned self] in self.stored }
        seams.storeChoice = { [unowned self] in self.stored = $0 }
        seams.manager = { [unowned self] in
            var manager = OrgProfileManager.Seams()
            let enrolled = self.enrolled
            manager.hasUnreadableRecord = { enrolled }
            return OrgProfileManager(seams: manager)
        }
        seams.licence = { .inForce }
        seams.hasPersonalPurchase = { false }
        seams.choiceIsLocked = { false }
        seams.loadFallback = { .notKept }
        seams.saveFallback = { _ in }
        reference = ["refrigeration", "it_network", "electrical"]
        seams.loadReferenceVaults = { [unowned self] in self.reference }
        seams.saveReferenceVaults = { [unowned self] in self.reference = $0 }
        vaults = JobVaults(seams: seams)
        build()
    }

    override func tearDown() async throws {
        flow = nil
        tool = nil
        service = nil
        for manifest in added {
            try? FileManager.default.removeItem(
                at: VaultImporter.registryDirectory.appendingPathComponent("\(manifest.id).json"))
        }
        VaultRegistry.shared.reloadUserManifests()
        try? FileManager.default.removeItem(at: root)
        if let previousEnabled { UserDefaults.standard.set(previousEnabled, forKey: "fieldAssistEnabled") }
        else { UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled") }
        EntitlementTestScope.restore(previousEntitlement)
        try await super.tearDown()
    }

    /// Everything a cold launch rebuilds, from the same directories.
    private func build() {
        service = FieldSessionService(sessionsRoot: root.appendingPathComponent("sessions"))
        service.offersVaultForNewJob = { [unowned self] in self.vaults.decision().allows($0) }
        upcoming = UpcomingJobStore(directory: root.appendingPathComponent("upcoming"))
        flow = GuidedJobFlow(sessions: service, store: ConversationStore(directory: root.appendingPathComponent("store")),
                             seams: .init(speak: { [weak self] line in self?.spoken.append(line) }))
        flow.connectUpcoming(upcoming)
        flow.jobVaults = vaults
        tool = FieldSessionTool(service: service, flow: flow, jobVaults: vaults)
    }

    /// Import a vault by hand, as a partner does on a phone with no Avenkin Office.
    private func importVault(_ name: String) throws -> VaultManifest {
        let manifest = VaultManifest(id: "test_job_vault_\(UUID().uuidString.prefix(8))", name: name, version: "1.0.0",
                                     files: [], gating: .init(iap: "enterprise"))
        try FileManager.default.createDirectory(at: VaultImporter.registryDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(manifest)
            .write(to: VaultImporter.registryDirectory.appendingPathComponent("\(manifest.id).json"))
        added.append(manifest)
        VaultRegistry.shared.reloadUserManifests()
        return manifest
    }

    private func jobTab(picked: String? = nil) -> JobTabModel {
        JobTabModel(host: service, flow: flow, defaults: .init(
            selection: { [unowned self] in self.vaults.decision().selection },
            refusal: { [unowned self] in self.vaults.message(for: $0) },
            mode: { .aiOnly }, vaultName: { [unowned self] in self.vaults.name($0) }), pickedVaultId: picked)
    }

    private func start(_ vault: String?) async throws -> String {
        var args: [String: Any] = ["action": "start"]
        if let vault { args["vault"] = vault }
        return try await tool.execute(args: args)
    }

    // MARK: - An empty company phone

    func testAnEmptyCompanyPhoneCantStartAJobByAnyRoute() async throws {
        for isEnrolled in [true, false] {
            enrolled = isEnrolled
            XCTAssertEqual(vaults.decision().phone, isEnrolled ? .enrolled : .licenceOnly)

            // Tap.
            guard case .noJob(let empty) = jobTab().state else { return XCTFail("no job is open") }
            XCTAssertFalse(empty.canStart)
            XCTAssertEqual(empty.startBlockedReason, "Add a vault to start a job.")
            XCTAssertThrowsError(try jobTab().startJob(jobReference: "1005")) {
                XCTAssertEqual($0.localizedDescription, "Add a vault to start a job.")
            }
            // Voice, however the vault is named. The answer never names a hidden one.
            for vault in [nil, "default", "refrigeration", "Refrigeration Service", "notes", "Personal Health Vault"] {
                let answer = try await start(vault)
                XCTAssertTrue(answer.hasPrefix("Could not start session"), answer)
                XCTAssertFalse(answer.contains("Refrigeration Service"), answer)
                XCTAssertFalse(answer.contains("[refrigeration]"), answer)
            }
            for action in ["vaults", "status"] {
                let answer = try await tool.execute(args: ["action": action])
                XCTAssertFalse(answer.contains("Refrigeration"), answer)
            }
            // The tile, which also starts from the watch, a temple tap and `quick_action`.
            XCTAssertNil(vaults.settledVaultId)
            XCTAssertTrue(vaults.tileRefusal(for: .fieldAssist, sessions: service)?
                .hasPrefix("No job was started.") == true)
            XCTAssertNil(vaults.tileRefusal(for: QuickAction.fieldAssistJobActions[0], sessions: service))
            // A job ahead, which can still be added and stays on the list.
            let job = try XCTUnwrap(flow.addUpcomingJob(UpcomingJob(jobReference: "1007", origin: .typed)))
            XCTAssertThrowsError(try flow.startUpcomingJob(id: job.id)) { XCTAssertTrue($0 is JobVaultRefusal) }
            XCTAssertNotNil(upcoming.job(id: job.id))
            // The lens.
            XCTAssertThrowsError(try vaults.startProcedureFromLens("leak_check", sessions: service)) {
                XCTAssertEqual($0.localizedDescription, "Add a vault to start a job.")
            }
            // The service, whichever screen asked.
            for id in ["refrigeration", "it_network", "electrical"] {
                XCTAssertThrowsError(try service.startSession(vaultId: id, assetId: nil)) {
                    guard case FieldSessionError.vaultNotOffered = $0 else { return XCTFail("\($0)") }
                }
            }
            XCTAssertNil(service.activeSession)
            XCTAssertTrue(service.history.isEmpty)
            XCTAssertNil(stored)
        }
    }

    // MARK: - One vault, then two

    func testOneImportedVaultIsUsedWithoutBeingStored() async throws {
        let plant = try importVault("Plant A Service")
        XCTAssertEqual(vaults.decision().selection, .use(plant.id))
        guard case .noJob(let empty) = jobTab().state else { return XCTFail("no job is open") }
        XCTAssertEqual(empty.vaultName, "Plant A Service", "named before the job starts")
        let summary = try await tool.execute(args: ["action": "vaults"])
        XCTAssertTrue(summary.contains("No default is set. New jobs use the only vault available: Plant A Service"), summary)

        _ = try await start(nil)
        XCTAssertEqual(service.activeSession?.vaultId, plant.id)
        _ = try service.endSession()
        try jobTab().startJob(jobReference: "1005")
        XCTAssertEqual(service.activeSession?.vaultId, plant.id)
        _ = try service.endSession()
        let job = try XCTUnwrap(flow.addUpcomingJob(UpcomingJob(jobReference: "1007", origin: .typed)))
        XCTAssertEqual(try flow.startUpcomingJob(id: job.id).vaultId, plant.id)
        XCTAssertNil(stored, "never stored, by any route")
    }

    func testASecondVaultAsksAndTheModelCantPick() async throws {
        let a = try importVault("Plant A Service")
        let b = try importVault("Plant B Service")
        XCTAssertEqual(vaults.decision().selection, .choose([a.id, b.id]))

        for vault in [nil, "default", "refrigeration", "Refrigeration Service"] {
            let answer = try await start(vault)
            XCTAssertNil(service.activeSession, answer)
            XCTAssertTrue(answer.contains("Ask the technician which vault to use"), answer)
            XCTAssertTrue(answer.contains(b.name), answer)
            XCTAssertFalse(answer.contains("[refrigeration]"), answer)
        }
        guard case .noJob(let empty) = jobTab().state else { return XCTFail("no job is open") }
        XCTAssertTrue(empty.canStart)
        XCTAssertTrue(empty.mustChoose)
        XCTAssertThrowsError(try jobTab().startJob())
        XCTAssertThrowsError(try vaults.startProcedureFromLens("check", sessions: service)) {
            XCTAssertEqual($0.localizedDescription, "Choose a vault on your phone")
        }
        let job = try XCTUnwrap(flow.addUpcomingJob(UpcomingJob(jobReference: "1007", origin: .typed)))
        XCTAssertThrowsError(try flow.startUpcomingJob(id: job.id))

        // What the technician says or picks is used for that job, and stored nowhere.
        _ = try await start("plant b service")
        XCTAssertEqual(service.activeSession?.vaultId, b.id)
        _ = try service.endSession()
        guard case .noJob(let picked) = jobTab(picked: a.id).state else { return XCTFail("no job is open") }
        XCTAssertEqual(picked.vaultName, a.name)
        try jobTab(picked: a.id).startJob()
        XCTAssertEqual(service.activeSession?.vaultId, a.id)
        _ = try service.endSession()
        XCTAssertEqual(try flow.startUpcomingJob(id: job.id, vaultId: b.id).vaultId, b.id)
        XCTAssertNil(stored)
        XCTAssertTrue(vaults.decision().selection.mustChoose, "and the next job asks again")
    }

    func testMakeThisTheDefaultIsTheOnlyThingThatStoresIt() throws {
        let a = try importVault("Plant A Service")
        _ = try importVault("Plant B Service")
        XCTAssertFalse(vaults.choose("refrigeration"), "a hidden vault can't be made the default")
        XCTAssertFalse(vaults.choose("notes"))
        XCTAssertTrue(vaults.choose(a.id))
        XCTAssertEqual(stored, a.id)
        XCTAssertEqual(vaults.decision().selection, .use(a.id))
    }

    /// Decision 8, through the tool and the Job tab.
    func testAMissingChoiceIsNeverSwitchedForTheOnlyOtherVault() async throws {
        let only = try importVault("Plant A Service")
        stored = "plant_that_left"
        for vault in [nil, "default", only.name, only.id] {
            let answer = try await start(vault)
            XCTAssertNil(service.activeSession, answer)
            XCTAssertTrue(answer.contains("configured default vault [plant_that_left] is not installed"), answer)
            XCTAssertFalse(answer.contains(only.name), "no list to substitute from: \(answer)")
        }
        XCTAssertThrowsError(try jobTab().startJob())
        XCTAssertEqual(stored, "plant_that_left", "the old choice stays stored")
        // The technician can still choose it on the phone.
        try jobTab(picked: only.id).startJob()
        XCTAssertEqual(service.activeSession?.vaultId, only.id)
        XCTAssertEqual(stored, "plant_that_left")
    }

    func testStartingFromTheLensShowsTheVaultFirst() throws {
        stored = "refrigeration"
        var shown: [String] = []
        try vaults.startProcedureFromLens("leak_check", sessions: service) { name in
            XCTAssertNil(self.service.activeSession, "before the job starts")
            shown.append(name)
        }
        XCTAssertEqual(shown, ["Refrigeration Service"])
        XCTAssertEqual(service.activeSession?.vaultId, "refrigeration")
        XCTAssertNotNil(service.activeProcedureId)
    }

    // MARK: - Health and notes

    func testHealthAndNotesNeverStartAJobAndCanStillBeEdited() async throws {
        for id in ["health", "notes"] {
            stored = id
            XCTAssertNil(vaults.settledVaultId)
            _ = try await start(nil)
            _ = try await start(id)
            XCTAssertThrowsError(try service.startSession(vaultId: id, assetId: nil))
            XCTAssertNil(service.activeSession)
            XCTAssertNotNil(VaultRegistry.shared.manifest(id: id), "still found by id")

            let manifest = try XCTUnwrap(VaultRegistry.builtInManifest(id: id))
            let editor = VaultStore(manifest: manifest, bundleRoot: nil, overlayRoot: root.appendingPathComponent(id))
            let file = try XCTUnwrap(manifest.files.first)
            _ = try editor.write(file, contents: "# Edited\n")
            XCTAssertEqual(editor.read(file), "# Edited\n")
        }
    }

    // MARK: - Jobs that exist

    func testJobsInEveryBuiltInVaultStillOpenResumeAndExport() throws {
        enrolled = true
        for id in ["refrigeration", "it_network", "electrical", "notes"] {
            // As a build before this one started it.
            service.offersVaultForNewJob = { _ in true }
            let session = try service.startSession(vaultId: id, assetId: "Unit A", jobReference: "J-\(id)")
            build()
            XCTAssertFalse(vaults.decision().allows(id), "new jobs can't use it")

            XCTAssertEqual(service.activeSession?.id, session.id, "the open job comes back after a restart")
            XCTAssertNotNil(service.activeSession?.pausedAt)
            XCTAssertEqual(service.activeVault?.manifest.id, id, "with its vault")
            XCTAssertNil(try service.resumeSession().pausedAt)
            XCTAssertNotNil(try service.pauseSession().pausedAt)
            _ = try service.resumeSession()
            service.reconcileAccess()
            XCTAssertEqual(service.activeSession?.id, session.id, "nothing closes it")

            _ = try service.endSession()
            build()
            XCTAssertEqual(service.history.first { $0.id == session.id }?.jobReference, "J-\(id)")
            let leases = try service.exportSession(id: session.id, formats: [.json])
            XCTAssertEqual(leases.count, 1)
            leases.forEach { StagedExportCoordinator.fieldSession.release($0) }
            XCTAssertThrowsError(try service.startSession(vaultId: id, assetId: nil))
        }
    }

    /// The Health Vault stays behind its own purchase, as before; a past job in it is still there.
    func testAPastHealthJobStillOpensAndExports() throws {
        enrolled = true
        var session = FieldSession(id: UUID().uuidString, vaultId: "health", assetId: nil, mode: .aiOnly,
                                   startedAt: Date(timeIntervalSinceNow: -600), endedAt: nil, pausedAt: nil,
                                   resumedAt: nil, outcome: .resolved, escalations: [], billableSeconds: 60)
        session.endedAt = Date()
        _ = SessionLogger(session: session, root: root.appendingPathComponent("sessions/\(session.id)"))
        build()
        XCTAssertEqual(service.history.map(\.vaultId), ["health"])
        let leases = try service.exportSession(id: session.id, formats: [.json])
        XCTAssertEqual(leases.count, 1)
        leases.forEach { StagedExportCoordinator.fieldSession.release($0) }
    }

    /// "That job's finished" goes on to the next unit in the same vault. Where new jobs can't use
    /// it, that is said, and nothing else is started in its place.
    func testTheNextUnitsJobIsNotClaimedWhenItsVaultIsHidden() async throws {
        _ = try importVault("Plant A Service")
        service.offersVaultForNewJob = { _ in true }
        _ = try flow.startJob(vaultId: "refrigeration")
        service.offersVaultForNewJob = { [unowned self] in self.vaults.decision().allows($0) }
        service.setPendingUnitChange(PendingUnitChange(
            candidate: EquipmentIdentity(modelToken: "RX-200", heading: "RX-200", file: "models.md", source: .spoken)))
        await flow.answerUnitChange(.jobFinished)
        XCTAssertNil(service.activeSession)
        XCTAssertEqual(spoken.last, "Closed that one off. Choose a vault on your phone to start the next job.")
    }

    // MARK: - No vault for anything else

    func testEverythingElseUsesNoVaultWhenNoneIsSettled() throws {
        XCTAssertNil(FieldTradeSetting.vaultDeclaredTrades(vaultId: nil), "no trade tiles from a vault nobody chose")
        XCTAssertEqual(FieldTradeSetting.vaultDeclaredTrades(vaultId: "electrical"), ["electrical"])
        XCTAssertEqual(FieldTradeResolver.resolve(explicit: ["electrical"], organization: nil, vault: nil).source, .technician)

        let job = try XCTUnwrap(flow.addUpcomingJob(UpcomingJob(
            jobReference: "1007", faultReport: FaultReport(text: "No heat, display shows E200", source: .typed),
            equipment: [KnownEquipment(model: "RX-200", serial: nil)], origin: .typed)))
        let brief = try XCTUnwrap(flow.assembleBrief(jobId: job.id))
        let text = brief.allItems.map { $0.text }.joined(separator: "\n")
        XCTAssertTrue(text.contains("No vault is chosen"), text)
        XCTAssertFalse(brief.allItems.contains { $0.citation.contains("vault ›") }, "nothing is cited from Refrigeration")
        for item in brief.allItems { XCTAssertFalse(item.citation.isEmpty) }
    }

    func testASiteRecordedWithNoVaultSaysSo() async {
        var asked = false
        let model = SiteDraftReviewModel(drafter: .live(llm: nil), index: { _ in asked = true; return nil },
                                         shareFolder: root)
        await model.draft(ExperienceRecording(kind: .site, createdAt: Date(), duration: 5, transcript: "The plant room.",
                                              redactions: [], vaultId: ""))
        XCTAssertEqual(model.state, .refused(message: SiteDraftReviewModel.noVault, reasons: []))
        XCTAssertFalse(asked)
    }
}
