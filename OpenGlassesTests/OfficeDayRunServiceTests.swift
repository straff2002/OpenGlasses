import CryptoKit
import XCTest
@testable import OpenGlasses

/// The office's runs for this technician's days: kept, receipted and shown as the day's run,
/// against the Go golden fixtures and an in-memory stand-in for the transport.
@MainActor
final class OfficeDayRunServiceTests: XCTestCase {
    private typealias F = OfficeCheckInFixtures
    private typealias R = OfficeDayRun
    private typealias Service = OfficeDayRunService

    private var transport = OfficeManagedFolderMemoryTransport()
    private var saved = Service.Ledger()
    private var now = OfficeCheckInFixtures.now + 60
    private var gateCalls = 0
    private var clears = 0
    private var gateFailure: Error?

    private struct Failed: Error {}

    // MARK: - The world

    private func openFolders() async throws {
        let held = try F.held()
        let binding = try F.fields(F.payload("office-check-in-binding-v1"))
        let fields: [String: Any] = [
            "organizationID": held.organizationID, "enrolmentID": held.enrolmentID, "officeID": held.officeID,
            "generation": 1, "officeTransportID": try XCTUnwrap(binding["officeTransportID"]),
            "officeApplicationKey": held.officeApplicationKey.base64EncodedString(),
            "phoneApplicationKey": held.phoneApplicationKey.base64EncodedString(),
            "profileID": held.profileID, "bindingSHA256": held.bindingSHA256,
            "administratorKey": held.administratorKey.base64EncodedString(),
        ]
        try await transport.startFolders(
            bindingJSON: String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self),
            policy: "automatic", lanHint: "")
    }

    /// A service over `saved`, so a second one is the app launched again.
    private func makeService() -> Service {
        var seams = Service.Seams(transport: transport, trust: { [unowned self] in
            self.gateCalls += 1
            if let gateFailure = self.gateFailure { throw gateFailure }
            return try OfficeDayRunTests.trust()
        })
        seams.cleared = { [unowned self] in self.clears += 1 }
        // The golden receipt's own signature for the golden payload (CryptoKit's signatures are
        // randomised); the fixture phone key for anything else.
        seams.sign = { payload in
            guard R.receiptPayload(payload) != nil else { throw OfficePhoneIdentity.Refusal.invalidDayRunReceipt }
            if payload == (try F.payload("day-run-receipt-v1")) {
                return try XCTUnwrap(Data(base64Encoded: F.envelope(F.data("day-run-receipt-v1")).signature))
            }
            return try F.phone().signature(for: R.receiptDomain + payload)
        }
        seams.clock = { [unowned self] in Date(timeIntervalSince1970: TimeInterval(self.now)) }
        seams.load = { [unowned self] in self.saved }
        seams.save = { [unowned self] in self.saved = $0 }
        return Service(seams: seams)
    }

    private func identifier(_ name: String) throws -> String {
        try XCTUnwrap(try F.fields(F.payload(name))["runID"] as? String)
    }

    private func officeSends(_ name: String) async throws {
        await transport.put(run: try F.data(name), id: try identifier(name))
    }

    /// A fixture run changed and signed again by the office, under a new identifier.
    private func officeSends(changed name: String, id: Character,
                             _ change: (inout [String: Any]) -> Void) async throws -> String {
        let runID = String(repeating: id, count: 32)
        let data = try F.changed(name, domain: R.domain, by: F.office()) {
            $0["runID"] = runID
            change(&$0)
        }
        await transport.put(run: data, id: runID)
        return runID
    }

    // MARK: - Taking in

    func testTheGoldenRunIsKeptAndItsReceiptIsTheGoldenReceipt() async throws {
        try await openFolders()
        try await officeSends("day-run-v1")
        let service = makeService()
        try await service.sweep()

        let run = try XCTUnwrap(service.run(forDay: "2027-01-15"))
        XCTAssertEqual(run.revision, 1)
        XCTAssertEqual(service.entries.first?.standing, .current)
        // The receipt the transport published is byte for byte the Go golden receipt.
        let published = await transport.runReceipts[try identifier("day-run-v1")]
        XCTAssertEqual(published, try F.data("day-run-receipt-v1"))
        XCTAssertEqual(service.runsFromToday().map(\.revision), [1])

        // Again: nothing new is kept, nothing is signed again, and the gate is not asked.
        let calls = gateCalls
        try await service.sweep()
        XCTAssertEqual(service.entries.count, 1)
        XCTAssertEqual(gateCalls, calls)
    }

    func testAHigherRevisionIsTheDaysRunAndALateLowerOneIsSuperseded() async throws {
        try await openFolders()
        try await officeSends("day-run-revision-2-v1")
        let service = makeService()
        try await service.sweep()
        try await officeSends("day-run-v1")
        try await service.sweep()

        XCTAssertEqual(service.run(forDay: "2027-01-15")?.revision, 2)
        let first = try XCTUnwrap(service.entries.first { $0.run.revision == 1 })
        XCTAssertEqual(first.standing, .superseded)
        XCTAssertTrue(first.receiptPublished)
        let firstID = try identifier("day-run-v1")
        let published = await transport.runReceipts[firstID]
        let receipt = try XCTUnwrap(published)
        XCTAssertEqual(try R.receipt(receipt, phoneApplicationKey: F.phone().publicKey.rawRepresentation).standing,
                       "superseded")
        XCTAssertEqual(service.runsFromToday().map(\.stops.count), [2])
    }

    func testBothRevisionsListedTogetherAreEachReceiptedAsWhatTheyAre() async throws {
        try await openFolders()
        try await officeSends("day-run-revision-2-v1")
        try await officeSends("day-run-v1")
        let service = makeService()
        try await service.sweep()
        XCTAssertEqual(service.entries.map(\.standing), [.current, .current])
        XCTAssertEqual(service.run(forDay: "2027-01-15")?.revision, 2)
    }

    func testOtherBytesAtAHeldRevisionAreAConflictAndGetNoReceipt() async throws {
        try await openFolders()
        try await officeSends("day-run-v1")
        let service = makeService()
        try await service.sweep()
        let other = try await officeSends(changed: "day-run-v1", id: "c") { $0["stops"] = [] }
        try await service.sweep()
        XCTAssertEqual(service.entries.count, 1)
        XCTAssertEqual(service.run(forDay: "2027-01-15")?.stops.count, 3)
        let receipt = await transport.runReceipts[other]
        XCTAssertNil(receipt)
        XCTAssertEqual(saved.refused.count, 1)
    }

    func testAnEmptyRunClearsTheDay() async throws {
        try await openFolders()
        try await officeSends("day-run-v1")
        let service = makeService()
        try await service.sweep()
        _ = try await officeSends(changed: "day-run-v1", id: "e") {
            $0["revision"] = 3
            $0["stops"] = []
        }
        try await service.sweep()
        XCTAssertEqual(service.run(forDay: "2027-01-15")?.stops, [])
        XCTAssertEqual(service.runsFromToday().count, 1)
    }

    func testARunForAnotherBindingOrNotYetCurrentIsNotKept() async throws {
        try await openFolders()
        let another = try await officeSends(changed: "day-run-v1", id: "a") { $0["enrolmentID"] = "another-enrolment" }
        let later = try await officeSends(changed: "day-run-v1", id: "b") { $0["issuedAt"] = F.now + 3_600 }
        let service = makeService()
        try await service.sweep()
        XCTAssertTrue(service.entries.isEmpty)
        let refusedReceipt = await transport.runReceipts[another]
        XCTAssertNil(refusedReceipt)
        // The one not yet current waits, and is taken once it is.
        now = F.now + 3_600
        try await service.sweep()
        XCTAssertEqual(service.entries.map(\.run.runID), [later])
    }

    func testNothingIsTakenInWhileThePairingDoesNotVerify() async throws {
        try await openFolders()
        try await officeSends("day-run-v1")
        gateFailure = Failed()
        let service = makeService()
        do {
            try await service.sweep()
            XCTFail("a run was taken in on a pairing that does not verify")
        } catch {}
        XCTAssertTrue(service.entries.isEmpty)
    }

    // MARK: - Kept, shown, let go

    func testTheRecordOutlivesALaunchAndARunIsDroppedOnceItRunsOut() async throws {
        try await openFolders()
        try await officeSends("day-run-v1")
        try await makeService().sweep()
        let relaunched = makeService()
        XCTAssertEqual(relaunched.run(forDay: "2027-01-15")?.revision, 1)

        // The next morning it is still kept, and not today's.
        now = F.now + 86_400
        XCTAssertNotNil(relaunched.run(forDay: "2027-01-15"))
        XCTAssertTrue(relaunched.runsFromToday().isEmpty)

        let expires = try XCTUnwrap(relaunched.entries.first?.run.expiresAt)
        now = expires
        await transport.remove(run: try identifier("day-run-v1"))
        try await relaunched.sweep()
        XCTAssertTrue(relaunched.entries.isEmpty)
    }

    func testLeavingTheOrganisationTakesEveryRun() async throws {
        try await openFolders()
        try await officeSends("day-run-v1")
        let service = makeService()
        try await service.sweep()
        service.removeAll()
        XCTAssertTrue(service.entries.isEmpty)
        XCTAssertEqual(saved, Service.Ledger())
        XCTAssertEqual(clears, 1)
    }

    // MARK: - Pure

    func testTimesAreTheOfficesClockAndDirectionsAreBuiltFromAddresses() throws {
        let run = try R.read(F.data("day-run-v1"), trust: OfficeDayRunTests.trust(), now: F.now).payload
        let posix = Locale(identifier: "en_GB")
        XCTAssertEqual(Service.time(run.stops[0], offsetMinutes: run.utcOffsetMinutes, locale: posix), "08:30–10:00")
        XCTAssertEqual(Service.time(run.stops[1], offsetMinutes: run.utcOffsetMinutes, locale: posix), "13:00")
        XCTAssertEqual(Service.time(run.stops[2], offsetMinutes: run.utcOffsetMinutes, locale: posix), "Any time")
        XCTAssertEqual(Service.businessDay(F.now, offsetMinutes: -300), "2027-01-15")
        XCTAssertEqual(Service.businessDay(F.now, offsetMinutes: 780), "2027-01-15")
        XCTAssertEqual(Service.businessDay(F.now, offsetMinutes: 960), "2027-01-16")

        let one = try XCTUnwrap(Service.directions(to: run.stops[0]))
        XCTAssertEqual(one.host, "maps.apple.com")
        XCTAssertEqual(URLComponents(url: one, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                       "12 Example Street, Fictional Bay 1010")
        let route = try XCTUnwrap(Service.route(run))
        let items = URLComponents(url: route, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "destination" }?.value, "88 Placeholder Road, Fictional Bay 1012")
        XCTAssertEqual(items.first { $0.name == "waypoints" }?.value,
                       "12 Example Street, Fictional Bay 1010|4 Sample Lane, Fictional Bay 1011")
        let noAddress = R.Stop(jobID: "job-1", title: "Stop", address: "", startsAt: 0, endsAt: 0, lead: 1)
        XCTAssertNil(Service.directions(to: noAddress))
    }
}
