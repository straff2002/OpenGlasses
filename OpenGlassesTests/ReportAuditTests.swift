import XCTest
@testable import OpenGlasses

/// Plan NO decision 10 — while Medical Compliance is on, emailing, sharing or saving a report with
/// conversations is in the audit log: which kind, how, how far it got, and nothing else.
///
/// Every audit log here is in memory. Nothing is sent, and every name is invented.
@MainActor
final class ReportAuditTests: XCTestCase {

    private typealias F = ReportFixtures

    private var originalMode = false

    override func setUp() {
        super.setUp()
        originalMode = Config.hipaaMode
    }

    override func tearDown() {
        Config.hipaaMode = originalMode
        super.tearDown()
    }

    // MARK: - The table

    /// How one email, share or save ends, and the result it's recorded with. Written out here.
    private enum End: String, CaseIterable {
        case sent, draft, mailCancelled, mailFailed
        case shared, shareCancelled, shareFailed
        case saved, saveCancelled

        var kind: AuditEventKind {
            switch self {
            case .sent, .draft, .mailCancelled, .mailFailed: return .reportEmail
            case .shared, .shareCancelled, .shareFailed: return .reportShare
            case .saved, .saveCancelled: return .reportSave
            }
        }

        var result: AuditResult {
            switch self {
            case .sent, .shared, .saved: return .succeeded
            case .draft: return .draftSaved
            case .mailCancelled, .shareCancelled, .saveCancelled: return .cancelled
            case .mailFailed, .shareFailed: return .failed
            }
        }
    }

    /// Every kind of report, how it's opened and changed to, and what the log calls it. Technical
    /// details aren't recorded.
    private static let reports: [(kind: ReportContents.Kind, entry: ReportEntryPoint, target: AuditTargetClass?)] = [
        (kind: .technical, entry: .settings, target: nil),
        (kind: .reply, entry: .reply(threadId: "thread-2", messageId: "message-2"), target: .replyReport),
        (kind: .conversation, entry: .failedTurn(threadId: "thread-2", day: ReportFixtures.now),
         target: .conversationReport),
        (kind: .day, entry: .day(ReportFixtures.now), target: .dayReport),
        (kind: .job, entry: .pastJob(sessionId: "job-1"), target: .jobReport),
    ]

    private func log(_ store: MemoryAuditLogStore = MemoryAuditLogStore()) -> HIPAAComplianceService {
        HIPAAComplianceService(store: store, checkpoints: InMemoryAuditCheckpointStore())
    }

    /// Takes one action all the way to its end. `midway` runs once it's been opened.
    private func send(_ model: ReportScreenModel, _ end: End, midway: () -> Void = {}) throws {
        switch end {
        case .sent, .draft, .mailCancelled, .mailFailed:
            model.email()
            midway()
            guard case .mail(let email)? = model.sheet else { return XCTFail("Mail didn't open: \(end)") }
            let outcomes: [End: DiagnosticsEmailOutcome] = [
                .sent: .sent, .draft: .saved, .mailCancelled: .cancelled, .mailFailed: .failed,
            ]
            model.mailEnded(email.id, try XCTUnwrap(outcomes[end]))
        case .shared, .shareCancelled, .shareFailed:
            model.share()
            midway()
            guard case .share(let file)? = model.sheet else { return XCTFail("the share sheet didn't open: \(end)") }
            let outcomes: [End: StagedExportCoordinator.ShareOutcome] = [
                .shared: .completed, .shareCancelled: .cancelled, .shareFailed: .failed,
            ]
            model.fileEnded(file.id, try XCTUnwrap(outcomes[end]))
        case .saved, .saveCancelled:
            model.save()
            midway()
            guard case .save(let file)? = model.sheet else { return XCTFail("the picker didn't open: \(end)") }
            model.fileEnded(file.id, end == .saved ? .completed : .cancelled)
        }
    }

    /// Every kind of report, action and end, with Medical Compliance on and off. The policy has a
    /// support email throughout, so each can be emailed either way.
    func testEveryReportActionAndEnd() async throws {
        XCTAssertEqual(Self.reports.map { $0.kind }, ReportContents.Kind.allCases, "a new kind needs a row")
        XCTAssertEqual(Set(End.allCases.map { $0.kind }), [.reportEmail, .reportShare, .reportSave])
        XCTAssertEqual(ReportAudit.Route.allCases.count, 3)
        var recorded = 0
        for medical in [true, false] {
            Config.hipaaMode = medical
            for report in Self.reports {
                for end in End.allCases {
                    let label = "\(report.kind), \(end), medical \(medical)"
                    let harness = ReportScreenHarness(F.policy(medical: medical, email: F.support))
                    defer { harness.removeFiles() }
                    let service = log()
                    harness.auditLog = service
                    let model = await harness.opened(report.entry)
                    XCTAssertEqual(model.report?.contents.kind, report.kind, label)
                    XCTAssertTrue(service.auditLog.isEmpty, "\(label): opening one isn't recorded")

                    var started: [AuditResult] = []
                    try send(model, end) { started = service.auditLog.map { $0.result } }
                    guard medical, let target = report.target else {
                        XCTAssertTrue(service.auditLog.isEmpty && started.isEmpty, label)
                        continue
                    }
                    XCTAssertEqual(started, [.started], "\(label): recorded as it opens")
                    XCTAssertEqual(service.auditLog.map { $0.result }, [.started, end.result], label)
                    for event in service.auditLog {
                        XCTAssertEqual(event.kind, end.kind, label)
                        XCTAssertEqual(event.targetClass, target, label)
                        XCTAssertEqual(event.actorClass, .wearer, label)
                        XCTAssertEqual(event.purpose, AuditPurpose.wearerRequest.rawValue, label)
                        XCTAssertEqual(event.policyVersion, AuditPolicyVersion.current, label)
                        XCTAssertNil(event.decision, label)
                        XCTAssertNil(event.count, label)
                        XCTAssertNil(event.subjectDigest, label)
                        XCTAssertNil(event.legacyAction, label)
                        XCTAssertNil(event.detailFingerprint, label)
                        XCTAssertEqual(event.action, end.kind.auditToken, label)
                    }
                    let fingerprints = service.auditLog.compactMap { $0.correlationID }
                    XCTAssertEqual(fingerprints.count, 2, label)
                    XCTAssertEqual(Set(fingerprints).count, 1, "\(label): its start and end match")
                    XCTAssertEqual(fingerprints.first?.count, 16, label)
                    XCTAssertEqual(AuditChain.verify(events: service.chain, checkpoint: nil), .intact, label)
                    recorded += 1
                }
            }
        }
        XCTAssertEqual(recorded, 4 * End.allCases.count)
    }

    func testEachAttemptHasItsOwnFingerprint() async throws {
        Config.hipaaMode = true
        let harness = ReportScreenHarness(F.policy(medical: true, email: F.support))
        let service = log()
        harness.auditLog = service
        let model = await harness.opened(.day(F.now))
        try send(model, .mailCancelled)
        try send(model, .sent)
        XCTAssertEqual(service.auditLog.map { $0.result }, [.started, .cancelled, .started, .succeeded])
        XCTAssertEqual(Set(service.auditLog.compactMap { $0.correlationID }).count, 2)
    }

    /// With no Mail account it's the share sheet that opens, so that's what's recorded.
    func testAnEmailThatBecameAShareIsRecordedAsAShare() async throws {
        Config.hipaaMode = true
        let harness = ReportScreenHarness(F.policy(medical: true, email: F.support))
        defer { harness.removeFiles() }
        let service = log()
        harness.auditLog = service
        harness.canSendMail = false
        let model = await harness.opened(.day(F.now))
        model.email()
        guard case .share(let file)? = model.sheet else { return XCTFail("the share sheet didn't open") }
        model.fileEnded(file.id, .completed)
        XCTAssertEqual(service.auditLog.map { $0.kind }, [.reportShare, .reportShare])
        XCTAssertEqual(service.auditLog.map { $0.result }, [.started, .succeeded])
    }

    /// Crash and pilot reports are days, and recorded as one.
    func testCrashAndPilotReportsAreRecordedAsDays() async throws {
        Config.hipaaMode = true
        let policy = F.policy(medical: true, email: F.support, contacts: ["lead@northbridge.example"])
        for entry in [ReportEntryPoint.crash(day: F.now), .pilot(day: F.now)] {
            let harness = ReportScreenHarness(policy)
            let service = log()
            harness.auditLog = service
            let model = await harness.opened(entry)
            try send(model, .sent)
            XCTAssertEqual(service.auditLog.map { $0.targetClass }, [.dayReport, .dayReport])
        }
    }

    func testCopyingIsNeverRecorded() async {
        Config.hipaaMode = true
        let harness = ReportScreenHarness(F.policy(medical: true, email: F.support))
        let service = log()
        harness.auditLog = service
        let model = await harness.opened(.settings)
        model.copy()
        XCTAssertEqual(harness.copied.count, 1)
        XCTAssertTrue(service.auditLog.isEmpty && harness.audits.isEmpty)
    }

    /// Turned off while Mail is open: the end isn't recorded, as no other event is.
    func testNothingIsRecordedOnceMedicalComplianceIsOff() async throws {
        Config.hipaaMode = true
        let harness = ReportScreenHarness(F.policy(medical: true, email: F.support))
        let service = log()
        harness.auditLog = service
        let model = await harness.opened(.day(F.now))
        try send(model, .sent) { Config.hipaaMode = false }
        XCTAssertEqual(service.auditLog.map { $0.result }, [.started])
    }

    // MARK: - What's never in it

    /// Everything planted in the report, its addresses, its title and name, and every identifier.
    /// None is in an event, its summary, the stored chain or the exported log.
    func testNothingFromAReportReachesTheLog() async throws {
        Config.hipaaMode = true
        for report in Self.reports where report.target != nil {
            let harness = ReportScreenHarness(F.policy(medical: true, email: F.support))
            defer { harness.removeFiles() }
            let store = MemoryAuditLogStore()
            let service = log(store)
            harness.auditLog = service
            let request = ReportScreenRequest(entry: report.entry, reason: "because \(F.Planted.spoken)")
            let model = harness.model(request)
            model.start()
            await harness.settle(model)
            let sent = try XCTUnwrap(model.report)
            let planted = F.Planted.inADayReport.filter { F.text(sent).contains($0) }
            XCTAssertGreaterThan(planted.count, 5, "\(report.kind): they were planted")
            for end in End.allCases { try send(model, end) }
            XCTAssertEqual(service.auditLog.count, End.allCases.count * 2)

            let stored = String(decoding: try XCTUnwrap(store.stored), as: UTF8.self)
            let written = [stored, service.exportAuditLog(),
                           service.auditLog.map { $0.summary + " " + $0.action }.joined(separator: "\n")]
            // A digest could hold the job's five digits by chance, so it's looked for as a word.
            let never = F.Planted.all.filter { $0 != F.Planted.jobNumber } + [
                F.support, sent.title, sent.fileName, "thread-2", "message-2", "job-1",
                F.jobTurn.id.uuidString, F.conversationTurn.id.uuidString, request.id.uuidString, "northbridge",
            ]
            for text in written {
                for value in never { XCTAssertFalse(text.contains(value), "\(report.kind): \(value)") }
                XCTAssertNil(text.range(of: "\\b\(F.Planted.jobNumber)\\b", options: .regularExpression))
            }
            for audit in harness.audits {
                XCTAssertFalse(stored.contains(audit.attempt.uuidString), "only its fingerprint is kept")
                XCTAssertTrue(stored.contains(AuditFingerprint.of(audit.attempt.uuidString)), "and it is")
            }
        }
    }

    /// Nothing else can be put in one: its fields are the three lists and the made-up id.
    func testARecordHasNowhereToPutAnythingElse() throws {
        let audit = try XCTUnwrap(ReportAudit(.day, by: .email, result: .started, attempt: UUID()))
        XCTAssertEqual(Mirror(reflecting: audit).children.compactMap(\.label), ["kind", "target", "result", "attempt"])
        for route in ReportAudit.Route.allCases {
            XCTAssertNil(ReportAudit(.technical, by: route, result: .succeeded, attempt: UUID()))
        }
        let source = try F.source("Services/Diagnostics/ReportAudit.swift")
        XCTAssertTrue(source.contains("init?(_ contents: ReportContents.Kind, by route: Route, result: AuditResult, attempt: UUID)"))
        XCTAssertTrue(source.contains("record(audit.kind, actor: .wearer, target: audit.target, purpose: .wearerRequest,"))
        XCTAssertTrue(source.contains("result: audit.result, correlation: audit.attempt.uuidString)"))
        XCTAssertTrue(try F.source("App/ReportGathering.swift").contains("record: { audit in self.hipaaService.record(audit) }"))
    }

    // MARK: - When it can't be saved

    private struct Locked: Error {}

    /// A log with one record already in it, which can't save any more.
    private func brokenLog() -> (service: HIPAAComplianceService, store: MemoryAuditLogStore) {
        let store = MemoryAuditLogStore()
        let service = log(store)
        XCTAssertTrue(service.record(.appLaunched, target: .complianceMode))
        store.saveError = Locked()
        return (service, store)
    }

    private func tap(_ route: ReportAudit.Route, on model: ReportScreenModel) {
        switch route {
        case .email: model.email()
        case .share: model.share()
        case .save: model.save()
        }
    }

    /// With no first record, nothing opens, no file is left, and the screen says why. The log is
    /// left as it was. Once it can save again, the same tap works.
    func testNothingOpensWhenItsFirstRecordCantBeSaved() async throws {
        Config.hipaaMode = true
        for report in Self.reports where report.target != nil {
            for route in ReportAudit.Route.allCases {
                let label = "\(report.kind), \(route)"
                let harness = ReportScreenHarness(F.policy(medical: true, email: F.support))
                defer { harness.removeFiles() }
                let (service, store) = brokenLog()
                let before = store.stored
                harness.auditLog = service
                let model = await harness.opened(report.entry)
                tap(route, on: model)

                XCTAssertNil(model.sheet, label)
                XCTAssertEqual(model.status?.text, ReportWording.auditNotSaved, label)
                XCTAssertEqual(model.status?.kind, .error, label)
                XCTAssertEqual(harness.said.last, ReportWording.auditNotSaved, label)
                XCTAssertTrue(harness.filesOnDisk.isEmpty, label)
                XCTAssertEqual(harness.audits.map { $0.result }, [.started], "\(label): nothing ended")
                XCTAssertNotNil(model.report, "\(label): the report is still there to read")
                XCTAssertEqual(service.auditLog.map { $0.kind }, [.appLaunched], label)
                XCTAssertEqual(store.stored, before, label)
                XCTAssertEqual(service.lastPersistenceFailure, .save, label)
                XCTAssertEqual(AuditChain.verify(events: service.chain, checkpoint: nil), .intact, label)

                store.saveError = nil
                tap(route, on: model)
                XCTAssertNotNil(model.sheet, label)
                XCTAssertNil(model.status, label)
                XCTAssertEqual(service.auditLog.map { $0.result }.last, .started, label)
                model.close()
            }
        }
    }

    /// With no Mail account, Email opens the share sheet. It needs the record too, and the screen
    /// doesn't say the share sheet opened when it didn't.
    func testAnEmailThatWouldBecomeAShareNeedsItsRecordToo() async {
        Config.hipaaMode = true
        let harness = ReportScreenHarness(F.policy(medical: true, email: F.support))
        defer { harness.removeFiles() }
        harness.canSendMail = false
        harness.auditLog = brokenLog().service
        let model = await harness.opened(.day(F.now))
        model.email()
        XCTAssertNil(model.sheet)
        XCTAssertEqual(model.status?.text, ReportWording.auditNotSaved)
        XCTAssertEqual(harness.audits.map { $0.kind }, [.reportShare])
        XCTAssertTrue(harness.filesOnDisk.isEmpty)
    }

    /// A broken log doesn't hold up what needs no record: technical details, and any report while
    /// Medical Compliance is off.
    func testABrokenLogOnlyStopsWhatNeedsARecord() async throws {
        for medical in [true, false] {
            Config.hipaaMode = true
            let (service, store) = brokenLog()
            let before = store.stored
            Config.hipaaMode = medical
            for report in Self.reports where !medical || report.target == nil {
                for end in [End.sent, .shared, .saved] {
                    let label = "\(report.kind), \(end), medical \(medical)"
                    let harness = ReportScreenHarness(F.policy(medical: medical, email: F.support))
                    defer { harness.removeFiles() }
                    harness.auditLog = service
                    let model = await harness.opened(report.entry)
                    try send(model, end)
                    XCTAssertNotEqual(model.status?.text, ReportWording.auditNotSaved, label)
                    XCTAssertTrue(harness.filesOnDisk.isEmpty, label)
                }
            }
            XCTAssertEqual(store.stored, before, "medical \(medical)")
            XCTAssertEqual(service.auditLog.map { $0.kind }, [.appLaunched], "medical \(medical)")
        }
    }

    /// A pilot day that couldn't be recorded wasn't sent.
    func testAPilotDayThatCouldntBeRecordedIsntMarkedSent() async {
        Config.hipaaMode = true
        let policy = F.policy(medical: true, contacts: ["lead@northbridge.example"])
        for route in [ReportAudit.Route.email, .share] {
            let harness = ReportScreenHarness(policy)
            defer { harness.removeFiles() }
            harness.auditLog = brokenLog().service
            let model = await harness.opened(.pilot(day: F.now))
            XCTAssertNotNil(model.report, "\(route)")
            tap(route, on: model)
            XCTAssertNil(model.sheet, "\(route)")
            XCTAssertEqual(model.status?.text, ReportWording.auditNotSaved, "\(route)")
            XCTAssertTrue(harness.pilotDays.isEmpty, "\(route)")
        }
    }

    /// If only the end can't be saved, the report has already gone. It ends as usual, its file is
    /// removed, and the log has its start.
    func testAnEndThatCantBeSavedDoesntUndoWhatWasSent() async throws {
        Config.hipaaMode = true
        for end in [End.sent, .shared, .saved] {
            let harness = ReportScreenHarness(F.policy(medical: true, email: F.support))
            defer { harness.removeFiles() }
            let store = MemoryAuditLogStore()
            let service = log(store)
            harness.auditLog = service
            let model = await harness.opened(.day(F.now))
            try send(model, end) { store.saveError = Locked() }
            XCTAssertNil(model.sheet, "\(end)")
            XCTAssertNotEqual(model.status?.text, ReportWording.auditNotSaved, "\(end)")
            XCTAssertEqual(harness.audits.map { $0.result }, [.started, .succeeded], "\(end): both were tried")
            XCTAssertEqual(service.auditLog.map { $0.result }, [.started], "\(end)")
            XCTAssertEqual(AuditChain.verify(events: service.chain, checkpoint: nil), .intact, "\(end)")
            XCTAssertTrue(harness.filesOnDisk.isEmpty, "\(end)")
        }
    }

    // MARK: - Logs from before this change

    /// Two records as an earlier build stored them, with the digests it wrote. They were worked out
    /// apart from the app, from the format in `AuditChain.digest`.
    private static let earlierLog = """
        [{"digest":"2e0758c20ee24ecf70716a0336796135951f18cc63e66b21947a4593cf3de52e","event":{"actorClass":"owner","at":"2026-11-30T21:15:00.250Z",\
        "eventID":"6D0E2A51-7C1B-4B52-9E0B-0F6A3C5D7E11","kind":"complianceModeEnabled","policyVersion":"audit-1",\
        "purpose":"operations","result":"succeeded","targetClass":"complianceMode"},\
        "prevDigest":"0000000000000000000000000000000000000000000000000000000000000000","sequence":0},\
        {"digest":"51f5bb2d9188dc0f2293c3abbefd4b0c9c6e25b0493d9932c8e5a8adf03e742c","event":{"actorClass":"system","at":"2026-11-30T21:16:30.500Z","count":3,\
        "detailFingerprint":"0011223344556677","eventID":"A4C1D9F2-3E57-4D8A-8B16-92E7F0C4B533",\
        "kind":"exportReleased","legacyAction":"EXPORT_SHARE_COMPLETED","policyVersion":"audit-1",\
        "result":"succeeded","targetClass":"export"},"prevDigest":"2e0758c20ee24ecf70716a0336796135951f18cc63e66b21947a4593cf3de52e","sequence":1}]
        """

    func testALogFromBeforeThisStillDecodesAndVerifies() async throws {
        Config.hipaaMode = true
        let chain = try HIPAAComplianceService.decodeChain(from: Data(Self.earlierLog.utf8))
        XCTAssertEqual(chain.map { $0.event.kind }, [.complianceModeEnabled, .exportReleased])
        XCTAssertEqual(chain.map { $0.storedDigest }, chain.map { $0.digest }, "every digest is what it was")
        XCTAssertEqual(AuditChain.verify(events: chain, checkpoint: nil), .intact)

        // A report's records follow it, in the same chain, and it all verifies after a restart.
        let store = MemoryAuditLogStore()
        store.stored = Data(Self.earlierLog.utf8)
        let checkpoints = InMemoryAuditCheckpointStore()
        checkpoints.plant(sequence: 1, headDigest: chain[1].digest)
        let service = HIPAAComplianceService(store: store, checkpoints: checkpoints)
        XCTAssertEqual(service.lastIntegrityVerdict, .intact)
        let harness = ReportScreenHarness(F.policy(medical: true, email: F.support))
        harness.auditLog = service
        let model = await harness.opened(.day(F.now))
        try send(model, .draft)

        let restarted = HIPAAComplianceService(store: store, checkpoints: checkpoints)
        XCTAssertEqual(restarted.lastIntegrityVerdict, .intact)
        XCTAssertNil(restarted.lastPersistenceFailure)
        XCTAssertEqual(restarted.auditLog.map { $0.kind },
                       [.complianceModeEnabled, .exportReleased, .reportEmail, .reportEmail])
        XCTAssertEqual(restarted.auditLog.map { $0.result }, [.succeeded, .succeeded, .started, .draftSaved])
        XCTAssertEqual(restarted.chain.map { $0.sequence }, [0, 1, 2, 3])
        XCTAssertNil(store.quarantined)
    }

    /// Changing a report's record is found, as any other is.
    func testAChangedReportRecordBreaksTheChain() async throws {
        Config.hipaaMode = true
        let harness = ReportScreenHarness(F.policy(medical: true, email: F.support))
        let store = MemoryAuditLogStore()
        harness.auditLog = log(store)
        let model = await harness.opened(.day(F.now))
        try send(model, .sent)
        let stored = String(decoding: try XCTUnwrap(store.stored), as: UTF8.self)
        for (was, now) in [("\"dayReport\"", "\"jobReport\""), ("\"reportEmail\"", "\"reportSave\""),
                           ("\"started\"", "\"cancelled\"")] {
            XCTAssertTrue(stored.contains(was), was)
            let changed = stored.replacingOccurrences(of: was, with: now)
            let chain = try HIPAAComplianceService.decodeChain(from: Data(changed.utf8))
            XCTAssertEqual(AuditChain.verify(events: chain, checkpoint: nil), .broken(at: 0), was)
        }
    }

    /// The viewer and the exported log say what happened in fixed words.
    func testTheViewerSaysWhatHappened() {
        let event = AuditEvent(kind: .reportShare, actorClass: .wearer, targetClass: .jobReport,
                               purpose: .wearerRequest, result: .cancelled)
        XCTAssertEqual(event.action, "REPORT_SHARE")
        XCTAssertEqual(event.summary, "target=jobReport · actor=wearer · result=cancelled · purpose=wearerRequest")
    }
}
