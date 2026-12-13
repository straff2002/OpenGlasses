import CryptoKit
import Foundation

/// Takes the managed jobs the office transport has committed on this phone to the technician.
///
/// For each job the transport lists, its exact bytes go to the existing job-file import. A job
/// file the import would refuse is recorded with a bounded reason and gets no receipt. One it
/// would offer is recorded, its receipt payload is signed with the phone application key under
/// the receipt domain and published, and its review is raised as soon as the review is free. The
/// office's signature on the transport message never skips that review, and the receipt says only
/// that the job is on this phone and ready for it: not that anyone accepted it.
///
/// A job is offered once. If the transport lists it again, because a receipt was not published,
/// it gets the same receipt and no second review. A review that was never answered before the
/// app closed is raised again from the committed bytes; that is the same offer, not a new one.
///
/// No engine, screen or key of its own: everything it touches is a seam, so it runs headless.
@MainActor
final class OfficeManagedJobIntake: ObservableObject {

    /// What became of raising a job's review.
    enum Raised: Equatable, Sendable {
        case raised
        /// The review is showing something else, named for the device log; ask again later.
        case busy(String)
        /// The import refused the file now, though it would have offered it when it arrived.
        case refused(String)
        /// The job is already on this phone — the same office job at the same revision — so there
        /// is no review to raise.
        case held
    }

    struct Entry: Codable, Equatable, Sendable {
        enum State: String, Codable, Sendable {
            /// On this phone; the technician has not answered its review yet.
            case awaitingReview
            /// The technician answered: added or updated. Also a job put aside before this
            /// phone told the two apart.
            case reviewed
            /// The technician closed the review without adding the job. It is still on this
            /// phone and can be reviewed again.
            case putAside
            /// The job-file import refused it. No receipt.
            case refused
        }
        /// SHA-256 of the receipt payload the transport offered, as handed over. It names the
        /// message, the binding it came under and when it was committed, so an exact repeat has
        /// the same value and a job from another office never does.
        let receiptID: String
        let messageID: String
        let sequence: Int64
        let jobSHA256: String
        var state: State
        /// Why it was refused. Bounded.
        var reason: String?
        /// The receipt signature, standard base64, kept so a repeat publishes the same receipt.
        var signature: String?
        var receiptPublished: Bool
    }

    /// The durable record of what was offered and refused. It lives outside the transport.
    struct Ledger: Codable, Equatable, Sendable {
        var version = 1
        var entries: [Entry] = []
    }

    struct Seams {
        var transport: any OfficeManagedFolderTransport
        /// The existing job-file import's answer for these bytes: why it refuses them, or nil.
        var refusal: @MainActor (Data) -> String?
        /// Raises the existing job review for these bytes under this file name.
        var raise: @MainActor (Data, String) -> Raised
        /// Whether these bytes are a job this phone already has: the same office job at the same
        /// revision, as when an office issues a job again under a new message after a renewal.
        var alreadyHeld: @MainActor (Data) -> Bool = { _ in false }
        /// Signs the exact receipt payload with the phone application key under the receipt domain.
        var sign: (Data) async throws -> Data = { try await OfficePhoneIdentity.shared.signManagedJobReceipt($0) }
        var load: () -> Ledger = { Ledger() }
        var save: (Ledger) throws -> Void = { _ in }
    }

    enum State: Equatable, Sendable {
        /// Nothing from the office is waiting on this phone.
        case waitingForOffice
        /// This many jobs are on the phone and waiting for the technician's review.
        case jobReceived(Int)
        /// This many jobs were put aside without being added, and none is waiting for a first
        /// review.
        case jobPutAside(Int)
        /// The latest job from the office could not be added, and none is waiting.
        case jobRefused(String)
    }

    static let maximumReasonCharacters = 200
    nonisolated static let maximumEntries = 200

    @Published private(set) var state: State = .waitingForOffice
    private(set) var ledger: Ledger

    private let seams: Seams
    private var sweeping = false
    /// Reviews raised since this intake was made, by `receiptID`.
    private var raised: Set<String> = []
    /// The digest of the job file the review is showing now, when it is showing one.
    var reviewShowing: String?
    /// What the last busy review was showing, by `receiptID`, so a review left open logs once
    /// rather than on every pass.
    private var lastBusy: (receiptID: String, showing: String)?

    init(seams: Seams) {
        self.seams = seams
        ledger = seams.load()
        state = Self.state(of: ledger)
    }

    // MARK: - Taking in

    /// One pass over what the transport has committed. Safe to repeat: a pass that is still
    /// running is not joined by a second, and a job already recorded is never offered again.
    /// Throws the first failure of a pass (the transport is closed, the key cannot sign, the
    /// record cannot be saved) after trying every job; the next pass tries again.
    func sweep() async throws {
        guard !sweeping else { return }
        sweeping = true
        defer { sweeping = false }
        var firstFailure: Error?
        let pending = try OfficeManagedFolders.decodePending(try await seams.transport.pendingJobs())
            .sorted { $0.sequence < $1.sequence }
        for job in pending {
            do {
                try await takeIn(job)
            } catch {
                firstFailure = firstFailure ?? error
            }
        }
        do {
            try await raiseNextReview()
        } catch {
            firstFailure = firstFailure ?? error
        }
        if let firstFailure { throw firstFailure }
    }

    private func takeIn(_ job: OfficeManagedFolders.PendingJob) async throws {
        let id = Self.receiptID(job)
        if let known = ledger.entries.first(where: { $0.receiptID == id }) {
            // An exact repeat: the same receipt, and no second review.
            if known.state != .refused { try await giveReceipt(job, id: id) }
            return
        }
        var entry = Entry(receiptID: id, messageID: job.messageID, sequence: job.sequence,
                          jobSHA256: job.jobSHA256, state: .refused, reason: nil, signature: nil,
                          receiptPublished: false)
        // The receipt offered has to be a receipt, and for this job.
        guard let payload = Data(base64Encoded: job.receiptPayload),
              let receipt = OfficeManagedJobReceipt.payload(payload),
              receipt.messageID == job.messageID, receipt.sequence == job.sequence,
              receipt.jobSHA256 == job.jobSHA256 else {
            entry.reason = "The receipt offered for this job is not a receipt for it."
            try record(entry)
            return
        }
        guard let bytes = Data(base64Encoded: try await seams.transport.jobFile(messageID: job.messageID)),
              Self.sha256(bytes) == job.jobSHA256 else {
            entry.reason = Self.notTheJobSent
            try record(entry)
            return
        }
        if let reason = seams.refusal(bytes) {
            entry.reason = Self.bounded(reason)
            try record(entry)
            return
        }
        // The same job under another message: it is on this phone, so it is receipted, and it is
        // one job, so there is no second review.
        if seams.alreadyHeld(bytes) {
            entry.state = .reviewed
            try record(entry)
            try await giveReceipt(job, id: id)
            return
        }
        // Recorded before the receipt: a receipt is never given for a job this phone has no
        // record of offering.
        entry.state = .awaitingReview
        try record(entry)
        try await giveReceipt(job, id: id)
    }

    private func giveReceipt(_ job: OfficeManagedFolders.PendingJob, id: String) async throws {
        guard let index = ledger.entries.firstIndex(where: { $0.receiptID == id }),
              let payload = Data(base64Encoded: job.receiptPayload) else { return }
        let signature: String
        if let kept = ledger.entries[index].signature {
            signature = kept
        } else {
            signature = try await seams.sign(payload).base64EncodedString()
            try update(id) { $0.signature = signature }
        }
        try await seams.transport.publishReceipt(messageID: job.messageID, signatureBase64: signature)
        try update(id) { $0.receiptPublished = true }
    }

    /// Raise the review of the lowest-sequence job still waiting for one, if it has not been
    /// raised since launch and the review is free.
    private func raiseNextReview() async throws {
        let waiting = ledger.entries.filter { $0.state == .awaitingReview }.sorted { $0.sequence < $1.sequence }
        // One review at a time: nothing is raised over one of ours that is still open.
        guard let next = waiting.first, !raised.contains(next.receiptID) else { return }
        let outcome = try await raise(next)
        switch outcome {
        case .raised:
            raised.insert(next.receiptID)
        case .busy:
            break
        case .held:
            try update(next.receiptID) { $0.state = .reviewed }
        case .refused(let reason):
            try update(next.receiptID) {
                $0.state = .refused
                $0.reason = Self.bounded(reason)
            }
        }
    }

    /// Reads the committed bytes back and hands them to the review, logging what became of it.
    /// Bytes that are not the job the office sent are refused here, before the review sees them.
    private func raise(_ entry: Entry) async throws -> Raised {
        let item = PrivateIdentifier(entry.messageID)
        let encoded: String
        do {
            encoded = try await seams.transport.jobFile(messageID: entry.messageID)
        } catch {
            PrivacyLog.transfer(.officeJob, .reviewFailed, item: item, operation: PrivacyToken("jobFile"),
                                error: SafeErrorSummary(error))
            throw error
        }
        guard let bytes = Data(base64Encoded: encoded), Self.sha256(bytes) == entry.jobSHA256 else {
            PrivacyLog.transfer(.officeJob, .reviewRefused, item: item, operation: PrivacyToken("notTheJobSent"))
            return .refused(Self.notTheJobSent)
        }
        let outcome = seams.raise(bytes, Self.fileName(sequence: entry.sequence))
        switch outcome {
        case .raised:
            lastBusy = nil
            PrivacyLog.transfer(.officeJob, .reviewRaised, item: item, count: Int(clamping: entry.sequence))
        case .busy(let showing):
            if lastBusy?.receiptID != entry.receiptID || lastBusy?.showing != showing {
                lastBusy = (entry.receiptID, showing)
                PrivacyLog.transfer(.officeJob, .reviewBusy, item: item, operation: PrivacyToken(showing))
            }
        case .held:
            PrivacyLog.transfer(.officeJob, .reviewHeld, item: item)
        case .refused:
            PrivacyLog.transfer(.officeJob, .reviewRefused, item: item, operation: PrivacyToken("import"))
        }
        return outcome
    }

    static let notTheJobSent = "The job file on this phone is not the one the office sent."

    /// The review of the job file with this digest has ended: `added` when the technician took
    /// the job, false when they closed the review without it. A job put aside stays on this
    /// phone, is not raised again unasked, and can be reviewed again (`reviewPutAside`).
    func reviewEnded(jobSHA256: String, added: Bool = true) {
        for entry in ledger.entries
        where entry.jobSHA256 == jobSHA256 && entry.state == .awaitingReview && raised.contains(entry.receiptID) {
            try? update(entry.receiptID) { $0.state = added ? .reviewed : .putAside }
            PrivacyLog.transfer(.officeJob, added ? .reviewAnswered : .reviewPutAside,
                                item: PrivateIdentifier(entry.messageID))
        }
    }

    /// Raises the review of the lowest-sequence job put aside, from the bytes the office sent.
    /// The technician's act, never a pass's: nothing put aside comes back on its own.
    @discardableResult
    func reviewPutAside() async throws -> Raised? {
        let aside = ledger.entries.filter { $0.state == .putAside }.sorted { $0.sequence < $1.sequence }
        guard let next = aside.first else { return nil }
        let outcome = try await raise(next)
        switch outcome {
        case .raised:
            // Its review is open again: it is answered, or put aside, as the first time.
            raised.insert(next.receiptID)
            try update(next.receiptID) { $0.state = .awaitingReview }
        case .busy:
            break
        case .held:
            try update(next.receiptID) { $0.state = .reviewed }
        case .refused(let reason):
            try update(next.receiptID) {
                $0.state = .refused
                $0.reason = Self.bounded(reason)
            }
        }
        return outcome
    }

    // MARK: - The record

    private func record(_ entry: Entry) throws {
        var next = ledger
        next.entries.append(entry)
        // Bounded: the oldest settled entries go first. One still owed a review or a receipt stays.
        while next.entries.count > Self.maximumEntries,
              let settled = next.entries.firstIndex(where: {
                  $0.state == .refused || ($0.state == .reviewed && $0.receiptPublished)
              }) {
            next.entries.remove(at: settled)
        }
        try commit(next)
    }

    private func update(_ id: String, _ change: (inout Entry) -> Void) throws {
        guard let index = ledger.entries.firstIndex(where: { $0.receiptID == id }) else { return }
        var next = ledger
        change(&next.entries[index])
        try commit(next)
    }

    /// Saved first: what is in memory is never ahead of what is on disk.
    private func commit(_ next: Ledger) throws {
        try seams.save(next)
        ledger = next
        state = Self.state(of: next)
    }

    // MARK: - Pure

    static func receiptID(_ job: OfficeManagedFolders.PendingJob) -> String {
        sha256(Data(job.receiptPayload.utf8))
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func bounded(_ reason: String) -> String {
        String(reason.prefix(maximumReasonCharacters))
    }

    /// The name the review shows for a job that came over the office connection.
    static func fileName(sequence: Int64) -> String {
        "office-job-\(sequence).ogjob"
    }

    static func state(of ledger: Ledger) -> State {
        let waiting = ledger.entries.filter { $0.state == .awaitingReview }.count
        if waiting > 0 { return .jobReceived(waiting) }
        let aside = ledger.entries.filter { $0.state == .putAside }.count
        if aside > 0 { return .jobPutAside(aside) }
        if let last = ledger.entries.last, last.state == .refused {
            return .jobRefused(last.reason ?? "")
        }
        return .waitingForOffice
    }

    /// What the button that reviews a put-aside job again says.
    static let reviewAgainTitle = String(localized: "Review it now")

    /// The words for each state. Nil when nothing is shown: while nothing has arrived, the
    /// connection's own line says whether the phone is waiting for the office. A job is "received"
    /// when it is on this phone and ready for review; nothing here says sent or delivered.
    static func status(_ state: State) -> OfficeFieldConnectionPolicy.Status? {
        switch state {
        case .waitingForOffice:
            return nil
        case .jobReceived(let count):
            return .init(title: String(localized: "Job received"),
                         detail: count == 1 ? String(localized: "A job from the office is ready for your review.")
                                            : String(localized: "\(count) jobs from the office are ready for your review."),
                         systemImage: "tray.and.arrow.down")
        case .jobPutAside(let count):
            return .init(title: count == 1 ? String(localized: "A job from the office was put aside") : String(localized: "\(count) jobs from the office were put aside"),
                         detail: count == 1 ? String(localized: "It hasn't been added to your jobs. You can review it again.")
                                            : String(localized: "They haven't been added to your jobs. You can review them again, one at a time."),
                         systemImage: "tray")
        case .jobRefused(let reason):
            return .init(title: String(localized: "A job from the office couldn't be added"),
                         detail: reason.isEmpty ? nil : reason,
                         systemImage: "exclamationmark.triangle")
        }
    }
}
