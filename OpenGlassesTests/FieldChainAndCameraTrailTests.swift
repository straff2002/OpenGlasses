import UIKit
import XCTest
@testable import OpenGlasses

/// What the Activity trail says about the Field Assist tools that run rule chains, reach an expert
/// or use the camera. Every call runs the real tool through the real router; only the camera, the
/// expert's phone and the vault are fakes. Every table, rule, name and reading is invented.
@MainActor
final class FieldChainAndCameraTrailTests: XCTestCase {

    private typealias F = ChainProposalFixtures

    private final class Stills: FilteredStillProviding {
        var result: FilteredStillResult = .unavailable(.noStill)
        func filteredStill(for scope: PrivacyFilterScope, source: FilteredStillSource) async -> FilteredStillResult { result }
        /// A picture with `text` printed on it, or a blank one.
        func show(_ text: String = "") {
            let size = CGSize(width: 900, height: 260)
            let image = UIGraphicsImageRenderer(size: size).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                (text as NSString).draw(at: CGPoint(x: 30, y: 60), withAttributes: [
                    .font: UIFont.boldSystemFont(ofSize: 96), .foregroundColor: UIColor.black])
            }
            result = .still(FilteredStill(image: image, scope: .onDeviceVision))
        }
    }

    private final class Placement: CallPlacing {
        var accepts = true
        func place(_ route: CallRoute) async -> Bool { accepts }
    }

    private struct UnreachablePool: ExpertNotifier {
        func notifyExpertPool(reason: String, assetId: String?, sessionId: String, roomURL: String?) async throws -> Bool { false }
    }

    private static let vaultId = "field_trail_test"
    private var root: URL!
    private var service: FieldSessionService!
    private var store: DocumentStore!
    private var exports: StagedExportCoordinator!
    private var probe: TrailProbe!
    private var stills: Stills!
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        PolicyEnvelope.clear()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FieldChainAndCameraTrailTests-\(UUID().uuidString)", isDirectory: true)
        let documents = root.appendingPathComponent("store", isDirectory: true)
        try? FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
        exports = StagedExportCoordinator(channel: .fieldSessionExport,
                                          rootDirectoryName: "FieldTrail-\(UUID().uuidString.prefix(8))")
        store = DocumentStore(directory: documents)
        service = FieldSessionService(sessionsRoot: root.appendingPathComponent("sessions"))
        service.documentStore = store
        service.retrievalPolicy = RetrievalEvidencePolicy(similarityFloor: 0)
        service.sourceCenter = ShowSourceCenter()
        service.sourceCenter.isAppActive = { true }
        service.sourceCenter.announce = { _ in }
        stills = Stills()
        probe = TrailProbe()
    }

    override func tearDown() {
        probe.cleanUp()
        VaultImporter.uninstall(id: Self.vaultId)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        try? FileManager.default.removeItem(at: exports.root)
        try? FileManager.default.removeItem(at: root)
        PolicyEnvelope.clear()
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    @discardableResult
    private func expect(_ title: String?, _ tool: any NativeTool, _ args: [String: Any], _ note: String = "",
                        file: StaticString = #filePath, line: UInt = #line) async -> String {
        let (reply, made) = await probe.run(tool, args, file: file, line: line)
        XCTAssertEqual(made, title, "\(tool.name) \(args) \(note): \(reply.prefix(200))", file: file, line: line)
        return reply
    }

    // MARK: - The vault: one invented book, two invented machines, the example chains

    private func startVaultJob() async throws {
        let dir = root.appendingPathComponent("vault", isDirectory: true)
        _ = try TableFixtures.write(
            TableFixtures.pdf([TableFixtures.prosePage(), TableFixtureLayouts.simpleGrid(printed: "12"),
                               TableFixtureLayouts.twoLevelHeader(), TableFixtureLayouts.unitsInHeader(),
                               TableFixtureLayouts.groupingBands(), TableFixtureLayouts.captionOverProse()]),
            named: "a.pdf", in: dir.appendingPathComponent("documents", isDirectory: true))
        let manifest = VaultManifest(
            id: Self.vaultId, name: "Field Trail Test", version: "1.0.0",
            files: ["safety.md", "models.md", "chains.md"], proceduresDir: nil, documentsDir: "documents",
            documents: [VaultDocument(file: "a.pdf", title: F.book)],
            gating: .init(iap: "enterprise"), promptRules: ["Never fabricate.", "Cite the source."])
        try JSONEncoder().encode(manifest).write(to: dir.appendingPathComponent("manifest.json"))
        for (name, text) in [("safety.md", "# Safety\n\nIsolate before work."),
                             ("models.md", "# Models\n\n## QZ-4417\n\nInvented loft unit.\n\n## QZ-5520\n\nInvented wall unit.\n"),
                             ("chains.md", RuleChainFixtures.chainsMarkdown)] {
            try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let report = try VaultImporter.installReporting(from: dir)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        _ = try await VaultImporter.syncDocuments(manifest: report.manifest, into: store)
        _ = try service.startSession(vaultId: Self.vaultId, assetId: nil, jobReference: "1042")
    }

    // MARK: - rule_chain

    private func chainTool(said: String? = nil) -> RuleChainTool {
        RuleChainTool(documentStore: store, sessionService: service, settings: { DeliverySettings() }, exports: exports,
                      currentUtterance: { said }, previousReply: { nil }, previousUtterance: { nil }, currentTurn: { nil })
    }

    func testAChainThatDidNotMoveSaysSo() async throws {
        await expect("Didn't start a rule chain", chainTool(), ["action": "start", "chain": "Voltage drop on a run"], "no job")
        try await startVaultJob()
        await expect("Didn't start a rule chain", chainTool(), ["action": "start"], "none named")
        await expect("Didn't start a rule chain", chainTool(said: "what's the drop on thirty metres"),
                     ["action": "start", "chain": "Voltage drop on a run"], "not asked for")
        await expect("Didn't answer a rule chain's question", chainTool(), ["action": "answer", "value": "12"], "none is running")
        await expect("Didn't stop a rule chain", chainTool(), ["action": "stop"], "none is running")
        await expect("Didn't stop a rule chain", chainTool(), ["action": "cancel"], "none is running")
        await expect("Didn't keep a rule chain", chainTool(), ["action": "keep"], "nothing to keep")
        await expect("Didn't keep a rule chain", chainTool(), ["action": "save"], "nothing to keep")
        await expect("Didn't prepare the kept rule chains", chainTool(), ["action": "share"], "none kept")
        await expect("Didn't change a rule chain", chainTool(), ["action": "wander"])
        await expect("Didn't change a rule chain", chainTool(), [:])
        for action in ["list", "status"] { await expect(nil, chainTool(), ["action": action]) }
        XCTAssertNil(service.activeChain)
    }

    func testARunningChainsCallsAreTitledForWhatHappened() async throws {
        try await startVaultJob()
        let tool = chainTool()
        let start: [String: Any] = ["action": "start", "chain": "Voltage drop on a run"]
        await expect("Started a rule chain", tool, start)
        await expect("Didn't start a rule chain", tool, start, "it was already running and carries on")
        await expect("Answered a rule chain's question", tool,
                     RuleChainFixtures.answering(["action": "answer", "value": "8"], service))
        let position = service.activeChain?.state.position
        await expect("Didn't answer a rule chain's question", tool,
                     RuleChainFixtures.answering(["action": "answer", "value": "purple"], service))
        XCTAssertEqual(service.activeChain?.state.position, position)
        await expect("Stopped a rule chain", tool, ["action": "stop"])
        await expect("Started a rule chain", tool, start)
        await expect("Stopped a rule chain", tool, ["action": "cancel"])
    }

    // MARK: - propose_chain, then keep and share

    func testAProposedChainFromReadBackToShare() async throws {
        let tool = ProposeChainTool(documentStore: store, sessionService: service)
        let proposal: [String: Any] = ["action": "propose", "chain": F.steps, "name": F.name,
                                       "answers": F.answers, "sources": F.sources]
        await expect("Didn't propose a rule chain", tool, proposal, "no job is open")
        try await startVaultJob()
        await expect("Didn't propose a rule chain", tool, ["action": "propose"], "no steps")
        await expect("Didn't propose a rule chain", tool, proposal, "nothing was retrieved to cite")
        await expect("Didn't change a step of a proposed rule chain", tool, ["action": "change", "step": 2, "text": F.askAmbient])
        for action in ["withdraw", "stop", "cancel"] {
            await expect("Didn't withdraw a proposed rule chain", tool, ["action": action])
        }
        XCTAssertNil(service.pendingProposal)

        let documentId = try XCTUnwrap(store.list(namespace: DocumentStore.vaultNamespace(Self.vaultId)).first?.id)
        service.sourceCenter.noteLookup(F.retrieved(documentId: documentId), sessionId: service.activeSession?.id)
        await expect("Proposed a rule chain", tool, proposal)
        await expect(nil, tool, ["action": "show"])
        await expect(nil, tool, ["action": "status"])
        await expect("Didn't change a step of a proposed rule chain", tool, ["action": "change"], "no step named")
        await expect("Changed a step of a proposed rule chain", tool, ["action": "change", "step": 2, "text": F.askAmbient])
        await expect("Withdrew a proposed rule chain", tool, ["action": "cancel"])
        await expect("Proposed a rule chain", tool, proposal)
        await expect("Changed a step of a proposed rule chain", tool, ["action": "change", "step": 2, "text": F.askAmbient])

        let chain = chainTool()
        await expect("Started a rule chain", chain, ["action": "start", "chain": F.name])
        for answer in ["32", "14", "5", "2"] {
            await expect("Answered a rule chain's question", chain,
                         RuleChainFixtures.answering(["action": "answer", "value": answer], service), answer)
        }
        await expect("Kept a rule chain on this phone", chain, ["action": "keep"])
        // The file waits for the technician's own Send, so it was never shared by this call.
        await expect("Prepared the kept rule chains for you to share", chain, ["action": "share"])
    }

    // MARK: - escalate_to_expert

    private func withExperts(_ experts: [EscalationContact], placement: Placement,
                             _ body: (EscalationCoordinator) async throws -> Void) async rethrows {
        let coordinator = EscalationCoordinator.shared
        coordinator.reset()
        coordinator.notifier = StubExpertNotifier()
        coordinator.bridge = PendingExpertBridge()
        coordinator.sessionService = service
        coordinator.placement = placement
        coordinator.callMonitor = ExpertCallMonitor(record: { _ in }, audio: ExpertCallAudioCoordinator())
        let suite = "FieldChainAndCameraTrailTests-\(UUID().uuidString)"
        let list = ExpertListStore(defaults: UserDefaults(suiteName: suite)!, profileList: { nil })
        list.setDeviceOwnerExperts(experts)
        coordinator.expertList = list
        defer {
            coordinator.reset()
            coordinator.notifier = StubExpertNotifier()
            coordinator.bridge = PendingExpertBridge()
            coordinator.sessionService = .shared
            coordinator.placement = SystemCallPlacement()
            coordinator.expertList = .shared
            coordinator.sends = nil
            let shared = EscalationCoordinator.shared
            coordinator.callMonitor = ExpertCallMonitor(record: { [weak shared] in shared?.recordSeen($0) })
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        try await body(coordinator)
    }

    func testARequestForAnExpertIsLoggedNotJoined() async throws {
        let tool = EscalateToExpertTool()
        try await withExperts([], placement: Placement()) { coordinator in
            await expect("Didn't request an expert", tool, ["action": "request"], "no job is open")
            _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
            await expect(nil, tool, ["action": "status"])
            await expect("Didn't cancel a request for an expert", tool, ["action": "cancel"], "none was made")
            await expect("Didn't resolve a request for an expert", tool, ["action": "resolve"], "none was made")
            await expect("Didn't open a call to an expert", tool, ["action": "call", "expert_name": "Alex"], "none are listed")
            await expect("Didn't request an expert", tool, ["action": "wander"])

            await expect("Logged a request for an expert", tool, ["action": "request", "reason": "Readings disagree"])
            XCTAssertEqual(service.activeSession?.escalations.count, 1)
            await expect("Resolved a request for an expert", tool, ["action": "resolve"])
            await expect("Didn't resolve a request for an expert", tool, ["action": "resolve"], "nothing is left to resolve")
            await expect("Logged a request for an expert", tool, ["action": "escalate"])
            await expect("Cancelled a request for an expert", tool, ["action": "cancel"])

            // The request is on the job even though nobody could be reached.
            coordinator.notifier = UnreachablePool()
            await expect("Logged a request for an expert", tool, ["action": "request"])
            XCTAssertEqual(service.activeSession?.escalations.count, 3)
        }
    }

    func testAnOfferedExpertIsNotCalledAndACallIsOnlyOpened() async throws {
        let tool = EscalateToExpertTool()
        let alex = EscalationContact(id: "alex", name: "Alex Example", phone: "+1 555 0100", specialties: ["chiller"], kind: .staff)
        let placement = Placement()
        try await withExperts([alex], placement: placement) { _ in
            _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
            await expect(nil, tool, ["action": "request", "specialty": "chiller"], "an offer is a question")
            await expect("Didn't open a call to an expert", tool, ["action": "call", "expert_name": "Nobody Known"])
            placement.accepts = false
            await expect("Didn't open a call to an expert", tool, ["action": "call", "expert_name": "Alex"])
            XCTAssertEqual(service.activeSession?.escalations.count, 0)
            placement.accepts = true
            await expect("Opened a call to an expert for you to make", tool, ["action": "call", "expert_name": "Alex"])
            await expect("Didn't prepare a job handover", tool, ["action": "send", "expert_name": "Alex"], "no sheet to put it on")
            await expect("Didn't open a job handover", tool, ["action": "send_it"], "none is waiting")
        }
    }

    // MARK: - photo_log

    func testAPhotoIsLoggedOnlyWhenItIsOnTheJob() async throws {
        let tool = PhotoLogTool(cameraService: stills, jobEvidence: service)
        let not = "Didn't log a photo"
        await expect(not, tool, [:], "no job is open")
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        await expect(not, tool, [:], "no picture came")
        XCTAssertEqual(service.activeSession?.media.count, 0)
        stills.show()
        await PhotoLogTool.$existingVoicePhoto.withValue("Already logged.") {
            await expect(not, tool, [:], "the app had taken it, so this call logged nothing")
        }
        await expect("Logged a photo for you", tool, [:])
        XCTAssertEqual(service.activeSession?.media.count, 1)
    }

    // MARK: - refrigerant_gauges

    private func gauges(active: Bool = true, card: [String: Any]?) -> RefrigerantGaugeTool {
        let vision = StructuredVisionService()
        let registry = AssessmentSchemaRegistry()
        registry.register(InstrumentReadingSchema())
        vision.registry = registry
        vision.disclosureLedger = AIDisclosureLedger()
        vision.analyze = { _, _, _, _, _ in card }
        return RefrigerantGaugeTool(cameraService: stills, recorder: service,
                                    assess: { try await vision.assess(kind: "instrument_reading", imageData: $0, note: nil) },
                                    units: { .imperial }, fieldAssistActive: { active })
    }

    func testTheGaugesAreReadOnlyWhenAPictureWasRead() async throws {
        let card: [String: Any] = [
            "readings": [["quantity": "pressure", "instrument": "analog manifold", "value": 118, "unit": "psig",
                          "confidence": 0.92, "label": "LOW", "color": "blue", "region": [0.1, 0.3, 0.3, 0.4]],
                         ["quantity": "temperature", "instrument": "clamp probe", "value": 50, "unit": "°F",
                          "confidence": 0.9, "label": "SUCTION"]],
            "summary": "Low side 118 psig, suction clamp 50 °F.", "confidence": 0.9]
        let args: [String: Any] = ["calculation": "superheat", "refrigerant": "R410A"]
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        await expect("Didn't read the gauges", gauges(active: false, card: card), args, "Field Assist is off")
        await expect("Didn't read the gauges", gauges(card: card), args, "no picture came")
        stills.show()
        await expect("Didn't read the gauges", gauges(card: nil), args, "the reading failed")
        await expect("Didn't read the gauges", gauges(card: ["readings": [[String: Any]](), "summary": "No gauge in view.",
                                                             "confidence": 0.9]), args, "no gauge in the picture")
        await expect("Read the gauges for you", gauges(card: card), args)
    }

    // MARK: - scan_assist

    func testScanRemindersAreTitledForWhatTheyAreDoing() async throws {
        let suite = "FieldTrailScan-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scan = ScanAssistService(store: ScanAssistSettingsStore(defaults: defaults), clock: { 0 })
        scan.sleeper = { _ in }
        scan.configure(speech: FakeScanAssistSpeech())
        defer { scan.stop() }
        var tool = ScanAssistTool()
        tool.serviceProvider = { scan }

        await expect("Didn't start a scan", tool, ["action": "start"], "no side was chosen")
        await expect("Didn't start a scan", tool, ["action": "set_side"], "no side was named")
        await expect("Didn't pause a scan", tool, ["action": "pause"], "none are running")
        await expect("Didn't resume a scan", tool, ["action": "resume"], "none are paused")
        await expect("Didn't finish a scan", tool, ["action": "stop"], "none are running")
        await expect("Didn't change a scan", tool, ["action": "wander"])
        await expect(nil, tool, [:], "no action asks for the status")
        await expect("Started a scan", tool, ["action": "set_side", "side": "left"])
        XCTAssertEqual(scan.state, .running)
        await expect("Paused a scan", tool, ["action": "pause"])
        await expect("Resumed a scan", tool, ["action": "resume"])
        await expect("Finished a scan", tool, ["action": "stop"])
    }

    // MARK: - manual_lookup

    /// A search is a read. Only one that read a label with the camera has anything to show.
    func testAManualSearchMakesARowOnlyWhenTheCameraReadSomething() async throws {
        let tool = ManualLookupTool(documentStore: store, cameraService: stills, sessionService: service,
                                    currentUtterance: { nil })
        try await startVaultJob()
        await expect(nil, tool, ["query": "conductor"], "a typed search")
        await expect(nil, tool, ["query": "conductor", "document": "No Such Book"])
        await expect("Didn't read anything with the camera", tool, ["use_camera": true], "no picture came")
        stills.show()
        await expect("Didn't read anything with the camera", tool, [:], "nothing is printed on it")
        stills.show("CONDUCTOR")
        await expect("Looked something up in a manual with the camera", tool, ["use_camera": true])
    }

    // MARK: - equipment_lookup

    func testEquipmentIsRecordedOnlyWhenItWas() async throws {
        let tool = EquipmentLookupTool(cameraService: stills, documentStore: store, sessionService: service)
        await expect(nil, tool, ["query": "QZ-4417"], "no job is open")
        try await startVaultJob()
        await expect(nil, tool, ["query": "E5"], "a typed search")
        await expect("Didn't clear the equipment on the job", tool, ["clear_equipment": true], "none was set")
        await expect("Didn't read anything with the camera", tool, ["use_camera": true], "no picture came")
        stills.show()
        await expect("Didn't read anything with the camera", tool, [:], "nothing is printed on it")
        XCTAssertNil(service.activeEquipment)

        await expect("Recorded the equipment on the job", tool, ["set_equipment": "QZ-4417"])
        await expect(nil, tool, ["query": "QZ-4417"], "the unit the job is already on")
        await expect("Recorded a nameplate detail on the job", tool, ["serial": "INV-0042"])
        await expect("Cleared the equipment on the job", tool, ["clear_equipment": true])
        await expect("Recorded the equipment on the job", tool, ["query": "QZ-5520"], "said in passing")
        await expect("Cleared the equipment on the job", tool, ["clear_equipment": true])

        stills.show("QZ-4417")
        await expect("Identified equipment with the camera", tool, ["use_camera": true])
        XCTAssertNotNil(service.activeEquipment)
        stills.show("SAFETY")
        await expect("Read a label with the camera", tool, ["use_camera": true], "a label that names no machine")
    }

    // MARK: - scan_badge

    func testABadgeThatCouldNotBeReadIsNotScanned() async throws {
        let tool = BadgeScanTool(cameraService: stills, locationService: LocationService())
        await expect("Didn't scan a badge", tool, [:], "no picture came")
        stills.show()
        await expect("Didn't scan a badge", tool, [:], "nothing is printed on it")
    }
}
