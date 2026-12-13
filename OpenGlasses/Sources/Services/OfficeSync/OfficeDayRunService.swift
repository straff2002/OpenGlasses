import Foundation

/// Keeps the runs an office sends for its technician's days (Contracts/day-runs.md).
///
/// On each pass over what the office has put in the managed folders, a run that verifies
/// against the binding held now is committed to this phone's own record and receipted. The
/// highest revision held for a day is that day's run; a lower one that arrives late is kept as
/// earlier and receipted as superseded. The receipt says the phone has the run; nothing here says
/// anyone looked at it.
///
/// **Information only.** A run never starts, reorders or edits a job, and never reaches a model:
/// its titles and addresses are the office's words, shown as such.
///
/// No engine, key or trust chain of its own: everything it touches is a seam, so it runs
/// headless.
@MainActor
final class OfficeDayRunService: ObservableObject {

    struct Entry: Codable, Equatable, Sendable, Identifiable {
        let run: OfficeDayRun.Run
        /// SHA-256 of the decoded payload: what the receipt names, and what a second run at the
        /// same day and revision is compared with.
        let payloadSHA256: String
        /// SHA-256 of the envelope file, so the same file is not read twice.
        let envelopeSHA256: String
        /// The exact envelope, kept so what was shown can be shown to be what was signed.
        let envelope: Data
        /// Where it stood to what was held for its day when it was committed.
        let standing: OfficeDayRun.Standing
        let receivedAt: Int64
        /// The receipt's signature, kept so the same receipt is published again.
        var signature: String?
        var receiptPublished = false

        var id: String { run.runID }
    }

    struct Refused: Codable, Equatable, Sendable {
        let digest: String
        let reason: String
    }

    struct Ledger: Codable, Equatable, Sendable {
        var version = 1
        var entries: [Entry] = []
        var refused: [Refused] = []
    }

    struct Seams {
        var transport: any OfficeManagedFolderTransport
        /// The binding held, from the pairing gate passing at this moment.
        var trust: @MainActor () async throws -> OfficeDayRun.Trust
        var sign: (Data) async throws -> Data = { try await OfficePhoneIdentity.shared.signDayRunReceipt($0) }
        /// Every run has gone: the phone left the organisation.
        var cleared: @MainActor () -> Void = {}
        var clock: () -> Date = Date.init
        var load: () -> Ledger = { Ledger() }
        var save: (Ledger) throws -> Void = { _ in }
    }

    enum Failure: Error, Equatable {
        /// The transport offered bytes that are not the receipt asked for.
        case notWhatWasAskedFor
    }

    /// Runs live at most two days, so a few days' revisions is all there ever is.
    nonisolated static let maximumEntries = 60
    static let maximumRefused = 64
    static let maximumReasonCharacters = 200

    /// Every run kept, for a screen to watch.
    @Published private(set) var entries: [Entry] = []
    private var ledger: Ledger { didSet { entries = ledger.entries } }

    private let seams: Seams
    private var sweeping = false

    init(seams: Seams) {
        self.seams = seams
        ledger = seams.load()
        entries = ledger.entries
    }

    // MARK: - Taking in

    /// One pass. Safe to repeat: a pass that is still running is not joined by a second.
    func sweep() async throws {
        guard !sweeping else { return }
        sweeping = true
        defer { sweeping = false }
        let now = Int64(seams.clock().timeIntervalSince1970)
        try? prune(now: now)
        let pending = try OfficeManagedFolders.decodeUpdatesPending(try await seams.transport.dayRunsPending())
        let work = pending.compactMap { item -> (item: OfficeManagedFolders.PendingEnvelope, data: Data)? in
            guard let data = Data(base64Encoded: item.envelope) else { return nil }
            let digest = OfficeDayRun.digest(data)
            if isRefused(digest) { return nil }
            if let known = ledger.entries.first(where: { $0.envelopeSHA256 == digest }), known.receiptPublished {
                return nil
            }
            return (item, data)
        }
        guard !work.isEmpty else { return }
        // The gate first: nothing is taken in on a pairing that does not verify now.
        let trust = try await seams.trust()
        var firstFailure: Error?
        // Lower revisions first, so a day's runs listed together are each receipted as what
        // they are.
        let ordered = work.sorted { lhs, rhs in
            (try? OfficeDayRun.read(lhs.data, trust: trust, now: now).payload.revision) ?? 0
                < (try? OfficeDayRun.read(rhs.data, trust: trust, now: now).payload.revision) ?? 0
        }
        for (item, data) in ordered {
            do {
                if let runID = try take(item, data: data, trust: trust, now: now) {
                    try await giveReceipt(runID)
                }
            } catch {
                firstFailure = firstFailure ?? error
            }
        }
        if let firstFailure { throw firstFailure }
    }

    /// Commits one run, or finds it already kept. Returns its identifier when a receipt is owed,
    /// nil when it was refused or is waiting.
    private func take(_ item: OfficeManagedFolders.PendingEnvelope, data: Data,
                      trust: OfficeDayRun.Trust, now: Int64) throws -> String? {
        let digest = OfficeDayRun.digest(data)
        let verified: OfficeDayRun.Verified
        do {
            verified = try OfficeDayRun.read(data, trust: trust, now: now)
        } catch OfficeDayRun.Refusal.notCurrentlyValid {
            return nil   // it waits
        } catch {
            try refuse(digest, error)
            return nil
        }
        let run = verified.payload
        guard run.runID == item.id else {
            try refuse(digest, OfficeDayRun.Refusal.invalidFields)
            return nil
        }
        let day = ledger.entries.filter { $0.run.day == run.day }
        let atRevision = day.first { $0.run.revision == run.revision }
        let standing: OfficeDayRun.Standing
        switch OfficeDayRun.arrival(heldAtRevision: atRevision?.payloadSHA256,
                                    highestHeld: day.map(\.run.revision).max(), arriving: verified) {
        case .same:
            return atRevision?.run.runID
        case .conflict:
            // The first stays. This one is recorded once and gets no receipt.
            try refuse(digest, OfficeDayRun.Refusal.invalidFields)
            return nil
        case .current:
            standing = .current
        case .superseded:
            standing = .superseded
        }
        var next = ledger
        // An identifier is never reused: one already kept under other bytes is refused.
        guard !next.entries.contains(where: { $0.run.runID == run.runID }) else {
            try refuse(digest, OfficeDayRun.Refusal.invalidFields)
            return nil
        }
        guard Self.makeRoom(in: &next) else { return nil }   // it waits
        next.entries.append(Entry(run: run, payloadSHA256: verified.payloadSHA256, envelopeSHA256: digest,
                                  envelope: data, standing: standing, receivedAt: now))
        try commit(next)
        return run.runID
    }

    /// The receipt for a run this phone has committed, signed once and published once.
    private func giveReceipt(_ runID: String) async throws {
        guard let entry = ledger.entries.first(where: { $0.run.runID == runID }),
              !entry.receiptPublished else { return }
        guard let payload = Data(base64Encoded: try await seams.transport.dayRunReceiptPayload(
                  runID: runID, standing: entry.standing.rawValue, at: entry.receivedAt)),
              let receipt = OfficeDayRun.receiptPayload(payload),
              receipt.runID == runID, receipt.runSHA256 == entry.payloadSHA256,
              receipt.enrolmentID == entry.run.enrolmentID, receipt.day == entry.run.day,
              receipt.revision == entry.run.revision else { throw Failure.notWhatWasAskedFor }
        let signature: String
        if let kept = entry.signature {
            signature = kept
        } else {
            signature = try await seams.sign(payload).base64EncodedString()
            try change(runID) { $0.signature = signature }
        }
        _ = try await seams.transport.publishDayRunReceipt(runID: runID, signatureBase64: signature)
        try change(runID) { $0.receiptPublished = true }
    }

    // MARK: - The day's run

    /// The run for one business day: the highest revision held for it.
    func run(forDay day: String) -> OfficeDayRun.Run? {
        Self.dayRun(ledger.entries, day: day)
    }

    /// The runs to show: today's in the office's zone, and any later day already sent, earliest
    /// first. A day the office cleared is shown, with no stops.
    func runsFromToday() -> [OfficeDayRun.Run] {
        Self.fromToday(ledger.entries, now: Int64(seams.clock().timeIntervalSince1970))
    }

    /// Everything kept, for leaving the organisation.
    func removeAll() {
        try? commit(Ledger())
        seams.cleared()
    }

    // MARK: - The record

    /// A run is dropped once it has run out.
    private func prune(now: Int64) throws {
        var next = ledger
        next.entries.removeAll { $0.run.expiresAt <= now }
        try commit(next)
    }

    private func isRefused(_ digest: String) -> Bool { ledger.refused.contains { $0.digest == digest } }

    private func refuse(_ digest: String, _ error: Error) throws {
        guard !isRefused(digest) else { return }
        var next = ledger
        next.refused.append(Refused(digest: digest,
                                    reason: String(String(describing: error).prefix(Self.maximumReasonCharacters))))
        if next.refused.count > Self.maximumRefused {
            next.refused.removeFirst(next.refused.count - Self.maximumRefused)
        }
        try commit(next)
    }

    private func change(_ runID: String, _ change: (inout Entry) -> Void) throws {
        guard let index = ledger.entries.firstIndex(where: { $0.run.runID == runID }) else { return }
        var next = ledger
        change(&next.entries[index])
        try commit(next)
    }

    /// Saved first: what is in memory is never ahead of what is on disk.
    private func commit(_ next: Ledger) throws {
        guard next != ledger else { return }
        try seams.save(next)
        ledger = next
    }

    // MARK: - Pure

    /// Makes room for one more run by letting go of the oldest receipted run that is not its
    /// day's run. False when there is none: the arriving run waits, unreceipted.
    static func makeRoom(in ledger: inout Ledger) -> Bool {
        guard ledger.entries.count >= maximumEntries else { return true }
        let candidates = ledger.entries.enumerated().filter { pair in
            pair.element.receiptPublished && dayRun(ledger.entries, day: pair.element.run.day) != pair.element.run
        }
        guard let oldest = candidates.min(by: { $0.element.receivedAt < $1.element.receivedAt }) else { return false }
        ledger.entries.remove(at: oldest.offset)
        return true
    }

    static func dayRun(_ entries: [Entry], day: String) -> OfficeDayRun.Run? {
        entries.filter { $0.run.day == day }.max { $0.run.revision < $1.run.revision }?.run
    }

    static func fromToday(_ entries: [Entry], now: Int64) -> [OfficeDayRun.Run] {
        let days = Set(entries.map(\.run.day))
        return days.compactMap { dayRun(entries, day: $0) }
            .filter { $0.day >= businessDay(now, offsetMinutes: $0.utcOffsetMinutes) }
            .sorted { $0.day < $1.day }
    }

    /// The calendar date at an instant in a zone with a fixed offset, `YYYY-MM-DD`.
    static func businessDay(_ instant: Int64, offsetMinutes: Int64) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: Int(offsetMinutes) * 60)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(instant)))
    }

    /// A stop's time as the office's clock says it: "08:30–10:00", "13:00", or "Any time".
    static func time(_ stop: OfficeDayRun.Stop, offsetMinutes: Int64,
                     locale: Locale = .current) -> String {
        guard stop.startsAt > 0 else { return String(localized: "Any time") }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(secondsFromGMT: Int(offsetMinutes) * 60)
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        let start = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(stop.startsAt)))
        guard stop.endsAt > 0 else { return start }
        return "\(start)–\(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(stop.endsAt))))"
    }

    /// Directions to one stop, in Apple Maps.
    static func directions(to stop: OfficeDayRun.Stop) -> URL? {
        guard !stop.address.isEmpty else { return nil }
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [URLQueryItem(name: "daddr", value: stop.address),
                                  URLQueryItem(name: "dirflg", value: "d")]
        return components?.url
    }

    /// The whole run in order, as a driving route from where the phone is: Google Maps, which
    /// takes the stops between as waypoints, as the office's route link does. A stop with no
    /// address is left out; nil when fewer than two stops have one.
    static func route(_ run: OfficeDayRun.Run) -> URL? {
        let addresses = run.stops.map(\.address).filter { !$0.isEmpty }
        guard addresses.count >= 2, let last = addresses.last else { return nil }
        var components = URLComponents(string: "https://www.google.com/maps/dir/")
        components?.queryItems = [URLQueryItem(name: "api", value: "1"),
                                  URLQueryItem(name: "travelmode", value: "driving"),
                                  URLQueryItem(name: "destination", value: last),
                                  URLQueryItem(name: "waypoints", value: addresses.dropLast().joined(separator: "|"))]
        return components?.url
    }
}

extension OfficeDayRunService {
    nonisolated static func defaultLedgerFile() -> URL? {
        guard let support = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            return nil
        }
        return support.appendingPathComponent("AvenkinOffice", isDirectory: true)
            .appendingPathComponent("day-runs.json")
    }

    /// A missing or unreadable record reads as empty: a run still in the office's folder is
    /// taken again, and receipted with the receipt the transport already built.
    nonisolated static func readLedger(_ file: URL) -> Ledger {
        guard let data = try? Data(contentsOf: file),
              let ledger = try? JSONDecoder().decode(Ledger.self, from: data),
              ledger.version == 1 else { return Ledger() }
        return ledger
    }

    nonisolated static func writeLedger(_ ledger: Ledger, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        var folder = file.deletingLastPathComponent()
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        try JSONEncoder().encode(ledger).write(
            to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// The app's wiring: the pairing gate and a file for the record.
extension OfficeDayRunService.Seams {
    @MainActor
    static func app(transport: any OfficeManagedFolderTransport,
                    pairing: @escaping @MainActor () -> OfficePairingService = { OfficePairingService() },
                    ledgerFile: URL? = OfficeDayRunService.defaultLedgerFile()) -> Self {
        var seams = Self(
            transport: transport,
            trust: {
                let binding = try await pairing().currentApprovedPeer().binding.payload
                guard let officeKey = Data(base64Encoded: binding.officeApplicationKey) else {
                    throw OfficePeerBinding.Refusal.invalidFields
                }
                return OfficeDayRun.Trust(
                    organizationID: binding.organizationID, enrolmentID: binding.enrolmentID,
                    officeID: binding.officeID, generation: binding.generation,
                    officeTransportID: binding.officeTransportID, phoneTransportID: binding.phoneTransportID,
                    officeApplicationKey: officeKey)
            })
        if let ledgerFile {
            seams.load = { OfficeDayRunService.readLedger(ledgerFile) }
            seams.save = { try OfficeDayRunService.writeLedger($0, to: ledgerFile) }
        }
        return seams
    }
}
