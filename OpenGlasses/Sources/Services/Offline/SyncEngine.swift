import Foundation
import Combine

/// The result of attempting to deliver one op to the sync target.
enum SyncOutcome: Equatable {
    case done                       // delivered (the receiver dedups by op.id, so retries are safe)
    case conflict(reason: String)   // server state diverged while offline — surface, don't overwrite
    case transient(reason: String)  // temporary failure — keep the op, retry later
    case permanent(reason: String)  // will never succeed — fail the op
    /// Nothing went wrong and nothing is delivered yet: the receiver is out of reach, or has the
    /// op and has not yet said so. The op stays pending and **no attempt is counted** — being
    /// away from the office is not a failure, and must never run an op out of attempts.
    case waiting(reason: String)
}

/// Pluggable delivery target for queued ops (Plan T). v1 is `LocalSyncSink` (no backend — local
/// export only); a gateway / customer endpoint slots in behind the same interface later.
@MainActor
protocol SyncSink: AnyObject {
    func deliver(_ op: QueuedOp) async -> SyncOutcome
    func deliveryExhausted(_ op: QueuedOp)
    /// Why `op` can't go now whatever the connection, from what the phone already knows, or nil
    /// when `deliver` would try it. It must match what `deliver` checks before it sends, and it
    /// only reads: no network, nothing saved. `SyncEngine` still offers every pending op to
    /// `deliver` whatever this says. A sink that hands ops on must hand this on too
    /// (`QueuedWorkTests` checks that every sink in the app answers it).
    func holdReason(for op: QueuedOp) -> String?
}
extension SyncSink {
    func deliveryExhausted(_ op: QueuedOp) {}
    func holdReason(for op: QueuedOp) -> String? { nil }
}

/// v1 sink: there is no remote backend yet, so a well-formed op is considered delivered (its
/// durable local record already exists). Records delivered ids so a real backend's idempotent
/// dedup behaviour is mirrored, and so tests can assert no double-delivery.
@MainActor
final class LocalSyncSink: SyncSink {
    static let capturedManualReason = String(localized: "waiting for an office that can take photographed manuals",
                                             comment: "Why a photographed manual has not been sent. Shown as a sentence.")

    private(set) var delivered: [String] = []

    func holdReason(for op: QueuedOp) -> String? {
        op.kind == .capturedManual ? Self.capturedManualReason : nil
    }

    func deliver(_ op: QueuedOp) async -> SyncOutcome {
        if let reason = holdReason(for: op) { return .waiting(reason: reason) }
        if delivered.contains(op.id) { return .done }   // idempotent
        delivered.append(op.id)
        return .done
    }
}

/// Reachability-driven store-and-forward flush (Plan T). On the rising edge of connectivity it
/// drains the durable `OfflineQueue` in strict FIFO order through a `SyncSink`. Transient errors
/// keep the op pending (attempts incremented, capped → failed); conflicts are surfaced rather than
/// silently overwritten; permanent errors fail the op. Idempotent: each op carries a stable id.
@MainActor
final class SyncEngine: ObservableObject {
    private let queue: OfflineQueue
    private let sink: SyncSink

    @Published private(set) var isFlushing = false
    @Published private(set) var lastSyncedCount = 0
    @Published private(set) var lastConflictCount = 0

    /// Surfaced when an op diverges from server state. AppState speaks / badges this.
    var onConflict: ((QueuedOp, String) -> Void)?
    /// Max delivery attempts before an op is marked `failed`.
    var maxAttempts = 6
    /// Ops fetched per drain page. A backlog larger than this is drained across loop iterations.
    var batchSize = 500
    /// Disk cap for delivered photo evidence; pruned after every flush and on launch so the queue
    /// can't grow without bound. `nil` disables photo pruning.
    var photoEvidenceCapBytes: Int? = 256 * 1024 * 1024   // 256 MB

    /// Whether the phone is online. An attempt made offline teaches nothing about its receiver.
    var isConnected: () -> Bool = { true }

    private var reachabilityChange: ((Bool) -> Void)?

    init(queue: OfflineQueue, sink: SyncSink) {
        self.queue = queue
        self.sink = sink
    }

    /// Flush on the rising edge of `reachability` (false → true). Chains any existing `onChange`.
    func bind(to reachability: Reachability) {
        isConnected = { [weak reachability] in reachability?.isOnline ?? true }
        let previous = reachability.onChange
        reachability.onChange = { [weak self] online in
            previous?(online)
            if online { Task { @MainActor in await self?.flush() } }
        }
    }

    // MARK: - What would be sent

    /// Where a pending op stands: sendable, or waiting and why (`QueuedWork`).
    func standing(of op: QueuedOp) -> QueuedWork {
        QueuedWork.standing(hold: sink.holdReason(for: op), lastWait: op.lastWait)
    }

    /// Pending ops a connection would send. Use this for anything that tells a person work is
    /// syncing or will sync. It must not decide whether to flush: a flush is how a waiting op gets
    /// its next chance.
    var sendableCount: Int {
        queue.pending(limit: .max).filter { standing(of: $0) == .sendable }.count
    }

    /// Whether anything must still go before a job recording does (`SyncEligibility`): an op on its
    /// way that the phone doesn't know to be held. A held op can't go whatever the connection, so it
    /// doesn't hold back recordings too.
    ///
    /// Not `sendableCount`: an office record the office hasn't answered is waiting, and still goes
    /// first. An op being delivered counts as well, or a recording could pass a record mid-send.
    var hasWorkAheadOfRecordings: Bool {
        queue.undelivered().contains { sink.holdReason(for: $0) == nil }
    }

    /// Keep or forget why `op` is waiting. Only that note changes.
    private func noteWait(_ op: QueuedOp, after outcome: SyncOutcome, connected: Bool) {
        // The sink may have saved what it learned in the payload, so it is asked about the op as it
        // now stands. Only a `.waiting` outcome needs the answer.
        var hold: String?
        if case .waiting = outcome { hold = sink.holdReason(for: queue.op(id: op.id) ?? op) }
        switch QueuedWork.waitUpdate(after: outcome, hold: hold, connected: connected) {
        case .keep: break
        case .clear: if op.lastWait != nil { queue.setLastWait(nil, id: op.id) }
        case .set(let reason): if op.lastWait != reason { queue.setLastWait(reason, id: op.id) }
        }
    }

    // MARK: - Flushing

    /// Deliver all pending ops in FIFO order. Returns the number delivered this pass. Re-entrant
    /// calls are coalesced (a flush already running wins). Loops in `batchSize` pages until the
    /// whole backlog is drained — a >`batchSize` queue no longer needs multiple reconnects — while
    /// tracking handled ids so a transient op re-queued this flush isn't reprocessed in a spin.
    @discardableResult
    func flush() async -> Int {
        guard !isFlushing else { return 0 }
        isFlushing = true
        defer { isFlushing = false }

        var delivered = 0
        var conflicts = 0
        // Transient failures are re-armed to `pending` only *after* the drain completes. During the
        // loop they stay `inFlight` (out of the pending set) so `pending()` strictly shrinks each
        // page and the loop can't spin on a retained op — the whole backlog drains in one flush.
        var retry: [String: Int] = [:]   // id → attempts
        while true {
            let batch = queue.pending(limit: batchSize)
            if batch.isEmpty { break }
            for queued in batch {
                // Each delivery waits, so this page can be out of date by now. An op ended or
                // deleted since it was read must not go, and one changed goes as it now stands.
                guard let op = queue.op(id: queued.id), op.state == .pending else { continue }
                queue.mark(op.id, state: .inFlight)
                let wasConnected = isConnected()
                let outcome = await sink.deliver(op)
                noteWait(op, after: outcome, connected: wasConnected && isConnected())
                switch outcome {
                case .done:
                    queue.mark(op.id, state: .done)
                    delivered += 1
                case .conflict(let reason):
                    queue.mark(op.id, state: .conflict)
                    conflicts += 1
                    onConflict?(op, reason)
                case .transient:
                    let attempts = op.attempts + 1
                    if attempts >= maxAttempts {
                        queue.mark(op.id, state: .failed, attempts: attempts)
                        sink.deliveryExhausted(op)
                        // `reason` is composed by whichever sink refused the operation and can
                        // quote the payload back; the op's kind and its retry tier are what a
                        // stuck queue is diagnosed from.
                        PrivacyLog.transfer(.offlineSync, .attemptsExhausted,
                                            item: PrivateIdentifier(op.id),
                                            operation: PrivacyToken(op.kind.rawValue),
                                            attempt: attempts)
                    } else {
                        retry[op.id] = attempts   // re-armed below, once the drain is done
                    }
                case .waiting:
                    retry[op.id] = op.attempts   // re-armed below, with nothing counted
                case .permanent:
                    queue.mark(op.id, state: .failed)
                    PrivacyLog.transfer(.offlineSync, .permanentlyFailed,
                                        item: PrivateIdentifier(op.id),
                                        operation: PrivacyToken(op.kind.rawValue))
                }
            }
        }
        // Only what is still as this flush left it: an op ended or asked for again meanwhile (a
        // connection removed, a person's retry) keeps what was decided.
        for (id, attempts) in retry where queue.op(id: id)?.state == .inFlight {
            queue.mark(id, state: .pending, attempts: attempts)
        }

        lastSyncedCount = delivered
        lastConflictCount = conflicts
        runMaintenance()
        return delivered
    }

    /// Reclaim queue space: drop delivered non-photo tombstones and evict oldest delivered photo
    /// evidence past `photoEvidenceCapBytes`. Runs at the tail of every flush and can be called
    /// standalone on launch so space is reclaimed even when there's nothing to send.
    func runMaintenance() {
        if let cap = photoEvidenceCapBytes { queue.prunePhotoEvidence(maxBytes: cap) }
        queue.purgeDone()
    }
}
