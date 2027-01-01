import XCTest
@testable import OpenGlasses

/// Comprehensive tests for Medical Compliance features.
///
/// Covers: HIPAA config toggles, tool filtering, audit logging, file protection,
/// data retention, cloud sync guards, export service, encryption, and toggle interactions.
@MainActor
final class MedicalComplianceTests: XCTestCase {

    // All UserDefaults keys touched by these tests
    private let testKeys = [
        "hipaaMode", "hipaaRetentionDays", "hipaaLocalOnly",
        "autoExportEnabled", "defaultExportFormat",
        "conversationEncryptionEnabled", "fhirConfig",
        "fhirServerConfiguration", "fhirSecretsMigratedVersion",
        // Tool enable keys that might interfere
        "disabledTools",
    ]

    private var hipaaService: HIPAAComplianceService!
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        for key in testKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        hipaaService = HIPAAComplianceService()
        // The audit log persists across instances (and runs), so clear it for test isolation.
        hipaaService.clearAuditLog(authorization: .granted)

        // Create a temp directory for file-based tests
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MedicalComplianceTests_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        hipaaService?.clearAuditLog(authorization: .granted)
        for key in testKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // Clean up temp directory
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    // MARK: - Config Defaults

    func testHipaaModeDefaultsToFalse() {
        XCTAssertFalse(Config.hipaaMode)
    }

    func testHipaaRetentionDaysDefaultsTo90() {
        // When not set, should default to 90
        XCTAssertEqual(Config.hipaaRetentionDays, 90)
    }

    func testHipaaLocalOnlyDefaultsToFalse() {
        XCTAssertFalse(Config.hipaaLocalOnly)
    }

    func testAutoExportDefaultsToFalse() {
        XCTAssertFalse(Config.autoExportEnabled)
    }

    func testDefaultExportFormatIsPlainText() {
        XCTAssertEqual(Config.defaultExportFormat, .plainText)
    }

    func testHipaaDisabledToolsContainsExpectedTools() {
        // reading_session: passive camera OCR of whatever is in front of the wearer — a "book"
        // can be a patient chart (Plan BT review remediation).
        // team_learning: a clinical site's "learning" is a patient note (Plan FP P1).
        // manual_capture: photographed pages must not become clinical capture records (Plan IF).
        let expected: Set<String> = ["web_search", "send_message", "send_via", "openclaw_skills",
                                     "reading_session", "team_learning", "manual_capture",
                                     // build_addon: research, documentation pages and a test call are egress.
                                     "build_addon",
                                     // memory_rewind: a rolling buffer of the room's audio can hold a patient's words.
                                     "memory_rewind",
                                     // product_lookup: web_search's search, and a photo sent to read a label.
                                     "product_lookup",
                                     // price_watch: the same search, repeated for as long as a watch runs.
                                     "price_watch",
                                     // send_picture: a photo of a patient would leave for an outside agent.
                                     "send_picture",
                                     // spoken_notification: a message's words can name a patient.
                                     "spoken_notification"]
        XCTAssertEqual(Config.hipaaDisabledTools, expected)
    }

    // MARK: - Config Toggle Persistence

    func testHipaaModeTogglePersists() {
        Config.hipaaMode = true
        XCTAssertTrue(Config.hipaaMode)

        Config.hipaaMode = false
        XCTAssertFalse(Config.hipaaMode)
    }

    func testRetentionDaysPersists() {
        Config.hipaaRetentionDays = 30
        XCTAssertEqual(Config.hipaaRetentionDays, 30)

        Config.hipaaRetentionDays = 365
        XCTAssertEqual(Config.hipaaRetentionDays, 365)
    }

    func testRetentionDaysZeroMeansNoPurge() {
        Config.hipaaRetentionDays = 0
        XCTAssertEqual(Config.hipaaRetentionDays, 0)
    }

    func testExportFormatPersists() {
        Config.defaultExportFormat = .pdf
        XCTAssertEqual(Config.defaultExportFormat, .pdf)

        Config.defaultExportFormat = .fhirJson
        XCTAssertEqual(Config.defaultExportFormat, .fhirJson)

        Config.defaultExportFormat = .hl7
        XCTAssertEqual(Config.defaultExportFormat, .hl7)
    }

    // MARK: - Tool Filtering (HIPAA Mode)

    func testToolRegistryBlocksDisabledToolsInHipaaMode() {
        Config.hipaaMode = true
        let registry = NativeToolRegistry(locationService: LocationService())

        for toolName in Config.hipaaDisabledTools {
            XCTAssertNil(registry.tool(named: toolName),
                         "Tool '\(toolName)' should be blocked in HIPAA mode")
        }
    }

    func testToolRegistryAllowsDisabledToolsWhenHipaaOff() {
        Config.hipaaMode = false
        let registry = NativeToolRegistry(locationService: LocationService())

        // web_search should be available when HIPAA is off
        XCTAssertNotNil(registry.tool(named: "web_search"),
                        "web_search should be available when HIPAA is off")
    }

    func testToolNamesExcludesDisabledToolsInHipaaMode() {
        Config.hipaaMode = true
        let registry = NativeToolRegistry(locationService: LocationService())
        let names = registry.toolNames

        for toolName in Config.hipaaDisabledTools {
            XCTAssertFalse(names.contains(toolName),
                           "toolNames should not contain '\(toolName)' in HIPAA mode")
        }
    }

    func testToolNamesIncludesAllToolsWhenHipaaOff() {
        Config.hipaaMode = false
        let registry = NativeToolRegistry(locationService: LocationService())
        let names = registry.toolNames

        // At minimum, these core tools should be present
        XCTAssertTrue(names.contains("web_search"))
        XCTAssertTrue(names.contains("send_message"))
    }

    func testNonDisabledToolsStillWorkInHipaaMode() {
        Config.hipaaMode = true
        let registry = NativeToolRegistry(locationService: LocationService())

        // These tools should NOT be blocked by HIPAA (use the tools' actual registered names).
        let safeTools = ["get_weather", "calculate", "set_timer", "save_note", "device_info"]
        for toolName in safeTools {
            XCTAssertNotNil(registry.tool(named: toolName),
                            "Tool '\(toolName)' should still work in HIPAA mode")
        }
    }

    func testTogglingHipaaModeChangesToolAvailability() {
        let registry = NativeToolRegistry(locationService: LocationService())

        // Off → web_search available
        Config.hipaaMode = false
        XCTAssertNotNil(registry.tool(named: "web_search"))

        // On → web_search blocked
        Config.hipaaMode = true
        XCTAssertNil(registry.tool(named: "web_search"))

        // Off again → web_search restored
        Config.hipaaMode = false
        XCTAssertNotNil(registry.tool(named: "web_search"))
    }

    // MARK: - Audit Logging

    func testAuditLogRecordsEntriesWhenHipaaOn() {
        Config.hipaaMode = true
        hipaaService.log(action: "TEST_ACTION", detail: "Test detail")

        XCTAssertEqual(hipaaService.auditLog.count, 1)
        XCTAssertEqual(hipaaService.auditLog.first?.action, "TEST_ACTION")
        // W05.2: the caller's detail string never reaches storage — only its fingerprint does.
        XCTAssertEqual(hipaaService.auditLog.first?.kind, .legacy)
        XCTAssertEqual(hipaaService.auditLog.first?.detailFingerprint,
                       AuditFingerprint.of("Test detail"))
    }

    func testAuditLogIgnoredWhenHipaaOff() {
        Config.hipaaMode = false
        hipaaService.log(action: "SHOULD_NOT_APPEAR", detail: "ignored")

        XCTAssertTrue(hipaaService.auditLog.isEmpty,
                      "Audit log should not record entries when HIPAA mode is off")
    }

    func testAuditLogHasTimestamp() {
        Config.hipaaMode = true
        let before = Date()
        hipaaService.log(action: "TIMED", detail: "check timestamp")
        let after = Date()

        let entry = hipaaService.auditLog.first!
        // Event times are truncated to milliseconds so the stored, exported and digested forms
        // agree, so the window is widened by one tick at each end.
        XCTAssertGreaterThanOrEqual(entry.at, before.addingTimeInterval(-0.001))
        XCTAssertLessThanOrEqual(entry.at, after.addingTimeInterval(0.001))
    }

    func testAuditLogTrimsToMaxEntries() throws {
        Config.hipaaMode = true

        // 1,050 entries in all. Each `log` encodes and saves the whole log, so writing every one
        // here cost about half a million event encodings and most of a minute on CI. The first
        // 990 are the log as those writes would have left it, chained and checkpointed, built
        // the way `log(action:detail:)` builds them; the last 60 go through `log`, and the trim
        // runs on the 50 that take the log past 1,000.
        let earlier = AuditChain.rebuild((0..<990).map { i -> AuditEvent in
            let action = "BULK_\(i)"
            let mapped = HIPAAComplianceService.mapping(forLegacyAction: action)
            return AuditEvent(kind: mapped.kind, targetClass: mapped.target, result: mapped.result,
                              action: action, detail: "entry \(i)")
        })
        let store = MemoryAuditLogStore()
        store.stored = try JSONEncoder().encode(earlier)
        let checkpoints = InMemoryAuditCheckpointStore()
        let head = try XCTUnwrap(earlier.last)
        checkpoints.plant(sequence: head.sequence, headDigest: head.digest)
        let service = HIPAAComplianceService(store: store, checkpoints: checkpoints)
        XCTAssertEqual(service.auditLog.count, 990, "the earlier entries loaded as they were")
        XCTAssertEqual(service.auditLog.first?.action, "BULK_0")

        for i in 990..<1050 {
            XCTAssertTrue(service.log(action: "BULK_\(i)", detail: "entry \(i)"))
        }

        XCTAssertLessThanOrEqual(service.auditLog.count, 1000,
                                  "Audit log should trim to max 1000 entries")
        // Most recent entries should be kept
        XCTAssertEqual(service.auditLog.last?.action, "BULK_1049")
    }

    func testAuditLogExportContainsAllEntries() {
        Config.hipaaMode = true
        hipaaService.log(action: "EXPORT_TEST_1", detail: "first")
        hipaaService.log(action: "EXPORT_TEST_2", detail: "second")

        let export = hipaaService.exportAuditLog()
        let document = try! JSONDecoder().decode(AuditLogExportDocument.self,
                                                 from: Data(export.utf8))
        XCTAssertEqual(document.entryCount, 2)
        XCTAssertEqual(document.events.map(\.event.action), ["EXPORT_TEST_1", "EXPORT_TEST_2"])
        XCTAssertEqual(document.schema, AuditLogExportDocument.schemaSigningDomain)
    }

    func testClearAuditLogEmptiesLog() {
        Config.hipaaMode = true
        hipaaService.log(action: "BEFORE_CLEAR", detail: "should go away")
        XCTAssertFalse(hipaaService.auditLog.isEmpty)

        XCTAssertEqual(hipaaService.clearAuditLog(authorization: .granted), .cleared)
        XCTAssertEqual(hipaaService.auditLog.count, 1)
        XCTAssertEqual(hipaaService.auditLog.first?.action, "AUDIT_LOG_CLEARED",
                       "clearing history must retain the event which explains the deletion")
        XCTAssertFalse(hipaaService.auditLog.contains { $0.action == "BEFORE_CLEAR" })
    }

    func testDisablingComplianceModeRetainsItsAuditEvent() {
        hipaaService.setMode(true)
        hipaaService.setMode(false)

        XCTAssertFalse(Config.hipaaMode)
        XCTAssertEqual(hipaaService.auditLog.suffix(2).map(\.action),
                       ["COMPLIANCE_ENABLED", "COMPLIANCE_DISABLED"])

        let reloaded = HIPAAComplianceService()
        XCTAssertTrue(reloaded.auditLog.contains { $0.action == "COMPLIANCE_DISABLED" },
                      "the transition that stops collection must survive a restart")
    }

    // MARK: - File Protection

    func testProtectFileSkipsWhenHipaaOff() {
        Config.hipaaMode = false
        let fileURL = tempDir.appendingPathComponent("unprotected.txt")
        try! "test data".write(to: fileURL, atomically: true, encoding: .utf8)

        hipaaService.protectFile(at: fileURL)

        // File should NOT have backup exclusion set (default is false/nil)
        let values = try? fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        // When HIPAA is off, we don't modify the file
        XCTAssertNotEqual(values?.isExcludedFromBackup, true)
    }

    func testProtectFileSetsAttributesWhenHipaaOn() {
        Config.hipaaMode = true
        let fileURL = tempDir.appendingPathComponent("protected.txt")
        try! "sensitive data".write(to: fileURL, atomically: true, encoding: .utf8)

        hipaaService.protectFile(at: fileURL)

        // Check backup exclusion
        let values = try? fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values?.isExcludedFromBackup, true,
                       "Protected file should be excluded from iCloud backup")

        // Check file protection (NSFileProtectionComplete). Data protection isn't enforced on the
        // simulator, so the attribute isn't readable there — verify it only on device.
        #if !targetEnvironment(simulator)
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let protection = attrs?[.protectionKey] as? FileProtectionType
        XCTAssertEqual(protection, .complete,
                       "Protected file should use NSFileProtectionComplete")
        #endif
    }

    func testProtectDirectoryProtectsAllFiles() {
        Config.hipaaMode = true
        let dir = tempDir.appendingPathComponent("protected_dir")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Create several files
        for i in 0..<3 {
            let file = dir.appendingPathComponent("file_\(i).txt")
            try! "data \(i)".write(to: file, atomically: true, encoding: .utf8)
        }

        hipaaService.protectDirectory(at: dir)

        // All files should be protected
        let contents = try! FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        for fileURL in contents {
            let values = try? fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
            XCTAssertEqual(values?.isExcludedFromBackup, true,
                           "\(fileURL.lastPathComponent) should be excluded from backup")
        }
    }

    // MARK: - Deletion

    func testDeleteFileRemovesFile() {
        Config.hipaaMode = true
        let fileURL = tempDir.appendingPathComponent("to_delete.txt")
        try! "secret data".write(to: fileURL, atomically: true, encoding: .utf8)

        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        hipaaService.deleteFile(at: fileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path),
                        "File should be removed after deletion")
    }

    func testDeleteFileLogsAction() {
        Config.hipaaMode = true
        let fileURL = tempDir.appendingPathComponent("logged_delete.txt")
        try! "data".write(to: fileURL, atomically: true, encoding: .utf8)

        hipaaService.deleteFile(at: fileURL)

        let deleteEntries = hipaaService.auditLog.filter { $0.action == "SECURE_DELETE" }
        XCTAssertFalse(deleteEntries.isEmpty, "Deletion should be logged in audit")
        // The filename is carried as a fingerprint, not as text.
        XCTAssertEqual(deleteEntries.first!.subjectDigest,
                       AuditFingerprint.of("logged_delete.txt"))
    }

    func testDeleteFileHandlesMissingFileGracefully() {
        Config.hipaaMode = true
        let missing = tempDir.appendingPathComponent("nonexistent.txt")

        // Should not crash
        XCTAssertTrue(hipaaService.deleteFile(at: missing))
    }

    // MARK: - Data Retention / Auto-Purge

    func testRetentionPolicySkipsWhenHipaaOff() {
        Config.hipaaMode = false
        Config.hipaaRetentionDays = 1

        // Create an "old" file
        let oldFile = tempDir.appendingPathComponent("Transcripts")
        try? FileManager.default.createDirectory(at: oldFile, withIntermediateDirectories: true)
        let file = oldFile.appendingPathComponent("old_transcript.txt")
        try! "old data".write(to: file, atomically: true, encoding: .utf8)

        hipaaService.enforceRetentionPolicy()

        // File should still exist — purge skipped
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testRetentionPolicySkipsWhenDaysIsZero() {
        Config.hipaaMode = true
        Config.hipaaRetentionDays = 0

        hipaaService.enforceRetentionPolicy()

        // No purge should occur (0 = manual only)
        let purgeEntries = hipaaService.auditLog.filter { $0.action == "AUTO_PURGE" }
        XCTAssertTrue(purgeEntries.isEmpty, "No auto-purge when retention days is 0")
    }

    // MARK: - Cloud Sync Guards (SemanticMemoryStore)

    func testSemanticMemoryStoreBlocksGatewaySyncInHipaaMode() async {
        Config.hipaaMode = true
        let memoryStore = SemanticMemoryStore()

        // Local memory must still work in HIPAA mode (on-device storage is allowed).
        memoryStore.remember("test_key", value: "test_value")
        XCTAssertTrue(memoryStore.memories.keys.contains("test_key"),
                      "Local memory should still work in HIPAA mode")

        // The PHI guard: pulling from the external gateway is a no-op in HIPAA mode, so the
        // gateway cache stays empty (even were a bridge connected).
        await memoryStore.syncFromGateway(query: "anything")
        XCTAssertTrue(memoryStore.gatewayMemories.isEmpty,
                      "HIPAA mode must block external gateway memory access")
    }

    // MARK: - Medical Export Service

    /// Isolated export service: its own preferences suite, in-memory protected stores, and its
    /// own export root, so nothing here touches the shared singletons or the app container.
    private func makeExportHarness() -> (service: MedicalExportService,
                                         store: FHIRConfigurationStore,
                                         secrets: InMemoryFHIRSecretStore,
                                         root: URL) {
        let suite = UserDefaults(suiteName: "MedicalComplianceTests.\(UUID().uuidString)")!
        let secrets = InMemoryFHIRSecretStore()
        let store = FHIRConfigurationStore(defaults: suite, credentials: secrets, contexts: secrets)
        let root = tempDir.appendingPathComponent("exports_\(UUID().uuidString)")
        let service = MedicalExportService(
            configurationStore: store,
            leases: MedicalExportLeaseCoordinator(store: MedicalExportFileStore(root: root))
        )
        return (service, store, secrets, root)
    }

    func testPublicConfigurationPersistsWithoutSecrets() throws {
        let harness = makeExportHarness()
        var config = harness.store.configuration
        config.baseURL = "https://fhir.example.com/r4"
        config.platformType = MedicalPlatform.epic.rawValue
        harness.store.save(config)
        try harness.store.storeCredential(FHIRCredential(bearerToken: "test-token-123"))
        try harness.store.storePrivateContext(
            FHIRPrivateContext(patientID: "patient-001", practitionerID: "dr-smith")
        )

        let loaded = harness.store.configuration
        XCTAssertEqual(loaded.baseURL, "https://fhir.example.com/r4")
        XCTAssertEqual(loaded.platform, .epic)
        XCTAssertEqual(loaded.serverID, config.serverID, "server id must be stable across saves")
        XCTAssertEqual(try harness.store.loadCredential().bearerToken, "test-token-123")
        XCTAssertEqual(try harness.store.loadPrivateContext().patientID, "patient-001")
    }

    func testConfigurationDefaultsToUnconfigured() {
        let harness = makeExportHarness()
        let config = harness.store.configuration
        XCTAssertFalse(config.isConfigured)
        XCTAssertFalse(harness.store.hasStoredCredential())
        XCTAssertTrue(try! harness.store.loadPrivateContext().isEmpty)
    }

    func testExportServiceCreatesPlainTextLease() throws {
        let harness = makeExportHarness()
        let transcript = "Patient presented with symptoms of..."
        let lease = try harness.service.createExportLease(
            transcript: transcript, duration: "05:30", date: Date(), format: .plainText, origin: .automaticTranscription
        )
        XCTAssertEqual(lease.fileURL.pathExtension, "txt")
        // The transcript, under a first line that says who wrote it.
        XCTAssertEqual(try String(contentsOf: lease.fileURL, encoding: .utf8),
                       MedicalExportOrigin.automaticTranscription.statement + "\n\n" + transcript)
        harness.service.leases.release(lease)
    }

    func testExportServiceCreatesPDFLease() throws {
        let harness = makeExportHarness()
        let lease = try harness.service.createExportLease(
            transcript: "Test transcript for PDF", duration: "02:00", date: Date(), format: .pdf, origin: .automaticTranscription
        )
        let data = try Data(contentsOf: lease.fileURL)
        XCTAssertGreaterThan(data.count, 0)
        XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "%PDF")
        harness.service.leases.release(lease)
    }

    func testExportServiceCreatesFHIRJsonLease() throws {
        let harness = makeExportHarness()
        let lease = try harness.service.createExportLease(
            transcript: "FHIR test", duration: "01:00", date: Date(), format: .fhirJson, origin: .automaticTranscription
        )
        let data = try Data(contentsOf: lease.fileURL)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(json?["resourceType"] as? String, "DocumentReference")
        XCTAssertEqual(json?["status"] as? String, "current")
        harness.service.leases.release(lease)
    }

    func testExportServiceCreatesHL7Lease() throws {
        let harness = makeExportHarness()
        let lease = try harness.service.createExportLease(
            transcript: "HL7 test transcript", duration: "03:00", date: Date(), format: .hl7, origin: .automaticTranscription
        )
        let content = try String(contentsOf: lease.fileURL, encoding: .utf8)
        XCTAssertTrue(content.contains("MSH|"))
        XCTAssertTrue(content.contains("MDM^T02"))
        XCTAssertTrue(content.contains("OBX|"))
        harness.service.leases.release(lease)
    }

    func testHL7EscapesSpecialCharacters() throws {
        let harness = makeExportHarness()
        let transcript = "Patient said: \"blood pressure is 120|80\" & temp was ~37°C"
        let lease = try harness.service.createExportLease(
            transcript: transcript, duration: "01:00", date: Date(), format: .hl7, origin: .automaticTranscription
        )
        let content = try String(contentsOf: lease.fileURL, encoding: .utf8)
        XCTAssertFalse(content.contains("120|80"),
                       "Pipe characters in transcript should be escaped in HL7")
        XCTAssertTrue(content.contains("120\\F\\80"))
        harness.service.leases.release(lease)
    }

    func testFHIRDocumentIncludesPatientReference() throws {
        let harness = makeExportHarness()
        try harness.store.storePrivateContext(FHIRPrivateContext(patientID: "patient-42"))

        let lease = try harness.service.createExportLease(
            transcript: "test", duration: "00:30", date: Date(), format: .fhirJson, origin: .automaticTranscription
        )
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: lease.fileURL)) as? [String: Any]
        let subject = json?["subject"] as? [String: Any]
        XCTAssertEqual(subject?["reference"] as? String, "Patient/patient-42")
        harness.service.leases.release(lease)
    }

    func testFHIRDocumentExcludesPatientWhenEmpty() throws {
        let harness = makeExportHarness()
        let lease = try harness.service.createExportLease(
            transcript: "test", duration: "00:30", date: Date(), format: .fhirJson, origin: .automaticTranscription
        )
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: lease.fileURL)) as? [String: Any]
        XCTAssertNil(json?["subject"], "subject should be omitted when no patient id is stored")
        harness.service.leases.release(lease)
    }

    // MARK: - Medical Platform Types

    func testAllPlatformsHaveDescriptions() {
        for platform in MedicalPlatform.allCases {
            XCTAssertFalse(platform.description.isEmpty,
                           "\(platform.rawValue) should have a description")
            XCTAssertFalse(platform.flag.isEmpty,
                           "\(platform.rawValue) should have a flag")
        }
    }

    func testFHIRBasedPlatformsReportUsesFHIR() {
        XCTAssertTrue(MedicalPlatform.fhir.usesFHIR)
        XCTAssertTrue(MedicalPlatform.epic.usesFHIR)
        XCTAssertTrue(MedicalPlatform.cerner.usesFHIR)
    }

    func testNonFHIRPlatformsDontReportUsesFHIR() {
        XCTAssertFalse(MedicalPlatform.myHealthRecord.usesFHIR)
        XCTAssertFalse(MedicalPlatform.nzHealthConnect.usesFHIR)
        XCTAssertFalse(MedicalPlatform.nhsSpine.usesFHIR)
        XCTAssertFalse(MedicalPlatform.manual.usesFHIR)
    }

    // MARK: - Export Format Types

    func testAllExportFormatsHaveRawValues() {
        for format in ExportFormat.allCases {
            XCTAssertFalse(format.rawValue.isEmpty)
            XCTAssertEqual(format.id, format.rawValue)
        }
    }

    // MARK: - Medical Framework Coverage

    func testAllFrameworksHaveCoveredSafeguards() {
        for framework in MedicalFramework.allCases {
            XCTAssertFalse(framework.coveredSafeguards.isEmpty,
                           "\(framework.rawValue) should have covered safeguards")
        }
    }

    func testAllFrameworksHaveOrganisationalRequirements() {
        for framework in MedicalFramework.allCases {
            XCTAssertFalse(framework.organisationalRequirements.isEmpty,
                           "\(framework.rawValue) should have organisational requirements")
        }
    }

    func testEncryptionSafeguardCoveredByAllFrameworks() {
        // Every medical framework should include encryption at rest
        for framework in MedicalFramework.allCases {
            XCTAssertTrue(framework.coveredSafeguards.contains(.encryption),
                          "\(framework.rawValue) should require encryption")
        }
    }

    func testAccessControlCoveredByAllFrameworks() {
        for framework in MedicalFramework.allCases {
            XCTAssertTrue(framework.coveredSafeguards.contains(.accessControl),
                          "\(framework.rawValue) should require access control")
        }
    }

    // MARK: - Toggle Interactions

    func testHipaaModeAndEncryptionCanBothBeEnabled() {
        Config.hipaaMode = true
        Config.setConversationEncryptionEnabled(true)
        XCTAssertTrue(Config.hipaaMode)
        XCTAssertTrue(Config.conversationEncryptionEnabled)
    }

    func testDisablingHipaaModeDoesNotDisableEncryption() {
        Config.hipaaMode = true
        Config.setConversationEncryptionEnabled(true)

        Config.hipaaMode = false
        // Encryption should remain independently enabled
        XCTAssertTrue(Config.conversationEncryptionEnabled,
                      "Encryption should be independent of HIPAA mode")
    }

    func testHipaaLocalOnlyRequiresHipaaMode() {
        // localOnly setting persists regardless, but only matters when HIPAA is on
        Config.hipaaLocalOnly = true
        Config.hipaaMode = false

        // The setting is stored, but has no effect when HIPAA is off
        XCTAssertTrue(Config.hipaaLocalOnly)
        XCTAssertFalse(Config.hipaaMode)
    }

    func testAutoExportWorksIndependentlyOfHipaaMode() {
        // Auto-export should work even without HIPAA mode
        Config.hipaaMode = false
        Config.autoExportEnabled = true
        XCTAssertTrue(Config.autoExportEnabled)

        // And with HIPAA mode
        Config.hipaaMode = true
        XCTAssertTrue(Config.autoExportEnabled)
    }

    // MARK: - Audit Log Persistence

    func testAuditLogSurvivesServiceReinstantiation() {
        Config.hipaaMode = true
        hipaaService.log(action: "PERSIST_TEST", detail: "should survive")

        // Create a new instance (simulates app restart)
        let newService = HIPAAComplianceService()
        let found = newService.auditLog.contains { $0.action == "PERSIST_TEST" }
        XCTAssertTrue(found, "Audit log should persist across service instances")
    }

    // MARK: - Encryption Service (Unit)

    func testEncryptionFileHeaderDetection() {
        let service = ConversationEncryptionService.shared

        // Create a file with the magic header
        let encFile = tempDir.appendingPathComponent("encrypted.dat")
        var data = Data("OGENC1".utf8)
        data.append(Data(repeating: 0xAA, count: 100))
        try! data.write(to: encFile)

        XCTAssertTrue(service.isFileEncrypted(at: encFile))

        // Create a plaintext file
        let plainFile = tempDir.appendingPathComponent("plain.json")
        try! "{}".write(to: plainFile, atomically: true, encoding: .utf8)

        XCTAssertFalse(service.isFileEncrypted(at: plainFile))
    }

    func testEncryptionDetectsShortFiles() {
        let service = ConversationEncryptionService.shared

        let shortFile = tempDir.appendingPathComponent("short.dat")
        try! Data([0x01, 0x02]).write(to: shortFile)

        XCTAssertFalse(service.isFileEncrypted(at: shortFile),
                       "Files shorter than header should not be detected as encrypted")
    }

    func testEncryptionDetectsMissingFiles() {
        let service = ConversationEncryptionService.shared
        let missing = tempDir.appendingPathComponent("nonexistent.dat")
        XCTAssertFalse(service.isFileEncrypted(at: missing))
    }

    // MARK: - MedicalExportTool Integration

    func testMedicalExportToolIsRegisteredWhenServiceProvided() {
        let exportService = MedicalExportService()
        let registry = NativeToolRegistry(
            locationService: LocationService(),
            medicalExportService: exportService
        )

        Config.hipaaMode = false // ensure not blocked
        XCTAssertNotNil(registry.tool(named: "medical_export"),
                        "medical_export tool should be registered when export service is provided")
    }

    func testMedicalExportToolNotRegisteredWithoutService() {
        let registry = NativeToolRegistry(locationService: LocationService())

        Config.hipaaMode = false
        XCTAssertNil(registry.tool(named: "medical_export"),
                     "medical_export should not be registered without export service")
    }

    // MARK: - StoreKit Gating

    func testMedicalComplianceAccessRequiresActiveSubscription() {
        let storeKit = StoreKitService.shared
        XCTAssertEqual(storeKit.canAccessMedicalCompliance, storeKit.isMedicalComplianceActive,
                       "Every build must require an active subscription for Medical Compliance access")
    }

    /// Owner 2026-12-30: an add-on to Standard. Standard is needed to turn the mode on, never to keep
    /// it on: a lapsed plan must not take the protection off clinical records.
    func testTurningMedicalModeOnNeedsStandardAndALapseNeverTurnsItOff() {
        typealias Policy = MedicalModePlanPolicy
        XCTAssertFalse(Policy.switchEnabled(isOn: false, managed: false, hasBasePlan: false))
        XCTAssertTrue(Policy.switchEnabled(isOn: false, managed: false, hasBasePlan: true))
        XCTAssertTrue(Policy.switchEnabled(isOn: true, managed: false, hasBasePlan: false), "it can still be turned off")
        XCTAssertTrue(Policy.note(isOn: true, managed: false, hasBasePlan: false)?.contains("stays on") == true)
        XCTAssertTrue(Policy.note(isOn: false, managed: false, hasBasePlan: false)?.contains("needs Standard") == true)
        for isOn in [true, false] {
            XCTAssertNil(Policy.note(isOn: isOn, managed: false, hasBasePlan: true))
            for hasBasePlan in [true, false] {
                XCTAssertFalse(Policy.switchEnabled(isOn: isOn, managed: true, hasBasePlan: hasBasePlan))
                XCTAssertNil(Policy.note(isOn: isOn, managed: true, hasBasePlan: hasBasePlan), "the organisation decides")
            }
        }
    }

    @MainActor
    func testMedicalComplianceAloneLiftsNoDailyLimitAndIsNamedByRestore() async {
        let store = StoreKitService(startAutomatically: false, synchronize: {}, entitlementLoader: {
            [.init(productID: StoreKitService.medicalAnnualId, expiration: nil)]
        })
        await store.restorePurchases()
        XCTAssertTrue(store.isMedicalComplianceActive)
        XCTAssertTrue(store.hasAddOn)
        XCTAssertFalse(store.hasUnlimitedPlan)
        XCTAssertEqual(store.restoreMessage, "Medical Compliance purchases restored.")
    }

    // MARK: - MedicalSafeguard Completeness

    func testAllSafeguardsHaveIconsAndDescriptions() {
        for safeguard in MedicalSafeguard.allCases {
            XCTAssertFalse(safeguard.icon.isEmpty,
                           "\(safeguard.rawValue) should have an icon")
            XCTAssertFalse(safeguard.detail.isEmpty,
                           "\(safeguard.rawValue) should have a detail description")
        }
    }
}
