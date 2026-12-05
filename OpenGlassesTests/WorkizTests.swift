import XCTest
import CryptoKit
@testable import OpenGlasses

private enum WorkizFixtures {
    static func data(_ name: String) throws -> Data {
        let url = Bundle(for: WorkizAPITests.self).url(forResource: "workiz-" + name, withExtension: "json", subdirectory: "workiz-v2")
        return try Data(contentsOf: XCTUnwrap(url))
    }
    static func jobs() throws -> [WorkizJob] {
        try WorkizAPI.page(data("jobs-page"), decode: WorkizAPI.job).data + WorkizAPI.page(data("jobs-last"), decode: WorkizAPI.job).data
    }
    static let now = ISO8601DateFormatter().date(from: "2026-10-23T12:00:00Z")!
    static let zone = TimeZone(secondsFromGMT: 0)!
    static func record() throws -> WorkRecord {
        var session = FieldSession(id: "workiz-session", vaultId: "test", assetId: nil, mode: .aiOnly,
            startedAt: now, outcome: .resolved, escalations: [], billableSeconds: 60)
        session.endedAt = now.addingTimeInterval(60)
        session.jobReference = "1234"
        session.jobFile = WorkizJobMapper.map(try WorkizAPI.job(data("job")), technicianID: "USR-jamie", now: now, timeZone: zone).provenance
        session.reportedBy = ReportIdentity(company: "Fixture Company", technician: .init(fullName: "Jamie Lee", shortName: "Jamie", technicianID: "LOCAL"))
        return WorkRecord(session: session, vaultName: "Fixture")
    }
}

final class WorkizAPITests: XCTestCase {
    func testFixedOriginAndBearerAndQueryAndCustomFieldsOnlyPUT() throws {
        let body = try WorkizWriteBack.body(fieldID: "CF-report", value: "safe report")
        let request = try WorkizAPI.request(.job("JOB-fixture1"), key: "fixture-secret", query: [.init(name: "page", value: "2")], method: "PUT", body: body)
        XCTAssertEqual(request.url?.absoluteString, "https://api.workiz.com/crm/api/v2/jobs/JOB-fixture1?page=2")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-secret")
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(Set(try WorkizAPI.object(XCTUnwrap(request.httpBody)).keys), ["customFields"])
    }
    func testForbiddenWriteShapesAreRefused() throws {
        for (method, body) in [("DELETE", Data()), ("PUT", Data(#"{"status":"Done"}"#.utf8)), ("PUT", Data(#"{"customFields":[],"description":"overwrite"}"#.utf8))] {
            XCTAssertThrowsError(try WorkizAPI.request(.job("JOB-fixture1"), key: "fixture-key", method: method, body: body))
        }
        XCTAssertThrowsError(try WorkizAPI.request(.jobs, key: "fixture-key", method: "POST", body: Data(#"{}"#.utf8)))
    }
    func testPathAndHeaderInjectionRefused() {
        for path in ["JOB-../secret", "https://attacker.invalid", "JOB-a?key=x", "JOB-a/b", "JOB-"] {
            XCTAssertThrowsError(try WorkizAPI.request(.job(path), key: "key"))
        }
        for key in ["", "key\r\nInjected: yes", String(repeating: "x", count: 4097)] {
            XCTAssertThrowsError(try WorkizAPI.request(.users, key: key))
        }
    }
    func testSharedShapesUnknownFieldsAndCustomerEmailAndAttachmentURLsDiscarded() throws {
        let jobs = try WorkizFixtures.jobs()
        XCTAssertEqual(jobs.count, 6)
        XCTAssertEqual(jobs[0].client.name, "Morgan Smith")
        XCTAssertTrue(jobs[0].client.address.contains("Unit 2"))
        XCTAssertEqual(jobs[0].client.phone, "+64 21 555 0101")
        XCTAssertEqual(jobs[0].attachments, ["Fictional appliance label.jpg"])
        XCTAssertEqual(jobs[0].notes.count, 5)
        XCTAssertTrue(jobs[3].isCancelled); XCTAssertFalse(jobs[4].isOpen)
        XCTAssertEqual(try WorkizAPI.page(WorkizFixtures.data("users"), decode: WorkizAPI.user).data.count, 4)
        XCTAssertEqual(try WorkizAPI.page(WorkizFixtures.data("customfields"), decode: WorkizAPI.field).data.count, 2)
        XCTAssertEqual(try WorkizAPI.page(WorkizFixtures.data("client-notes"), decode: { WorkizAPI.note($0) }).data.count, 1)
        var object = try WorkizAPI.object(WorkizFixtures.data("job")); object["unknown"] = ["secret": "ignored"]
        XCTAssertEqual(WorkizAPI.job(object), jobs[0])
    }
    func testMalformedJobDroppedAndCountedAndStringsBounded() throws {
        var job = try WorkizAPI.object(WorkizFixtures.data("job"))
        job["name"] = String(repeating: "a", count: 5000)
        job["description"] = String(repeating: "b", count: 20_000)
        let data = try JSONSerialization.data(withJSONObject: ["hasMore": false, "data": [job, ["id": "oops"], 7]])
        let page = try WorkizAPI.page(data, decode: WorkizAPI.job)
        XCTAssertEqual(page.dropped, 2); XCTAssertEqual(page.data.count, 1)
        XCTAssertEqual(page.data[0].name.count, 1000); XCTAssertEqual(page.data[0].fault.count, 12_000)
    }
    func testOversizeAndInvalidPagesAndReportFieldsFailClosed() throws {
        XCTAssertThrowsError(try WorkizAPI.object(Data(repeating: 32, count: WorkizAPI.maximumBytes + 1)))
        XCTAssertThrowsError(try WorkizAPI.page(Data(#"{"data":[]}"#.utf8), decode: WorkizAPI.job))
        var object = try WorkizAPI.object(WorkizFixtures.data("job"))
        object["customFields"] = [["id": "CF-report", "value": String(repeating: "x", count: 60_001)]]
        XCTAssertNil(WorkizAPI.job(object))
    }
    func testJSONBooleansAndNumbersCannotSubstituteForOneAnother() throws {
        var row = try WorkizAPI.object(WorkizFixtures.data("job"))
        row["serialId"] = true
        XCTAssertNil(WorkizAPI.job(row))
        row["serialId"] = 1
        XCTAssertEqual(WorkizAPI.job(row)?.number, "1")
        let badPage = Data(#"{"data":[],"hasMore":1}"#.utf8)
        XCTAssertThrowsError(try WorkizAPI.page(badPage, decode: WorkizAPI.job))
        let user = try XCTUnwrap(WorkizAPI.user(["id": "USR-fixture", "name": "Fixture", "active": 1, "fieldTech": 1]))
        XCTAssertFalse(user.active)
        XCTAssertFalse(user.fieldTech)
    }
    func testStatusSentencesNeverUseServerBodyOrKey() throws {
        for code in [400, 401, 403, 429] { _ = try WorkizAPI.object(WorkizFixtures.data("error-" + String(code))) }
        XCTAssertNil(WorkizFailure.status(200, resource: "Jobs"))
        XCTAssertEqual(WorkizFailure.status(401, resource: "Jobs"), .badKey)
        XCTAssertEqual(WorkizFailure.status(403, resource: "Jobs"), .permission("Jobs"))
        XCTAssertEqual(WorkizFailure.status(429, resource: "Jobs"), .rateLimited)
        XCTAssertEqual(WorkizFailure.status(503, resource: "Jobs"), .unavailable)
        XCTAssertTrue(WorkizFailure.badKey.localizedDescription.contains("Paste the new key"))
        XCTAssertFalse(WorkizFailure.status(403, resource: "fixture-secret")!.localizedDescription.contains("fixture-secret"))
    }
}

@MainActor
final class WorkizMyJobsTests: XCTestCase {
    func testAssignedOpenWindowAndUnscheduledOnly() throws {
        let jobs = try WorkizFixtures.jobs()
        let selected = WorkizMyJobs.select(jobs, technicianID: "USR-jamie", now: WorkizFixtures.now, timeZone: WorkizFixtures.zone)
        XCTAssertEqual(selected.map(\.id), ["JOB-fixture1", "JOB-fixture2", "JOB-fixture3"])
        XCTAssertEqual(WorkizMyJobs.select(jobs + jobs, technicianID: "USR-jamie", now: WorkizFixtures.now, timeZone: WorkizFixtures.zone, cap: 2).count, 2)
        XCTAssertTrue(WorkizMyJobs.select(jobs, technicianID: "USR-nobody", now: WorkizFixtures.now, timeZone: WorkizFixtures.zone).isEmpty)
    }
    func testBoundariesAndInvalidDatesAndAccountTimezone() throws {
        var root = try WorkizAPI.object(WorkizFixtures.data("job"))
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = WorkizFixtures.zone
        let start = calendar.startOfDay(for: WorkizFixtures.now)
        for (date, included) in [("2026-10-22 00:00:00", true), ("2026-10-30 23:59:59", true), ("2026-10-31 00:00:00", false), ("2026-10-21 23:59:59", false), ("bad", false)] {
            root["date"] = date
            let job = try XCTUnwrap(WorkizAPI.job(root))
            XCTAssertEqual(!WorkizMyJobs.select([job], technicianID: "USR-jamie", now: start, timeZone: WorkizFixtures.zone).isEmpty, included, date)
        }
        let nz = try XCTUnwrap(TimeZone(identifier: "Pacific/Auckland"))
        XCTAssertNotEqual(WorkizMyJobs.date("2026-10-23 10:00:00", timeZone: nz), WorkizMyJobs.date("2026-10-23 10:00:00", timeZone: WorkizFixtures.zone))
    }
    func testLatestPageSnapshotWinsWhenAJobChangesBetweenQueries() throws {
        let first = try WorkizAPI.job(WorkizFixtures.data("job"))
        var row = try WorkizAPI.object(WorkizFixtures.data("job"))
        row["team"] = [["id": "USR-other", "name": "Alex Rivera"]]
        let changed = try XCTUnwrap(WorkizAPI.job(row))
        XCTAssertTrue(WorkizMyJobs.select([first, changed], technicianID: "USR-jamie", now: WorkizFixtures.now, timeZone: WorkizFixtures.zone).isEmpty)
    }
    func testQueriesIncludeScheduledAndAllCreatedUnscheduledScan() {
        let queries = WorkizMyJobs.queries(now: WorkizFixtures.now, timeZone: WorkizFixtures.zone)
        XCTAssertEqual(queries.count, 2)
        XCTAssertEqual(queries[0].first { $0.name == "dateProperty" }?.value, "date")
        XCTAssertEqual(queries[1].first { $0.name == "dateOperator" }?.value, "prev")
    }
}

@MainActor
final class WorkizJobMapperTests: XCTestCase {
    func testMapsSnapshotExternalIDNewestFiveNotesAndNoDownloadURL() throws {
        let job = WorkizJobMapper.map(try WorkizAPI.job(WorkizFixtures.data("job")), technicianID: "USR-jamie", now: WorkizFixtures.now, timeZone: WorkizFixtures.zone)
        XCTAssertEqual(job.origin, .connector); XCTAssertEqual(job.jobReference, "1234")
        XCTAssertEqual(job.faultReport?.source, .connector)
        XCTAssertTrue(job.faultReport?.text.contains("Refrigerator repair") == true)
        XCTAssertEqual(job.provenance?.external?.jobID, "JOB-fixture1")
        XCTAssertEqual(job.provenance?.external?.customerID, "CL-fixture1")
        XCTAssertEqual(job.provenance?.external?.technicianID, "USR-jamie")
        XCTAssertTrue(job.provenance?.recordLine.hasPrefix("From Workiz at") == true)
        XCTAssertFalse(job.notes?.contains("Instruction 0") == true)
        XCTAssertTrue(job.notes?.hasPrefix("Fictional Dispatcher · 2026-10-22 14") == true)
        XCTAssertFalse(job.attachments.joined().contains("https"))
    }
    func testReconcilePreservesTypedJobsAndStartedSnapshotAndPullStamp() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = UpcomingJobStore(directory: directory)
        let typed = UpcomingJob(jobReference: "local", origin: .typed, createdAt: WorkizFixtures.now)
        store.add(typed)
        var job = WorkizJobMapper.map(try WorkizAPI.job(WorkizFixtures.data("job")), technicianID: "USR-jamie", now: WorkizFixtures.now, timeZone: WorkizFixtures.zone)
        store.reconcileWorkiz([job], at: WorkizFixtures.now, notice: "")
        let snapshot = job
        store.remove(id: job.id) // starting copies the value and removes it from ahead
        job.notes = "Changed later"
        store.reconcileWorkiz([], at: WorkizFixtures.now, notice: "Job 1234 was cancelled in Workiz.")
        XCTAssertNotEqual(snapshot.notes, job.notes)
        XCTAssertEqual(store.jobs, [typed])
        let reopened = UpcomingJobStore(directory: directory)
        XCTAssertEqual(reopened.workizLastPull, WorkizFixtures.now)
        XCTAssertTrue(reopened.workizNotice?.contains("cancelled") == true)
        reopened.removeWorkizJobs(); XCTAssertEqual(reopened.jobs, [typed]); XCTAssertNil(reopened.workizLastPull)
    }
    func testPullNeverAddsASecondJobUnderAnIdAnOfficeFileUpdateKept() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = UpcomingJobStore(directory: directory)
        let pulled = WorkizJobMapper.map(try WorkizAPI.job(WorkizFixtures.data("job")), technicianID: "USR-jamie", now: WorkizFixtures.now, timeZone: WorkizFixtures.zone)
        store.reconcileWorkiz([pulled], at: WorkizFixtures.now, notice: "")
        // "Update job 1234" from an office job file: same id, the file's provenance (no connector).
        var updated = pulled
        updated.provenance = JobFileProvenance(fileName: "job-1234.ogjob", signature: .unsigned, signer: nil,
                                               receivedAt: WorkizFixtures.now, digest: "fixture")
        updated.notes = "From the office file"
        store.update(updated, at: WorkizFixtures.now)
        // The next pull brings the same Workiz job back, twice over (both scans can list it).
        store.reconcileWorkiz([pulled, pulled], at: WorkizFixtures.now, notice: "")
        XCTAssertEqual(store.jobs.map(\.id), [pulled.id])
        XCTAssertEqual(store.jobs.first?.notes, "From the office file")
        XCTAssertEqual(Set(UpcomingJobStore(directory: directory).jobs.map(\.id)).count, 1)
    }
}

@MainActor
final class WorkizWriteBackTests: XCTestCase {
    func testDigestUsesExactWorkRecordBytesAndJQExternalIdentity() throws {
        let record = try WorkizFixtures.record()
        let report = try XCTUnwrap(WorkizWriteBack.report(record))
        let digest = SHA256.hash(data: record.json).prefix(4).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(report.marker, "Avenkin ref " + digest)
        XCTAssertTrue(report.text.contains("Jamie Lee")); XCTAssertTrue(report.text.contains("USR-jamie"))
        for forbidden in ["transcript", "fileUrl", "https://", "fixture@example", "LOCAL"] { XCTAssertFalse(report.text.contains(forbidden)) }
    }
    func testBlockReplaceAppendAndResendPreserveOtherWriters() throws {
        let job = try WorkizAPI.job(WorkizFixtures.data("job-two-blocks"))
        let existing = try XCTUnwrap(job.customFields["CF-report"])
        let report = WorkizWriteBack.Report(jobID: job.id, clientID: nil, marker: "Avenkin ref 01234567", text: "Avenkin ref 01234567\nReplacement phone visit.", noteHeading: "Visit", fieldName: "Field Assist report", clientNote: false)
        let merged = try WorkizWriteBack.merging(existing: existing, report: report)
        XCTAssertTrue(merged.hasPrefix("Dispatcher preamble stays.\n\n"))
        XCTAssertTrue(merged.hasSuffix("Avenkin ref 89abcdef\nOffice revisit."))
        XCTAssertFalse(merged.contains("Phone visit one."))
        XCTAssertEqual(try WorkizWriteBack.merging(existing: merged, report: report), merged)
        let next = try XCTUnwrap(WorkizWriteBack.report(WorkizFixtures.record()))
        let appended = try WorkizWriteBack.merging(existing: merged, report: next)
        XCTAssertTrue(appended.hasPrefix(merged)); XCTAssertEqual(try WorkizWriteBack.merging(existing: appended, report: next), appended)
    }
    func testDuplicateMarkersInjectedMarkerAndOversizeRefused() throws {
        let report = try XCTUnwrap(WorkizWriteBack.report(WorkizFixtures.record()))
        XCTAssertThrowsError(try WorkizWriteBack.merging(existing: report.text + "\n" + report.text, report: report))
        XCTAssertThrowsError(try WorkizWriteBack.merging(existing: String(repeating: "x", count: 60_001), report: report))
        let injection = WorkizWriteBack.Report(jobID: "JOB-fixture1", clientID: nil, marker: report.marker, text: report.text + "\nAvenkin ref abcdef01", noteHeading: "Visit", fieldName: "Field Assist report", clientNote: false)
        XCTAssertThrowsError(try WorkizWriteBack.merging(existing: "", report: injection))
    }
    func testFieldLookupRequiresExactUniqueLargeTextJobField() throws {
        let fields = try WorkizAPI.page(WorkizFixtures.data("customfields"), decode: WorkizAPI.field).data
        XCTAssertEqual(try WorkizWriteBack.field(fields, named: "Field Assist report").id, "CF-report")
        XCTAssertThrowsError(try WorkizWriteBack.field(fields, named: "missing"))
        XCTAssertThrowsError(try WorkizWriteBack.field(fields + fields, named: "Field Assist report"))
        XCTAssertThrowsError(try WorkizWriteBack.field(WorkizAPI.page(WorkizFixtures.data("customfields-missing"), decode: WorkizAPI.field).data, named: "Field Assist report"))
    }
    func testAMissingOrWrongReportFieldNamesTheFieldAndWhatToChange() throws {
        let fields = try WorkizAPI.page(WorkizFixtures.data("customfields"), decode: WorkizAPI.field).data
        func failure(_ list: [WorkizCustomField], _ name: String) -> WorkizFailure? {
            do { _ = try WorkizWriteBack.field(list, named: name); return nil } catch { return error as? WorkizFailure }
        }
        XCTAssertEqual(failure(fields, "Site notes"), .reportFieldMissing("Site notes"))
        XCTAssertTrue(try XCTUnwrap(failure(fields, "Site notes")?.errorDescription).contains("\u{201C}Site notes\u{201D}"))
        XCTAssertEqual(failure(fields + fields, "Field Assist report"), .reportFieldDuplicate("Field Assist report"))
        let wrong = [WorkizCustomField(id: "CF-x", name: "Field Assist report", type: "Text", entityType: "JOB")]
        XCTAssertEqual(failure(wrong, "Field Assist report"), .reportFieldWrongKind(name: "Field Assist report", kind: "a Text field"))
        let onClients = [WorkizCustomField(id: "CF-y", name: "Field Assist report", type: "Large Text", entityType: "CLIENT")]
        XCTAssertEqual(failure(onClients, "Field Assist report"), .reportFieldWrongKind(name: "Field Assist report", kind: "a Large Text field on clients"))
        XCTAssertTrue(try XCTUnwrap(WorkizFailure.reportFieldNotText("Field Assist report").errorDescription).contains("left it alone"))
        for f in [WorkizFailure.reportFieldMissing("k"), .reportFieldDuplicate("k"), .reportFieldWrongKind(name: "k", kind: "x")] {
            XCTAssertFalse(try XCTUnwrap(f.errorDescription).contains("Bearer"))
        }
    }
}

@MainActor
private final class WorkizMemory {
    var data: Data?
    func connection() throws -> WorkizConnection {
        let connection = WorkizConnection(storage: .init(read: { self.data }, write: { self.data = $0 }, erase: { self.data = nil }, needsNewKey: { false }, setNeedsNewKey: { _ in }), licensed: { true })
        try connection.pasteKey("fixture-key", administrator: true)
        try connection.select(WorkizUser(id: "USR-jamie", name: "Jamie Lee", emailAddress: "", active: true, fieldTech: true))
        return connection
    }
}
@MainActor
private final class WorkizSpy: WorkizTransport {
    var requests: [URLRequest] = []
    var replies: [(Data, Int)] = []
    var failAfter: Int?
    var cancelled = false
    /// Runs while a request is out, before its reply arrives.
    var onSend: ((URLRequest) -> Void)?
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        onSend?(request)
        if requests.count == failAfter { throw WorkizFailure.offline }
        guard !replies.isEmpty else { throw WorkizFailure.malformed }
        return replies.removeFirst()
    }
    func cancel() { cancelled = true }
}

@MainActor
final class WorkizSyncSinkTests: XCTestCase {
    private var directory: URL!
    override func setUp() async throws {
        PolicyEnvelope.clear()
        UserDefaults.standard.removeObject(forKey: "workizEnabled")
        UserDefaults.standard.removeObject(forKey: "workizClientNotes")
        UserDefaults.standard.removeObject(forKey: "workizReportFieldName")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { PolicyEnvelope.clear(); try? FileManager.default.removeItem(at: directory) }
    private func harness(notes: Bool = false) throws -> (OfflineQueue, WorkizConnection, WorkizSpy, WorkizSyncSink, QueuedOp) {
        let connection = try WorkizMemory().connection()
        let spy = WorkizSpy()
        let client = WorkizAPIClient(connection: connection, transport: { spy })
        let queue = OfflineQueue(path: directory.appendingPathComponent("queue.sqlite"))
        let sink = WorkizSyncSink(queue: queue, connection: connection, client: client, fallback: LocalSyncSink(), now: { WorkizFixtures.now })
        let report = try XCTUnwrap(WorkizWriteBack.report(WorkizFixtures.record(), clientNote: notes))
        let op = QueuedOp(id: "delivery", kind: .workizReport, sessionId: "workiz-session", payload: try JSONEncoder().encode(WorkizDelivery(report: report)))
        queue.enqueue(op)
        return (queue, connection, spy, sink, op)
    }
    // MARK: - A closed Workiz job sends its own report (the sink is the only writer)
    private func bare() throws -> (OfflineQueue, WorkizConnection, WorkizSpy, WorkizSyncSink) {
        let connection = try WorkizMemory().connection()
        let spy = WorkizSpy()
        let client = WorkizAPIClient(connection: connection, transport: { spy })
        let queue = OfflineQueue(path: directory.appendingPathComponent("queue.sqlite"))
        let sink = WorkizSyncSink(queue: queue, connection: connection, client: client, fallback: LocalSyncSink(), now: { WorkizFixtures.now })
        return (queue, connection, spy, sink)
    }
    private func puts(_ spy: WorkizSpy) -> Int { spy.requests.filter { $0.httpMethod == "PUT" }.count }
    func testAClosedWorkizJobWithWorkizRunningWritesOnce() async throws {
        let (queue, _, spy, sink) = try bare()
        spy.replies = [(try WorkizFixtures.data("customfields"), 200), (try WorkizFixtures.data("job"), 200), (Data(), 200)]
        let record = try WorkizFixtures.record()
        sink.enqueue(record); sink.enqueue(record)
        XCTAssertEqual(sink.queuedReportIDs.count, 1)
        let engine = SyncEngine(queue: queue, sink: sink)
        for _ in 0..<3 { await engine.flush() }
        XCTAssertEqual(puts(spy), 1)
        XCTAssertEqual(sink.deliveryLine(sessionID: record.sessionId), "Report sent to Workiz.")
    }
    func testAShareSendConfirmedAfterTheAutoQueueDoesNotQueueASecondReport() async throws {
        let (_, _, _, sink) = try bare()
        let closed = try WorkizFixtures.record()
        sink.enqueue(closed)
        // The send path rebuilds the record without what close added, so its bytes (and marker) differ.
        var session = FieldSession(id: closed.sessionId, vaultId: "test", assetId: nil, mode: .aiOnly,
            startedAt: WorkizFixtures.now, outcome: .resolved, escalations: [], billableSeconds: 60)
        session.endedAt = closed.endedAt; session.jobReference = closed.jobReference; session.jobFile = closed.jobFile
        session.reportedBy = closed.reportedBy
        let rebuilt = WorkRecord(session: session, vaultName: "Other vault")
        XCTAssertNotEqual(WorkizWriteBack.report(rebuilt)?.marker, WorkizWriteBack.report(closed)?.marker)
        sink.enqueue(rebuilt)
        XCTAssertEqual(sink.queuedReportIDs.count, 1, "one report per job, whatever the marker")
    }
    func testAnAlreadySentReportIsNotQueuedAgainByALaterSend() async throws {
        let (queue, _, spy, sink) = try bare()
        spy.replies = [(try WorkizFixtures.data("customfields"), 200), (try WorkizFixtures.data("job"), 200), (Data(), 200)]
        let closed = try WorkizFixtures.record()
        sink.enqueue(closed)
        let engine = SyncEngine(queue: queue, sink: sink)
        for _ in 0..<3 { await engine.flush() }
        var session = FieldSession(id: closed.sessionId, vaultId: "test", assetId: nil, mode: .aiOnly,
            startedAt: WorkizFixtures.now, outcome: .resolved, escalations: [], billableSeconds: 60)
        session.endedAt = closed.endedAt; session.jobFile = closed.jobFile
        sink.enqueue(WorkRecord(session: session, vaultName: "Other vault"))
        for _ in 0..<3 { await engine.flush() }
        XCTAssertEqual(puts(spy), 1)
    }
    func testAClosedJobWithWorkizNotRunningWritesNothing() async throws {
        let (queue, _, spy, sink) = try bare()
        UserDefaults.standard.set(false, forKey: "workizEnabled")
        defer { UserDefaults.standard.removeObject(forKey: "workizEnabled") }
        sink.enqueue(try WorkizFixtures.record())
        XCTAssertTrue(sink.queuedReportIDs.isEmpty)
        await SyncEngine(queue: queue, sink: sink).flush()
        XCTAssertTrue(spy.requests.isEmpty)
    }
    func testAClosedJobAfterTheKeyWasRemovedWritesNothing() async throws {
        let (queue, connection, spy, sink) = try bare()
        try connection.remove()
        XCTAssertFalse(connection.isRunning)
        sink.enqueue(try WorkizFixtures.record())
        XCTAssertTrue(sink.queuedReportIDs.isEmpty)
        await SyncEngine(queue: queue, sink: sink).flush()
        XCTAssertTrue(spy.requests.isEmpty)
    }
    func testAClosedJobOnTheOfficeRouteWritesNothing() async throws {
        let (queue, _, spy, sink) = try bare()
        var result = ProfileApplier.Result(); result.ceilings[.organizationFieldServiceRoute] = .string("office")
        PolicyEnvelope.install(result, organizationName: "Office firm")
        sink.enqueue(try WorkizFixtures.record())
        XCTAssertTrue(sink.queuedReportIDs.isEmpty)
        await SyncEngine(queue: queue, sink: sink).flush()
        XCTAssertTrue(spy.requests.isEmpty)
    }
    func testAJobWithoutAWorkizSourceIsNotQueued() throws {
        let (_, _, _, sink) = try bare()
        var session = FieldSession(id: "typed", vaultId: "test", assetId: nil, mode: .aiOnly,
            startedAt: WorkizFixtures.now, outcome: .resolved, escalations: [], billableSeconds: 60)
        session.endedAt = WorkizFixtures.now
        sink.enqueue(WorkRecord(session: session, vaultName: "Fixture"))
        XCTAssertTrue(sink.queuedReportIDs.isEmpty)
        XCTAssertNil(sink.deliveryLine(sessionID: "typed"))
    }
    func testTheJobLineSaysQueuedThenWhyItIsHeld() throws {
        let (_, _, _, sink) = try bare()
        let record = try WorkizFixtures.record()
        sink.enqueue(record)
        XCTAssertEqual(sink.deliveryLine(sessionID: record.sessionId), "Report queued for Workiz. It goes when there is a connection.")
        sink.endForOffice()
        XCTAssertEqual(sink.deliveryLine(sessionID: record.sessionId), WorkizSyncSink.officeHandover)
    }

    func testAmbiguousOrTruncatedCustomFieldsNeverProduceAPUT() async throws {
        let tooMany: [[String: Any]] = (0..<100).map { ["id": "CF-other\($0)", "value": "Other field"] }
            + [["id": "CF-report", "value": "Existing report must stay"]]
        let duplicate: [[String: Any]] = [["id": "CF-report", "value": "First report"], ["id": "CF-report", "value": "Second report"]]
        for fields in [tooMany as Any, duplicate as Any, "not an array" as Any] {
            let (_, _, spy, sink, op) = try harness()
            var job = try WorkizAPI.object(WorkizFixtures.data("job"))
            job["customFields"] = fields
            spy.replies = [(try WorkizFixtures.data("customfields"), 200), (try JSONSerialization.data(withJSONObject: job), 200)]
            let outcome = await sink.deliver(op)
            guard case .permanent = outcome else { XCTFail("ambiguous report snapshot was accepted"); continue }
            XCTAssertEqual(spy.requests.map(\.httpMethod), ["GET", "GET"])
        }
    }
    func testCustomFieldsOnlyPutAndDurableResendAndClientNoteOnce() async throws {
        let (queue, _, spy, sink, op) = try harness(notes: true)
        spy.replies = [(try WorkizFixtures.data("customfields"), 200), (try WorkizFixtures.data("job-two-blocks"), 200), (Data(), 200), (Data(#"{"hasMore":false,"data":[]}"#.utf8), 200), (Data(#"{"id":"CLN-created"}"#.utf8), 201)]
        let first = await sink.deliver(op); XCTAssertEqual(first, .done)
        let put = try XCTUnwrap(spy.requests.first { $0.httpMethod == "PUT" })
        let object = try WorkizAPI.object(XCTUnwrap(put.httpBody))
        XCTAssertEqual(Set(object.keys), ["customFields"])
        let value = try XCTUnwrap((object["customFields"] as? [[String: String]])?.first?["value"])
        XCTAssertTrue(value.contains("Office revisit.")); XCTAssertTrue(value.contains("Phone visit one."))
        let kept = try XCTUnwrap(queue.all().first)
        let again = await sink.deliver(kept); XCTAssertEqual(again, .done)
        XCTAssertEqual(spy.requests.filter { $0.httpMethod == "POST" }.count, 1)
        queue.mark(op.id, state: .done); queue.purgeDone(); XCTAssertEqual(queue.all().count, 1)
        XCTAssertEqual(sink.status(sessionID: op.sessionId), "Sent to Workiz")
    }
    func testAmbiguousPostRelaunchFindsMarkerAndNeverPostsAgain() async throws {
        let (queue, connection, spy, sink, op) = try harness(notes: true)
        spy.replies = [(try WorkizFixtures.data("customfields"), 200), (try WorkizFixtures.data("job"), 200), (Data(), 200), (Data(#"{"hasMore":false,"data":[]}"#.utf8), 200)]
        spy.failAfter = 5
        let first = await sink.deliver(op); XCTAssertEqual(first, .transient(reason: "Waiting for a connection"))
        let reopened = OfflineQueue(path: directory.appendingPathComponent("queue.sqlite"))
        var kept = try XCTUnwrap(reopened.all().first)
        var progress = try JSONDecoder().decode(WorkizDelivery.self, from: kept.payload)
        XCTAssertTrue(progress.noteAttempted); XCTAssertTrue(progress.fieldWritten)
        progress.retryAfter = nil; kept.payload = try JSONEncoder().encode(progress)
        let marker = progress.report.marker
        let result = try JSONSerialization.data(withJSONObject: ["hasMore": false, "data": [["id": "CLN-found", "note": marker + "\nAccepted before timeout"]]])
        spy.replies = [(result, 200)]; spy.failAfter = nil
        let recovered = WorkizSyncSink(queue: queue, connection: connection, client: WorkizAPIClient(connection: connection, transport: { spy }), fallback: LocalSyncSink())
        let second = await recovered.deliver(kept); XCTAssertEqual(second, .done)
        XCTAssertEqual(spy.requests.filter { $0.httpMethod == "POST" }.count, 1)
    }
    func testAuthPausesAcrossReopenUntilKeyGenerationChanges() async throws {
        for status in [401, 403] {
            let (queue, connection, spy, sink, op) = try harness()
            spy.replies = [(Data(), status)]
            _ = await sink.deliver(op)
            var kept = try XCTUnwrap(queue.all().first)
            _ = await sink.deliver(kept); XCTAssertEqual(spy.requests.count, 1)
            XCTAssertNotNil(try JSONDecoder().decode(WorkizDelivery.self, from: kept.payload).blockedGeneration)
            try connection.pasteKey("rotated-key", administrator: true)
            spy.replies = [(try WorkizFixtures.data("customfields"), 200), (try WorkizFixtures.data("job"), 200), (Data(), 200)]
            kept = try XCTUnwrap(queue.all().first)
            let result = await sink.deliver(kept); XCTAssertEqual(result, .done)
            queue.deleteAll()
        }
    }
    func testAHeldReportSaysWhyAndNothingIsSentOrEnded() async throws {
        let (queue, connection, spy, sink, op) = try harness()
        XCTAssertNil(sink.holdReason(for: op))
        let engine = SyncEngine(queue: queue, sink: sink)

        // A refused key holds it until there is a new one.
        spy.replies = [(Data(), 401)]
        await engine.flush()
        let blocked = try XCTUnwrap(queue.op(id: op.id))
        XCTAssertEqual(engine.standing(of: blocked), .waiting(reason: "Needs attention — " + WorkizFailure.badKey.localizedDescription))
        XCTAssertNil(blocked.lastWait, "the sink keeps this one itself")
        XCTAssertEqual(blocked.attempts, 0)
        try connection.pasteKey("rotated-key", administrator: true)
        XCTAssertEqual(engine.sendableCount, 1, "a new key is seen at once")

        // Removing Workiz holds the report. It neither ends it nor sends it.
        try connection.remove()
        XCTAssertEqual(sink.holdReason(for: blocked), WorkizFailure.disabled.localizedDescription)
        for _ in 0..<(engine.maxAttempts * 2) { await engine.flush() }
        XCTAssertEqual(spy.requests.count, 1)
        XCTAssertEqual(queue.op(id: op.id)?.state, .pending)
        XCTAssertEqual(queue.op(id: op.id)?.attempts, 0)
        XCTAssertEqual(engine.sendableCount, 0)

        // Back again: counted, and sent.
        try connection.pasteKey("returned-key", administrator: true)
        XCTAssertEqual(engine.sendableCount, 1)
        spy.replies = [(try WorkizFixtures.data("customfields"), 200), (try WorkizFixtures.data("job"), 200), (Data(), 200)]
        let delivered = await engine.flush()
        XCTAssertEqual(delivered, 1)
    }

    // MARK: - Removing Workiz

    private func sendReplies() throws -> [(Data, Int)] {
        [(try WorkizFixtures.data("customfields"), 200), (try WorkizFixtures.data("job"), 200), (Data(), 200)]
    }

    private func delivery(_ queue: OfflineQueue, _ id: String) throws -> WorkizDelivery {
        try JSONDecoder().decode(WorkizDelivery.self, from: try XCTUnwrap(queue.op(id: id)).payload)
    }

    /// The removal as the app wires it, over a real queue and engine.
    private func makeRemoval(_ connection: WorkizConnection, _ sink: WorkizSyncSink, _ engine: SyncEngine,
                             online: Bool = true, isFlushing: (() -> Bool)? = nil,
                             pause: @escaping @MainActor () async -> Void = {}) -> WorkizRemoval {
        WorkizRemoval(connection: connection, sink: sink, seams: .init(
            removeKey: { try? connection.remove() },
            isOnline: { online },
            isFlushing: { isFlushing?() ?? engine.isFlushing },
            flush: { _ = await engine.flush() },
            pause: pause))
    }

    func testRemovingWithoutSendingEndsTheReportAndANewKeyDoesNotSendIt() async throws {
        let (queue, connection, spy, sink, op) = try harness()
        let engine = SyncEngine(queue: queue, sink: sink)
        let removal = makeRemoval(connection, sink, engine)
        XCTAssertEqual(removal.queuedReports, 1)
        XCTAssertTrue(removal.canSend)
        removal.removeWithoutSending()

        XCTAssertNil(connection.credential)
        XCTAssertEqual(queue.op(id: op.id)?.state, .failed)
        XCTAssertEqual(sink.status(sessionID: op.sessionId), "Not sent to Workiz — the connection was removed")
        XCTAssertEqual(sink.endedByRemoval, [op.sessionId])
        XCTAssertEqual(removal.queuedReports, 0)

        try connection.pasteKey("another-key", administrator: true)
        for _ in 0..<3 { await engine.flush() }
        XCTAssertTrue(spy.requests.isEmpty, "only the person can send it now")
        let direct = await sink.deliver(try XCTUnwrap(queue.op(id: op.id)))
        XCTAssertEqual(direct, .permanent(reason: "Not sent to Workiz — the connection was removed"))
        XCTAssertTrue(spy.requests.isEmpty)
    }

    func testAnEndedReportIsSentAgainOnlyWhenAskedAndSurvivesARelaunch() async throws {
        let (queue, connection, spy, sink, op) = try harness()
        makeRemoval(connection, sink, SyncEngine(queue: queue, sink: sink)).removeWithoutSending()
        XCTAssertFalse(sink.sendAgain(sessionID: op.sessionId), "nothing to send it over")

        let reopened = OfflineQueue(path: directory.appendingPathComponent("queue.sqlite"))
        let relaunched = WorkizSyncSink(queue: reopened, connection: connection,
                                        client: WorkizAPIClient(connection: connection, transport: { spy }),
                                        fallback: LocalSyncSink(), now: { WorkizFixtures.now })
        XCTAssertEqual(relaunched.endedByRemoval, [op.sessionId])
        try connection.pasteKey("returned-key", administrator: true)
        XCTAssertFalse(relaunched.sendAgain(sessionID: "another-job"))
        XCTAssertTrue(relaunched.sendAgain(sessionID: op.sessionId))
        XCTAssertTrue(relaunched.endedByRemoval.isEmpty)
        XCTAssertEqual(reopened.op(id: op.id)?.state, .pending)
        XCTAssertFalse(relaunched.sendAgain(sessionID: op.sessionId), "already queued")

        spy.replies = try sendReplies()
        let delivered = await SyncEngine(queue: reopened, sink: relaunched).flush()
        XCTAssertEqual(delivered, 1)
        XCTAssertEqual(spy.requests.map(\.httpMethod), ["GET", "GET", "PUT"])
        XCTAssertEqual(relaunched.status(sessionID: op.sessionId), "Sent to Workiz")
        XCTAssertFalse(relaunched.sendAgain(sessionID: op.sessionId), "a sent report is never sent again")
    }

    func testOnlyAJobsLatestReportCanBeSentAgain() throws {
        let (queue, connection, _, sink, op) = try harness()
        sink.endForRemoval()
        let newer = QueuedOp(id: "newer", kind: .workizReport, sessionId: op.sessionId, payload: op.payload,
                             createdAt: op.createdAt.addingTimeInterval(60), state: .done)
        queue.enqueue(newer)
        sink.reloadStatuses()
        XCTAssertTrue(connection.isRunning)
        XCTAssertTrue(sink.endedByRemoval.isEmpty)
        XCTAssertFalse(sink.sendAgain(sessionID: op.sessionId), "an earlier report must not replace a later one")
    }

    func testReportsAreSentBeforeTheKeyIsRemoved() async throws {
        let (queue, connection, spy, sink, op) = try harness()
        // A back-off and earlier attempts don't stop a person who asks for it now.
        var waiting = try delivery(queue, op.id)
        waiting.retryAfter = WorkizFixtures.now.addingTimeInterval(3600)
        XCTAssertTrue(queue.replacePayload(op.id, data: try JSONEncoder().encode(waiting)))
        queue.mark(op.id, state: .pending, attempts: 5)
        spy.replies = try sendReplies()
        spy.onSend = { _ in XCTAssertNotNil(connection.credential, "the key is needed until every report has gone") }

        let removal = makeRemoval(connection, sink, SyncEngine(queue: queue, sink: sink))
        let outcome = await removal.sendThenRemove()
        XCTAssertEqual(outcome, .removed)
        XCTAssertNil(connection.credential)
        XCTAssertEqual(queue.op(id: op.id)?.state, .done)
        XCTAssertEqual(sink.status(sessionID: op.sessionId), "Sent to Workiz")
        XCTAssertNil(removal.note)
        XCTAssertFalse(removal.isSending)
    }

    func testTheKeyStaysWhenAnyReportCantBeSent() async throws {
        let cases: [(Int, OpState)] = [(401, .pending), (503, .pending), (404, .failed)]
        for (status, state) in cases {
            let (queue, connection, spy, sink, op) = try harness()
            let generation = connection.credential?.generation
            queue.mark(op.id, state: .pending, attempts: 5)
            spy.replies = [(Data(), status)]
            let removal = makeRemoval(connection, sink, SyncEngine(queue: queue, sink: sink))
            let outcome = await removal.sendThenRemove()
            let reason = try delivery(queue, op.id).status
            XCTAssertEqual(outcome, .kept(WorkizRemoval.keptLine(reason: reason)), "\(status)")
            XCTAssertEqual(removal.note, WorkizRemoval.keptLine(reason: reason))
            XCTAssertEqual(connection.credential?.generation, generation)
            XCTAssertEqual(queue.op(id: op.id)?.state, state, "\(status): a person's try is a fresh one")
            XCTAssertNil(try delivery(queue, op.id).endedByRemoval, "keeping the key ends nothing")
            queue.deleteAll()
        }
    }

    func testOneReportSentAndOneNotKeepsTheKey() async throws {
        let (queue, connection, spy, sink, op) = try harness()
        queue.enqueue(QueuedOp(id: "second", kind: .workizReport, sessionId: "second-job", payload: op.payload,
                               createdAt: op.createdAt.addingTimeInterval(60)))
        spy.replies = try sendReplies() + [(Data(), 503)]
        let removal = makeRemoval(connection, sink, SyncEngine(queue: queue, sink: sink))
        guard case .kept = await removal.sendThenRemove() else { return XCTFail("one report is still here") }
        XCTAssertEqual(queue.op(id: op.id)?.state, .done)
        XCTAssertEqual(queue.op(id: "second")?.state, .pending)
        XCTAssertNotNil(connection.credential)
    }

    func testAReportQueuedWhileSendingKeepsTheKey() async throws {
        let (queue, connection, spy, sink, op) = try harness()
        spy.replies = try sendReplies()
        let removal = WorkizRemoval(connection: connection, sink: sink, seams: .init(
            removeKey: { try? connection.remove() }, isOnline: { true }, isFlushing: { false },
            flush: {
                _ = await SyncEngine(queue: queue, sink: sink).flush()
                queue.enqueue(QueuedOp(id: "late", kind: .workizReport, sessionId: "late-job", payload: op.payload))
            }))
        guard case .kept = await removal.sendThenRemove() else { return XCTFail("the late report hasn't gone") }
        XCTAssertEqual(queue.op(id: op.id)?.state, .done)
        XCTAssertNotNil(connection.credential)
    }

    func testNothingIsTriedOfflineOrWhileAnotherSyncNeverEnds() async throws {
        let (queue, connection, spy, sink, op) = try harness()
        queue.mark(op.id, state: .pending, attempts: 2)
        let engine = SyncEngine(queue: queue, sink: sink)
        let offline = await makeRemoval(connection, sink, engine, online: false).sendThenRemove()
        XCTAssertEqual(offline, .kept(WorkizRemoval.keptLine(reason: WorkizRemoval.offlineReason)))
        var pauses = 0
        let busy = await makeRemoval(connection, sink, engine, isFlushing: { true }, pause: { pauses += 1 }).sendThenRemove()
        XCTAssertEqual(busy, .kept(WorkizRemoval.keptLine(reason: WorkizRemoval.busyReason)))
        XCTAssertEqual(pauses, WorkizRemoval.idleChecks)
        XCTAssertTrue(spy.requests.isEmpty)
        XCTAssertEqual(queue.op(id: op.id)?.attempts, 2)
        XCTAssertNotNil(connection.credential)
    }

    func testItWaitsForASyncAlreadyRunningThenSends() async throws {
        let (queue, connection, spy, sink, _) = try harness()
        spy.replies = try sendReplies()
        var busyFor = 3
        let removal = makeRemoval(connection, sink, SyncEngine(queue: queue, sink: sink),
                                  isFlushing: { busyFor > 0 }, pause: { busyFor -= 1; XCTAssertTrue(spy.requests.isEmpty) })
        let outcome = await removal.sendThenRemove()
        XCTAssertEqual(outcome, .removed)
    }

    func testANewKeyThatArrivesWhileSendingIsNotRemoved() async throws {
        let (queue, connection, _, sink, _) = try harness()
        var busy = true
        let removal = makeRemoval(connection, sink, SyncEngine(queue: queue, sink: sink), isFlushing: { busy }, pause: {
            try? connection.pasteKey("replacement-key", administrator: true)
            busy = false
        })
        let outcome = await removal.sendThenRemove()
        XCTAssertEqual(outcome, .changed)
        XCTAssertEqual(connection.credential?.key, "replacement-key")
    }

    func testRemovingDuringASendStopsItAndSaysWhatIsKnown() async throws {
        for (method, line) in [
            ("GET", "Not sent to Workiz — the connection was removed"),
            ("PUT", "The report may already be in Workiz. The connection was removed before that was confirmed."),
        ] {
            let (queue, connection, spy, sink, op) = try harness()
            let engine = SyncEngine(queue: queue, sink: sink)
            let removal = makeRemoval(connection, sink, engine)
            spy.replies = try sendReplies()
            spy.onSend = { request in
                // Straight away, with a new key pasted before the reply arrives.
                guard request.httpMethod == method, connection.credential?.key == "fixture-key" else { return }
                removal.removeWithoutSending()
                try? connection.pasteKey("new-key", administrator: true)
            }
            await engine.flush()
            XCTAssertEqual(queue.op(id: op.id)?.state, .failed, method)
            XCTAssertEqual(try delivery(queue, op.id).endedByRemoval, true, "the attempt's older copy can't undo it")
            XCTAssertEqual(sink.status(sessionID: op.sessionId), line)
            let sent = spy.requests.count
            await engine.flush()
            XCTAssertEqual(spy.requests.count, sent, "and the new key sends nothing")
            queue.deleteAll()
        }
    }

    /// The flush read both reports before the first was sent. The second must not go from that copy.
    func testAReportEndedWhileAnEarlierOneIsSendingNeverGoes() async throws {
        let (queue, connection, spy, sink, op) = try harness()
        queue.enqueue(QueuedOp(id: "second", kind: .workizReport, sessionId: "second-job", payload: op.payload,
                               createdAt: op.createdAt.addingTimeInterval(60)))
        let engine = SyncEngine(queue: queue, sink: sink)
        let removal = makeRemoval(connection, sink, engine)
        spy.replies = try sendReplies() + sendReplies()
        spy.onSend = { _ in
            guard connection.credential?.key == "fixture-key" else { return }
            removal.removeWithoutSending()
            try? connection.pasteKey("new-key", administrator: true)
        }
        await engine.flush()
        XCTAssertEqual(spy.requests.count, 1, "only the request already out")
        XCTAssertEqual(queue.op(id: op.id)?.state, .failed)
        XCTAssertEqual(queue.op(id: "second")?.state, .failed)
        XCTAssertEqual(sink.endedByRemoval, [op.sessionId, "second-job"])
    }

    func testARefusedWriteForgetsOnlyItsOwnAttempt() async throws {
        for earlier in [nil, true] as [Bool?] {
            let (queue, _, spy, sink, op) = try harness()
            var value = try delivery(queue, op.id)
            value.fieldAttempted = earlier
            XCTAssertTrue(queue.replacePayload(op.id, data: try JSONEncoder().encode(value)))
            spy.replies = [(try WorkizFixtures.data("customfields"), 200), (try WorkizFixtures.data("job"), 200), (Data(), 403)]
            _ = await sink.deliver(try XCTUnwrap(queue.op(id: op.id)))
            XCTAssertEqual(try delivery(queue, op.id).fieldAttempted, earlier)
            queue.deleteAll()
        }
    }

    func testTheMessageSaysWhatReachedWorkiz() throws {
        func line(notes: Bool = true, _ change: (inout WorkizDelivery) -> Void) throws -> String {
            var value = WorkizDelivery(report: try XCTUnwrap(WorkizWriteBack.report(WorkizFixtures.record(), clientNote: notes)))
            change(&value)
            return value.removalStatus
        }
        XCTAssertEqual(try line { _ in }, "Not sent to Workiz — the connection was removed")
        XCTAssertTrue(try line { $0.fieldAttempted = true }.hasPrefix("The report may already be in Workiz."))
        XCTAssertTrue(try line { $0.fieldWritten = true }.contains("its client note wasn't sent"))
        XCTAssertTrue(try line { $0.fieldWritten = true; $0.noteAttempted = true }.contains("its client note may be too"))
        XCTAssertEqual(try line(notes: false) { $0.fieldWritten = true }, "The report is in Workiz. The connection was removed.")
        XCTAssertEqual(try line { $0.fieldWritten = true; $0.noteID = "CLN-1" }, "The report is in Workiz. The connection was removed.")
    }

    func testSendingAgainNeverRepeatsWhatAlreadyReachedWorkiz() async throws {
        let (queue, connection, spy, sink, op) = try harness(notes: true)
        var value = try delivery(queue, op.id)
        value.fieldWritten = true; value.noteAttempted = true
        XCTAssertTrue(queue.replacePayload(op.id, data: try JSONEncoder().encode(value)))
        sink.endForRemoval()
        XCTAssertTrue(connection.isRunning)
        XCTAssertTrue(sink.sendAgain(sessionID: op.sessionId))
        spy.replies = [(try JSONSerialization.data(withJSONObject: ["hasMore": false, "data": [["id": "CLN-found", "note": value.report.marker]]]), 200)]
        await SyncEngine(queue: queue, sink: sink).flush()
        XCTAssertEqual(queue.op(id: op.id)?.state, .done)
        XCTAssertEqual(spy.requests.map(\.httpMethod), ["GET"], "the note is looked for, and nothing is written")
    }

    func testAReportQueuedByAnEarlierBuildStillDecodes() throws {
        let report = try XCTUnwrap(WorkizWriteBack.report(WorkizFixtures.record()))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(WorkizDelivery(report: report))) as? [String: Any])
        json["fieldAttempted"] = nil
        json["endedByRemoval"] = nil
        let old = try JSONDecoder().decode(WorkizDelivery.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.report, report)
        XCTAssertNil(old.fieldAttempted)
        XCTAssertNil(old.endedByRemoval)
    }

    func testAKeyTheProfileSuppliedIsNotThePersonsToRemoveAndItsRemovalEndsNothing() async throws {
        let (queue, connection, _, sink, op) = try harness()
        try connection.setManagedKey("managed-key", organization: "Fixture firm")
        let removal = makeRemoval(connection, sink, SyncEngine(queue: queue, sink: sink))
        removal.removeWithoutSending()
        let outcome = await removal.sendThenRemove()
        XCTAssertEqual(outcome, .changed)
        XCTAssertTrue(connection.isManagedKey)
        XCTAssertTrue(try connection.removeManagedKey())
        XCTAssertEqual(queue.op(id: op.id)?.state, .pending, "it waits for the profile's next key")
        XCTAssertNil(try delivery(queue, op.id).endedByRemoval)
    }

    func testOnlyThePersonsRemoveButtonEndsReports() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var ending: Set<String> = [], removing: Set<String> = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains(".endForRemoval()") { ending.insert(file.lastPathComponent) }
            if text.contains("removal.removeWithoutSending()") || text.contains("removal.sendThenRemove()") {
                removing.insert(file.lastPathComponent)
            }
        }
        XCTAssertEqual(ending, ["WorkizRemoval.swift"])
        XCTAssertEqual(removing, ["WorkizSettingsView.swift"])
        let settings = try String(contentsOf: sources.appendingPathComponent("App/Views/WorkizSettingsView.swift"), encoding: .utf8)
        XCTAssertFalse(settings.contains("controller.remove()"), "that would skip the choice")
    }

    func testABackOffHoldsTheReportOnlyUntilItsTime() async throws {
        let (queue, connection, spy, sink, op) = try harness()
        spy.replies = [(Data(), 503)]
        _ = await sink.deliver(op)
        let kept = try XCTUnwrap(queue.op(id: op.id))
        XCTAssertNotNil(sink.holdReason(for: kept))
        let later = WorkizSyncSink(queue: queue, connection: connection, client: WorkizAPIClient(connection: connection, transport: { spy }),
                                   fallback: LocalSyncSink(), now: { WorkizFixtures.now.addingTimeInterval(3601) })
        XCTAssertNil(later.holdReason(for: kept))
    }
    func testRateLimitBackoffPersistsAndDoesNotSpin() async throws {
        for code in [429, 503] {
            let (queue, _, spy, sink, op) = try harness()
            spy.replies = [(Data(), code)]
            let result = await sink.deliver(op); XCTAssertEqual(result, .transient(reason: "Waiting for a connection"))
            let kept = try XCTUnwrap(queue.all().first)
            _ = await sink.deliver(kept); XCTAssertEqual(spy.requests.count, 1)
            XCTAssertNotNil(try JSONDecoder().decode(WorkizDelivery.self, from: kept.payload).retryAfter)
            queue.deleteAll()
        }
    }
    func testOfficeRouteEndsPendingDeliveryWithoutAnyNetwork() async throws {
        let (queue, connection, spy, sink, op) = try harness()
        var result = ProfileApplier.Result(); result.ceilings[.organizationFieldServiceRoute] = .string("office")
        PolicyEnvelope.install(result, organizationName: "Office firm")
        let outcome = await sink.deliver(op)
        XCTAssertEqual(outcome, .permanent(reason: WorkizSyncSink.officeHandover)); XCTAssertTrue(spy.requests.isEmpty)
        XCTAssertFalse(connection.isRunning); XCTAssertEqual(sink.status(sessionID: op.sessionId), WorkizSyncSink.officeHandover)
        sink.endForOffice(); XCTAssertEqual(queue.all().first?.state, .failed)
        PolicyEnvelope.clear(); try connection.pasteKey("new-key", administrator: true)
        let ended = try XCTUnwrap(queue.all().first)
        let retry = await sink.deliver(ended)
        XCTAssertEqual(retry, .permanent(reason: WorkizSyncSink.officeHandover)); XCTAssertTrue(spy.requests.isEmpty)
    }
    func testExplicitResendRearmsFailedDeliveryAndRetainsAttemptReceipt() throws {
        let (queue, _, _, sink, _) = try harness()
        queue.deleteAll()
        let record = try WorkizFixtures.record(); sink.enqueue(record)
        let op = try XCTUnwrap(queue.all().first)
        var delivery = try JSONDecoder().decode(WorkizDelivery.self, from: op.payload)
        delivery.noteAttempted = true
        XCTAssertTrue(queue.replacePayload(op.id, data: try JSONEncoder().encode(delivery)))
        queue.mark(op.id, state: .failed, attempts: 6)
        sink.enqueue(record)
        let retried = try XCTUnwrap(queue.all().first)
        XCTAssertEqual(retried.state, .pending); XCTAssertEqual(retried.attempts, 0)
        XCTAssertTrue(try JSONDecoder().decode(WorkizDelivery.self, from: retried.payload).noteAttempted)
    }
    func testPageBudgetNeverReturnsPartialList() async throws {
        let connection = try WorkizMemory().connection(); let spy = WorkizSpy()
        let page = Data(#"{"hasMore":true,"data":[]}"#.utf8)
        spy.replies = Array(repeating: (page, 200), count: WorkizAPI.pageBudget)
        do { let _: [WorkizJob] = try await WorkizAPIClient(connection: connection, transport: { spy }).pages(.jobs, decode: WorkizAPI.job); XCTFail("partial list") }
        catch { XCTAssertEqual(error as? WorkizFailure, .pageBudget) }
        XCTAssertEqual(spy.requests.count, WorkizAPI.pageBudget)
    }
}

@MainActor
final class WorkizRouteTests: XCTestCase {
    override func tearDown() { PolicyEnvelope.clear() }
    func testRefreshFiltersStartedJobsAndExplainsCancellationWithoutChangingOtherJobs() async throws {
        let connection = try WorkizMemory().connection(); let spy = WorkizSpy()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = UpcomingJobStore(directory: folder)
        let jobs = try WorkizFixtures.jobs()
        store.add(WorkizJobMapper.map(jobs[3], technicianID: "USR-jamie", now: WorkizFixtures.now, timeZone: WorkizFixtures.zone))
        let typed = UpcomingJob(jobReference: "local", origin: .typed, createdAt: WorkizFixtures.now); store.add(typed)
        spy.replies = [(try WorkizFixtures.data("jobs-page"), 200), (try WorkizFixtures.data("jobs-last"), 200), (try WorkizFixtures.data("jobs-page"), 200), (try WorkizFixtures.data("jobs-last"), 200)]
        let client = WorkizAPIClient(connection: connection, transport: { spy })
        let controller = WorkizController(connection: connection, jobs: store, client: client, started: { ["JOB-fixture1"] })
        await controller.refresh(force: true, now: WorkizFixtures.now)
        XCTAssertEqual(Set(store.jobs.compactMap { $0.provenance?.external?.jobID }), ["JOB-fixture2", "JOB-fixture3"])
        XCTAssertTrue(store.jobs.contains(typed)); XCTAssertTrue(store.workizNotice?.contains("1237 was cancelled") == true)
    }
    func testExpiredLicenceStopsTheNextRequestWithoutDeletingTheKey() async throws {
        var saved: Data?
        var licensed = true
        let connection = WorkizConnection(storage: .init(read: { saved }, write: { saved = $0 }, erase: { saved = nil }, needsNewKey: { false }, setNeedsNewKey: { _ in }), licensed: { licensed })
        try connection.pasteKey("fixture-key", administrator: true)
        let spy = WorkizSpy()
        spy.replies = [(try WorkizFixtures.data("users"), 200), (try WorkizFixtures.data("users"), 200)]
        let client = WorkizAPIClient(connection: connection, transport: { spy })
        _ = try await client.get(.users)
        licensed = false
        do { _ = try await client.get(.jobs); XCTFail("expired licence reached Workiz") }
        catch { XCTAssertEqual(error as? WorkizFailure, .disabled) }
        XCTAssertEqual(spy.requests.count, 1)
        XCTAssertFalse(connection.isRunning)
        XCTAssertNotNil(connection.credential)
        licensed = true
        _ = try await client.get(.users)
        XCTAssertEqual(spy.requests.count, 2)
    }
    func testMedicalLocalOnlyStopsRequestsBeforeTransport() async throws {
        let previous = MedicalEgressGuard.currentMode; defer { MedicalEgressGuard.currentMode = previous }
        MedicalEgressGuard.currentMode = { .localOnly }
        let connection = try WorkizMemory().connection(); let spy = WorkizSpy()
        let client = WorkizAPIClient(connection: connection, transport: { spy })
        do { _ = try await client.get(.jobs); XCTFail("medical egress") } catch { XCTAssertTrue(error is MedicalEgressRefusal) }
        XCTAssertTrue(spy.requests.isEmpty)
    }
    func testOfficeIsTheOnlyTighteningValueAndNoSecretCanBeProfiled() {
        for value in [ProfileValue.string("direct"), .string(""), .bool(false)] {
            let profile = ConfigProfile(keyId: "k", profileId: "p", organizationName: "N", issued: Date(), leaseDays: 30,
                settings: ["organizationFieldServiceRoute": RawSetting(value, .ceiling)])
            let applied = ProfileApplier.apply(profile: profile, resolvableVaultIds: [])
            XCTAssertNil(applied.ceilings[.organizationFieldServiceRoute]); XCTAssertEqual(applied.drops.count, 1)
        }
        let profile = ConfigProfile(keyId: "k", profileId: "p", organizationName: "N", issued: Date(), leaseDays: 30,
            settings: ["organizationFieldServiceRoute": RawSetting(.string("office"), .ceiling)])
        XCTAssertEqual(ProfileApplier.apply(profile: profile, resolvableVaultIds: []).ceilings[.organizationFieldServiceRoute], .string("office"))
        XCTAssertNil(SettingKey(rawValue: WorkizConnection.keychainAccount))
        XCTAssertEqual(NetworkRoute.workizAPI.medicalPolicy, .blockedWhenLocalOnly)
        XCTAssertTrue(NetworkRoute.workizAPI.dataClasses.contains(.credential))
    }
    func testVerifiedRouteErasesKeyAndChoiceAndUnstartedJobsAndAbsenceDoesNotRestore() throws {
        let memory = WorkizMemory(); let connection = try memory.connection()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = UpcomingJobStore(directory: folder)
        store.add(WorkizJobMapper.map(try WorkizAPI.job(WorkizFixtures.data("job")), technicianID: "USR-jamie", now: WorkizFixtures.now, timeZone: WorkizFixtures.zone))
        let typed = UpcomingJob(origin: .typed); store.add(typed)
        let controller = WorkizController(connection: connection, jobs: store)
        var policy = ProfileApplier.Result(); policy.ceilings[.organizationFieldServiceRoute] = .string("office")
        PolicyEnvelope.install(policy, organizationName: "N"); controller.enforceRoute()
        XCTAssertNil(memory.data); XCTAssertNil(connection.credential); XCTAssertEqual(store.jobs, [typed])
        PolicyEnvelope.clear(); XCTAssertFalse(connection.isRunning)
    }
    func testManagedKeyNeedsAdministratorAndRemovalErrorsStopConnection() throws {
        let memory = WorkizMemory(); let connection = try memory.connection()
        PolicyEnvelope.install(.init(), organizationName: "N")
        XCTAssertThrowsError(try connection.pasteKey("new-key", administrator: false))
        try connection.pasteKey("new-key", administrator: true)
        XCTAssertEqual(connection.credential?.key, "new-key")
        XCTAssertEqual(connection.credential?.technicianID, "USR-jamie")
        let failing = WorkizConnection(storage: .init(read: { memory.data }, write: { _ in }, erase: { throw WorkizFailure.offline }), licensed: { true })
        XCTAssertThrowsError(try failing.remove()); XCTAssertFalse(failing.isRunning)
    }
    func testSignedCheckInOnOffAndLegacyAbsentAndNestedUnknownDuplicateRefused() throws {
        for state in ["on", "off"] {
            let data = try OfficeCheckInFixtures.data("office-check-in-workiz-" + state + "-v1")
            let value = try OfficeCheckIn.checkIn(data, phoneApplicationKey: OfficeCheckInFixtures.phone().publicKey.rawRepresentation)
            XCTAssertEqual(value.fsmDirect, .init(system: "workiz", state: state))
        }
        XCTAssertNil(try OfficeCheckIn.checkIn(OfficeCheckInFixtures.data("office-check-in-v1"), phoneApplicationKey: OfficeCheckInFixtures.phone().publicKey.rawRepresentation).fsmDirect)
        let raw = try OfficeCheckInFixtures.payload("office-check-in-workiz-on-v1")
        for replacement in [#""fsmDirect":{"system":"workiz","state":"on","extra":"x"}"#, #""fsmDirect":{"system":"workiz","state":"on","state":"off"}"#, #""fsmDirect":{"system":"workiz","state":"unknown"}"#] {
            let string = try XCTUnwrap(String(data: raw, encoding: .utf8))
            let bad = string.replacingOccurrences(of: #""fsmDirect":{"system":"workiz","state":"on"}"#, with: replacement)
            XCTAssertNotEqual(bad, string)
            let envelope = try OfficeCheckInFixtures.signed(Data(bad.utf8), domain: OfficeCheckIn.checkInDomain, by: OfficeCheckInFixtures.phone())
            XCTAssertThrowsError(try OfficeCheckIn.checkIn(envelope, phoneApplicationKey: OfficeCheckInFixtures.phone().publicKey.rawRepresentation))
        }
    }
}

// MARK: - Job end queues the Workiz report; destinations; readiness; plain approval card

@MainActor
final class WorkizJobEndWriteBackTests: XCTestCase {
    private var directory: URL!
    override func setUp() async throws {
        PolicyEnvelope.clear()
        UserDefaults.standard.removeObject(forKey: "workizEnabled")
        UserDefaults.standard.removeObject(forKey: "workizClientNotes")
        UserDefaults.standard.removeObject(forKey: "workizReportFieldName")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { PolicyEnvelope.clear(); try? FileManager.default.removeItem(at: directory) }
    private func make() throws -> (OfflineQueue, WorkizSpy, WorkizSyncSink) {
        let connection = try WorkizMemory().connection()
        let spy = WorkizSpy()
        let queue = OfflineQueue(path: directory.appendingPathComponent("queue.sqlite"))
        let sink = WorkizSyncSink(queue: queue, connection: connection, client: WorkizAPIClient(connection: connection, transport: { spy }),
                                  fallback: LocalSyncSink(), now: { WorkizFixtures.now })
        return (queue, spy, sink)
    }
    private func reports(_ queue: OfflineQueue) -> [QueuedOp] { queue.all(limit: 1000).filter { $0.kind == .workizReport } }

    func testClosingAJobWithAReferenceQueuesExactlyOneReport() throws {
        let (queue, _, sink) = try make()
        let record = try WorkizFixtures.record()
        sink.enqueue(record)
        sink.enqueue(record)   // the close, then a confirmed send of the same record
        XCTAssertEqual(reports(queue).count, 1)
        XCTAssertEqual(sink.statusLine(sessionID: record.sessionId), "Waiting to send to Workiz")
    }
    func testAJobWithoutAReferenceQueuesNothing() throws {
        let (queue, _, sink) = try make()
        var session = FieldSession(id: "no-ref", vaultId: "test", assetId: nil, mode: .aiOnly, startedAt: WorkizFixtures.now,
                                   outcome: .resolved, escalations: [], billableSeconds: 60)
        session.endedAt = WorkizFixtures.now.addingTimeInterval(60)
        sink.enqueue(WorkRecord(session: session, vaultName: "Fixture"))
        XCTAssertTrue(reports(queue).isEmpty)
        XCTAssertNil(sink.statusLine(sessionID: "no-ref"))
    }
    func testARecordRebuiltLaterForTheSameJobDoesNotWriteTwice() throws {
        let (queue, _, sink) = try make()
        let record = try WorkizFixtures.record()
        sink.enqueue(record)
        var session = FieldSession(id: record.sessionId, vaultId: "test", assetId: nil, mode: .aiOnly, startedAt: WorkizFixtures.now,
                                   outcome: .resolved, escalations: [], billableSeconds: 61)
        session.endedAt = WorkizFixtures.now.addingTimeInterval(61)
        session.jobReference = "1234"
        session.jobFile = record.jobFile
        sink.enqueue(WorkRecord(session: session, vaultName: "Fixture"))
        XCTAssertEqual(reports(queue).count, 1, "one report per job end, even if the record's bytes differ")
    }
    func testSentOnceThenNoDuplicateAndTheLineSaysWhen() async throws {
        let (queue, spy, sink) = try make()
        let record = try WorkizFixtures.record()
        sink.enqueue(record)
        spy.replies = [(try WorkizFixtures.data("customfields"), 200), (try WorkizFixtures.data("job"), 200), (Data(), 200)]
        let op = try XCTUnwrap(reports(queue).first)
        let first = await sink.deliver(op)
        XCTAssertEqual(first, .done)
        queue.mark(op.id, state: .done)
        sink.enqueue(record)
        XCTAssertEqual(reports(queue).count, 1)
        XCTAssertEqual(spy.requests.filter { $0.httpMethod == "PUT" }.count, 1)
        let line = try XCTUnwrap(sink.statusLine(sessionID: record.sessionId))
        XCTAssertTrue(line.hasPrefix("Sent to Workiz at "), line)
        XCTAssertEqual(line.count, "Sent to Workiz at 00:00".count)
    }
    func testATransientFailureKeepsItQueuedAndTheNextTryWritesOnce() async throws {
        let (queue, spy, sink) = try make()
        sink.enqueue(try WorkizFixtures.record())
        let op = try XCTUnwrap(reports(queue).first)
        spy.failAfter = 1
        let first = await sink.deliver(op)
        XCTAssertEqual(first, .transient(reason: "Waiting for a connection"))
        XCTAssertEqual(sink.statusLine(sessionID: op.sessionId), "Waiting to send to Workiz")
        spy.failAfter = nil; spy.requests = []
        spy.replies = [(try WorkizFixtures.data("customfields"), 200), (try WorkizFixtures.data("job"), 200), (Data(), 200)]
        var kept = try XCTUnwrap(queue.op(id: op.id))
        var progress = try JSONDecoder().decode(WorkizDelivery.self, from: kept.payload)
        progress.retryAfter = nil; kept.payload = try JSONEncoder().encode(progress)
        let second = await sink.deliver(kept)
        XCTAssertEqual(second, .done)
        XCTAssertEqual(spy.requests.filter { $0.httpMethod == "PUT" }.count, 1)
    }
    func testAMissingFieldSaysWhyStaysQueuedAndRetryPutsItBack() async throws {
        let (queue, spy, sink) = try make()
        sink.enqueue(try WorkizFixtures.record())
        let op = try XCTUnwrap(reports(queue).first)
        spy.replies = [(Data(#"{"hasMore":false,"data":[]}"#.utf8), 200)]
        let outcome = await sink.deliver(op)
        guard case .permanent = outcome else { return XCTFail("a missing field is not a success") }
        queue.mark(op.id, state: .failed)
        let line = try XCTUnwrap(sink.statusLine(sessionID: op.sessionId))
        XCTAssertTrue(line.hasPrefix("Not sent: "), line)
        XCTAssertTrue(line.hasSuffix("Tap to retry"), line)
        XCTAssertFalse(line.contains("Needs attention"))
        XCTAssertTrue(sink.canRetry(sessionID: op.sessionId))
        XCTAssertTrue(sink.retry(sessionID: op.sessionId))
        XCTAssertEqual(queue.op(id: op.id)?.state, .pending)
        XCTAssertEqual(reports(queue).count, 1)
    }

    // MARK: Readiness

    func testReadinessPassesAndFailsPlainly() {
        var facts = WorkizReadiness.Facts()
        facts.accountZoneChosen = true
        let good = WorkizReadiness.evaluate(facts)
        XCTAssertTrue(good.isReady)
        XCTAssertEqual(good.checks.map(\.id), ["key", "permissions", "field", "timeZone", "reference"])
        XCTAssertThrowsError(try WorkizWriteBack.field([], named: facts.fieldName)) {
            facts.fieldFailure = $0 as? WorkizFailure
        }
        let noField = WorkizReadiness.evaluate(facts)
        XCTAssertFalse(noField.isReady)
        XCTAssertEqual(noField.checks.first { $0.id == "field" }?.state, .fail)
        facts.fieldFailure = nil; facts.keyFailure = .badKey
        let badKey = WorkizReadiness.evaluate(facts)
        XCTAssertFalse(badKey.isReady)
        XCTAssertTrue(badKey.statusLine.hasPrefix("Not ready: key."))
        facts.keyFailure = nil; facts.permissionFailure = .permission("Jobs")
        XCTAssertFalse(WorkizReadiness.evaluate(facts).isReady)
    }
    func testAnUnchosenTimeZoneIsFlaggedNotBlocking() {
        var facts = WorkizReadiness.Facts()
        facts.accountZoneChosen = false
        let readiness = WorkizReadiness.evaluate(facts)
        XCTAssertTrue(readiness.isReady)
        XCTAssertEqual(readiness.checks.first { $0.id == "timeZone" }?.state, .unchecked)
        XCTAssertTrue(readiness.hasWarning)
    }
    func testAJobWithoutItsReferenceFailsTheReferenceCheck() {
        var facts = WorkizReadiness.Facts()
        facts.accountZoneChosen = true; facts.jobsFromWorkiz = 3; facts.jobsWithReference = 2
        XCTAssertEqual(WorkizReadiness.evaluate(facts).checks.first { $0.id == "reference" }?.state, .fail)
    }

    // MARK: Approval card

    private let internalNames = ["deliver_report", "field_session", "parts_request", "escalate_to_expert", "procedure_runner",
                                 "send_message", "send_via", "phone_call", "smart_home", "home_assistant", "run_shortcut",
                                 "medical_export", "execute", "code_agent", "record_clip", "some_new_internal_tool"]

    func testNoApprovalSummaryShowsAnInternalIdentifier() {
        for name in internalNames {
            let summary = PromptInjectionPolicy.actionSummary(toolName: name, args: ["channel": "email", "to": "Sam"])
            XCTAssertFalse(summary.contains(name), "\(name) leaked: \(summary)")
            XCTAssertFalse(summary.contains("_"), "an identifier leaked: \(summary)")
        }
    }
    func testPlainNamesNeverCarryAnIdentifier() {
        for name in internalNames {
            XCTAssertFalse(ToolPlainName.label(for: name).contains("_"))
            XCTAssertNotEqual(ToolPlainName.label(for: name), name)
        }
    }
    func testTheJobReportCardShowsTheTextAndFieldActuallySentToWorkiz() {
        let report = WorkizWriteBack.Report(
            jobID: "JOB-123", clientID: "CLI-456", marker: "Avenkin ref 01234567",
            text: "Avenkin ref 01234567\nWork: replaced igniter\nFinding: cracked\nParts: igniter\nExtra line",
            noteHeading: "Job 6", fieldName: "Service findings", clientNote: true)
        let card = ApprovalCardBuilder.workizReport(
            report, jobNumber: "6", customer: "TEST Dana Morrow", address: "200 Test Ave")
        XCTAssertEqual(card.title, "Send the report for Job 6?")
        XCTAssertEqual(card.primary, "Send to Workiz")
        XCTAssertEqual(card.alternative, "Choose another way…")
        XCTAssertEqual(card.decline, "Not now")
        XCTAssertEqual(card.preview, ["Work: replaced igniter", "Finding: cracked", "Parts: igniter"])
        XCTAssertTrue(card.lines.contains { $0.contains("TEST Dana Morrow") && $0.contains("200 Test Ave") })
        XCTAssertTrue(card.lines.contains { $0.contains("Workiz") && $0.contains("Service findings") })
        XCTAssertTrue(card.lines.contains("Includes: Report text"))
        XCTAssertTrue(card.lines.contains { $0.contains("client's notes") })
        XCTAssertFalse(card.allText.joined().contains("Attached"))
        XCTAssertEqual(card.workizReport, report)
        for text in card.allText {
            XCTAssertFalse(text.contains("deliver_report"), text)
        }
        XCTAssertTrue(card.spoken.contains("Workiz"))
    }

    func testWorkizDoesNotReplaceAnExplicitRecipientOrOtherChannel() {
        XCTAssertTrue(WorkizWriteBack.requested(by: [:]))
        XCTAssertTrue(WorkizWriteBack.requested(by: ["channel": " Workiz "]))
        XCTAssertFalse(WorkizWriteBack.requested(by: ["to": "Dana"]))
        XCTAssertFalse(WorkizWriteBack.requested(by: ["channel": "workiz", "to": "Dana"]))
        XCTAssertFalse(WorkizWriteBack.requested(by: ["channel": "email"]))
    }
}
