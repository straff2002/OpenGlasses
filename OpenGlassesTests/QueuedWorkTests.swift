import SQLite3
import XCTest
@testable import OpenGlasses

/// Plan T — work a connection would send, told apart from work waiting for something else: the pure
/// rule, what the queue keeps, what a reconnection counts, and what the sync screen shows. A
/// waiting op must never be dropped, failed or charged an attempt because of it.
@MainActor
final class QueuedWorkTests: XCTestCase {

    /// Answers each op as scripted, and records every attempt.
    private final class Receiver: SyncSink {
        var holds: [String: String] = [:]
        var outcomes: [String: SyncOutcome] = [:]
        var attempted: [String] = []
        var onDeliver: ((QueuedOp) -> Void)?
        func holdReason(for op: QueuedOp) -> String? { holds[op.id] }
        func deliver(_ op: QueuedOp) async -> SyncOutcome {
            attempted.append(op.id)
            onDeliver?(op)
            if let hold = holds[op.id] { return .waiting(reason: hold) }
            return outcomes[op.id] ?? .done
        }
    }

    private var directory: URL!
    private var queue: OfflineQueue!
    private var receiver: Receiver!
    private var engine: SyncEngine!
    private var reachability: Reachability!
    private var controller: ConnectivityHandoffController!
    private var now = Date(timeIntervalSince1970: 5_000_000)
    private var syncing: [Int] = []
    private var spoken: [String] = []

    private var queuePath: URL { directory.appendingPathComponent("queue.sqlite") }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("queued-work-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        receiver = Receiver()
        launch()
    }

    override func tearDown() async throws {
        controller = nil
        reachability = nil
        engine = nil
        queue = nil
        try? FileManager.default.removeItem(at: directory)
    }

    /// Open the queue and wire it as the app does: the handoff's edge first, then the flush chained
    /// after it. A second call is the app launched again.
    private func launch() {
        queue = OfflineQueue(path: queuePath)
        let engine = SyncEngine(queue: queue, sink: receiver)
        self.engine = engine
        controller = ConnectivityHandoffController(seams: .init(
            now: { [unowned self] in self.now },
            isEnabled: { true },
            isAppActive: { true },
            audience: { HandoffAudience(appInForeground: true) },
            availableBrains: { OfflineBrainSelector.Available(localModelConfigId: "local") },
            probe: { .reachable },
            queuedItems: { engine.sendableCount },
            speak: { [unowned self] in self.spoken.append($0) },
            showSyncing: { [unowned self] in self.syncing.append($0) },
            sleep: { _ in }))
        controller.autoSchedulesTicks = false
        reachability = Reachability(startMonitoring: false, initiallyOnline: true)
        reachability.onChange = { [unowned self] in self.controller.connectionEdge(online: $0) }
        engine.bind(to: reachability)
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        while engine.isFlushing { await Task.yield() }
    }

    private func goOffline() async {
        reachability.setOnline(false)
        await settle()
    }

    /// Long enough apart that only the count can keep a line quiet.
    private func comeBack() async {
        now += 600
        reachability.setOnline(true)
        await settle()
        now += 20
        await controller.tick()
        now += 600
        await controller.tick()
    }

    private func reconnect() async {
        await goOffline()
        await comeBack()
    }

    @discardableResult
    private func enqueue(_ id: String, kind: OpKind = .logEntry, at seconds: TimeInterval = 100) -> QueuedOp {
        let op = QueuedOp(id: id, kind: kind, sessionId: "s", createdAt: Date(timeIntervalSince1970: seconds))
        queue.enqueue(op)
        return op
    }

    private var syncLines: [String] { spoken.filter { $0.contains("Syncing") } }
    private var savedLines: [String] { spoken.filter { $0.contains(HandoffAnnouncer.workSavedSentence) } }

    // MARK: - The rule

    func testAHoldOrAKeptWaitIsWaitingAndTheHoldIsNamedFirst() {
        XCTAssertEqual(QueuedWork.standing(hold: nil, lastWait: nil), .sendable)
        XCTAssertEqual(QueuedWork.standing(hold: "off", lastWait: nil), .waiting(reason: "off"))
        XCTAssertEqual(QueuedWork.standing(hold: nil, lastWait: "away"), .waiting(reason: "away"))
        XCTAssertEqual(QueuedWork.standing(hold: "off", lastWait: "away"), .waiting(reason: "off"))
        XCTAssertNil(QueuedWork.sendable.waitingReason)
    }

    func testOnlyAnOnlineWaitThePhoneCantSeeForItselfIsKept() {
        let waiting = SyncOutcome.waiting(reason: "away")
        XCTAssertEqual(QueuedWork.waitUpdate(after: waiting, hold: nil, connected: true), .set("away"))
        XCTAssertEqual(QueuedWork.waitUpdate(after: waiting, hold: nil, connected: false), .keep,
                       "offline says nothing about the receiver")
        for connected in [true, false] {
            XCTAssertEqual(QueuedWork.waitUpdate(after: waiting, hold: "off", connected: connected), .clear,
                           "asked fresh each time, so never kept")
            for outcome in [SyncOutcome.done, .conflict(reason: "x"), .transient(reason: "x"), .permanent(reason: "x")] {
                XCTAssertEqual(QueuedWork.waitUpdate(after: outcome, hold: nil, connected: connected), .clear)
            }
        }
    }

    func testAReasonIsShownAsOneSentence() {
        XCTAssertEqual(QueuedWork.sentence("waiting for the office"), "Waiting for the office.")
        XCTAssertEqual(QueuedWork.sentence("The Workiz connection is off."), "The Workiz connection is off.")
        XCTAssertEqual(QueuedWork.sentence("  two\n lines  "), "Two lines.")
        XCTAssertEqual(QueuedWork.sentence("事務所を待っています。"), "事務所を待っています。")
        XCTAssertEqual(QueuedWork.sentence(" \n"), "")
        let long = QueuedWork.sentence(String(repeating: "a", count: 900))
        XCTAssertEqual(long.count, QueuedWork.maximumReasonLength)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    // MARK: - Reconnecting

    func testAnItemHeldOnThePhoneNeverSaysItIsSyncing() async {
        enqueue("held")
        receiver.holds["held"] = "the service is off"
        for _ in 0..<10 { await reconnect() }
        XCTAssertEqual(syncing, [], "not even the first time, before anything was tried")
        XCTAssertEqual(syncLines, [])
        XCTAssertEqual(savedLines, [], "nor is it promised to sync when the signal goes")
        XCTAssertTrue(spoken.contains(HandoffAnnouncer.backOnlineLine), "the return itself is still said")
        XCTAssertEqual(receiver.attempted.count, 10, "every flush still offers it")
        XCTAssertEqual(queue.op(id: "held")?.state, .pending)
        XCTAssertEqual(queue.op(id: "held")?.attempts, 0)
    }

    func testAReceiverOutOfReachIsCountedUntilAnOnlineTryShowsIt() async {
        receiver.outcomes["away"] = .waiting(reason: "waiting for the office")
        await goOffline()
        enqueue("away")
        await engine.flush()
        XCTAssertNil(queue.op(id: "away")?.lastWait, "an offline attempt teaches nothing")
        await comeBack()
        XCTAssertEqual(syncing, [1], "nobody could know yet")
        for _ in 0..<10 { await reconnect() }
        XCTAssertEqual(syncing, [1])
        XCTAssertEqual(queue.op(id: "away")?.lastWait, "waiting for the office")
        XCTAssertEqual(queue.op(id: "away")?.attempts, 0)
    }

    func testOnlyTheSendableItemsInAMixAreCounted() async {
        receiver.holds["held"] = "the service is off"
        receiver.outcomes["away"] = .waiting(reason: "waiting for the office")
        enqueue("held", at: 1)
        enqueue("away", at: 2)
        await engine.flush()
        await goOffline()
        enqueue("new-1", at: 3)
        enqueue("new-2", at: 4)
        XCTAssertEqual(queue.pendingCount, 4)
        XCTAssertEqual(engine.sendableCount, 2)
        await comeBack()
        XCTAssertEqual(syncing, [2])
        XCTAssertEqual(queue.pending().map(\.id), ["held", "away"], "the rest went, past the ones waiting")
        await reconnect()
        XCTAssertEqual(syncing, [2])
    }

    func testAHeldItemThatCanGoAgainIsCountedAndDelivered() async {
        enqueue("held")
        receiver.holds["held"] = "the service is off"
        await reconnect()
        XCTAssertNil(queue.op(id: "held")?.lastWait, "a kept copy would outlive its cause")
        await goOffline()
        receiver.holds = [:]
        XCTAssertEqual(engine.sendableCount, 1)
        await comeBack()
        XCTAssertEqual(syncing, [1])
        XCTAssertEqual(queue.pendingCount, 0)
    }

    func testAnItemWhoseReceiverComesBackIsStillOfferedAndDelivered() async {
        enqueue("away")
        receiver.outcomes["away"] = .waiting(reason: "waiting for the office")
        await engine.flush()
        XCTAssertEqual(engine.sendableCount, 0)
        receiver.outcomes = [:]
        let delivered = await engine.flush()
        XCTAssertEqual(delivered, 1, "not being counted never stops it being sent")
        XCTAssertEqual(receiver.attempted, ["away", "away"])
    }

    func testAReasonTheAttemptItselfSavedIsNotKeptTwice() async {
        // A refused key: the sink records it during the attempt, and can then see it for itself.
        enqueue("key")
        receiver.outcomes["key"] = .waiting(reason: "paste a new key")
        receiver.onDeliver = { [unowned self] op in self.receiver.holds[op.id] = "paste a new key" }
        await engine.flush()
        XCTAssertEqual(engine.standing(of: queue.op(id: "key")!), .waiting(reason: "paste a new key"))
        XCTAssertNil(queue.op(id: "key")?.lastWait)
        receiver.holds = [:]   // a new key is pasted
        XCTAssertEqual(engine.sendableCount, 1)
    }

    func testAConnectionLostDuringTheAttemptTeachesNothing() async {
        enqueue("away")
        receiver.outcomes["away"] = .waiting(reason: "waiting for the office")
        var connected = true
        engine.isConnected = { connected }
        receiver.onDeliver = { _ in connected = false }
        await engine.flush()
        XCTAssertNil(queue.op(id: "away")?.lastWait)
        XCTAssertEqual(engine.sendableCount, 1)
    }

    // MARK: - What goes before a job recording

    func testAHeldItemDoesNotGoBeforeRecordingsUntilItsHoldClears() async {
        XCTAssertFalse(engine.hasWorkAheadOfRecordings, "nothing is queued")
        enqueue("held")
        XCTAssertTrue(engine.hasWorkAheadOfRecordings)
        receiver.holds["held"] = "the service is off"
        XCTAssertFalse(engine.hasWorkAheadOfRecordings, "from the start, before anything was tried")
        await engine.flush()
        XCTAssertFalse(engine.hasWorkAheadOfRecordings)
        XCTAssertEqual(queue.pendingCount, 1, "it is still queued, and every flush still offers it")

        enqueue("ready")
        XCTAssertTrue(engine.hasWorkAheadOfRecordings, "one held item doesn't hide another that can go")
        await engine.flush()
        XCTAssertFalse(engine.hasWorkAheadOfRecordings)

        receiver.holds = [:]
        XCTAssertTrue(engine.hasWorkAheadOfRecordings, "it can go again, so it goes first again")
        await engine.flush()
        XCTAssertFalse(engine.hasWorkAheadOfRecordings)
        XCTAssertEqual(queue.pendingCount, 0)
    }

    /// The wait is kept, so the item isn't sendable. Only a hold lets a recording past.
    func testAnItemWhoseReceiverHasNotAnsweredStillGoesBeforeRecordings() async {
        enqueue("away")
        receiver.outcomes["away"] = .waiting(reason: "waiting for the office")
        for _ in 0..<3 { await engine.flush() }
        XCTAssertEqual(engine.sendableCount, 0)
        XCTAssertTrue(engine.hasWorkAheadOfRecordings)
        receiver.outcomes = [:]
        await engine.flush()
        XCTAssertFalse(engine.hasWorkAheadOfRecordings)
    }

    /// `pending` leaves out an item being delivered, and a held one no longer stands in for it.
    func testAnItemBeingDeliveredStillGoesBeforeRecordings() async {
        receiver.holds["held"] = "the service is off"
        receiver.outcomes["busy"] = .transient(reason: "busy")
        for order in [["record", "held"], ["held", "record"], ["busy", "held", "record"]] {
            queue.deleteAll()
            for (index, id) in order.enumerated() { enqueue(id, at: Double(index + 1)) }
            var asked = 0
            receiver.onDeliver = { [unowned self] op in
                if op.id == "record" || op.id == "held" {
                    asked += 1
                    let recordIsToGo = self.queue.op(id: "record")?.state != .done
                    XCTAssertEqual(self.engine.hasWorkAheadOfRecordings, recordIsToGo || order.contains("busy"),
                                   "\(order), while \(op.id) is delivered")
                }
                if op.id == order.last { XCTAssertEqual(self.queue.pendingCount, 0, "none of them is pending") }
            }
            await engine.flush()
            XCTAssertEqual(asked, 2)
            XCTAssertEqual(engine.hasWorkAheadOfRecordings, order.contains("busy"), "one to be tried again still goes first")
        }
    }

    func testAKillDuringDeliveryStillGoesBeforeRecordings() {
        enqueue("record")
        queue.mark("record", state: .inFlight)
        XCTAssertTrue(engine.hasWorkAheadOfRecordings)
        launch()
        XCTAssertTrue(engine.hasWorkAheadOfRecordings)
        for state in [OpState.done, .failed, .conflict] {
            queue.mark("record", state: state)
            XCTAssertFalse(engine.hasWorkAheadOfRecordings, "\(state) is no longer on its way, as before")
        }
    }

    // MARK: - Attempts

    func testWaitingNeverUsesAnAttemptAndFailuresStillDo() async {
        enqueue("op")
        receiver.outcomes["op"] = .transient(reason: "busy")
        await engine.flush()
        await engine.flush()
        XCTAssertEqual(queue.op(id: "op")?.attempts, 2)

        receiver.outcomes["op"] = .waiting(reason: "away")
        for _ in 0..<(engine.maxAttempts * 3) { await engine.flush() }
        XCTAssertEqual(queue.op(id: "op")?.attempts, 2, "kept, neither used nor reset")
        XCTAssertEqual(queue.op(id: "op")?.state, .pending)

        receiver.outcomes["op"] = .transient(reason: "busy")
        await engine.flush()
        XCTAssertEqual(queue.op(id: "op")?.attempts, 3)
        XCTAssertNil(queue.op(id: "op")?.lastWait, "it was tried and answered, so it isn't waiting")
        XCTAssertEqual(engine.sendableCount, 1)
        for _ in 0..<3 { await engine.flush() }
        XCTAssertEqual(queue.op(id: "op")?.state, .failed, "the cap is unchanged")
    }

    // MARK: - Changed while a flush is running

    func testAnItemEndedOrDeletedWhileAnotherIsSendingIsNeverSent() async {
        for (n, id) in ["first", "ended", "deleted", "last"].enumerated() { enqueue(id, at: Double(n)) }
        receiver.onDeliver = { [unowned self] op in
            guard op.id == "first" else { return }
            self.queue.mark("ended", state: .failed)
            self.queue.delete(id: "deleted")
        }
        let delivered = await engine.flush()
        XCTAssertEqual(delivered, 2)
        XCTAssertEqual(receiver.attempted, ["first", "last"])
        XCTAssertEqual(queue.op(id: "ended")?.state, .failed)
        XCTAssertNil(queue.op(id: "deleted"))
    }

    func testAnItemChangedWhileAnotherIsSendingGoesAsItNowStands() async {
        enqueue("first", at: 1)
        enqueue("changed", at: 2)
        var sent: [String: Data] = [:]
        receiver.onDeliver = { [unowned self] op in
            sent[op.id] = op.payload
            if op.id == "first" { self.queue.replacePayload("changed", data: Data("new".utf8)) }
        }
        await engine.flush()
        XCTAssertEqual(sent["changed"], Data("new".utf8))
    }

    func testAnItemEndedAfterItsAttemptIsNotQueuedAgainWhenTheFlushEnds() async {
        for outcome in [SyncOutcome.waiting(reason: "away"), .transient(reason: "busy")] {
            enqueue("tried", at: 1)
            enqueue("next", at: 2)
            receiver.outcomes["tried"] = outcome
            receiver.onDeliver = { [unowned self] op in
                if op.id == "next" { self.queue.mark("tried", state: .failed) }
            }
            await engine.flush()
            XCTAssertEqual(queue.op(id: "tried")?.state, .failed)
            queue.deleteAll()
        }
    }

    // MARK: - A relaunch

    func testBothKindsOfWaitingSurviveARelaunch() async {
        receiver.holds["held"] = "the service is off"
        receiver.outcomes["away"] = .waiting(reason: "waiting for the office")
        enqueue("held", at: 1)
        enqueue("away", at: 2)
        await engine.flush()
        launch()
        XCTAssertEqual(queue.pendingCount, 2)
        XCTAssertEqual(engine.sendableCount, 0)
        await reconnect()
        XCTAssertEqual(syncing, [])
        XCTAssertEqual(queue.pending().map(\.attempts), [0, 0])

        receiver.holds = [:]
        receiver.outcomes = [:]
        let delivered = await engine.flush()
        XCTAssertEqual(delivered, 2)
    }

    func testAKillDuringDeliveryKeepsTheReason() async {
        enqueue("away")
        receiver.outcomes["away"] = .waiting(reason: "waiting for the office")
        await engine.flush()
        queue.mark("away", state: .inFlight)
        launch()
        XCTAssertEqual(queue.op(id: "away")?.state, .pending)
        XCTAssertEqual(queue.op(id: "away")?.lastWait, "waiting for the office")
    }

    func testAQueueFromAnEarlierBuildKeepsItsItems() async {
        let path = directory.appendingPathComponent("old.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
        CREATE TABLE ops (id TEXT PRIMARY KEY, kind TEXT NOT NULL, session_id TEXT NOT NULL, payload BLOB,
            created_at REAL NOT NULL, attempts INTEGER NOT NULL DEFAULT 0, state TEXT NOT NULL DEFAULT 'pending', seq INTEGER);
        INSERT INTO ops VALUES ('old', 'workRecord', 'job', x'7B7D', 100, 3, 'pending', 1);
        """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        for _ in 0..<2 {   // the second open finds the column already there
            let opened = OfflineQueue(path: path)
            let op = opened.op(id: "old")
            XCTAssertEqual(op?.kind, .workRecord)
            XCTAssertEqual(op?.payload, Data("{}".utf8))
            XCTAssertEqual(op?.attempts, 3)
            XCTAssertEqual(op?.state, .pending)
        }
        let opened = OfflineQueue(path: path)
        opened.setLastWait("away", id: "old")
        XCTAssertEqual(OfflineQueue(path: path).op(id: "old")?.lastWait, "away")
        XCTAssertEqual(opened.op(id: "old")?.attempts, 3)
    }

    // MARK: - The sinks that were there

    func testAPhotographedManualIsHeldFromTheStartOnEveryRoute() async {
        let manual = QueuedOp(kind: .capturedManual, sessionId: "s")
        let local = LocalSyncSink()
        for endpoint in [nil, URL(string: "https://ops.example.com/jobs")] {
            let sink = EndpointSyncSink(fallback: UndeliveredHandoverSink(fallback: local, ownedIDs: { [] }),
                                        endpoint: { endpoint }, token: { "" })
            XCTAssertEqual(sink.holdReason(for: manual), LocalSyncSink.capturedManualReason)
            let outcome = await sink.deliver(manual)
            XCTAssertEqual(outcome, .waiting(reason: LocalSyncSink.capturedManualReason))
            XCTAssertNil(sink.holdReason(for: QueuedOp(kind: .logEntry, sessionId: "s")))
        }
        XCTAssertEqual(local.holdReason(for: manual), LocalSyncSink.capturedManualReason)
    }

    func testOwedWorkIsHeldUnlessAnEndpointTakesIt() async {
        var endpoint: URL?
        let sink = EndpointSyncSink(fallback: UndeliveredHandoverSink(fallback: LocalSyncSink(), ownedIDs: { ["job-1"] }),
                                    endpoint: { endpoint }, token: { "" })
        let record = QueuedOp(kind: .workRecord, sessionId: "job-1")
        let photo = QueuedOp(kind: .photoUpload, sessionId: "job-1")
        let handover = QueuedOp.make(kind: .workRecord, sessionId: "personal", json: ["access_closure": ["outcome": "deferred"]])
        for op in [record, photo, handover] {
            XCTAssertEqual(sink.holdReason(for: op), UndeliveredHandoverSink.waitingReason)
            let outcome = await sink.deliver(op)
            XCTAssertEqual(outcome, .waiting(reason: UndeliveredHandoverSink.waitingReason))
        }
        XCTAssertNil(sink.holdReason(for: QueuedOp(kind: .workRecord, sessionId: "job-2")))
        endpoint = URL(string: "https://ops.example.com/jobs")
        XCTAssertNil(sink.holdReason(for: record), "the endpoint takes records")
        XCTAssertEqual(sink.holdReason(for: photo), UndeliveredHandoverSink.waitingReason, "and nothing else")
    }

    /// The default answer is nil, so a sink that hands ops on but forgets this would hide every
    /// hold behind it.
    func testEverySinkInTheAppAnswersWhatItHolds() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        let declaration = try NSRegularExpression(pattern: "class (\\w+)\\s*:[^\\{\\n]*\\bSyncSink\\b")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var sinks: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(text.startIndex..., in: text)
            for match in declaration.matches(in: text, range: range) {
                let name = String(text[try XCTUnwrap(Range(match.range(at: 1), in: text))])
                sinks.append(name)
                let body = text[try XCTUnwrap(Range(match.range, in: text)).lowerBound...]
                let end = body.range(of: "\n}")?.lowerBound ?? body.endIndex
                XCTAssertTrue(body[..<end].contains("func holdReason(for op: QueuedOp) -> String?"),
                              "\(name) must answer holdReason")
            }
        }
        XCTAssertEqual(Set(sinks), ["LocalSyncSink", "EndpointSyncSink", "UndeliveredHandoverSink", "OfficeReportSink",
                                    "LearningPortalSink", "WorkizSyncSink", "StockSystemSyncSink", "ClinicStockSyncSink"])
    }

    /// Flushing is how a waiting op gets its next chance, so what decides to flush counts them all.
    func testTheReconnectionCountsSendableWorkAndFlushingCountsEverything() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/App")
        let handoff = try String(contentsOf: app.appendingPathComponent("AppState+OfflineHandoff.swift"), encoding: .utf8)
        XCTAssertTrue(handoff.contains("queuedItems: { [weak self] in self?.syncEngine.sendableCount ?? 0 }"))
        XCTAssertFalse(handoff.contains("pendingCount"))
        let main = try String(contentsOf: app.appendingPathComponent("OpenGlassesApp.swift"), encoding: .utf8)
        XCTAssertTrue(main.contains("recordsWaiting: { [weak self] in (self?.offlineQueue.pendingCount ?? 0) > 0 }"))
        XCTAssertTrue(main.contains("if self.reachability.isOnline, self.offlineQueue.pendingCount > 0"))
        XCTAssertFalse(main.contains("sendableCount"))
        // Recordings ask their own question: neither count is right for them.
        XCTAssertEqual(main.components(separatedBy: "smallerItemsWaiting:").count, 2)
        XCTAssertTrue(main.contains("smallerItemsWaiting: syncEngine.hasWorkAheadOfRecordings)"))
    }

    // MARK: - The sync screen

    func testWaitingRowsSayWhyAndOthersDoNot() {
        let waiting = QueuedOp(id: "w", kind: .workRecord, sessionId: "s")
        let ready = QueuedOp(id: "r", kind: .workRecord, sessionId: "s")
        let failed = QueuedOp(id: "f", kind: .workRecord, sessionId: "s", state: .failed, lastWait: "old")
        let ops = [waiting, ready, failed]
        let reasons = QueuedRecordRows.waitingReasons(in: ops) { op in
            op.id == "r" ? .sendable : .waiting(reason: "waiting for the office")
        }
        XCTAssertEqual(reasons, ["w": "Waiting for the office."], "a failed op is not waiting")
        let rows = QueuedRecordRows.rows(from: ops, waitingReasons: reasons)
        XCTAssertEqual(rows.map(\.waitingReason), ["Waiting for the office.", nil, nil])
    }

    func testAnOldWaitingItemIsListedPastTheNewestRows() {
        for n in 0..<120 {
            enqueue("photo-\(n)", kind: .photoUpload, at: 1_000 + Double(n))
            queue.mark("photo-\(n)", state: .done)
        }
        enqueue("older", at: 1)
        enqueue("old", at: 2)
        enqueue("new", at: 9_000)
        let recent = queue.all(limit: 100)
        XCTAssertFalse(recent.contains { $0.id == "old" })
        let listed = QueuedRecordRows.listed(recent: recent, pending: queue.pending(limit: .max))
        XCTAssertEqual(listed.count, 102)
        XCTAssertEqual(listed.first?.id, "new")
        XCTAssertEqual(listed.suffix(2).map(\.id), ["old", "older"], "newest first, each once")
    }
}
