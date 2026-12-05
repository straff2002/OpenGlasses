import Foundation
import Combine

struct WorkizDelivery: Codable {
    let report: WorkizWriteBack.Report
    var fieldWritten = false
    var endedForOffice = false
    var noteAttempted = false
    var noteID: String?
    var blockedGeneration: String?
    var retryAfter: Date?
    var status = "Waiting for a connection"
    // Optional, so a report queued by an earlier build still decodes.
    /// A write of the report field went out. Until `fieldWritten`, whether it landed isn't known.
    var fieldAttempted: Bool?
    /// The person removed Workiz without sending this. It goes again only if they ask.
    var endedByRemoval: Bool?
    /// When Workiz confirmed the report. Optional, so a report queued by an earlier build decodes.
    var sentAt: Date?

    /// The one line a job shows for this report: waiting, sent at a time, or not sent and why.
    /// `timeZone` is the phone's, because the time is the technician's own clock.
    func jobLine(timeZone: TimeZone = .current) -> String {
        if endedForOffice || endedByRemoval == true { return status }
        if status == "Sent to Workiz" || sentAt != nil {
            guard let sentAt else { return String(localized: "Sent to Workiz", comment: "A job's report reached Workiz.") }
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = "HH:mm"
            return String(localized: "Sent to Workiz at \(f.string(from: sentAt))", comment: "A job's report reached Workiz, with the time.")
        }
        let prefix = "Needs attention — "
        if status.hasPrefix(prefix) {
            var reason = String(status.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            while reason.hasSuffix(".") { reason.removeLast() }
            return String(localized: "Not sent: \(reason). Tap to retry", comment: "A job's report did not reach Workiz; the reason is plain words.")
        }
        return String(localized: "Waiting to send to Workiz", comment: "A job's report is queued for Workiz.")
    }

    /// What is true of a report ended by removal: part of it may have arrived already.
    var removalStatus: String {
        if fieldWritten {
            guard report.clientNote, noteID == nil else {
                return String(localized: "The report is in Workiz. The connection was removed.",
                              comment: "A job's Workiz report after the Workiz key was removed.")
            }
            return noteAttempted
                ? String(localized: "The report is in Workiz, and its client note may be too. The connection was removed before that was confirmed.",
                         comment: "A job's Workiz report after the Workiz key was removed.")
                : String(localized: "The report is in Workiz, but its client note wasn't sent — the connection was removed",
                         comment: "A job's Workiz report after the Workiz key was removed.")
        }
        return fieldAttempted == true
            ? String(localized: "The report may already be in Workiz. The connection was removed before that was confirmed.",
                     comment: "A job's Workiz report after the Workiz key was removed.")
            : String(localized: "Not sent to Workiz — the connection was removed",
                     comment: "A job's Workiz report after the Workiz key was removed.")
    }
}

/// The durable queue owns progress as well as payload: a crash after a POST was attempted never
/// causes a second POST. Recovery scans all bounded client-note pages for the report's marker.
@MainActor
final class WorkizSyncSink: SyncSink, ObservableObject {
    @Published private(set) var statuses: [String: String] = [:]
    /// Jobs whose latest report was ended by removing Workiz, so it can be sent again. Kept here
    /// because a job's screen asks every time it is drawn.
    @Published private(set) var endedByRemoval: Set<String> = []
    static let officeHandover = "Not sent to Workiz — your office posts reports now"
    private let queue: OfflineQueue
    private let connection: WorkizConnection
    private let client: WorkizAPIClient
    private let fallback: SyncSink
    private let now: () -> Date
    private let retry: (Date) -> Void
    init(queue: OfflineQueue, connection: WorkizConnection, client: WorkizAPIClient, fallback: SyncSink, now: @escaping () -> Date = Date.init, retry: @escaping (Date) -> Void = { _ in }) {
        self.queue = queue; self.connection = connection; self.client = client; self.fallback = fallback; self.now = now; self.retry = retry
        reloadStatuses()
    }
    func reloadStatuses() {
        var ended: Set<String> = []
        // Oldest first, so each job ends up with its latest report's answer.
        for op in queue.all(limit: 100_000).reversed() where op.kind == .workizReport {
            ended.remove(op.sessionId)
            guard let delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: op.payload) else { continue }
            statuses[op.sessionId] = delivery.status
            if op.state == .failed, delivery.endedByRemoval == true, !delivery.endedForOffice { ended.insert(op.sessionId) }
        }
        if ended != endedByRemoval { endedByRemoval = ended }
    }
    func enqueue(_ record: WorkRecord) {
        guard connection.isRunning, let report = WorkizWriteBack.report(record, fieldName: connection.fieldName, clientNote: connection.clientNotes) else { return }
        let id = "workiz:" + record.sessionId + ":" + report.marker
        // One report per job in flight or already sent. The marker hashes the record's bytes, and a
        // record rebuilt later (the send path) can differ from the one built at close, so the id
        // alone would let one job write twice. A failed one (ended, refused) is not "in flight".
        if queue.all(limit: 100_000).contains(where: {
            $0.kind == .workizReport && $0.sessionId == record.sessionId && $0.id != id
                && ($0.state == .pending || $0.state == .inFlight || $0.state == .done)
        }) { return }
        if let existing = queue.all(limit: 100_000).first(where: { $0.id == id }) {
            guard existing.state == .failed, let delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: existing.payload), !delivery.endedForOffice else { return }
            requeue(delivery, op: existing)
            return
        }
        let payload = WorkizDelivery(report: report)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        queue.enqueue(QueuedOp(id: "workiz:" + record.sessionId + ":" + report.marker, kind: .workizReport, sessionId: record.sessionId, payload: data))
        statuses[record.sessionId] = payload.status
        endedByRemoval.remove(record.sessionId)
    }
    func endForOffice() {
        for op in queue.all(limit: 100_000) where op.kind == .workizReport && op.state != .done {
            guard var delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: op.payload) else { continue }
            delivery.endedForOffice = true; delivery.status = Self.officeHandover; save(delivery, op: op); queue.mark(op.id, state: .failed)
        }
        reloadStatuses()
    }
    /// Reports still to go, oldest first.
    var queuedReportIDs: [String] {
        queue.all(limit: 100_000).reversed()
            .filter { $0.kind == .workizReport && ($0.state == .pending || $0.state == .inFlight) }.map(\.id)
    }
    /// The person removed Workiz without sending these. They stay on the phone and go only if asked
    /// for (`sendAgain`); nothing about what already reached Workiz is forgotten.
    func endForRemoval() {
        for id in queuedReportIDs {
            if let op = queue.op(id: id), var delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: op.payload) {
                delivery.endedByRemoval = true; delivery.status = delivery.removalStatus; save(delivery, op: op)
            }
            queue.mark(id, state: .failed)
        }
        reloadStatuses()
    }
    /// A person asked for the queued reports now: each gets a fresh try, with no back-off first.
    /// Returns them, oldest first. A refused key still stops them, until there is a new one.
    func prepareToSendNow() -> [String] {
        let ids = queuedReportIDs
        for id in ids {
            guard let op = queue.op(id: id), var delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: op.payload) else { continue }
            if delivery.retryAfter != nil { delivery.retryAfter = nil; save(delivery, op: op) }
            queue.mark(id, state: .pending, attempts: 0)
        }
        return ids
    }
    /// Why one of `ids` hasn't gone, or nil when Workiz has them all.
    func unsentReason(among ids: [String]) -> String? {
        for id in ids {
            guard let op = queue.op(id: id), op.state != .done else { continue }
            return (try? JSONDecoder().decode(WorkizDelivery.self, from: op.payload))?.status
                ?? "The Workiz report could not be read."
        }
        return nil
    }
    /// The job's latest report, when removing Workiz ended it. An earlier one is never sent over it.
    private func endedReport(sessionID: String) -> (op: QueuedOp, delivery: WorkizDelivery)? {
        guard let op = queue.all(limit: 100_000).first(where: { $0.kind == .workizReport && $0.sessionId == sessionID }),
              op.state == .failed, let delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: op.payload),
              delivery.endedByRemoval == true, !delivery.endedForOffice else { return nil }
        return (op, delivery)
    }
    /// Queue that report again, for Workiz only: the job's report isn't emailed or sent anywhere
    /// else. What already reached Workiz is kept, so nothing is written or posted twice.
    @discardableResult
    func sendAgain(sessionID: String) -> Bool {
        guard connection.isRunning, let ended = endedReport(sessionID: sessionID) else { return false }
        return requeue(ended.delivery, op: ended.op)
    }
    @discardableResult
    private func requeue(_ value: WorkizDelivery, op: QueuedOp) -> Bool {
        var delivery = value
        delivery.retryAfter = nil; delivery.endedByRemoval = nil; delivery.status = "Waiting for a connection"
        guard save(delivery, op: op) else { return false }
        queue.mark(op.id, state: .pending, attempts: 0)
        reloadStatuses()
        return true
    }
    /// Removed while this report was being sent, as the queue holds it now.
    private func removedMeanwhile(_ op: QueuedOp) -> WorkizDelivery? {
        guard let latest = queue.op(id: op.id), let delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: latest.payload),
              delivery.endedByRemoval == true else { return nil }
        return delivery
    }
    /// What a job's page says about its Workiz report, in plain words: sent, queued, or why it is
    /// held. Nil when the job has no Workiz report, so a job that never went to Workiz says nothing.
    func deliveryLine(sessionID: String) -> String? {
        guard let op = queue.all(limit: 100_000).first(where: { $0.kind == .workizReport && $0.sessionId == sessionID }),
              let delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: op.payload) else { return nil }
        if op.state == .done || delivery.status == "Sent to Workiz" {
            return String(localized: "Report sent to Workiz.", comment: "A job's Workiz report was delivered.")
        }
        if let reason = holdReason(for: op) { return reason }
        return String(localized: "Report queued for Workiz. It goes when there is a connection.",
                      comment: "A job's Workiz report is waiting to be sent.")
    }
    func status(sessionID: String) -> String? {
        statuses[sessionID]
    }
    /// The job's latest report, whatever state it is in.
    private func latestOp(sessionID: String) -> (op: QueuedOp, delivery: WorkizDelivery)? {
        guard let op = queue.all(limit: 100_000).first(where: { $0.kind == .workizReport && $0.sessionId == sessionID }),
              let delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: op.payload) else { return nil }
        return (op, delivery)
    }
    func queuedReport(sessionID: String) -> WorkizWriteBack.Report? {
        latestOp(sessionID: sessionID)?.delivery.report
    }
    /// "Waiting to send to Workiz", "Sent to Workiz at 00:31", or "Not sent: <reason>. Tap to retry".
    /// Nil when no report was queued for this job.
    func statusLine(sessionID: String, timeZone: TimeZone = .current) -> String? {
        _ = statuses[sessionID]   // views observing `statuses` redraw when this changes
        return latestOp(sessionID: sessionID)?.delivery.jobLine(timeZone: timeZone)
    }
    /// Whether the line above ends in "Tap to retry": the report is held and a person can ask again.
    func canRetry(sessionID: String) -> Bool {
        guard let latest = latestOp(sessionID: sessionID), latest.op.state != .done,
              !latest.delivery.endedForOffice, latest.delivery.endedByRemoval != true else { return false }
        return latest.delivery.status.hasPrefix("Needs attention — ") || latest.op.state == .failed
    }
    /// A person tapped "Tap to retry": the report stays what it was and goes again now, with no
    /// back-off and with a refused key tried once more (it may have been fixed in Workiz).
    @discardableResult
    func retry(sessionID: String) -> Bool {
        guard connection.isRunning, canRetry(sessionID: sessionID), var latest = latestOp(sessionID: sessionID) else { return false }
        latest.delivery.retryAfter = nil; latest.delivery.blockedGeneration = nil
        latest.delivery.status = "Waiting for a connection"
        guard save(latest.delivery, op: latest.op) else { return false }
        queue.mark(latest.op.id, state: .pending, attempts: 0)
        reloadStatuses()
        return true
    }
    @discardableResult
    private func save(_ value: WorkizDelivery, op: QueuedOp) -> Bool {
        guard let data = try? JSONEncoder().encode(value), queue.replacePayload(op.id, data: data) else { return false }
        statuses[op.sessionId] = value.status; return true
    }
    func deliveryExhausted(_ op: QueuedOp) {
        guard op.kind == .workizReport,
              let latest = queue.all(limit: 100_000).first(where: { $0.id == op.id }),
              var delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: latest.payload) else { return }
        delivery.status = "Needs attention — Workiz is still unavailable. Try again from Sync status."
        save(delivery, op: op)
    }
    /// The checks `deliver` makes before it sends, read without saving anything.
    func holdReason(for op: QueuedOp) -> String? {
        guard op.kind == .workizReport else { return fallback.holdReason(for: op) }
        guard let delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: op.payload) else { return nil }
        if delivery.endedForOffice || connection.officeRoute { return Self.officeHandover }
        if delivery.endedByRemoval == true { return delivery.status }
        guard connection.isRunning, let generation = connection.credential?.generation else { return WorkizFailure.disabled.localizedDescription }
        if delivery.blockedGeneration == generation { return delivery.status }
        if let date = delivery.retryAfter, date > now() { return delivery.status }
        return nil
    }
    func deliver(_ op: QueuedOp) async -> SyncOutcome {
        guard op.kind == .workizReport else { return await fallback.deliver(op) }
        guard var delivery = try? JSONDecoder().decode(WorkizDelivery.self, from: op.payload) else { return .permanent(reason: "The Workiz report could not be read.") }
        if delivery.endedForOffice || connection.officeRoute {
            delivery.endedForOffice = true; delivery.status = Self.officeHandover; save(delivery, op: op); return .permanent(reason: Self.officeHandover)
        }
        if delivery.endedByRemoval == true { return .permanent(reason: delivery.status) }
        guard connection.isRunning, let generation = connection.credential?.generation else { return .waiting(reason: WorkizFailure.disabled.localizedDescription) }
        if delivery.blockedGeneration == generation { return .waiting(reason: delivery.status) }
        if let date = delivery.retryAfter, date > now() { retry(date); return .waiting(reason: delivery.status) }
        do {
            if !delivery.fieldWritten {
                let fields = try await client.pages(.customFields, decode: WorkizAPI.field)
                let field = try WorkizWriteBack.field(fields, named: delivery.report.fieldName)
                let raw = try await client.get(.job(delivery.report.jobID))
                let object = try WorkizAPI.object(raw)
                if let existing = WorkizAPI.objects(object["customFields"]).first(where: { $0["id"] as? String == field.id }), !(existing["value"] is String) {
                    throw WorkizFailure.reportFieldNotText(delivery.report.fieldName)
                }
                let job = try WorkizAPI.job(raw)
                let value = try WorkizWriteBack.merging(existing: job.customFields[field.id] ?? "", report: delivery.report)
                let body = try WorkizWriteBack.body(fieldID: field.id, value: value)
                // Saved before the write, so a report stopped part way never claims it wasn't sent.
                // A refusal undoes only this attempt: an earlier one may still have landed.
                let attemptedBefore = delivery.fieldAttempted
                delivery.fieldAttempted = true; save(delivery, op: op)
                do { _ = try await client.get(.job(job.id), method: "PUT", body: body) }
                catch let failure as WorkizFailure {
                    switch failure {
                    case .badKey, .permission, .rateLimited, .notFound: delivery.fieldAttempted = attemptedBefore
                    default: break
                    }
                    throw failure
                }
                delivery.fieldWritten = true; save(delivery, op: op)
            }
            let notesAllowed = !PolicyEnvelope.isLocked(.workizClientNotes) || connection.clientNotes
            if delivery.report.clientNote, notesAllowed, delivery.report.clientID == nil { throw WorkizFailure.clientMissing }
            if delivery.report.clientNote, notesAllowed, let clientID = delivery.report.clientID, delivery.noteID == nil {
                let notes = try await client.pages(.clientNotes(clientID), decode: { WorkizAPI.note($0) })
                if let existing = notes.first(where: { $0.text.components(separatedBy: "\n").contains(delivery.report.marker) }) {
                    delivery.noteID = existing.id
                } else if delivery.noteAttempted {
                    throw WorkizFailure.noteUncertain
                } else {
                    // Write-ahead, before POST. An ambiguous response is recovered by marker only.
                    delivery.noteAttempted = true
                    guard save(delivery, op: op) else { throw WorkizFailure.unavailable }
                    let body = try JSONSerialization.data(withJSONObject: ["note": delivery.report.noteHeading + "\n" + delivery.report.text])
                    let result: Data
                    do { result = try await client.get(.clientNotes(clientID), method: "POST", body: body) }
                    catch let failure as WorkizFailure {
                        if failure == .badKey || failure == .permission("Clients") || failure == .rateLimited {
                            delivery.noteAttempted = false; save(delivery, op: op)
                        }
                        throw failure
                    }
                    let id = WorkizAPI.text(try WorkizAPI.object(result)["id"], limit: 101)
                    guard WorkizAPI.identifier(id, prefix: "CLN-") else { throw WorkizFailure.noteUncertain }
                    delivery.noteID = id
                }
            }
            delivery.status = "Sent to Workiz"; delivery.retryAfter = nil; delivery.blockedGeneration = nil
            delivery.sentAt = now()
            connection.noteWriteConfirmed()
            save(delivery, op: op); return .done
        } catch {
            let failure = error as? WorkizFailure ?? .offline
            // Read before anything is saved: this attempt's copy doesn't know it was ended.
            if !connection.officeRoute, let removed = removedMeanwhile(op) { return .permanent(reason: removed.status) }
            if connection.officeRoute { delivery.endedForOffice = true; delivery.status = Self.officeHandover; save(delivery, op: op); return .permanent(reason: Self.officeHandover) }
            delivery.status = "Needs attention — " + failure.localizedDescription
            switch failure {
            case .badKey, .permission:
                delivery.blockedGeneration = generation; save(delivery, op: op); return .waiting(reason: delivery.status)
            case .offline, .unavailable, .rateLimited:
                delivery.status = "Waiting for a connection"
                delivery.retryAfter = now().addingTimeInterval(min(3600, 30 * pow(2, Double(min(op.attempts, 7)))))
                save(delivery, op: op)
                if let date = delivery.retryAfter { retry(date) }
                return .transient(reason: delivery.status)
            case .disabled:
                save(delivery, op: op); return .waiting(reason: delivery.status)
            default:
                save(delivery, op: op); return .permanent(reason: delivery.status)
            }
        }
    }
}
