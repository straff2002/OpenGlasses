import XCTest
@testable import OpenGlasses

/// Lifecycle and audit-log tests for FieldSessionService + SessionLogger.
///
/// These tests run against a temporary sessions root and use the bundled refrigeration vault, with
/// an injected always-granted entitlement, so they exercise the real VaultRegistry gating path.
@MainActor
final class FieldSessionServiceTests: XCTestCase {

    private var tempRoot: URL!
    private var service: FieldSessionService!
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("FieldSessionServiceTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()

        service = FieldSessionService(sessionsRoot: tempRoot)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    // MARK: - Lifecycle

    func testStartingASessionMakesItActive() throws {
        let session = try service.startSession(vaultId: "refrigeration", assetId: "Unit 47B", mode: .aiOnly)
        XCTAssertNotNil(service.activeSession)
        XCTAssertEqual(session.vaultId, "refrigeration")
        XCTAssertEqual(session.assetId, "Unit 47B")
        XCTAssertEqual(session.mode, .aiOnly)
        XCTAssertEqual(session.outcome, .inProgress)
        XCTAssertTrue(service.isSessionActive)
    }

    func testCannotStartTwoSessions() throws {
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        XCTAssertThrowsError(try service.startSession(vaultId: "refrigeration", assetId: nil)) { error in
            guard case FieldSessionError.alreadyActive = error else {
                return XCTFail("Expected .alreadyActive, got \(error)")
            }
        }
    }

    func testUnknownVaultThrows() {
        XCTAssertThrowsError(try service.startSession(vaultId: "does_not_exist", assetId: nil)) { error in
            guard case FieldSessionError.unknownVault = error else {
                return XCTFail("Expected .unknownVault, got \(error)")
            }
        }
    }

    func testLockedVaultThrows() throws {
        FieldAssistEntitlement.shared.provider = DeniedEntitlementProvider()
        UserDefaults.standard.set(false, forKey: "agentModeEnabled")
        VaultRegistry.shared.resetCache()

        XCTAssertThrowsError(try service.startSession(vaultId: "refrigeration", assetId: nil)) { error in
            guard case FieldSessionError.vaultLocked = error else {
                return XCTFail("Expected .vaultLocked, got \(error)")
            }
        }
    }

    func testPauseAndResumeAccumulatesBillableTime() throws {
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        // Simulate a short interval before pausing.
        Thread.sleep(forTimeInterval: 0.05)
        let paused = try service.pauseSession()
        XCTAssertGreaterThan(paused.billableSeconds, 0)
        XCTAssertNotNil(paused.pausedAt)
        XCTAssertEqual(paused.outcome, .paused)

        let resumed = try service.resumeSession()
        XCTAssertNil(resumed.pausedAt)
        XCTAssertEqual(resumed.outcome, .inProgress)
    }

    func testActiveExportUsesLiveTimeAndCustomerFacingLabels() throws {
        let session = try service.startSession(vaultId: "refrigeration", assetId: nil)
        Thread.sleep(forTimeInterval: 0.05)

        let leases = try service.exportSession(id: session.id, formats: [.json])
        defer { leases.forEach { StagedExportCoordinator.fieldSession.release($0) } }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let export = try decoder.decode(SessionExport.self,
                                        from: Data(contentsOf: try XCTUnwrap(leases.first).fileURL))

        XCTAssertGreaterThan(export.billableSeconds ?? 0, 0)
        XCTAssertGreaterThan(export.workRecord?.billableSeconds ?? 0, 0)
        let lines = SessionExporter.summaryLines(export)
        XCTAssertTrue(lines.contains("Support: AI-assisted (no remote expert joined)"), lines.description)
        XCTAssertTrue(lines.contains("Status: In progress"), lines.description)
        XCTAssertTrue(lines.contains("Ended: Session still active"), lines.description)
        XCTAssertTrue(lines.contains { $0.hasPrefix("Time on job: ") && $0.hasSuffix(" seconds") },
                      lines.description)
        XCTAssertFalse(lines.joined().contains("ai_only"), lines.description)
        XCTAssertFalse(lines.joined().contains("in_progress"), lines.description)
    }

    func testEndSessionMarksOutcomeAndClearsActive() throws {
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        let ended = try service.endSession(outcome: .resolved)
        XCTAssertEqual(ended.outcome, .resolved)
        XCTAssertNotNil(ended.endedAt)
        XCTAssertNil(service.activeSession)
        XCTAssertFalse(service.isSessionActive)
    }

    func testEndingWithNoSessionThrows() {
        XCTAssertThrowsError(try service.endSession()) { error in
            guard case FieldSessionError.noActiveSession = error else {
                return XCTFail("Expected .noActiveSession, got \(error)")
            }
        }
    }

    func testExpiredSubscriptionClosesTheOldJobAndCannotStartMoreJobs() throws {
        let queue = OfflineQueue(path: tempRoot.appendingPathComponent("expiry-handover.sqlite"))
        service.offlineQueue = queue
        let expiry = Date().addingTimeInterval(3600)
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider.subscriber(expiring: expiry)
        let job = try service.startSession(vaultId: "refrigeration", assetId: nil)
        FieldAssistEntitlement.shared.clock = { expiry }
        service.reconcileAccess()

        XCTAssertNil(service.activeSession)
        let ended = try XCTUnwrap(service.history.first { $0.id == job.id })
        XCTAssertEqual(ended.outcome, .deferred)
        XCTAssertNotNil(ended.endedAt)
        XCTAssertTrue(ended.escalations.contains { $0.reason.contains("access ended") })
        XCTAssertNil(service.promptContext())
        XCTAssertEqual(queue.pendingCount, 1, "The automatically closed job must be queued for handover")
        let queued = try XCTUnwrap(queue.all(limit: 10).first { $0.sessionId == job.id })
        let closure = try XCTUnwrap(queued.payloadJSON["access_closure"] as? [String: Any])
        XCTAssertEqual(closure["outcome"] as? String, "deferred", "Handover must not claim completed work")
        for _ in 0..<10 {
            XCTAssertThrowsError(try service.startSession(vaultId: "refrigeration", assetId: nil)) { error in
                guard case FieldSessionError.vaultLocked = error else {
                    return XCTFail("Expired subscriber started another job or got the wrong refusal: \(error)")
                }
            }
        }
    }

    func testExpiredSubscriptionCannotResumeAPausedJob() throws {
        let expiry = Date().addingTimeInterval(3600)
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider.subscriber(expiring: expiry)
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        _ = try service.pauseSession()
        FieldAssistEntitlement.shared.clock = { expiry }
        XCTAssertThrowsError(try service.resumeSession())
        XCTAssertNil(service.activeSession)
        XCTAssertNil(service.activeVault)
    }

    func testTheExpiryDeadlineClosesAJobWithoutAnotherUserAction() async throws {
        let expiry = Date().addingTimeInterval(0.5)
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider.subscriber(expiring: expiry)
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        let deadline = max(expiry, Date()).addingTimeInterval(3)
        while service.activeSession != nil && Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(service.activeSession, "Leaving the job open must not extend the subscription")
        XCTAssertNil(service.activeVault)
    }

    func testRestoringAnExpiredJobDoesNotLoadItsVaultOrPrompt() throws {
        let expiry = Date().addingTimeInterval(3600)
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider.subscriber(expiring: expiry)
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        _ = try service.pauseSession()
        FieldAssistEntitlement.shared.clock = { expiry }
        let restored = FieldSessionService(sessionsRoot: tempRoot)
        XCTAssertNil(restored.activeVault)
        XCTAssertNil(restored.promptContext())
        restored.reconcileAccess()
        XCTAssertNil(restored.activeSession)
    }

    func testDepartureAfterRestartClosesAndQueuesTheJobWithoutExposingItsHistory() throws {
        let job = try service.startSession(vaultId: "refrigeration", assetId: nil)
        _ = try service.pauseSession()
        service = nil
        let prior = UserDefaults.standard.data(forKey: OrgDepartureService.storageKey)
        defer {
            if let prior { UserDefaults.standard.set(prior, forKey: OrgDepartureService.storageKey) }
            else { UserDefaults.standard.removeObject(forKey: OrgDepartureService.storageKey) }
        }
        OrgDepartureService.saveStored(.init(organizationName: "Test organisation", enrolmentId: "test",
            reason: .revoked, startedAt: Date(), eraseBy: Date().addingTimeInterval(86400), sessionIds: [job.id]))
        let queue = OfflineQueue(path: tempRoot.appendingPathComponent("handover.sqlite"))
        let restored = FieldSessionService(sessionsRoot: tempRoot)
        restored.offlineQueue = queue
        XCTAssertNil(restored.activeSession)
        XCTAssertTrue(restored.history.isEmpty)
        try restored.closeManagedRecordForDeparture(id: job.id, reason: "Organisational access revoked")
        XCTAssertEqual(queue.pendingCount, 1)
        XCTAssertEqual(restored.handoverWorkRecord(sessionId: job.id)?.accessClosure?.outcome, .deferred)
        XCTAssertThrowsError(try restored.exportSession(id: job.id))

        // Simulate the crash window after metadata was closed but before the queue write: the
        // session is closed and its handover not yet marked as queued.
        queue.deleteAll()
        try clearHandoverMark(sessionId: job.id)
        try restored.closeManagedRecordForDeparture(id: job.id, reason: "Organisational access revoked")
        XCTAssertEqual(queue.pendingCount, 1)
        try restored.closeManagedRecordForDeparture(id: job.id, reason: "Organisational access revoked")
        XCTAssertEqual(queue.pendingCount, 1, "A retry must not duplicate the handover")

        // Delivered: the queue lets the record go. Asking again sends nothing more.
        queue.deleteAll()
        try restored.closeManagedRecordForDeparture(id: job.id, reason: "Organisational access revoked")
        XCTAssertEqual(queue.pendingCount, 0, "a delivered handover is not queued again")
    }

    /// 2026-12-09: a job closed when access ended was re-sent to the office as a new revision on
    /// every launch and foreground. The repair pass asked only the queue, and a delivered record
    /// is purged from it.
    func testADeliveredAccessClosureIsNotQueuedAgainOnLaunchOrForeground() throws {
        let queue = OfflineQueue(path: tempRoot.appendingPathComponent("delivered-handover.sqlite"))
        service.offlineQueue = queue
        let expiry = Date().addingTimeInterval(3600)
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider.subscriber(expiring: expiry)
        let job = try service.startSession(vaultId: "refrigeration", assetId: nil)
        FieldAssistEntitlement.shared.clock = { expiry }
        service.reconcileAccess()
        XCTAssertEqual(queue.pendingCount, 1)
        XCTAssertNotNil(service.history.first { $0.id == job.id }?.handoverQueuedAt)

        // The sync engine delivers it and purges the tombstone.
        let op = try XCTUnwrap(queue.all(limit: 10).first { $0.sessionId == job.id })
        queue.mark(op.id, state: .done)
        queue.purgeDone()
        XCTAssertFalse(queue.containsWorkRecord(sessionId: job.id))

        // Foregrounds, and a relaunch: nothing is queued again.
        service.reconcileAccess()
        service.reconcileAccess()
        let relaunched = FieldSessionService(sessionsRoot: tempRoot)
        relaunched.offlineQueue = queue
        relaunched.reconcileAccess()
        XCTAssertEqual(queue.all(limit: 10).count, 0, "an unchanged record is not sent again")
    }

    /// A job closed before this build marked its handover: the repair cannot tell whether it was
    /// delivered, so it queues it once more, marks it, and stops.
    func testAnUnmarkedAccessClosureIsQueuedOnceThenMarked() throws {
        let queue = OfflineQueue(path: tempRoot.appendingPathComponent("legacy-handover.sqlite"))
        service.offlineQueue = queue
        let expiry = Date().addingTimeInterval(3600)
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider.subscriber(expiring: expiry)
        let job = try service.startSession(vaultId: "refrigeration", assetId: nil)
        FieldAssistEntitlement.shared.clock = { expiry }
        service.reconcileAccess()
        queue.deleteAll()
        try clearHandoverMark(sessionId: job.id)

        let relaunched = FieldSessionService(sessionsRoot: tempRoot)
        relaunched.offlineQueue = queue
        relaunched.reconcileAccess()
        XCTAssertEqual(queue.pendingCount, 1)
        queue.deleteAll()
        relaunched.reconcileAccess()
        let again = FieldSessionService(sessionsRoot: tempRoot)
        again.offlineQueue = queue
        again.reconcileAccess()
        XCTAssertEqual(queue.pendingCount, 0, "marked on disk, so a later launch leaves it too")
    }

    /// Rewrites a session's saved metadata as a build before `handoverQueuedAt` wrote it.
    private func clearHandoverMark(sessionId: String) throws {
        let file = tempRoot.appendingPathComponent(sessionId, isDirectory: true)
            .appendingPathComponent("session.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var session = try decoder.decode(FieldSession.self, from: Data(contentsOf: file))
        XCTAssertNotNil(session.handoverQueuedAt)
        session.handoverQueuedAt = nil
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(session).write(to: file, options: .atomic)
    }

    func testRecordEscalationAppendsToSession() throws {
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        service.recordEscalation(reason: "Manifold gauge shows -5 psig, unit is off — cannot interpret")
        XCTAssertEqual(service.activeSession?.escalations.count, 1)
        XCTAssertEqual(service.activeSession?.escalations.first?.reason.hasPrefix("Manifold"), true)
    }

    // MARK: - Audit log

    func testSessionLoggerCreatesSessionFile() throws {
        let session = try service.startSession(vaultId: "refrigeration", assetId: "Unit 9")
        let sessionFile = tempRoot
            .appendingPathComponent(session.id, isDirectory: true)
            .appendingPathComponent("session.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sessionFile.path))
    }

    func testSessionLoggerAppendsEvents() throws {
        let session = try service.startSession(vaultId: "refrigeration", assetId: nil)
        service.logUserMessage("I see E5 on the display")
        service.logAssistantMessage("E5 is a low-pressure fault.", citations: ["error_codes.md"])
        _ = try service.endSession(outcome: .resolved)

        let logFile = tempRoot
            .appendingPathComponent(session.id, isDirectory: true)
            .appendingPathComponent("log.jsonl")
        let contents = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
        let lines = contents.split(separator: "\n").map(String.init)
        XCTAssertGreaterThanOrEqual(lines.count, 4) // started, user, assistant, ended

        XCTAssertTrue(contents.contains("session_started"))
        XCTAssertTrue(contents.contains("user_message"))
        XCTAssertTrue(contents.contains("assistant_message"))
        XCTAssertTrue(contents.contains("session_ended"))
        XCTAssertTrue(contents.contains("E5"))
    }

    // MARK: - Prompt context

    func testPromptContextNilWhenNoSession() {
        XCTAssertNil(service.promptContext())
    }

    func testPromptContextIncludesVaultContent() throws {
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        let prompt = service.promptContext()
        XCTAssertNotNil(prompt)
        XCTAssertTrue(prompt?.contains("KNOWLEDGE VAULT — Refrigeration Service") ?? false)
        XCTAssertTrue(prompt?.contains("Never fabricate") ?? false)
    }

    /// The model is told a paused job is paused, and only while it is.
    func testPromptContextSaysTheJobIsPausedOnlyWhilePaused() throws {
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        XCTAssertFalse(service.promptContext()?.contains(FieldSessionService.pausedJobPromptNote) ?? true)
        _ = try service.pauseSession()
        XCTAssertTrue(service.promptContext()?.contains(FieldSessionService.pausedJobPromptNote) ?? false)
        _ = try service.resumeSession()
        XCTAssertFalse(service.promptContext()?.contains(FieldSessionService.pausedJobPromptNote) ?? true)
    }

    // MARK: - History persistence

    func testHistoryPersistsAcrossInstances() throws {
        _ = try service.startSession(vaultId: "refrigeration", assetId: "Unit X")
        _ = try service.endSession(outcome: .resolved)

        let reloaded = FieldSessionService(sessionsRoot: tempRoot)
        XCTAssertFalse(reloaded.history.isEmpty)
        XCTAssertEqual(reloaded.history.first?.vaultId, "refrigeration")
        XCTAssertEqual(reloaded.history.first?.assetId, "Unit X")
    }
}

/// Reproduces the chat path with an installed custom vault and the real entitlement boundary.
@MainActor
final class FieldVaultSelectionTests: XCTestCase {
    private var root: URL!
    private var registryFile: URL!
    private var previousDefault: Any?
    private var previousEnabled: Any?
    private var previousEntitlement: FieldAssistEntitlementProvider!
    private var service: FieldSessionService!
    private var tool: FieldSessionTool!
    private var lennox: VaultManifest!

    override func setUpWithError() throws {
        previousDefault = UserDefaults.standard.object(forKey: "fieldAssistDefaultVaultId")
        previousEnabled = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        lennox = VaultManifest(id: "test_lennox_\(UUID().uuidString)",
                               name: "Lennox SLP99 Furnace Service", version: "1.0.0",
                               files: [], gating: .init(iap: "enterprise"))
        try FileManager.default.createDirectory(at: VaultImporter.registryDirectory, withIntermediateDirectories: true)
        registryFile = VaultImporter.registryDirectory.appendingPathComponent("\(lennox.id).json")
        try JSONEncoder().encode(lennox).write(to: registryFile)
        VaultRegistry.shared.reloadUserManifests()
        UserDefaults.standard.set(lennox.id, forKey: "fieldAssistDefaultVaultId")
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        service = FieldSessionService(sessionsRoot: root)
        tool = FieldSessionTool(service: service)
    }

    override func tearDownWithError() throws {
        if let registryFile { try FileManager.default.removeItem(at: registryFile) }
        VaultRegistry.shared.reloadUserManifests()
        if let root { try? FileManager.default.removeItem(at: root) }
        UserDefaults.standard.set(previousDefault, forKey: "fieldAssistDefaultVaultId")
        UserDefaults.standard.set(previousEnabled, forKey: "fieldAssistEnabled")
        EntitlementTestScope.restore(previousEntitlement)
    }

    func testDefaultAliasesStartConfiguredCustomVault() async throws {
        for selection: Any? in [nil, NSNull(), "", "  ", "default", " Default Vault ", "configured default"] {
            var args: [String: Any] = ["action": "start"]
            if let selection { args["vault"] = selection }
            let result = try await tool.execute(args: args)
            XCTAssertEqual(service.activeSession?.vaultId, lennox.id, result)
            _ = try service.endSession()
        }
    }

    func testExactIDAndSpokenFullNameResolve() async throws {
        for selection in [lennox.id, "Lennox SLP99 Furnace Service", " lennox SLP 99 furnace service "] {
            let result = try await tool.execute(args: ["action": "start", "vault": selection])
            XCTAssertEqual(service.activeSession?.vaultId, lennox.id, result)
            XCTAssertTrue(result.contains(lennox.name))
            _ = try service.endSession()
        }
    }

    func testUnknownSelectionDoesNotFallBackAndListsCustomVault() async throws {
        let result = try await tool.execute(args: ["action": "start", "vault": "unknown furnace"])
        XCTAssertNil(service.activeSession)
        XCTAssertTrue(result.contains(lennox.id))
        XCTAssertTrue(result.contains("Do not substitute"))
        XCTAssertEqual(Config.fieldAssistDefaultVaultId, lennox.id)
    }

    func testMissingDefaultDoesNotFallBack() async throws {
        UserDefaults.standard.set("removed_vault", forKey: "fieldAssistDefaultVaultId")
        let result = try await tool.execute(args: ["action": "start", "vault": "default"])
        XCTAssertNil(service.activeSession)
        XCTAssertTrue(result.contains("configured default vault [removed_vault] is not installed"))
    }

    func testMalformedArgumentDoesNotStartDefault() async throws {
        _ = try await tool.execute(args: ["action": "start", "vault": 42])
        XCTAssertNil(service.activeSession)
    }

    func testLockedCustomVaultCannotBypassEntitlementWithNameOrDefault() async throws {
        FieldAssistEntitlement.shared.provider = AlwaysGrantedEntitlementProvider(tier: .solo)
        for selection in ["default", lennox.name] {
            _ = try await tool.execute(args: ["action": "start", "vault": selection])
            XCTAssertNil(service.activeSession)
        }
    }

    func testExistingJobIsNotReplacedByNewDefault() async throws {
        let original = try service.startSession(vaultId: "refrigeration", assetId: "Unit A")
        let result = try await tool.execute(args: ["action": "start", "vault": "default"])
        XCTAssertEqual(service.activeSession?.id, original.id)
        XCTAssertEqual(service.activeSession?.vaultId, "refrigeration")
        XCTAssertTrue(result.contains("active job uses Refrigeration Service"))
        XCTAssertTrue(result.contains(lennox.id))
        XCTAssertTrue(result.contains("do not end it automatically"))
    }

    func testRestartRetainsCustomVaultAndDetectsRestoredActiveJob() async throws {
        _ = try await tool.execute(args: ["action": "start", "vault": "default"])
        let originalID = try XCTUnwrap(service.activeSession?.id)
        VaultRegistry.shared.reloadUserManifests()
        let restored = FieldSessionService(sessionsRoot: root)
        let restoredTool = FieldSessionTool(service: restored)
        XCTAssertEqual(restored.activeSession?.vaultId, lennox.id)
        let result = try await restoredTool.execute(args: ["action": "start", "vault": "default"])
        XCTAssertEqual(restored.activeSession?.id, originalID)
        XCTAssertTrue(result.contains("No new session was started"))
        XCTAssertTrue(result.contains(lennox.name))
        XCTAssertEqual(Config.fieldAssistDefaultVaultId, lennox.id)
    }

    func testStatusDistinguishesActiveVaultAndDefault() async throws {
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        let result = try await tool.execute(args: ["action": "status"])
        XCTAssertTrue(result.contains("Active session: Refrigeration Service [refrigeration]"))
        XCTAssertTrue(result.contains("Configured default for new jobs: \(lennox.name) [\(lennox.id)]"))
    }

    func testVaultDiscoveryIncludesCustomDefault() async throws {
        let result = try await tool.execute(args: ["action": "vaults"])
        XCTAssertTrue(result.contains("\(lennox.name) [\(lennox.id)]"))
        XCTAssertTrue(result.contains("Configured default for new jobs:"))
        XCTAssertNil(service.activeSession)
    }

    func testJobReferenceToolActionPersistsIntoSubmittedRecord() async throws {
        _ = try await tool.execute(args: ["action": "start", "vault": "default"])

        let reply = try await tool.execute(args: [
            "action": "set_job_reference",
            "job_reference": " 101 "
        ])

        XCTAssertTrue(reply.contains("Job reference 101 is recorded"), reply)
        XCTAssertEqual(service.activeSession?.jobReference, "101")
        XCTAssertEqual(service.workRecord()?.jobReference, "101")

        let leases = try service.exportSession(formats: [.json])
        defer { leases.forEach { StagedExportCoordinator.fieldSession.release($0) } }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let submitted = try decoder.decode(SessionExport.self,
                                           from: Data(contentsOf: try XCTUnwrap(leases.first).fileURL))
        XCTAssertEqual(submitted.workRecord?.jobReference, "101")

        let restored = FieldSessionService(sessionsRoot: root)
        XCTAssertEqual(restored.activeSession?.jobReference, "101")
        XCTAssertEqual(restored.workRecord()?.jobReference, "101")
    }

    func testJobReferenceToolActionRejectsFalseAcknowledgements() async throws {
        let noSession = try await tool.execute(args: [
            "action": "set_job_reference", "job_reference": "101"
        ])
        XCTAssertTrue(noSession.contains("no Field Assist session is active"), noSession)

        _ = try await tool.execute(args: ["action": "start", "vault": "default"])
        for value: Any in ["", "   ", 101] {
            let reply = try await tool.execute(args: [
                "action": "set_job_reference", "job_reference": value
            ])
            XCTAssertTrue(reply.hasPrefix("Could not record job reference"), reply)
            XCTAssertNil(service.activeSession?.jobReference)
        }
    }

    func testAmbiguousNamesRequireExactID() throws {
        let duplicate = VaultManifest(id: "other", name: lennox.name, version: "1", files: [])
        XCTAssertThrowsError(try VaultSelection.resolve(lennox.name, selection: .use(lennox.id),
                                                       manifests: [lennox, duplicate]))
        XCTAssertEqual(try VaultSelection.resolve(duplicate.id, selection: .use(lennox.id),
                                                  manifests: [lennox, duplicate]), duplicate.id)
    }

    func testPartialNamesAndPunctuationDoNotGuess() {
        for value in ["Lennox", "furnace", "!!!"] {
            XCTAssertThrowsError(try VaultSelection.resolve(value, selection: .use(lennox.id), manifests: [lennox]))
        }
    }

    func testNormalizedIDCollisionRequiresExactID() {
        let a = VaultManifest(id: "a-b", name: "First", version: "1", files: [])
        let b = VaultManifest(id: "a_b", name: "Second", version: "1", files: [])
        XCTAssertThrowsError(try VaultSelection.resolve("A B", selection: .use(a.id), manifests: [a, b]))
    }

    func testMissingDefaultCannotResolveViaDisplayName() {
        let renamed = VaultManifest(id: "other", name: "removed_vault", version: "1", files: [])
        XCTAssertThrowsError(try VaultSelection.resolve(nil, selection: .unavailable("removed_vault", .missing), manifests: [renamed]))
    }
}
