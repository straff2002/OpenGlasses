import XCTest
@testable import OpenGlasses

@MainActor
final class FieldContinuityTests: XCTestCase {
    private var root: URL!
    private var service: FieldSessionService!
    private var previousEntitlement: FieldAssistEntitlementProvider!
    private var previousEnabled: Any?

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        previousEnabled = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
        service = FieldSessionService(sessionsRoot: root)
    }

    override func tearDown() {
        service = nil
        try? FileManager.default.removeItem(at: root)
        if let previousEnabled { UserDefaults.standard.set(previousEnabled, forKey: "fieldAssistEnabled") }
        else { UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled") }
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    private func equipment(_ model: String) -> EquipmentIdentity {
        .init(modelToken: model, heading: model, file: "models.md", source: .spoken)
    }

    func testLongConversationKeepsExactReportsAndCorrectionsAfterRestore() throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        service.setEquipment(equipment("MODEL070"))
        service.recordConversationTurn("Voltage reading was 240 volts", sourceID: "reading")
        for n in 0..<100 {
            service.recordConversationTurn("Check \(n): " + String(repeating: "observed ", count: 40), sourceID: "turn-\(n)")
        }
        service.recordConversationTurn("Correction: that was 24 volts, not 240", sourceID: "correction")
        service.recordConversationTurn("Correction: that was 24 volts, not 240", sourceID: "correction")
        let context = try XCTUnwrap(service.continuityContext())
        XCTAssertTrue(context.contains("24 volts, not 240"))
        XCTAssertTrue(context.contains("records omitted"))
        XCTAssertLessThan(context.count, 10_000)
        XCTAssertFalse(context.contains("Voltage reading was 240"))
        let oldHistory: [[String: Any]] = (0..<100).flatMap { n in
            [["role": "user", "content": "Question \(n) " + String(repeating: "old context ", count: 100)],
             ["role": "assistant", "content": "Historical answer \(n)"]]
        }
        let selection = try RequestContextBudget.build(model: "test", instructions: service.promptContext() ?? "",
            history: oldHistory + [["role": "user", "content": "What was the corrected reading?"]],
            tools: nil, protectedStart: oldHistory.count, allowance: 100_000)
        XCTAssertGreaterThan(selection.omittedMessages, 0)
        XCTAssertLessThanOrEqual(selection.estimate.total, 100_000)
        let sent = try XCTUnwrap(selection.body["instructions"] as? String)
        XCTAssertTrue(sent.contains("MODEL070"))
        XCTAssertTrue(sent.contains("24 volts, not 240"))

        let restored = FieldSessionService(sessionsRoot: root)
        XCTAssertEqual(restored.activeEquipment?.modelToken, "MODEL070")
        let recalled = restored.recallContinuity(query: "reading", offset: 0)
        XCTAssertTrue(recalled.contains("Voltage reading was 240 volts"))
        XCTAssertTrue(recalled.contains("continuation"))
        let correction = restored.recallContinuity(query: "correction")
        XCTAssertEqual(correction.components(separatedBy: "Correction: that was").count - 1, 1)
    }

    func testTaskStatusAndSafetySurviveSnapshotWithoutInventingCompletion() throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        let proposed = try service.proposeTask(title: "Check supply", safetyNote: "Isolate before touching terminals", citation: "safety.md")
        let completed = try service.addOperatorTask(title: "Check fuse")
        try service.completeTask(id: completed.id, note: "Fuse continuity good")
        service.recordConversationTurn("Should I replace the board?", sourceID: "question")
        let context = try XCTUnwrap(service.continuityContext())
        XCTAssertTrue(context.contains("status=recommended"))
        XCTAssertTrue(context.contains("status=done"))
        XCTAssertTrue(context.contains("Fuse continuity good"))
        XCTAssertTrue(context.contains("Isolate before touching terminals"))
        XCTAssertEqual(service.task(id: proposed.id)?.status, .recommended)
        XCTAssertEqual(service.activeSession?.tasks.count, 2)
    }

    func testEquipmentSwitchScopesWorkAndProcedureAcrossRestart() throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        service.setEquipment(equipment("MODEL070"))
        _ = try service.addOperatorTask(title: "Old machine fuse")
        _ = service.recordIdentityField(name: "Firmware", value: "old-version", source: .spoken)
        XCTAssertTrue(try XCTUnwrap(service.continuityContext()).contains("old-version"))
        service.recordConversationTurn("Old machine reading: 24 volts", sourceID: "old")
        if let procedure = service.availableProcedureDefinitions().first {
            _ = try service.startProcedure(id: procedure.id)
        }
        service.setEquipment(equipment("MODEL090"))
        XCTAssertNil(service.activeTask)
        XCTAssertNil(service.activeProcedureId)
        XCTAssertFalse(try XCTUnwrap(service.continuityContext()).contains("Old machine"))
        XCTAssertFalse(try XCTUnwrap(service.continuityContext()).contains("old-version"))
        XCTAssertFalse(service.recallContinuity(query: nil).contains("24 volts"))
        let restored = FieldSessionService(sessionsRoot: root)
        XCTAssertNil(restored.activeProcedureId)
        XCTAssertNil(restored.activeTask)
        // The operator task and, when the vault has one, the task the procedure opened on the old
        // unit (Plan GB Decision 1) — both stay on the record, neither is current work.
        let expected = service.availableProcedureDefinitions().isEmpty ? 1 : 2
        XCTAssertEqual(restored.activeSession?.tasks.count, expected, "Old work remains in the durable job record")
    }

    func testCapturedUnitsAndSessionEndIsolation() throws {
        let session = try service.startSession(vaultId: "refrigeration", assetId: nil)
        var record = CaptureRecord(flowId: "meter", sessionId: session.id)
        record.set("supply", value: .number(24, unit: "V"), provenance: .init(method: "voice_number"))
        service.logCaptureRecord(record)
        XCTAssertTrue(try XCTUnwrap(service.continuityContext()).contains("supply=24 V"))
        try service.endSession()
        XCTAssertNil(service.continuityContext())
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        XCTAssertFalse(try XCTUnwrap(service.continuityContext()).contains("24 V"))
    }

    func testOldSessionDecodesAndOversizedReportIsRecoverable() throws {
        let session = try service.startSession(vaultId: "refrigeration", assetId: nil)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any])
        for key in ["continuityScope", "taskEquipmentScopes", "identityEquipmentScopes", "procedureEquipmentScope"] { json.removeValue(forKey: key) }
        let legacy = try JSONDecoder().decode(FieldSession.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(legacy.continuityScope, "initial")
        service.recordConversationTurn("Old value: 240 volts", sourceID: "old")
        service.recordConversationTurn(String(repeating: "x", count: 12_000) + " final reading 24 volts", sourceID: "large")
        XCTAssertFalse(try XCTUnwrap(service.continuityContext()).contains("final reading"))
        XCTAssertFalse(try XCTUnwrap(service.continuityContext()).contains("Old value: 240"), "An oversized correction must not leave its old value looking current")
        XCTAssertTrue(service.recallContinuity(query: "large", offset: 8_000).contains("final reading 24 volts"))
    }

    // MARK: - Saved readings (Plan PD P0)

    func testAReadingFromAPhotoReachesTheModelAndRecall() throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        XCTAssertFalse(try XCTUnwrap(service.continuityContext()).contains("SAVED READINGS"),
                       "a job with no readings renders as before")
        _ = try XCTUnwrap(service.recordInstrumentReading(
            quantity: "suction pressure", value: "118", unit: "psig", method: SpokenReading.instrumentReadingMethod,
            photoId: "p.jpg", refrigerant: "R-410A", refrigerantSource: "nameplate"))
        let expected = "suction pressure 118 psig (R-410A); read from a photo"
        XCTAssertTrue(try XCTUnwrap(service.continuityContext()).contains(expected))
        XCTAssertTrue(try XCTUnwrap(service.promptContext()).contains(expected), "the cloud and live prompt")
        XCTAssertTrue(service.recallContinuity(query: "suction").contains(expected))

        let restored = FieldSessionService(sessionsRoot: root)
        XCTAssertTrue(try XCTUnwrap(restored.continuityContext()).contains(expected))
    }

    func testOnlyTheCorrectedValueIsCurrentAndRecallKeepsBoth() throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        let first = try XCTUnwrap(service.recordReading(quantity: "supply air", value: "140", unit: "°F"))
        _ = try service.correctReading(quantity: "supply air", value: "135", unit: nil).get()
        let context = try XCTUnwrap(service.continuityContext())
        XCTAssertTrue(context.contains("supply air 135 °F"))
        XCTAssertTrue(context.contains("corrected"))
        XCTAssertFalse(context.contains("supply air 140 °F"), "a corrected value never looks current")

        let recalled = service.recallContinuity(query: nil)
        let old = try XCTUnwrap(recalled.range(of: "supply air 140 °F"))
        let new = try XCTUnwrap(recalled.range(of: "supply air 135 °F"))
        XCTAssertLessThan(old.lowerBound, new.lowerBound)
        XCTAssertTrue(recalled.contains("replacing reading \(first.id)"))
    }

    func testReadingsStayWithTheirUnit() throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        service.setEquipment(equipment("MODEL070"))
        _ = service.recordReading(quantity: "supply air", value: "140", unit: "°F")
        XCTAssertTrue(try XCTUnwrap(service.continuityContext()).contains("supply air 140 °F"))
        service.setEquipment(equipment("MODEL090"))
        XCTAssertFalse(try XCTUnwrap(service.continuityContext()).contains("supply air 140 °F"))
        XCTAssertFalse(service.recallContinuity(query: nil).contains("supply air 140 °F"))
    }

    func testManyReadingsAreBoundedNewestKept() throws {
        var session = try service.startSession(vaultId: "refrigeration", assetId: nil)
        session.spokenReadings = (0..<200).map {
            SpokenReading(quantity: "point \($0)", value: "\($0)", unit: "V", unitScope: session.continuityScope)
        }
        let lines = FieldSessionContextSnapshot.readingLines(session: session)
        XCTAssertLessThanOrEqual(lines.dropFirst().reduce(0) { $0 + $1.count + 1 },
                                 FieldSessionContextSnapshot.readingsCharacterLimit)
        XCTAssertTrue(try XCTUnwrap(lines.last).contains("point 199 199 V"))
        XCTAssertFalse(lines.contains { $0.contains("point 0 0 V") })
        XCTAssertTrue(lines[0].contains("older not listed"))
    }

    func testARuleChainIsRecalledButNotListedAsAReading() throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        _ = try XCTUnwrap(service.recordChainReading(chain: "wire size", readBack: "Step 1: 40 A"))
        XCTAssertFalse(try XCTUnwrap(service.continuityContext()).contains("SAVED READINGS"))
        XCTAssertTrue(service.recallContinuity(query: "wire size").contains("Step 1: 40 A"))
    }
}

final class ManualContextBudgetTests: XCTestCase {
    private func passage(_ index: Int, text: String) -> VaultRetriever.Passage {
        .init(documentId: "manual", documentName: "Service Manual", chunkIndex: index, text: text,
              page: 12, section: "Supply", similarity: 0.9, score: 0.9, matchedTokens: ["supply"])
    }

    func testCompletePassagesRetainUnitsAndCitationsAndStateOmissions() {
        let evidence = passage(0, text: "Supply | Volts\nControl | 24 V\nIsolate before inspection.")
        let huge = passage(1, text: String(repeating: "Oversized other section ", count: 1_000))
        let block = VaultRetriever.promptBlock(.sufficient([evidence, huge, evidence]), characterLimit: 1_000)
        XCTAssertTrue(block.contains(evidence.text))
        XCTAssertTrue(block.contains("Source: Service Manual, page 12"))
        XCTAssertFalse(block.contains("Oversized other section"))
        XCTAssertTrue(block.contains("2 manual passages omitted"))
        let tool = VaultRetriever.toolResult(.sufficient([huge]), query: "supply")
        XCTAssertTrue(tool.contains("could not fit as complete passages"))
        XCTAssertFalse(tool.contains("Oversized other section"))
    }

    func testCoreBudgetKeepsSafetyAndRulesAndReferencesOmittedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = VaultManifest(id: "budget", name: "Budget", version: "1", files: ["reference.md", "safety.md"], promptRules: ["Never guess."])
        let store = VaultStore(manifest: manifest, bundleRoot: nil, overlayRoot: root)
        try store.write("reference.md", contents: String(repeating: "Reference detail ", count: 1_000))
        try store.write("safety.md", contents: "Isolate power before touching terminals.")
        let prompt = try XCTUnwrap(VaultPromptBuilder.promptContext(for: store, referenceByteLimit: 100))
        XCTAssertTrue(prompt.contains("Never guess."))
        XCTAssertTrue(prompt.contains("Isolate power before touching terminals."))
        XCTAssertTrue(prompt.contains("references omitted by the context budget: reference.md"))
        XCTAssertFalse(prompt.contains("Reference detail"))
        XCTAssertTrue(try XCTUnwrap(store.read("reference.md")).contains("Reference detail"))
    }

    func testCoreOverflowKeepsTheMatchingSectionWithItsScopeAndUnits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = VaultManifest(id: "budget", name: "Budget", version: "1",
                                     files: ["other.md", "reference.md", "safety.md"], promptRules: ["Never guess."])
        let store = VaultStore(manifest: manifest, bundleRoot: nil, overlayRoot: root)
        let safety = "Isolate power before inspection."
        let section = "## Unit A\n### E5\nReading | Units\n24 | V\nApply to Unit A only."
        let reference = "## E50\nOther code only.\n\n\(section)\n\n## Appendix\n" + String(repeating: "資料", count: 2_000)
        try store.write("safety.md", contents: safety)
        try store.write("reference.md", contents: reference)
        try store.write("other.md", contents: String(repeating: "Unrelated ", count: 8))
        let prompt = try XCTUnwrap(VaultPromptBuilder.promptContext(for: store, referenceByteLimit: 130, turn: "What about E5?"))
        XCTAssertTrue(prompt.contains(safety))
        XCTAssertTrue(prompt.contains("Never guess."))
        XCTAssertTrue(prompt.contains("=== reference.md (selected sections) ===\n\(section)"), prompt)
        XCTAssertTrue(prompt.contains("Use equipment_lookup"))
        XCTAssertFalse(prompt.contains("Other code only."))
        XCTAssertFalse(prompt.contains("Unrelated"))
        XCTAssertEqual(store.read("reference.md"), reference)

        let fullPrompt = try XCTUnwrap(VaultPromptBuilder.promptContext(for: store, referenceByteLimit: 20_000, turn: "E5"))
        XCTAssertTrue(fullPrompt.contains(reference))
        XCTAssertFalse(fullPrompt.contains("selected sections"))
    }
}
