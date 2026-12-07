import CryptoKit
import XCTest
@testable import OpenGlasses

/// The day-run messages (Contracts/day-runs.md) as the phone reads them, against the Go golden
/// fixtures and messages signed here with the fixture keys.
final class OfficeDayRunTests: XCTestCase {
    private typealias F = OfficeCheckInFixtures
    private typealias R = OfficeDayRun

    static func trust() throws -> OfficeDayRun.Trust {
        let held = try OfficeCheckInFixtures.held()
        let binding = try OfficeCheckInFixtures.fields(OfficeCheckInFixtures.payload("office-check-in-binding-v1"))
        return OfficeDayRun.Trust(
            organizationID: held.organizationID, enrolmentID: held.enrolmentID, officeID: held.officeID,
            generation: held.generation, officeTransportID: try XCTUnwrap(binding["officeTransportID"] as? String),
            phoneTransportID: held.phoneTransportID, officeApplicationKey: held.officeApplicationKey)
    }

    private func changed(_ name: String = "day-run-v1", by key: Curve25519.Signing.PrivateKey? = nil,
                         _ change: (inout [String: Any]) -> Void) throws -> Data {
        try F.changed(name, domain: R.domain, by: key ?? F.office(), change)
    }

    /// The golden run's payload as text, changed by plain replacement and signed again, so a case
    /// can carry something JSONSerialization would not write.
    private func replaced(_ old: String, _ new: String) throws -> Data {
        let text = String(decoding: try F.payload("day-run-v1"), as: UTF8.self)
        XCTAssertTrue(text.contains(old), "\(old) is not in the golden run")
        return try F.signed(Data(text.replacingOccurrences(of: old, with: new).utf8), domain: R.domain, by: F.office())
    }

    private func refusal(_ data: Data, trust: R.Trust? = nil, now: Int64 = F.now) throws -> R.Refusal? {
        do {
            _ = try R.read(data, trust: trust ?? Self.trust(), now: now)
            return nil
        } catch let refusal as R.Refusal {
            return refusal
        }
    }

    // MARK: - The golden fixtures

    func testTheGoldenRunsReadUnderTheFixtureBinding() throws {
        let trust = try Self.trust()
        let first = try R.read(F.data("day-run-v1"), trust: trust, now: F.now)
        XCTAssertEqual(first.payload.day, "2027-01-15")
        XCTAssertEqual(first.payload.utcOffsetMinutes, -300)
        XCTAssertEqual(first.payload.revision, 1)
        XCTAssertEqual(first.payload.stops.map(\.jobID), ["job-2031", "job-2044", "job-2050"])
        XCTAssertEqual(first.payload.stops[0].title, "Rooftop unit service")
        XCTAssertEqual(first.payload.stops[0].endsAt - first.payload.stops[0].startsAt, 5_400)
        XCTAssertEqual(first.payload.stops[1].endsAt, 0)
        XCTAssertTrue(first.payload.stops[2].isCrew)
        XCTAssertEqual(first.payload.stops[2].startsAt, 0)
        XCTAssertEqual(first.payloadSHA256, R.digest(try F.payload("day-run-v1")))

        let second = try R.read(F.data("day-run-revision-2-v1"), trust: trust, now: F.now)
        XCTAssertEqual(second.payload.day, first.payload.day)
        XCTAssertEqual(second.payload.revision, 2)
        XCTAssertEqual(second.payload.stops.map(\.jobID), ["job-2031", "job-2044"])
    }

    func testTheGoldenReceiptIsThePhonesAndNamesTheRun() throws {
        let first = try R.read(F.data("day-run-v1"), trust: Self.trust(), now: F.now)
        let receipt = try R.receipt(F.data("day-run-receipt-v1"),
                                    phoneApplicationKey: F.phone().publicKey.rawRepresentation)
        XCTAssertEqual(receipt.runID, first.payload.runID)
        XCTAssertEqual(receipt.runSHA256, first.payloadSHA256)
        XCTAssertEqual(receipt.day, "2027-01-15")
        XCTAssertEqual(receipt.revision, 1)
        XCTAssertEqual(receipt.outcome, "received")
        XCTAssertEqual(receipt.standing, "current")
        XCTAssertEqual(receipt.receivedAt, F.now + 60)
        XCTAssertNotNil(R.receiptPayload(try F.payload("day-run-receipt-v1")))
        XCTAssertThrowsError(try R.receipt(F.data("day-run-receipt-v1"),
                                           phoneApplicationKey: F.office().publicKey.rawRepresentation))
        // A run is not a receipt.
        XCTAssertNil(R.receiptPayload(try F.payload("day-run-v1")))
    }

    // MARK: - Refusals

    func testARunIsTheOfficesForThisBindingAndInsideItsWindow() throws {
        let golden = try F.data("day-run-v1")
        let run = try R.read(golden, trust: Self.trust(), now: F.now).payload
        XCTAssertEqual(try refusal(golden, now: run.issuedAt - 1), .notCurrentlyValid)
        XCTAssertEqual(try refusal(golden, now: run.expiresAt), .notCurrentlyValid)
        XCTAssertEqual(try refusal(changed(by: F.phone()) { _ in }), .badSignature)
        XCTAssertEqual(try refusal(F.signed(F.payload("day-run-v1"), domain: OfficeJobUpdate.domain, by: F.office())),
                       .badSignature)
        for (name, value) in [("organizationID", "another-organisation"), ("enrolmentID", "another-enrolment"),
                              ("officeID", "another-office")] {
            XCTAssertEqual(try refusal(changed { $0[name] = value }), .wrongBinding, name)
        }
        XCTAssertEqual(try refusal(changed { $0["generation"] = 2 }), .wrongBinding)
    }

    func testTheStopsAreClosedObjectsInAList() throws {
        // An empty list clears the day.
        let empty = try R.read(changed { $0["stops"] = [] }, trust: Self.trust(), now: F.now)
        XCTAssertEqual(empty.payload.stops, [])

        let malformed: [String: (String, String)] = [
            "an unlisted member": (#""version":1"#, #""version":1,"note":"x""#),
            "an unlisted stop member": (#""lead":1"#, #""lead":1,"phone":"x""#),
            "a stop member missing": (#","lead":0"#, ""),
            "a stop member twice": (#""lead":0"#, #""lead":0,"lead":0"#),
            "a fraction": (#""lead":1"#, #""lead":1.0"#),
            "stops that are not a list": (#""stops":["#, #""stops":{"a":["#),
            "a member twice": (#""version":1"#, #""version":1,"version":1"#),
            "a nested object in a stop": (#""lead":0"#, #""lead":{}"#),
            "a list in a stop": (#""lead":0"#, #""lead":[0]"#),
            "stops twice": (#""stops":["#, #""stops":[],"stops":["#),
        ]
        for (name, edit) in malformed {
            XCTAssertEqual(try refusal(replaced(edit.0, edit.1)), .malformed, name)
        }
        let fields: [String: (String, String)] = [
            "an empty title": (#""title":"Pump alarm check""#, #""title":"""#),
            "a title of two lines": (#""title":"Pump alarm check""#, #""title":"Pump alarm\ncheck""#),
            "an end with no start": (#""startsAt":0,"endsAt":0"#, #""startsAt":0,"endsAt":5"#),
            "a lead that is not 0 or 1": (#""lead":0"#, #""lead":2"#),
            "a day that is not a date": (#""day":"2027-01-15""#, #""day":"2027-02-30""#),
            "an offset past 18 hours": (#""utcOffsetMinutes":-300"#, #""utcOffsetMinutes":-1081"#),
            "one job twice": (#""jobID":"job-2044""#, #""jobID":"job-2031""#),
            "a job identifier with a slash": (#""jobID":"job-2044""#, #""jobID":"job/2044""#),
        ]
        for (name, edit) in fields {
            XCTAssertEqual(try refusal(replaced(edit.0, edit.1)), .invalidFields, name)
        }
        let many = (0...R.maximumStops).map { index -> [String: Any] in
            ["jobID": "job-\(3000 + index)", "title": "Stop", "address": "", "startsAt": 0, "endsAt": 0, "lead": 1]
        }
        XCTAssertEqual(try refusal(changed { $0["stops"] = many }), .malformed)
        XCTAssertNotNil(try R.read(changed { $0["stops"] = Array(many.prefix(R.maximumStops)) },
                                   trust: Self.trust(), now: F.now))
    }

    func testAHigherRevisionReplacesTheDaysRun() throws {
        let trust = try Self.trust()
        let first = try R.read(F.data("day-run-v1"), trust: trust, now: F.now)
        let second = try R.read(F.data("day-run-revision-2-v1"), trust: trust, now: F.now)
        XCTAssertEqual(R.arrival(heldAtRevision: nil, highestHeld: nil, arriving: first), .current)
        XCTAssertEqual(R.arrival(heldAtRevision: nil, highestHeld: 1, arriving: second), .current)
        XCTAssertEqual(R.arrival(heldAtRevision: nil, highestHeld: 2, arriving: first), .superseded)
        XCTAssertEqual(R.arrival(heldAtRevision: first.payloadSHA256, highestHeld: 2, arriving: first), .same)
        XCTAssertEqual(R.arrival(heldAtRevision: second.payloadSHA256, highestHeld: 2, arriving: first), .conflict)
    }

    func testThePhoneSignsOnlyAClosedRunReceipt() throws {
        XCTAssertNil(R.receiptPayload(Data(#"{"version":1}"#.utf8)))
        let receipt = String(decoding: try F.payload("day-run-receipt-v1"), as: UTF8.self)
        XCTAssertNil(R.receiptPayload(Data(receipt.replacingOccurrences(of: #""standing":"current""#,
                                                                        with: #""standing":"read""#).utf8)))
        XCTAssertNil(R.receiptPayload(Data(receipt.replacingOccurrences(of: #""version":1"#,
                                                                        with: #""version":1,"openedAt":1"#).utf8)))
        XCTAssertNil(R.receiptPayload(try F.payload("job-update-receipt-v1")))
    }
}
