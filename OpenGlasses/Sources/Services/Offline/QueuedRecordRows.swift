import Foundation

/// A queued job record or stock check, in the words the sync screen lists it (Plan EM P2).
///
/// The queue is durable and the queue view showed op kinds and session uuids. A technician looking
/// for the job they could not send needs the job reference, not `A3F1…`; and a record nobody can
/// find is, in every way that matters, a record that was lost.
struct QueuedRecordRow: Identifiable, Equatable {
    let id: String
    let kind: OpKind
    let state: OpState
    let sessionId: String
    let jobReference: String?
    /// "Job 4471 — work record" / "Job 4471 — 2 × 14T65".
    let title: String
    /// "3 tasks, 1 part requested · 12 minutes" / "High-altitude pressure switch — verified".
    let detail: String
    let attempts: Int
    /// The record itself, when this row is one — the "send it by email instead" action needs it.
    let record: WorkRecord?
    /// Why it can't be sent yet, as a sentence, when a connection alone won't send it.
    var waitingReason: String?

    /// Whether this row can be handed to a composer. A parts request can be retried but not
    /// emailed on its own: the record is what a person reads.
    var canDeliver: Bool { record != nil }
}

/// Turning queued operations into rows. Pure — the decoding, the wording and the counting are all
/// provable without a database.
enum QueuedRecordRows {

    /// The op kinds this screen is about. Everything else stays in the general queue list.
    static let kinds: Set<OpKind> = [.workRecord, .partsRequest, .capturedManual]

    /// States that mean "this has not reached anybody". `done` rows are tombstones and are not
    /// outstanding; `inFlight` is, because a flush that dies mid-delivery re-arms it as pending.
    static let outstandingStates: Set<OpState> = [.pending, .inFlight, .conflict, .failed]

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Every queued record and stock check that has not been delivered, newest first (the order
    /// `OfflineQueue.all()` returns).
    ///
    /// `waitingReasons` is each waiting op's reason by id (`waitingReasons(in:standing:)`).
    static func rows(from ops: [QueuedOp], waitingReasons: [String: String] = [:]) -> [QueuedRecordRow] {
        ops.filter { kinds.contains($0.kind) && outstandingStates.contains($0.state) }
            .compactMap { op in
                var row = row(for: op)
                row?.waitingReason = waitingReasons[op.id]
                return row
            }
    }

    /// Why each waiting op waits, as a sentence, by op id. Only a pending op waits: one that
    /// failed or conflicted has its own badge.
    static func waitingReasons(in ops: [QueuedOp], standing: (QueuedOp) -> QueuedWork) -> [String: String] {
        ops.reduce(into: [:]) { reasons, op in
            guard op.state == .pending, let reason = standing(op).waitingReason else { return }
            reasons[op.id] = QueuedWork.sentence(reason)
        }
    }

    /// What the sync screen lists: the newest ops, then any pending op they left out. Delivered
    /// photos keep their rows, so without this an op that has waited a long time would be pushed
    /// off the list. `pending` is oldest first, `recent` newest first.
    static func listed(recent: [QueuedOp], pending: [QueuedOp]) -> [QueuedOp] {
        let shown = Set(recent.map(\.id))
        return recent + pending.reversed().filter { !shown.contains($0.id) }
    }

    /// How many of this job's records are still outstanding — what the session card counts.
    static func outstandingCount(in ops: [QueuedOp], sessionId: String) -> Int {
        ops.filter { $0.sessionId == sessionId && kinds.contains($0.kind)
            && outstandingStates.contains($0.state) }.count
    }

    static func row(for op: QueuedOp) -> QueuedRecordRow? {
        switch op.kind {
        case .capturedManual:
            guard let m = try? CapturedManualContract.read(op.payload) else {return unreadable(op)}
            return QueuedRecordRow(id:op.id,kind:op.kind,state:op.state,sessionId:m.sessionID,
                jobReference:m.jobReference,title:String(localized: "Photographed manual — \(m.pageCount) pages"),
                detail:String(localized: "Original job \(m.jobReference); waiting for signed Office acceptance"),attempts:op.attempts,record:nil)
        case .workRecord:
            guard let record = try? decoder().decode(WorkRecord.self, from: op.payload) else {
                return unreadable(op)
            }
            let job = record.jobReference.flatMap { $0.isEmpty ? nil : $0 }
            let done = record.tasks(status: .done).count
            var pieces = [String(localized: "\(done) task\(done == 1 ? "" : "s") done")]
            if !record.partsRequests.isEmpty {
                pieces.append(String(localized: "\(record.partsRequests.count) part\(record.partsRequests.count == 1 ? "" : "s") requested"))
            }
            pieces.append(record.billingSummary)
            return QueuedRecordRow(
                id: op.id, kind: op.kind, state: op.state, sessionId: op.sessionId,
                jobReference: job,
                title: job.map { String(localized: "Job \($0) — work record") } ?? String(localized: "Work record — \(record.vaultName)"),
                detail: pieces.joined(separator: " · "),
                attempts: op.attempts, record: record)

        case .partsRequest:
            guard let request = try? decoder().decode(PartsRequest.self, from: op.payload) else {
                return unreadable(op)
            }
            return QueuedRecordRow(
                id: op.id, kind: op.kind, state: op.state, sessionId: op.sessionId,
                jobReference: nil,
                title: String(localized: "Parts request — \(request.quantity) × \(request.part.number)"),
                detail: request.summary,
                attempts: op.attempts, record: nil)

        default:
            return nil
        }
    }

    /// A row whose payload will not decode. It is still shown: an operation nobody can read is
    /// exactly the one a technician needs told about, and hiding it would be the silent loss the
    /// screen exists to prevent.
    private static func unreadable(_ op: QueuedOp) -> QueuedRecordRow {
        QueuedRecordRow(
            id: op.id, kind: op.kind, state: op.state, sessionId: op.sessionId, jobReference: nil,
            title: op.kind == .workRecord ? String(localized: "Work record") : String(localized: "Parts request"),
            detail: String(localized: "Queued \(op.createdAt.formatted(date: .abbreviated, time: .shortened)) — the stored copy could not be read."),
            attempts: op.attempts, record: nil)
    }
}
