import CryptoKit
import Foundation

/// The messages of the day-run contract (Contracts/day-runs.md) as this phone reads and writes
/// them: the office's signed run for one business day, its technician's stops in order, and the
/// phone's receipt for it.
///
/// Messages only. A run that verifies is information to keep and show as the day's run. It never
/// starts, reorders or edits a job; its titles and addresses are the office's words and
/// untrusted content.
enum OfficeDayRun {
    static let domain = Data("Avenkin.DayRun.v1\0".utf8)
    static let receiptDomain = Data("Avenkin.DayRunReceipt.v1\0".utf8)
    static let kind = "avenkin.day-run"
    static let receiptKind = "avenkin.day-run-receipt"
    static let outcomeReceived = "received"
    static let maximumMessageBytes = 16_384
    static let maximumStops = 30
    static let maximumTitleBytes = 200
    static let maximumAddressBytes = 500
    static let maximumLifetime: Int64 = 2 * 86_400
    static let maximumOffsetMinutes: Int64 = 18 * 60
    static let maximumSafeInteger: Int64 = 9_007_199_254_740_991

    /// Where a run stood to the one held for its day when the phone committed it.
    enum Standing: String, Codable, Sendable {
        case current, superseded
    }

    struct Envelope: Codable, Sendable {
        let payload: String
        let signature: String
    }

    /// One job on the run. Every member is always present.
    struct Stop: Codable, Equatable, Sendable {
        let jobID: String
        let title: String
        let address: String
        /// Seconds since 1970, or 0 for a job booked on the day with no time.
        let startsAt: Int64
        /// Later than `startsAt`, or 0 when no end is known.
        let endsAt: Int64
        /// 1 when the job's file went to this phone; 0 when this technician is crew on it.
        let lead: Int64

        var isCrew: Bool { lead == 0 }
    }

    /// The closed payload. `stops` may be empty, which clears the day.
    struct Run: Codable, Equatable, Sendable {
        let version: Int
        let kind: String
        let runID: String
        let organizationID: String
        let enrolmentID: String
        let officeID: String
        let generation: Int64
        let officeTransportID: String
        let phoneTransportID: String
        let day: String
        let utcOffsetMinutes: Int64
        let revision: Int64
        let issuedAt: Int64
        let expiresAt: Int64
        let stops: [Stop]
    }

    struct Verified: Equatable, Sendable {
        let payload: Run
        /// SHA-256 of the decoded payload bytes: what a receipt names.
        let payloadSHA256: String
    }

    struct Receipt: Codable, Equatable, Sendable {
        let version: Int
        let kind: String
        let runID: String
        let runSHA256: String
        let organizationID: String
        let enrolmentID: String
        let officeID: String
        let generation: Int64
        let phoneTransportID: String
        let day: String
        let revision: Int64
        let outcome: String
        let standing: String
        let receivedAt: Int64
    }

    /// The binding a run is read against. It comes from the pairing gate passing now, never from
    /// the run.
    struct Trust: Equatable, Sendable {
        let organizationID: String
        let enrolmentID: String
        let officeID: String
        let generation: Int64
        let officeTransportID: String
        let phoneTransportID: String
        let officeApplicationKey: Data
    }

    /// Where an arriving run stands to what is held for its day (contract §4).
    enum Arrival: Equatable, Sendable {
        /// Nothing held for the day, or only lower revisions: it is the day's run now.
        case current
        /// These exact bytes are held already.
        case same
        /// A higher revision is held: kept as earlier and receipted.
        case superseded
        /// Other bytes at a revision held: refused, no receipt.
        case conflict
    }

    enum Refusal: Error, Equatable {
        case malformed
        case badSignature
        case invalidFields
        /// For another organisation, enrolment, office, generation or device.
        case wrongBinding
        /// Not yet issued, or run out. It waits; it is not remembered as refused.
        case notCurrentlyValid
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - The run

    private static let runFields: Set<String> = [
        "version", "kind", "runID", "organizationID", "enrolmentID", "officeID", "generation",
        "officeTransportID", "phoneTransportID", "day", "utcOffsetMinutes", "revision", "issuedAt",
        "expiresAt", "stops"]
    private static let stopFields: Set<String> = ["jobID", "title", "address", "startsAt", "endsAt", "lead"]

    /// The phone's check of a run (contract §3): signed by the office application key of the
    /// binding held, for exactly that binding, in form, and inside its window.
    static func read(_ data: Data, trust: Trust, now: Int64) throws -> Verified {
        let raw = try open(data, domain: domain, key: trust.officeApplicationKey, closed: closedRun)
        guard let r = try? JSONDecoder().decode(Run.self, from: raw) else { throw Refusal.malformed }
        guard r.organizationID == trust.organizationID, r.enrolmentID == trust.enrolmentID,
              r.officeID == trust.officeID, r.generation == trust.generation,
              r.officeTransportID == trust.officeTransportID,
              r.phoneTransportID == trust.phoneTransportID else { throw Refusal.wrongBinding }
        guard valid(r) else { throw Refusal.invalidFields }
        guard now >= r.issuedAt, now < r.expiresAt else { throw Refusal.notCurrentlyValid }
        return Verified(payload: r, payloadSHA256: digest(raw))
    }

    /// An arriving run against what is held for its day: the digest held at its revision, if
    /// any, and the highest revision held.
    static func arrival(heldAtRevision: String?, highestHeld: Int64?, arriving: Verified) -> Arrival {
        if let heldAtRevision { return heldAtRevision == arriving.payloadSHA256 ? .same : .conflict }
        guard let highestHeld else { return .current }
        return arriving.payload.revision > highestHeld ? .current : .superseded
    }

    static func valid(_ r: Run) -> Bool {
        guard r.version == 1, r.kind == kind, hex(r.runID, count: 32),
              [r.organizationID, r.enrolmentID, r.officeID].allSatisfy(OfficeManualAssignment.safeIdentifier),
              instant(r.generation), canonicalDeviceID(r.officeTransportID), canonicalDeviceID(r.phoneTransportID),
              OfficeJobUpdate.day(r.day), (-maximumOffsetMinutes...maximumOffsetMinutes).contains(r.utcOffsetMinutes),
              instant(r.revision), instant(r.issuedAt), instant(r.expiresAt), r.expiresAt > r.issuedAt,
              r.expiresAt - r.issuedAt <= maximumLifetime, r.stops.count <= maximumStops else { return false }
        var jobs = Set<String>()
        return r.stops.allSatisfy { valid($0) && jobs.insert($0.jobID).inserted }
    }

    static func valid(_ s: Stop) -> Bool {
        OfficeManualAssignment.safeIdentifier(s.jobID) && !s.title.isEmpty
            && OfficeJobUpdate.text(s.title, maximum: maximumTitleBytes, lines: false)
            && OfficeJobUpdate.text(s.address, maximum: maximumAddressBytes, lines: false)
            && (0...maximumSafeInteger).contains(s.startsAt) && (0...maximumSafeInteger).contains(s.endsAt)
            && (s.endsAt == 0 || (s.startsAt > 0 && s.endsAt > s.startsAt)) && (s.lead == 0 || s.lead == 1)
    }

    /// The run's own form check: one object holding exactly the run's members, each once, each a
    /// string or a plain integer, except `stops`: an array of at most 30 objects that each hold
    /// exactly a stop's members on the same terms. Nothing else nests.
    static func closedRun(_ data: Data) -> Bool {
        let b = Array(data)
        guard let at = stopsValue(b) else {
            return false
        }
        // The run with its stops array replaced by an empty string is a flat object of the
        // run's members.
        var flat = Array(b[..<at.lowerBound])
        flat += Array(#""""#.utf8)
        flat += Array(b[at.upperBound...])
        guard OfficeManualAssignment.flatObject(Data(flat), keys: runFields) else { return false }
        // Each stop is a flat object of a stop's members.
        var i = at.lowerBound + 1
        var count = 0
        func whitespace() { while i < at.upperBound && [9, 10, 13, 32].contains(b[i]) { i += 1 } }
        whitespace()
        if b[i] == 93 { return true }
        while true {
            whitespace()
            guard i < at.upperBound, b[i] == 123 else { return false }
            let start = i
            guard let end = objectEnd(b, from: i) else { return false }
            count += 1
            guard count <= maximumStops,
                  OfficeManualAssignment.flatObject(Data(b[start..<end]), keys: stopFields) else { return false }
            i = end
            whitespace()
            guard i < at.upperBound else { return false }
            if b[i] == 93 { return i == at.upperBound - 1 }
            guard b[i] == 44 else { return false }
            i += 1
        }
    }

    /// Where the `stops` member's value is: from its `[` to just past its `]`. Nil unless the
    /// member appears with an array value whose brackets balance outside strings.
    private static func stopsValue(_ b: [UInt8]) -> Range<Int>? {
        let key = Array(#""stops""#.utf8)
        var i = 0
        var depth = 0
        var found: Range<Int>?
        while i < b.count {
            let c = b[i]
            if c == 34 {
                // A key at the top level reads as "stops" followed by a colon.
                if depth == 1, b[i...].starts(with: key) {
                    var j = i + key.count
                    while j < b.count && [9, 10, 13, 32].contains(b[j]) { j += 1 }
                    if j < b.count, b[j] == 58 {
                        j += 1
                        while j < b.count && [9, 10, 13, 32].contains(b[j]) { j += 1 }
                        guard found == nil, j < b.count, b[j] == 91, let end = arrayEnd(b, from: j) else { return nil }
                        found = j..<end
                        i = end
                        continue
                    }
                }
                guard let end = stringEnd(b, from: i) else { return nil }
                i = end
                continue
            }
            if c == 123 || c == 91 { depth += 1 }
            if c == 125 || c == 93 { depth -= 1 }
            i += 1
        }
        return found
    }

    private static func stringEnd(_ b: [UInt8], from start: Int) -> Int? {
        var i = start + 1
        while i < b.count {
            if b[i] == 92 { i += 2; continue }
            if b[i] == 34 { return i + 1 }
            i += 1
        }
        return nil
    }

    private static func objectEnd(_ b: [UInt8], from start: Int) -> Int? { closing(b, from: start, open: 123, close: 125) }
    private static func arrayEnd(_ b: [UInt8], from start: Int) -> Int? { closing(b, from: start, open: 91, close: 93) }

    private static func closing(_ b: [UInt8], from start: Int, open: UInt8, close: UInt8) -> Int? {
        var i = start
        var depth = 0
        while i < b.count {
            let c = b[i]
            if c == 34 {
                guard let end = stringEnd(b, from: i) else { return nil }
                i = end
                continue
            }
            if c == 123 || c == 91 { depth += 1 }
            if c == 125 || c == 93 {
                depth -= 1
                if depth == 0 { return c == close ? i + 1 : nil }
            }
            i += 1
        }
        return nil
    }

    // MARK: - The receipt

    private static let receiptFields: Set<String> = [
        "version", "kind", "runID", "runSHA256", "organizationID", "enrolmentID", "officeID",
        "generation", "phoneTransportID", "day", "revision", "outcome", "standing", "receivedAt"]

    /// The receipt these exact bytes state, or nil unless they are a closed, flat day-run receipt
    /// within the field rules. The phone signs nothing else under the receipt domain.
    static func receiptPayload(_ raw: Data) -> Receipt? {
        guard !raw.isEmpty, raw.count <= maximumMessageBytes,
              OfficeManualAssignment.flatObject(raw, keys: receiptFields),
              let r = try? JSONDecoder().decode(Receipt.self, from: raw), valid(r) else { return nil }
        return r
    }

    /// The office's check of a receipt: signed by the phone application key from the binding,
    /// never from the receipt.
    static func receipt(_ data: Data, phoneApplicationKey: Data) throws -> Receipt {
        let raw = try open(data, domain: receiptDomain, key: phoneApplicationKey) {
            OfficeManualAssignment.flatObject($0, keys: receiptFields)
        }
        guard let r = try? JSONDecoder().decode(Receipt.self, from: raw) else { throw Refusal.malformed }
        guard valid(r) else { throw Refusal.invalidFields }
        return r
    }

    private static func valid(_ r: Receipt) -> Bool {
        r.version == 1 && r.kind == receiptKind && hex(r.runID, count: 32) && hex(r.runSHA256, count: 64)
            && [r.organizationID, r.enrolmentID, r.officeID].allSatisfy(OfficeManualAssignment.safeIdentifier)
            && instant(r.generation) && canonicalDeviceID(r.phoneTransportID) && OfficeJobUpdate.day(r.day)
            && instant(r.revision) && r.outcome == outcomeReceived && Standing(rawValue: r.standing) != nil
            && instant(r.receivedAt)
    }

    // MARK: - Signed bytes and field rules

    private static func open(_ data: Data, domain: Data, key: Data, closed: (Data) -> Bool) throws -> Data {
        guard !data.isEmpty, data.count <= maximumMessageBytes,
              OfficeManualAssignment.flatObject(data, keys: ["payload", "signature"]),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              let raw = Data(base64Encoded: envelope.payload),
              raw.base64EncodedString() == envelope.payload,
              let signature = Data(base64Encoded: envelope.signature), signature.count == 64,
              signature.base64EncodedString() == envelope.signature else { throw Refusal.malformed }
        guard let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
              publicKey.isValidSignature(signature, for: domain + raw) else { throw Refusal.badSignature }
        guard closed(raw) else { throw Refusal.malformed }
        return raw
    }

    private static func hex(_ value: String, count: Int) -> Bool {
        value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func instant(_ value: Int64) -> Bool { value > 0 && value <= maximumSafeInteger }

    private static func canonicalDeviceID(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 8 && parts.allSatisfy { part in
            part.utf8.count == 7 && part.utf8.allSatisfy {
                (65...90).contains($0) || (50...55).contains($0)
            }
        }
    }
}
